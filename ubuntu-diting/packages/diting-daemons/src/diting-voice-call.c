/* Start the Xiaomi Diting voice call audio path while ModemManager has a call.
 * Native C replacement for diting-voice-call (Python/GLib -> sd-bus).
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
#include <sys/wait.h>
#include <systemd/sd-bus.h>
#include <time.h>
#include <unistd.h>

#define MM_NAME     "org.freedesktop.ModemManager1"
#define MM_PATH     "/org/freedesktop/ModemManager1"
#define CALL_IFACE  "org.freedesktop.ModemManager1.Call"
#define VOICE_IFACE "org.freedesktop.ModemManager1.Modem.Voice"
#define CARD        "XIAOMIDITING"
#define VOICE_PCM   "/usr/libexec/diting/diting-voice-pcm"
#define MEDIA_ROUTE "TERTIARY_TDM_RX_0 Audio Mixer MultiMedia1"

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

struct kv {
    const char *name;
    const char *val;
};

static const struct kv MIC_SETUP[] = {
    {"ADC1_MIXER Switch", "1"}, {"ADC1 Switch", "1"}, {"TX0 MODE", "ADC_NORMAL"},
    {"ADC1 Volume", "8"},
    {"ADC4_MIXER Switch", "1"}, {"HDR34 MUX", "NO_HDR34"}, {"ADC4 MUX", "INP5"},
    {"ADC4 Switch", "1"}, {"TX3 MODE", "ADC_NORMAL"}, {"ADC4 Volume", "8"},
    {"TX DEC0 MUX", "SWR_MIC"}, {"TX SMIC MUX0", "SWR_MIC0"},
    {"TX_AIF1_CAP Mixer DEC0", "1"}, {"TX_DEC0 Volume", "84"},
    {"TX DEC1 MUX", "SWR_MIC"}, {"TX SMIC MUX1", "SWR_MIC1"},
    {"TX_AIF1_CAP Mixer DEC1", "1"}, {"TX_DEC1 Volume", "84"},
};

static const struct kv VOICE_ROUTES[] = {
    {"TERTIARY_TDM_RX_0 Audio Mixer MultiMedia3", "1"},
    {"MultiMedia4 Mixer TX_CODEC_DMA_TX_3", "1"},
};

static void amixer_set(const char *name, const char *val)
{
    char ctrl[128];
    snprintf(ctrl, sizeof(ctrl), "name=%s", name);
    int pfd[2];
    if (pipe(pfd) < 0)
        return;

    pid_t pid = fork();
    if (pid == 0) {
        close(pfd[0]);
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, STDOUT_FILENO);
            close(dn);
        }
        dup2(pfd[1], STDERR_FILENO);
        close(pfd[1]);
        execlp("amixer", "amixer", "-q", "-c", CARD, "cset", ctrl, val, (char *)NULL);
        _exit(127);
    }
    close(pfd[1]);
    char errbuf[256] = {0};
    ssize_t n = read(pfd[0], errbuf, sizeof(errbuf) - 1);
    close(pfd[0]);
    int st = 0;
    if (pid > 0 && waitpid(pid, &st, 0) > 0 && (!WIFEXITED(st) || WEXITSTATUS(st) != 0)) {
        if (n > 0) {
            errbuf[n] = '\0';
            while (n > 0 && (errbuf[n - 1] == '\n' || errbuf[n - 1] == '\r'))
                errbuf[--n] = '\0';
        }
        printf("amixer %s = %s: %s\n", name, val, errbuf);
        fflush(stdout);
    }
}

static bool amixer_get(const char *name, char *out, size_t cap)
{
    out[0] = '\0';
    char ctrl[128];
    snprintf(ctrl, sizeof(ctrl), "name=%s", name);
    int pfd[2];
    if (pipe(pfd) < 0)
        return false;

    pid_t pid = fork();
    if (pid == 0) {
        close(pfd[0]);
        dup2(pfd[1], STDOUT_FILENO);
        close(pfd[1]);
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, STDERR_FILENO);
            close(dn);
        }
        execlp("amixer", "amixer", "-c", CARD, "cget", ctrl, (char *)NULL);
        _exit(127);
    }
    close(pfd[1]);
    char buf[1024] = {0};
    ssize_t n = read(pfd[0], buf, sizeof(buf) - 1);
    close(pfd[0]);
    if (pid > 0)
        waitpid(pid, NULL, 0);
    if (n <= 0)
        return false;
    buf[n] = '\0';

    char *p = strstr(buf, ": values=");
    if (!p)
        return false;
    p += 9;
    char *end = strpbrk(p, ",\r\n");
    if (end)
        *end = '\0';
    snprintf(out, cap, "%s", p);
    return out[0] != '\0';
}

static void restore_routes(const char *saved_media_route)
{
    for (size_t i = 0; i < sizeof(VOICE_ROUTES) / sizeof(VOICE_ROUTES[0]); i++)
        amixer_set(VOICE_ROUTES[i].name, "0");

    char dig[32] = "769", ana[32] = "0";
    FILE *f = fopen("/run/diting/amp-media", "r");
    if (f) {
        char d[32], a[32];
        if (fscanf(f, "%31s %31s", d, a) == 2) {
            snprintf(dig, sizeof(dig), "%s", d);
            snprintf(ana, sizeof(ana), "%s", a);
        }
        fclose(f);
    }
    const struct kv amp_media[] = {
        {"Top MUX", "Speaker"},
        {"T Analog PCM Volume", ana},
        {"B Analog PCM Volume", ana},
        {"T Digital PCM Volume", dig},
        {"B Digital PCM Volume", dig},
    };
    for (size_t i = 0; i < sizeof(amp_media) / sizeof(amp_media[0]); i++)
        amixer_set(amp_media[i].name, amp_media[i].val);

    amixer_set(MEDIA_ROUTE, (saved_media_route && saved_media_route[0]) ? saved_media_route : "1");
}

#define MAX_CALLS 32
struct call_entry {
    char path[256];
    int32_t state;
};

struct voice_call {
    sd_bus *bus;
    struct call_entry calls[MAX_CALLS];
    size_t ncalls;
    pid_t pcm;
    pid_t stopping;
    int64_t kill_at_ms;
    int64_t retry_at_ms;
    int failures;
    char media_route[32];
};

static bool is_audio_state(int32_t state)
{
    /* MMCallState: DIALING 1, RINGING_OUT 2, ACTIVE 4, HELD 5 */
    return state == 1 || state == 2 || state == 4 || state == 5;
}

static bool any_audio_call(const struct voice_call *vc)
{
    for (size_t i = 0; i < vc->ncalls; i++) {
        if (is_audio_state(vc->calls[i].state))
            return true;
    }
    return false;
}

static void set_call_state(struct voice_call *vc, const char *path, int32_t state)
{
    for (size_t i = 0; i < vc->ncalls; i++) {
        if (strcmp(vc->calls[i].path, path) == 0) {
            vc->calls[i].state = state;
            return;
        }
    }
    if (vc->ncalls < MAX_CALLS) {
        snprintf(vc->calls[vc->ncalls].path, sizeof(vc->calls[0].path), "%s", path);
        vc->calls[vc->ncalls].state = state;
        vc->ncalls++;
    }
}

static void remove_call(struct voice_call *vc, const char *path)
{
    for (size_t i = 0; i < vc->ncalls; i++) {
        if (strcmp(vc->calls[i].path, path) == 0) {
            vc->calls[i] = vc->calls[vc->ncalls - 1];
            vc->ncalls--;
            return;
        }
    }
}

static void start_pcm(struct voice_call *vc)
{
    if (vc->pcm > 0 || vc->retry_at_ms)
        return;

    printf("call audio: start\n");
    fflush(stdout);
    amixer_get(MEDIA_ROUTE, vc->media_route, sizeof(vc->media_route));
    amixer_set(MEDIA_ROUTE, "0");
    for (size_t i = 0; i < sizeof(MIC_SETUP) / sizeof(MIC_SETUP[0]); i++)
        amixer_set(MIC_SETUP[i].name, MIC_SETUP[i].val);
    for (size_t i = 0; i < sizeof(VOICE_ROUTES) / sizeof(VOICE_ROUTES[0]); i++)
        amixer_set(VOICE_ROUTES[i].name, VOICE_ROUTES[i].val);

    pid_t pid = fork();
    if (pid == 0) {
        execl(VOICE_PCM, VOICE_PCM, (char *)NULL);
        _exit(127);
    }
    if (pid > 0)
        vc->pcm = pid;
}

static void stop_pcm(struct voice_call *vc)
{
    if (vc->pcm <= 0 || vc->stopping > 0)
        return;

    printf("call audio: stop\n");
    fflush(stdout);
    vc->stopping = vc->pcm;
    kill(vc->pcm, SIGTERM);
    vc->kill_at_ms = monotonic_ms() + 5000;
}

static void update(struct voice_call *vc)
{
    if (any_audio_call(vc)) {
        start_pcm(vc);
    } else {
        vc->failures = 0;
        vc->retry_at_ms = 0;
        stop_pcm(vc);
    }
}

static void check_pcm(struct voice_call *vc)
{
    if (vc->pcm > 0) {
        int st = 0;
        pid_t r = waitpid(vc->pcm, &st, WNOHANG);
        if (r == vc->pcm) {
            bool failed = (vc->stopping != vc->pcm);
            vc->pcm = 0;
            vc->stopping = 0;
            vc->kill_at_ms = 0;
            restore_routes(vc->media_route);
            if (failed) {
                int delay = 1 << (vc->failures > 3 ? 3 : vc->failures);
                vc->failures++;
                printf("diting-voice-pcm exited (%d) during the call, retry in %d s\n", st, delay);
                fflush(stdout);
                vc->retry_at_ms = monotonic_ms() + (int64_t)delay * 1000;
                return;
            }
            update(vc);
        }
    }

    int64_t now = monotonic_ms();
    if (vc->stopping > 0 && vc->kill_at_ms && now >= vc->kill_at_ms) {
        printf("diting-voice-pcm does not stop, killing it\n");
        fflush(stdout);
        kill(vc->stopping, SIGKILL);
        vc->kill_at_ms = 0;
    }

    if (vc->retry_at_ms && now >= vc->retry_at_ms) {
        vc->retry_at_ms = 0;
        update(vc);
    }
}

static bool get_call_state(sd_bus *bus, const char *path, int32_t *out)
{
    sd_bus_message *reply = NULL;
    sd_bus_error err = SD_BUS_ERROR_NULL;
    int r = sd_bus_call_method(bus, MM_NAME, path,
                               "org.freedesktop.DBus.Properties", "Get",
                               &err, &reply, "ss", CALL_IFACE, "State");
    bool ok = false;
    if (r >= 0) {
        if (sd_bus_message_enter_container(reply, 'v', "i") >= 0) {
            if (sd_bus_message_read(reply, "i", out) >= 0)
                ok = true;
            sd_bus_message_exit_container(reply);
        }
    }
    sd_bus_error_free(&err);
    sd_bus_message_unref(reply);
    return ok;
}

static void scan_calls(struct voice_call *vc)
{
    vc->ncalls = 0;
    sd_bus_message *reply = NULL;
    sd_bus_error err = SD_BUS_ERROR_NULL;
    int r = sd_bus_call_method(vc->bus, MM_NAME, MM_PATH,
                               "org.freedesktop.DBus.ObjectManager",
                               "GetManagedObjects",
                               &err, &reply, "");
    if (r >= 0 && sd_bus_message_enter_container(reply, 'a', "{oa{sa{sv}}}") >= 0) {
        while (sd_bus_message_enter_container(reply, 'e', "oa{sa{sv}}") > 0) {
            const char *modem = NULL;
            sd_bus_message_read(reply, "o", &modem);
            if (sd_bus_message_enter_container(reply, 'a', "{sa{sv}}") >= 0) {
                while (sd_bus_message_enter_container(reply, 'e', "sa{sv}") > 0) {
                    const char *iface = NULL;
                    sd_bus_message_read(reply, "s", &iface);
                    if (iface && strcmp(iface, VOICE_IFACE) == 0 &&
                        sd_bus_message_enter_container(reply, 'a', "{sv}") >= 0) {
                        while (sd_bus_message_enter_container(reply, 'e', "sv") > 0) {
                            const char *prop = NULL;
                            sd_bus_message_read(reply, "s", &prop);
                            if (prop && strcmp(prop, "Calls") == 0 &&
                                sd_bus_message_enter_container(reply, 'v', "ao") >= 0) {
                                if (sd_bus_message_enter_container(reply, 'a', "o") >= 0) {
                                    const char *cpath = NULL;
                                    while (sd_bus_message_read(reply, "o", &cpath) > 0) {
                                        int32_t st = 0;
                                        if (get_call_state(vc->bus, cpath, &st))
                                            set_call_state(vc, cpath, st);
                                    }
                                    sd_bus_message_exit_container(reply);
                                }
                                sd_bus_message_exit_container(reply);
                            } else {
                                sd_bus_message_skip(reply, "v");
                            }
                            sd_bus_message_exit_container(reply);
                        }
                        sd_bus_message_exit_container(reply);
                    } else {
                        sd_bus_message_skip(reply, "a{sv}");
                    }
                    sd_bus_message_exit_container(reply);
                }
                sd_bus_message_exit_container(reply);
            }
            sd_bus_message_exit_container(reply);
        }
        sd_bus_message_exit_container(reply);
    }
    sd_bus_error_free(&err);
    sd_bus_message_unref(reply);
    update(vc);
}

static int on_state_changed(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)err;
    struct voice_call *vc = userdata;
    const char *path = sd_bus_message_get_path(m);
    int32_t old_s = 0, new_s = 0;
    uint32_t reason = 0;
    if (sd_bus_message_read(m, "iiu", &old_s, &new_s, &reason) < 0 || !path)
        return 0;

    printf("%s: state %d -> %d\n", path, old_s, new_s);
    fflush(stdout);
    if (new_s == 7) /* MM_CALL_STATE_TERMINATED */
        remove_call(vc, path);
    else
        set_call_state(vc, path, new_s);
    update(vc);
    return 0;
}

static int on_call_deleted(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)err;
    struct voice_call *vc = userdata;
    const char *path = NULL;
    if (sd_bus_message_read(m, "o", &path) < 0 || !path)
        return 0;
    remove_call(vc, path);
    update(vc);
    return 0;
}

static int on_mm_owner(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)err;
    struct voice_call *vc = userdata;
    const char *name = NULL, *old_o = NULL, *new_o = NULL;
    if (sd_bus_message_read(m, "sss", &name, &old_o, &new_o) < 0)
        return 0;
    if (name && strcmp(name, MM_NAME) == 0)
        scan_calls(vc);
    return 0;
}

int main(void)
{
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    struct voice_call vc = {0};
    int r = sd_bus_default_system(&vc.bus);
    if (r < 0) {
        fprintf(stderr, "sd_bus_default_system: %s\n", strerror(-r));
        return 1;
    }

    sd_bus_match_signal(vc.bus, NULL, MM_NAME, NULL, CALL_IFACE,
                        "StateChanged", on_state_changed, &vc);
    sd_bus_match_signal(vc.bus, NULL, MM_NAME, NULL, VOICE_IFACE,
                        "CallDeleted", on_call_deleted, &vc);
    sd_bus_match_signal(vc.bus, NULL, "org.freedesktop.DBus",
                        "/org/freedesktop/DBus", "org.freedesktop.DBus",
                        "NameOwnerChanged", on_mm_owner, &vc);

    scan_calls(&vc);
    printf("diting-voice-call: waiting for calls\n");
    fflush(stdout);

    while (g_running) {
        check_pcm(&vc);
        while ((r = sd_bus_process(vc.bus, NULL)) > 0)
            ;
        if (r < 0)
            break;

        int timeout_ms = -1;
        int64_t now = monotonic_ms();
        if (vc.kill_at_ms) {
            int64_t rem = vc.kill_at_ms - now;
            timeout_ms = rem <= 0 ? 0 : (int)rem;
        }
        if (vc.retry_at_ms) {
            int64_t rem = vc.retry_at_ms - now;
            int r_ms = rem <= 0 ? 0 : (int)rem;
            if (timeout_ms < 0 || r_ms < timeout_ms)
                timeout_ms = r_ms;
        }
        if (vc.pcm > 0 && (timeout_ms < 0 || timeout_ms > 500))
            timeout_ms = 500;

        struct pollfd pfd = {
            .fd = sd_bus_get_fd(vc.bus),
            .events = (short)sd_bus_get_events(vc.bus),
        };
        if (poll(&pfd, 1, timeout_ms) < 0 && errno != EINTR)
            break;
    }

    stop_pcm(&vc);
    if (vc.pcm > 0) {
        waitpid(vc.pcm, NULL, 0);
        restore_routes(vc.media_route);
    }
    sd_bus_unref(vc.bus);
    return r < 0 ? 1 : 0;
}
