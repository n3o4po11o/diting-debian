/* Handle short KEY_POWER presses to lock and turn off the display on KDE Wayland.
 *
 * Native C replacement for the Python + busctl + kscreen-doctor implementation:
 * - Zero idle CPU / zero extra wakeups (blocks in poll() on pmic_pwrkey).
 * - Persistent sd-bus connection to the active user session (< 1 ms GetActive/Lock).
 * - Direct Wayland org_kde_kwin_dpms client (~2 ms DPMS off, no Qt6 startup).
 */
#define _GNU_SOURCE
#include "dpms-client.h"

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/input.h>
#include <poll.h>
#include <pwd.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <systemd/sd-bus.h>
#include <time.h>
#include <unistd.h>

#define SHORT_PRESS_MAX_MS    1000
#define LOCK_WAIT_TIMEOUT_MS  1500
#define LOCK_RETRY_INTERVAL_MS 200
#define LOCK_SETTLE_MS          50
#define LOCK_POLL_INTERVAL_MS   50
#define DPMS_CHILD_TIMEOUT_MS 2000

struct wayland_session {
    uid_t uid;
    gid_t gid;
    char user[64];
    char runtime_dir[128];
    char bus_path[160];
    char wayland_display[64];
};

static sd_bus *g_bus = NULL;
static uid_t g_bus_uid = (uid_t)-1;
static dev_t g_bus_dev = 0;
static ino_t g_bus_ino = 0;

static int64_t monotonic_ms(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static bool read_trimmed_file(const char *path, char *buf, size_t cap)
{
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return false;
    ssize_t n = read(fd, buf, cap - 1);
    close(fd);
    if (n <= 0)
        return false;
    buf[n] = '\0';
    while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r' || buf[n - 1] == ' '))
        buf[--n] = '\0';
    return true;
}

static bool find_powerkey_event_dev(char *out, size_t cap)
{
    glob_t g;
    if (glob("/sys/class/input/event*", 0, NULL, &g) != 0)
        return false;

    bool found = false;
    for (size_t i = 0; i < g.gl_pathc; i++) {
        char name_path[256];
        char name[128];
        snprintf(name_path, sizeof(name_path), "%s/device/name", g.gl_pathv[i]);
        if (!read_trimmed_file(name_path, name, sizeof(name)))
            continue;
        if (strcmp(name, "pmic_pwrkey") == 0) {
            const char *base = strrchr(g.gl_pathv[i], '/');
            if (base && base[1]) {
                snprintf(out, cap, "/dev/input/%s", base + 1);
                if (access(out, R_OK) == 0) {
                    found = true;
                    break;
                }
            }
        }
    }
    globfree(&g);
    return found;
}

static bool is_dsi_dpms_on(void)
{
    glob_t g;
    if (glob("/sys/class/drm/card*-DSI-*/dpms", 0, NULL, &g) != 0)
        return false;

    bool on = false;
    for (size_t i = 0; i < g.gl_pathc; i++) {
        char val[32];
        if (read_trimmed_file(g.gl_pathv[i], val, sizeof(val))) {
            if (strcasecmp(val, "on") == 0) {
                on = true;
                break;
            }
        }
    }
    globfree(&g);
    return on;
}

static bool is_all_digits(const char *s)
{
    if (!s || !s[0])
        return false;
    for (; *s; s++) {
        if (!isdigit((unsigned char)*s))
            return false;
    }
    return true;
}

static bool find_active_wayland_session(struct wayland_session *out)
{
    DIR *dir = opendir("/run/user");
    if (!dir)
        return false;

    bool found = false;
    struct dirent *de;
    while ((de = readdir(dir)) != NULL) {
        if (!is_all_digits(de->d_name))
            continue;

        uid_t uid = (uid_t)strtoul(de->d_name, NULL, 10);
        char runtime_dir[128];
        char bus_path[160];
        snprintf(runtime_dir, sizeof(runtime_dir), "/run/user/%u", (unsigned)uid);
        snprintf(bus_path, sizeof(bus_path), "%s/bus", runtime_dir);
        if (access(bus_path, F_OK) != 0)
            continue;

        char pattern[160];
        snprintf(pattern, sizeof(pattern), "%s/wayland-*", runtime_dir);
        glob_t g;
        if (glob(pattern, 0, NULL, &g) != 0)
            continue;

        const char *sock_name = NULL;
        for (size_t i = 0; i < g.gl_pathc; i++) {
            size_t len = strlen(g.gl_pathv[i]);
            if (len > 5 && strcmp(g.gl_pathv[i] + len - 5, ".lock") == 0)
                continue;
            const char *base = strrchr(g.gl_pathv[i], '/');
            if (base && base[1]) {
                sock_name = base + 1;
                break;
            }
        }

        if (sock_name) {
            struct passwd *pw = getpwuid(uid);
            if (pw) {
                memset(out, 0, sizeof(*out));
                out->uid = uid;
                out->gid = pw->pw_gid;
                snprintf(out->user, sizeof(out->user), "%s", pw->pw_name);
                snprintf(out->runtime_dir, sizeof(out->runtime_dir), "%s", runtime_dir);
                snprintf(out->bus_path, sizeof(out->bus_path), "%s", bus_path);
                snprintf(out->wayland_display, sizeof(out->wayland_display), "%s", sock_name);
                found = true;
            }
        }
        globfree(&g);
        if (found)
            break;
    }
    closedir(dir);
    return found;
}

static void close_user_bus(void)
{
    if (g_bus) {
        sd_bus_unref(g_bus);
        g_bus = NULL;
    }
    g_bus_uid = (uid_t)-1;
    g_bus_dev = 0;
    g_bus_ino = 0;
}

static sd_bus *ensure_user_bus(const struct wayland_session *sess)
{
    struct stat st;
    if (stat(sess->bus_path, &st) != 0) {
        close_user_bus();
        return NULL;
    }

    if (g_bus && g_bus_uid == sess->uid && g_bus_dev == st.st_dev && g_bus_ino == st.st_ino)
        return g_bus;

    close_user_bus();

    char addr[192];
    snprintf(addr, sizeof(addr), "unix:path=%s", sess->bus_path);

    sd_bus *bus = NULL;
    int r = -1;

    /* Temporarily switch effective UID/GID so dbus-daemon SO_PEERCRED accepts us */
    if (setegid(sess->gid) != 0 || seteuid(sess->uid) != 0) {
        (void)seteuid(0);
        (void)setegid(0);
        return NULL;
    }

    r = sd_bus_new(&bus);
    if (r >= 0)
        r = sd_bus_set_address(bus, addr);
    if (r >= 0)
        r = sd_bus_set_bus_client(bus, 1);
    if (r >= 0)
        r = sd_bus_start(bus);

    if (seteuid(0) != 0 || setegid(0) != 0) {
        fprintf(stderr, "diting-lockscreen-powerkey: failed to restore root euid\n");
        _exit(1);
    }

    if (r < 0) {
        sd_bus_unref(bus);
        return NULL;
    }

    g_bus = bus;
    g_bus_uid = sess->uid;
    g_bus_dev = st.st_dev;
    g_bus_ino = st.st_ino;
    return g_bus;
}

static bool is_screen_locked(const struct wayland_session *sess)
{
    for (int attempt = 0; attempt < 2; attempt++) {
        sd_bus *bus = ensure_user_bus(sess);
        if (!bus)
            return false;

        sd_bus_error err = SD_BUS_ERROR_NULL;
        sd_bus_message *reply = NULL;
        int r = sd_bus_call_method(
            bus,
            "org.freedesktop.ScreenSaver",
            "/org/freedesktop/ScreenSaver",
            "org.freedesktop.ScreenSaver",
            "GetActive",
            &err,
            &reply,
            "");
        if (r >= 0) {
            int active = 0;
            r = sd_bus_message_read(reply, "b", &active);
            sd_bus_message_unref(reply);
            sd_bus_error_free(&err);
            return (r >= 0 && active != 0);
        }
        sd_bus_error_free(&err);
        close_user_bus();
    }
    return false;
}

static bool lock_screen(const struct wayland_session *sess)
{
    for (int attempt = 0; attempt < 2; attempt++) {
        sd_bus *bus = ensure_user_bus(sess);
        if (!bus)
            return false;

        sd_bus_error err = SD_BUS_ERROR_NULL;
        sd_bus_message *reply = NULL;
        int r = sd_bus_call_method(
            bus,
            "org.freedesktop.ScreenSaver",
            "/org/freedesktop/ScreenSaver",
            "org.freedesktop.ScreenSaver",
            "Lock",
            &err,
            &reply,
            "");
        if (r >= 0) {
            sd_bus_message_unref(reply);
            sd_bus_error_free(&err);
            return true;
        }
        sd_bus_error_free(&err);
        close_user_bus();
    }
    return false;
}

static bool turn_off_display(const struct wayland_session *sess)
{
    pid_t pid = fork();
    if (pid < 0)
        return false;

    if (pid == 0) {
        /* Child: drop privileges completely and speak Wayland org_kde_kwin_dpms */
        if (setgid(sess->gid) != 0 || setuid(sess->uid) != 0)
            _exit(126);
        int rc = diting_dpms_set(sess->runtime_dir, sess->wayland_display, DITING_DPMS_OFF);
        _exit(rc == 0 ? 0 : 1);
    }

    int64_t deadline = monotonic_ms() + DPMS_CHILD_TIMEOUT_MS;
    int status = 0;
    while (true) {
        pid_t w = waitpid(pid, &status, WNOHANG);
        if (w == pid)
            return WIFEXITED(status) && WEXITSTATUS(status) == 0;
        if (w < 0) {
            if (errno == EINTR)
                continue;
            return false;
        }
        if (monotonic_ms() >= deadline) {
            kill(pid, SIGKILL);
            (void)waitpid(pid, &status, 0);
            return false;
        }
        struct timespec ts = { 0, 5 * 1000 * 1000 }; /* 5 ms */
        nanosleep(&ts, NULL);
    }
}

static bool sleep_cancellable_ms(int duration_ms, int cancel_fd)
{
    if (duration_ms <= 0)
        return false;

    int64_t end = monotonic_ms() + duration_ms;
    while (true) {
        int64_t rem = end - monotonic_ms();
        if (rem <= 0)
            return false;

        struct pollfd pfd = { .fd = cancel_fd, .events = POLLIN };
        int r = poll(&pfd, 1, (int)rem);
        if (r <= 0)
            return false;

        struct input_event ev;
        ssize_t n = read(cancel_fd, &ev, sizeof(ev));
        if (n != (ssize_t)sizeof(ev))
            return false;
        if (ev.type == EV_KEY && ev.code == KEY_POWER && ev.value == 1)
            return true;
    }
}

static bool wait_for_lock_ready(const struct wayland_session *sess, int cancel_fd)
{
    int64_t now = monotonic_ms();
    int64_t deadline = now + LOCK_WAIT_TIMEOUT_MS;
    int64_t next_retry = now + LOCK_RETRY_INTERVAL_MS;

    while (true) {
        if (is_screen_locked(sess))
            break;
        now = monotonic_ms();
        if (now >= deadline)
            break;
        if (now >= next_retry) {
            lock_screen(sess);
            next_retry = now + LOCK_RETRY_INTERVAL_MS;
        }
        int rem = (int)(deadline - now);
        int step = rem < LOCK_POLL_INTERVAL_MS ? rem : LOCK_POLL_INTERVAL_MS;
        if (sleep_cancellable_ms(step, cancel_fd))
            return false;
    }
    if (sleep_cancellable_ms(LOCK_SETTLE_MS, cancel_fd))
        return false;
    return true;
}

static void handle_powerkey_release(int64_t press_ms, int64_t release_ms,
                                    bool dpms_was_on, int cancel_fd)
{
    if (!dpms_was_on)
        return;
    if (release_ms - press_ms >= SHORT_PRESS_MAX_MS)
        return;

    struct wayland_session sess;
    if (!find_active_wayland_session(&sess))
        return;

    bool locked = is_screen_locked(&sess);
    if (!lock_screen(&sess) && !locked) {
        printf("diting-lockscreen-powerkey: ScreenSaver.Lock failed for %s (uid=%u)\n",
               sess.user, (unsigned)sess.uid);
        fflush(stdout);
        return;
    }
    if (!locked) {
        if (!wait_for_lock_ready(&sess, cancel_fd)) {
            printf("diting-lockscreen-powerkey: cancelled DPMS off during lock transition for %s (uid=%u)\n",
                   sess.user, (unsigned)sess.uid);
            fflush(stdout);
            return;
        }
    }

    if (turn_off_display(&sess)) {
        printf("diting-lockscreen-powerkey: turned off display on %s for %s (uid=%u)\n",
               locked ? "lock screen" : "desktop (locked first)",
               sess.user, (unsigned)sess.uid);
    } else {
        printf("diting-lockscreen-powerkey: Wayland DPMS off failed for %s (uid=%u)\n",
               sess.user, (unsigned)sess.uid);
    }
    fflush(stdout);
}

int main(void)
{
    signal(SIGPIPE, SIG_IGN);

    for (;;) {
        char dev_path[128];
        if (!find_powerkey_event_dev(dev_path, sizeof(dev_path))) {
            sleep(2);
            continue;
        }

        int fd = open(dev_path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) {
            sleep(2);
            continue;
        }

        printf("diting-lockscreen-powerkey: monitoring %s\n", dev_path);
        fflush(stdout);

        bool have_press = false;
        int64_t press_ms = 0;
        bool dpms_was_on = false;

        for (;;) {
            struct pollfd pfd = { .fd = fd, .events = POLLIN };
            int r = poll(&pfd, 1, -1);
            if (r < 0) {
                if (errno == EINTR)
                    continue;
                break;
            }
            struct input_event ev;
            ssize_t n = read(fd, &ev, sizeof(ev));
            if (n != (ssize_t)sizeof(ev))
                break;
            if (ev.type != EV_KEY || ev.code != KEY_POWER)
                continue;
            if (ev.value == 1) {
                have_press = true;
                press_ms = monotonic_ms();
                dpms_was_on = is_dsi_dpms_on();
            } else if (ev.value == 0 && have_press) {
                handle_powerkey_release(press_ms, monotonic_ms(), dpms_was_on, fd);
                have_press = false;
                dpms_was_on = false;
            }
        }

        close(fd);
        close_user_bus();
        sleep(2);
    }
    return 0;
}
