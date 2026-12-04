/* Switch KWin's input method between Maliit and fcitx5 based on attached keyboards.
 * Native C replacement for diting-input-method (bash + udevadm + awk -> libudev).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <libudev.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t g_running = 1;

static void on_sig(int sig)
{
    (void)sig;
    g_running = 0;
}

static const char *env_or(const char *name, const char *def)
{
    const char *v = getenv(name);
    return (v && v[0]) ? v : def;
}

static bool keyboard_attached(struct udev *udev)
{
    struct udev_enumerate *en = udev_enumerate_new(udev);
    if (!en)
        return false;
    udev_enumerate_add_match_subsystem(en, "input");
    udev_enumerate_add_match_property(en, "ID_INPUT_KEYBOARD", "1");
    udev_enumerate_scan_devices(en);

    bool found = false;
    struct udev_list_entry *entry;
    udev_list_entry_foreach(entry, udev_enumerate_get_list_entry(en)) {
        const char *path = udev_list_entry_get_name(entry);
        struct udev_device *dev = udev_device_new_from_syspath(udev, path);
        if (dev) {
            const char *devnode = udev_device_get_devnode(dev);
            if (devnode && strncmp(devnode, "/dev/input/event", 16) == 0) {
                found = true;
                udev_device_unref(dev);
                break;
            }
            udev_device_unref(dev);
        }
    }
    udev_enumerate_unref(en);
    return found;
}

static void read_current_im(char *buf, size_t cap)
{
    buf[0] = '\0';
    int pfd[2];
    if (pipe(pfd) < 0)
        return;

    pid_t pid = fork();
    if (pid == 0) {
        close(pfd[0]);
        dup2(pfd[1], STDOUT_FILENO);
        close(pfd[1]);
        int devnull = open("/dev/null", 2);
        if (devnull >= 0) {
            dup2(devnull, STDERR_FILENO);
            close(devnull);
        }
        execlp("kreadconfig6", "kreadconfig6",
               "--file", "kwinrc",
               "--group", "Wayland",
               "--key", "InputMethod",
               "--default", "",
               (char *)NULL);
        _exit(127);
    }
    close(pfd[1]);
    if (pid > 0) {
        ssize_t n = read(pfd[0], buf, cap - 1);
        if (n > 0) {
            buf[n] = '\0';
            while (n > 0 && (buf[n - 1] == '\n' || buf[n - 1] == '\r'))
                buf[--n] = '\0';
        }
        waitpid(pid, NULL, 0);
    }
    close(pfd[0]);
}

static void write_im(const char *want)
{
    pid_t pid = fork();
    if (pid == 0) {
        execlp("kwriteconfig6", "kwriteconfig6",
               "--notify",
               "--file", "kwinrc",
               "--group", "Wayland",
               "--key", "InputMethod",
               want,
               (char *)NULL);
        _exit(127);
    }
    if (pid > 0)
        waitpid(pid, NULL, 0);
}

static void apply(struct udev *udev, const char *why_prefix,
                  const char *fcitx, const char *maliit)
{
    char have[512];
    read_current_im(have, sizeof(have));

    const char *want = NULL;
    const char *why = NULL;
    if (keyboard_attached(udev) && access(fcitx, F_OK) == 0) {
        want = fcitx;
        why = "a keyboard is attached";
    } else if (access(maliit, F_OK) == 0) {
        want = maliit;
        why = "no keyboard";
    } else {
        return;
    }

    if (strcmp(have, want) == 0)
        return;

    const char *base = strrchr(want, '/');
    base = base ? base + 1 : want;
    printf("%s: %s, KWin's input method -> %s\n", why_prefix, why, base);
    fflush(stdout);
    write_im(want);
}

int main(int argc, char **argv)
{
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    const char *fcitx = env_or("INPUT_METHOD_FCITX",
                               "/usr/share/applications/org.fcitx.Fcitx5.desktop");
    const char *maliit = env_or("INPUT_METHOD_MALIIT",
                                "/usr/share/applications/com.github.maliit.keyboard.desktop");
    int settle_ms = (int)(atof(env_or("INPUT_METHOD_SETTLE", "1")) * 1000.0);
    if (settle_ms < 50)
        settle_ms = 1000;

    struct udev *udev = udev_new();
    if (!udev) {
        fprintf(stderr, "udev_new failed\n");
        return 1;
    }

    if (argc > 1 && strcmp(argv[1], "--once") == 0) {
        apply(udev, "start", fcitx, maliit);
        udev_unref(udev);
        return 0;
    }

    while (g_running) {
        apply(udev, "start", fcitx, maliit);

        struct udev_monitor *mon = udev_monitor_new_from_netlink(udev, "udev");
        if (!mon) {
            sleep(2);
            continue;
        }
        udev_monitor_filter_add_match_subsystem_devtype(mon, "input", NULL);
        udev_monitor_enable_receiving(mon);
        int fd = udev_monitor_get_fd(mon);

        bool pending = false;
        while (g_running) {
            struct pollfd pfd = { .fd = fd, .events = POLLIN };
            int r = poll(&pfd, 1, pending ? settle_ms : -1);
            if (r < 0) {
                if (errno == EINTR)
                    continue;
                break;
            }
            if (r == 0 && pending) {
                pending = false;
                apply(udev, "udev", fcitx, maliit);
                continue;
            }
            if (pfd.revents & POLLIN) {
                struct udev_device *dev = udev_monitor_receive_device(mon);
                if (dev) {
                    udev_device_unref(dev);
                    pending = true;
                }
            } else if (pfd.revents & (POLLERR | POLLHUP)) {
                break;
            }
        }
        udev_monitor_unref(mon);
        if (g_running)
            sleep(2);
    }

    udev_unref(udev);
    return 0;
}
