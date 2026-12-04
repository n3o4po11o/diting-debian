/* Minimal C watcher for under-display fingerprint (FOD) overlay.
 *
 * Replaces the permanently-resident 47.8 MB Python/GTK3 daemon with a ~1.5 MB
 * sd-bus watcher that spawns `diting-fod-overlay.py --show` only while
 * fprintd signals finger-needed=true (and screen is not locked).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <systemd/sd-bus.h>
#include <unistd.h>

#define OVERLAY_PY "/usr/libexec/diting/diting-fod-overlay.py"

static volatile sig_atomic_t g_running = 1;
static pid_t g_child = -1;
static sd_bus *g_sysbus = NULL;
static sd_bus *g_sessbus = NULL;

static void on_sig(int sig)
{
    (void)sig;
    g_running = 0;
}

static void reap_child(void)
{
    if (g_child > 0) {
        int st;
        if (waitpid(g_child, &st, WNOHANG) == g_child)
            g_child = -1;
    }
}

static void hide_overlay(void)
{
    reap_child();
    if (g_child > 0) {
        kill(g_child, SIGTERM);
        for (int i = 0; i < 20; i++) {
            int st;
            if (waitpid(g_child, &st, WNOHANG) == g_child) {
                g_child = -1;
                return;
            }
            usleep(10000);
        }
        kill(g_child, SIGKILL);
        waitpid(g_child, NULL, 0);
        g_child = -1;
    }
}

static void show_overlay(void)
{
    reap_child();
    if (g_child > 0)
        return;

    pid_t pid = fork();
    if (pid == 0) {
        execl("/usr/bin/python3", "python3", OVERLAY_PY, "--show", (char *)NULL);
        _exit(127);
    }
    if (pid > 0)
        g_child = pid;
}

static bool is_screen_locked(void)
{
    if (!g_sessbus) {
        if (sd_bus_default_user(&g_sessbus) < 0)
            return false;
    }

    sd_bus_message *reply = NULL;
    sd_bus_error err = SD_BUS_ERROR_NULL;
    int r = sd_bus_call_method(g_sessbus,
                               "org.freedesktop.ScreenSaver",
                               "/ScreenSaver",
                               "org.freedesktop.ScreenSaver",
                               "GetActive",
                               &err,
                               &reply,
                               "");
    bool locked = false;
    if (r >= 0) {
        int active = 0;
        if (sd_bus_message_read(reply, "b", &active) >= 0)
            locked = active != 0;
    }
    sd_bus_error_free(&err);
    sd_bus_message_unref(reply);
    return locked;
}

static void set_needed(bool needed)
{
    if (needed && is_screen_locked()) {
        printf("FOD overlay finger-needed=True (ignored on lockscreen)\n");
        fflush(stdout);
        hide_overlay();
        return;
    }
    printf("FOD overlay finger-needed=%s\n", needed ? "True" : "False");
    fflush(stdout);
    if (needed)
        show_overlay();
    else
        hide_overlay();
}

static int on_props_changed(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)userdata;
    (void)err;
    const char *iface = NULL;
    if (sd_bus_message_read(m, "s", &iface) < 0)
        return 0;
    if (!iface || strcmp(iface, "net.reactivated.Fprint.Device") != 0)
        return 0;

    if (sd_bus_message_enter_container(m, 'a', "{sv}") < 0)
        return 0;
    while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
        const char *key = NULL;
        if (sd_bus_message_read(m, "s", &key) < 0)
            break;
        if (key && strcmp(key, "finger-needed") == 0) {
            int val = 0;
            if (sd_bus_message_enter_container(m, 'v', "b") >= 0) {
                if (sd_bus_message_read(m, "b", &val) >= 0)
                    set_needed(val != 0);
                sd_bus_message_exit_container(m);
            } else {
                sd_bus_message_skip(m, "v");
            }
        } else {
            sd_bus_message_skip(m, "v");
        }
        sd_bus_message_exit_container(m);
    }
    sd_bus_message_exit_container(m);
    return 0;
}

static int on_name_owner_changed(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)userdata;
    (void)err;
    const char *name = NULL, *old_o = NULL, *new_o = NULL;
    if (sd_bus_message_read(m, "sss", &name, &old_o, &new_o) < 0)
        return 0;
    if (name && strcmp(name, "net.reactivated.Fprint") == 0 && (!new_o || !new_o[0]))
        set_needed(false);
    return 0;
}

int main(int argc, char **argv)
{
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--show") == 0) {
            execl("/usr/bin/python3", "python3", OVERLAY_PY, "--show", (char *)NULL);
            perror("execl");
            return 1;
        }
    }

    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    int r = sd_bus_default_system(&g_sysbus);
    if (r < 0) {
        fprintf(stderr, "sd_bus_default_system: %s\n", strerror(-r));
        return 1;
    }

    r = sd_bus_match_signal(g_sysbus, NULL,
                            "net.reactivated.Fprint",
                            NULL,
                            "org.freedesktop.DBus.Properties",
                            "PropertiesChanged",
                            on_props_changed, NULL);
    if (r < 0) {
        fprintf(stderr, "match PropertiesChanged: %s\n", strerror(-r));
        goto out;
    }

    r = sd_bus_match_signal(g_sysbus, NULL,
                            "org.freedesktop.DBus",
                            "/org/freedesktop/DBus",
                            "org.freedesktop.DBus",
                            "NameOwnerChanged",
                            on_name_owner_changed, NULL);
    if (r < 0) {
        fprintf(stderr, "match NameOwnerChanged: %s\n", strerror(-r));
        goto out;
    }

    while (g_running) {
        reap_child();
        while ((r = sd_bus_process(g_sysbus, NULL)) > 0)
            ;
        if (r < 0)
            break;

        struct pollfd pfd = {
            .fd = sd_bus_get_fd(g_sysbus),
            .events = (short)sd_bus_get_events(g_sysbus),
        };
        if (poll(&pfd, 1, -1) < 0 && errno != EINTR)
            break;
    }

out:
    hide_overlay();
    sd_bus_unref(g_sessbus);
    sd_bus_unref(g_sysbus);
    return r < 0 ? 1 : 0;
}
