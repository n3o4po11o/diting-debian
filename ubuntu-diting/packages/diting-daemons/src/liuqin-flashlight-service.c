/* Serialize the rear torch and camera flash within the Plasma session.
 * Native C replacement for liuqin-flashlight-service (Python/GLib -> sd-bus).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>
#include <time.h>
#include <unistd.h>

#define BUS_NAME  "org.liuqin.Flashlight"
#define OBJ_PATH  "/org/liuqin/Flashlight"
#define ERR_NAME  "org.liuqin.Flashlight.Error"
#define LED_PATH  "/sys/class/leds/white:flash/brightness"
#define RETRY_MS  200

static volatile sig_atomic_t g_running = 1;

static void on_sig(int sig)
{
    (void)sig;
    g_running = 0;
}

static int64_t monotonic_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int read_brightness(uint32_t *out)
{
    int fd = open(LED_PATH, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return -errno;
    char buf[32];
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    int saved = errno;
    close(fd);
    if (n <= 0)
        return n < 0 ? -saved : -EIO;
    buf[n] = '\0';
    char *end = NULL;
    unsigned long v = strtoul(buf, &end, 10);
    if (end == buf)
        return -EINVAL;
    *out = (uint32_t)v;
    return 0;
}

struct flashlight {
    sd_bus *session;
    sd_bus *sysbus;
    char *owner;
    bool has_desired;
    uint32_t desired;
    uint32_t last_nonzero;
    int64_t retry_at_ms;
};

static int write_brightness(struct flashlight *f, uint32_t level, sd_bus_error *err)
{
    uint32_t cur = 0;
    int r = read_brightness(&cur);
    if (r < 0) {
        sd_bus_error_setf(err, ERR_NAME, "Failed to read LED brightness: %s", strerror(-r));
        return r;
    }
    if (cur == level)
        return 0;

    if (!f->sysbus) {
        r = sd_bus_default_system(&f->sysbus);
        if (r < 0) {
            sd_bus_error_setf(err, ERR_NAME, "System bus unavailable: %s", strerror(-r));
            return r;
        }
    }

    sd_bus_error call_err = SD_BUS_ERROR_NULL;
    r = sd_bus_call_method(f->sysbus,
                           "org.freedesktop.login1",
                           "/org/freedesktop/login1/session/auto",
                           "org.freedesktop.login1.Session",
                           "SetBrightness",
                           &call_err,
                           NULL,
                           "ssu",
                           "leds", "white:flash", level);
    if (r < 0) {
        sd_bus_error_setf(err, ERR_NAME, "%s",
                          call_err.message ? call_err.message : strerror(-r));
        sd_bus_error_free(&call_err);
        return r;
    }
    sd_bus_error_free(&call_err);

    r = read_brightness(&cur);
    if (r < 0 || cur != level) {
        sd_bus_error_set_const(err, ERR_NAME,
                               "Torch brightness did not reach the requested value");
        return -EIO;
    }
    return 0;
}

static bool try_restore(struct flashlight *f)
{
    if (!f->owner && f->has_desired) {
        sd_bus_error err = SD_BUS_ERROR_NULL;
        int r = write_brightness(f, f->desired, &err);
        sd_bus_error_free(&err);
        if (r < 0)
            return false; /* Client disconnect can precede kernel closing V4L2 fd */
        f->has_desired = false;
    }
    f->retry_at_ms = 0;
    return true;
}

static void release_owner(struct flashlight *f)
{
    free(f->owner);
    f->owner = NULL;
    if (!f->retry_at_ms && !try_restore(f))
        f->retry_at_ms = monotonic_ms() + RETRY_MS;
}

static int method_acquire(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    struct flashlight *f = userdata;
    const char *sender = sd_bus_message_get_sender(m);
    if (!sender)
        return sd_bus_error_set_const(err, ERR_NAME, "Missing sender");

    if (f->owner)
        return sd_bus_error_set_const(err, ERR_NAME, "Camera flash already acquired");

    uint32_t current = 0;
    int r = read_brightness(&current);
    if (r < 0)
        return sd_bus_error_setf(err, ERR_NAME, "Read brightness failed: %s", strerror(-r));

    r = write_brightness(f, 0, err);
    if (r < 0)
        return r;

    if (!f->has_desired) {
        f->desired = current;
        f->has_desired = true;
    }
    if (f->desired)
        f->last_nonzero = f->desired;

    f->owner = strdup(sender);
    if (!f->owner)
        return -ENOMEM;

    return sd_bus_reply_method_return(m, "b", current != 0);
}

static int method_release(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    struct flashlight *f = userdata;
    const char *sender = sd_bus_message_get_sender(m);
    if (!f->owner || !sender || strcmp(f->owner, sender) != 0)
        return sd_bus_error_set_const(err, ERR_NAME, "Camera does not own the flash");

    release_owner(f);
    return sd_bus_reply_method_return(m, "");
}

static int method_get(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    struct flashlight *f = userdata;
    uint32_t level = 0;
    if (f->has_desired) {
        level = f->desired;
    } else {
        int r = read_brightness(&level);
        if (r < 0)
            return sd_bus_error_setf(err, ERR_NAME, "Read brightness failed: %s", strerror(-r));
    }
    if (level)
        f->last_nonzero = level;
    return sd_bus_reply_method_return(m, "u", level);
}

static int method_set_or_toggle(sd_bus_message *m, void *userdata, sd_bus_error *err, bool toggle)
{
    struct flashlight *f = userdata;
    uint32_t requested = 0;
    int r = sd_bus_message_read(m, "u", &requested);
    if (r < 0)
        return r;

    if (requested > 255 || (toggle && requested == 0))
        return sd_bus_error_set_const(err, ERR_NAME, "Invalid torch brightness");

    uint32_t level = 0;
    if (f->has_desired) {
        level = f->desired;
    } else {
        r = read_brightness(&level);
        if (r < 0)
            return sd_bus_error_setf(err, ERR_NAME, "Read brightness failed: %s", strerror(-r));
    }
    if (level)
        f->last_nonzero = level;

    if (toggle)
        requested = level ? 0 : (f->last_nonzero ? f->last_nonzero : requested);

    if (!f->owner) {
        r = write_brightness(f, requested, err);
        if (r < 0)
            return r;
        f->has_desired = false;
    } else {
        f->desired = requested;
        f->has_desired = true;
    }

    if (requested)
        f->last_nonzero = requested;

    return sd_bus_reply_method_return(m, "u", requested);
}

static int method_set(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    return method_set_or_toggle(m, userdata, err, false);
}

static int method_toggle(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    return method_set_or_toggle(m, userdata, err, true);
}

static int on_name_owner_changed(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)err;
    struct flashlight *f = userdata;
    const char *name = NULL, *old_owner = NULL, *new_owner = NULL;
    if (sd_bus_message_read(m, "sss", &name, &old_owner, &new_owner) < 0)
        return 0;

    if (f->owner && name && strcmp(name, f->owner) == 0 && (!new_owner || !new_owner[0]))
        release_owner(f);
    return 0;
}

static const sd_bus_vtable vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD("Acquire", "", "b", method_acquire, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Release", "", "", method_release, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Get", "", "u", method_get, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Set", "u", "u", method_set, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("Toggle", "u", "u", method_toggle, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_VTABLE_END
};

int main(void)
{
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    struct flashlight f = {0};
    int r = sd_bus_default_user(&f.session);
    if (r < 0) {
        fprintf(stderr, "sd_bus_default_user: %s\n", strerror(-r));
        return 1;
    }

    r = sd_bus_add_object_vtable(f.session, NULL, OBJ_PATH, BUS_NAME, vtable, &f);
    if (r < 0) {
        fprintf(stderr, "sd_bus_add_object_vtable: %s\n", strerror(-r));
        goto out;
    }

    r = sd_bus_match_signal(f.session, NULL,
                            "org.freedesktop.DBus",
                            "/org/freedesktop/DBus",
                            "org.freedesktop.DBus",
                            "NameOwnerChanged",
                            on_name_owner_changed, &f);
    if (r < 0) {
        fprintf(stderr, "sd_bus_match_signal: %s\n", strerror(-r));
        goto out;
    }

    r = sd_bus_request_name(f.session, BUS_NAME, 0);
    if (r < 0) {
        fprintf(stderr, "sd_bus_request_name: %s\n", strerror(-r));
        goto out;
    }

    while (g_running) {
        while ((r = sd_bus_process(f.session, NULL)) > 0)
            ;
        if (r < 0) {
            fprintf(stderr, "sd_bus_process: %s\n", strerror(-r));
            break;
        }

        if (f.retry_at_ms && monotonic_ms() >= f.retry_at_ms) {
            if (!try_restore(&f))
                f.retry_at_ms = monotonic_ms() + RETRY_MS;
        }

        uint64_t bus_usec = UINT64_MAX;
        sd_bus_get_timeout(f.session, &bus_usec);
        int timeout_ms = -1;
        if (bus_usec != UINT64_MAX) {
            int64_t now_us = monotonic_ms() * 1000;
            int64_t diff = (int64_t)bus_usec - now_us;
            timeout_ms = diff <= 0 ? 0 : (int)(diff / 1000);
        }
        if (f.retry_at_ms) {
            int64_t rem = f.retry_at_ms - monotonic_ms();
            int r_ms = rem <= 0 ? 0 : (int)rem;
            if (timeout_ms < 0 || r_ms < timeout_ms)
                timeout_ms = r_ms;
        }

        struct pollfd pfd = {
            .fd = sd_bus_get_fd(f.session),
            .events = (short)sd_bus_get_events(f.session),
        };
        if (poll(&pfd, 1, timeout_ms) < 0 && errno != EINTR)
            break;
    }

out:
    free(f.owner);
    sd_bus_unref(f.sysbus);
    sd_bus_unref(f.session);
    return r < 0 ? 1 : 0;
}
