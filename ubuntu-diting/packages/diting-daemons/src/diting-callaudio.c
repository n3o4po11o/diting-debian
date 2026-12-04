/* Call audio routing for Xiaomi Diting (org.mobian_project.CallAudio).
 * Native C replacement for diting-callaudio (Python/GLib -> sd-bus).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <math.h>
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

#define BUS_NAME "org.mobian_project.CallAudio"
#define OBJ_PATH "/org/mobian_project/CallAudio"
#define CARD     "XIAOMIDITING"
#define POLL_MS  250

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

static const struct kv EARPIECE[] = {
    {"B Digital PCM Volume", "0"},
    {"T Analog PCM Volume", "20"},
    {"B Analog PCM Volume", "0"},
    {"T Digital PCM Volume", "865"},
    {"Top MUX", "Earpiece"},
};

static const struct kv SPEAKER_CALL[] = {
    {"Top MUX", "Speaker"},
    {"T Digital PCM Volume", "817"},
    {"B Digital PCM Volume", "817"},
    {"T Analog PCM Volume", "20"},
    {"B Analog PCM Volume", "20"},
};

static const struct kv MIC_MUTE[] = {
    {"TX_DEC0 Volume", "0"},
    {"TX_DEC1 Volume", "0"},
};

static const struct kv MIC_ON[] = {
    {"TX_DEC0 Volume", "84"},
    {"TX_DEC1 Volume", "84"},
};

#define EARPIECE_MAX 913
#define SPEAKER_MAX  885

static void media_levels(char *dig, size_t dcap, char *ana, size_t acap)
{
    snprintf(dig, dcap, "769");
    snprintf(ana, acap, "0");
    FILE *f = fopen("/run/diting/amp-media", "r");
    if (!f)
        return;
    char d[32], a[32];
    if (fscanf(f, "%31s %31s", d, a) == 2) {
        snprintf(dig, dcap, "%s", d);
        snprintf(ana, acap, "%s", a);
    }
    fclose(f);
}

static bool amixer_cset(const char *name, const char *val)
{
    char ctrl[128];
    snprintf(ctrl, sizeof(ctrl), "name=%s", name);

    int pfd[2];
    if (pipe(pfd) < 0)
        return false;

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
    if (n > 0) {
        errbuf[n] = '\0';
        while (n > 0 && (errbuf[n - 1] == '\n' || errbuf[n - 1] == '\r'))
            errbuf[--n] = '\0';
    }
    int st = 0;
    if (pid > 0 && waitpid(pid, &st, 0) > 0 && WIFEXITED(st) && WEXITSTATUS(st) == 0)
        return true;

    fprintf(stderr, "amixer %s = %s: %s\n", name, val, errbuf);
    fflush(stderr);
    return false;
}

static bool apply_list(const struct kv *list, size_t n)
{
    bool ok = true;
    for (size_t i = 0; i < n; i++) {
        if (!amixer_cset(list[i].name, list[i].val))
            ok = false;
    }
    return ok;
}

static bool apply_speaker_media(void)
{
    char dig[32], ana[32];
    media_levels(dig, sizeof(dig), ana, sizeof(ana));
    const struct kv list[] = {
        {"Top MUX", "Speaker"},
        {"T Analog PCM Volume", ana},
        {"B Analog PCM Volume", ana},
        {"T Digital PCM Volume", dig},
        {"B Digital PCM Volume", dig},
    };
    return apply_list(list, sizeof(list) / sizeof(list[0]));
}

static bool sink_volume(double *vol_out, bool *muted_out)
{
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
        execlp("wpctl", "wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@", (char *)NULL);
        _exit(127);
    }
    close(pfd[1]);
    char buf[128] = {0};
    ssize_t n = read(pfd[0], buf, sizeof(buf) - 1);
    close(pfd[0]);
    int st = 0;
    if (pid <= 0 || waitpid(pid, &st, 0) <= 0 || !WIFEXITED(st) || WEXITSTATUS(st) != 0)
        return false;
    if (n <= 0)
        return false;
    buf[n] = '\0';

    /* Expected: "Volume: 0.75" or "Volume: 0.75 [MUTED]" */
    char *p = strchr(buf, ' ');
    if (!p)
        return false;
    char *end = NULL;
    double v = strtod(p + 1, &end);
    if (end == p + 1)
        return false;
    *vol_out = v;
    *muted_out = strstr(buf, "[MUTED]") != NULL;
    return true;
}

static void set_sink_volume(double v)
{
    char val[32];
    snprintf(val, sizeof(val), "%.2f", v);
    pid_t pid = fork();
    if (pid == 0) {
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, STDOUT_FILENO);
            dup2(dn, STDERR_FILENO);
            close(dn);
        }
        execlp("wpctl", "wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", val, (char *)NULL);
        _exit(127);
    }
    if (pid > 0)
        waitpid(pid, NULL, 0);
}

struct callaudio {
    sd_bus *bus;
    uint32_t mode;
    uint32_t speaker;
    uint32_t mic;
    double call_volume;
    bool has_media_volume;
    double media_volume;
    bool has_volume;
    double volume;
    bool muted;
    int64_t next_poll_ms;
};

static void apply_volume(struct callaudio *ca, double v, bool muted)
{
    char dig[32], ana[32];
    media_levels(dig, sizeof(dig), ana, sizeof(ana));
    bool prot = strcmp(ana, "0") != 0;
    int top = ca->speaker ? (prot ? SPEAKER_MAX : 817) : EARPIECE_MAX;
    int level;
    if (muted || v <= 0.01) {
        level = 0;
    } else {
        double lv = v > 1.0 ? 1.0 : v;
        double db = 60.0 * log10(lv);
        if (db < -45.0)
            db = -45.0;
        level = top + (int)llround(8.0 * db);
        if (level < 1)
            level = 1;
    }
    char val[32];
    snprintf(val, sizeof(val), "%d", level);
    amixer_cset("T Digital PCM Volume", val);
    if (ca->speaker)
        amixer_cset("B Digital PCM Volume", val);
    ca->has_volume = true;
    ca->volume = v;
    ca->muted = muted;
}

static void start_volume(struct callaudio *ca)
{
    double v = 0.0;
    bool m = false;
    if (sink_volume(&v, &m)) {
        ca->has_media_volume = true;
        ca->media_volume = v;
    } else {
        ca->has_media_volume = false;
    }
    set_sink_volume(ca->call_volume);
    apply_volume(ca, ca->call_volume, false);
    if (!ca->next_poll_ms)
        ca->next_poll_ms = monotonic_ms() + POLL_MS;
}

static void end_volume(struct callaudio *ca)
{
    double v = 0.0;
    bool m = false;
    if (sink_volume(&v, &m) && v > 0.01)
        ca->call_volume = v;
    if (ca->has_media_volume)
        set_sink_volume(ca->media_volume);
    ca->has_media_volume = false;
    ca->has_volume = false;
    ca->next_poll_ms = 0;
}

static int method_select_mode(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    struct callaudio *ca = userdata;
    uint32_t mode = 0;
    int r = sd_bus_message_read(m, "u", &mode);
    if (r < 0)
        return r;
    if (mode > 1)
        return sd_bus_error_setf(err, SD_BUS_ERROR_INVALID_ARGS, "invalid mode %u", mode);

    bool ok;
    if (mode == 1) {
        if (ca->mode != 1) {
            ok = apply_list(EARPIECE, sizeof(EARPIECE) / sizeof(EARPIECE[0]));
            ca->mode = 1;
            ca->speaker = 0;
            start_volume(ca);
        } else {
            ok = true;
            if (ca->has_volume)
                apply_volume(ca, ca->volume, ca->muted);
            else
                apply_volume(ca, ca->call_volume, false);
        }
    } else {
        if (ca->mode == 1)
            end_volume(ca);
        ok = apply_speaker_media() &&
             apply_list(MIC_ON, sizeof(MIC_ON) / sizeof(MIC_ON[0]));
        ca->mode = 0;
        ca->speaker = 0;
        ca->mic = 1;
    }

    sd_bus_emit_properties_changed(ca->bus, OBJ_PATH, BUS_NAME,
                                   "AudioMode", "SpeakerState", "MicState", NULL);
    printf("SelectMode(%u) -> %s\n", mode, ok ? "True" : "False");
    fflush(stdout);
    return sd_bus_reply_method_return(m, "b", ok);
}

static int method_enable_speaker(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)err;
    struct callaudio *ca = userdata;
    int enable = 0;
    int r = sd_bus_message_read(m, "b", &enable);
    if (r < 0)
        return r;

    bool ok;
    if (enable) {
        if (ca->mode == 1)
            ok = apply_list(SPEAKER_CALL, sizeof(SPEAKER_CALL) / sizeof(SPEAKER_CALL[0]));
        else
            ok = apply_speaker_media();
    } else {
        ok = apply_list(EARPIECE, sizeof(EARPIECE) / sizeof(EARPIECE[0]));
    }
    ca->speaker = enable ? 1 : 0;
    if (ca->mode == 1) {
        if (ca->has_volume)
            apply_volume(ca, ca->volume, ca->muted);
        else
            apply_volume(ca, ca->call_volume, false);
    }
    sd_bus_emit_properties_changed(ca->bus, OBJ_PATH, BUS_NAME, "SpeakerState", NULL);
    printf("EnableSpeaker(%s) -> %s\n", enable ? "True" : "False", ok ? "True" : "False");
    fflush(stdout);
    return sd_bus_reply_method_return(m, "b", ok);
}

static int method_mute_mic(sd_bus_message *m, void *userdata, sd_bus_error *err)
{
    (void)err;
    struct callaudio *ca = userdata;
    int mute = 0;
    int r = sd_bus_message_read(m, "b", &mute);
    if (r < 0)
        return r;

    bool ok = mute
        ? apply_list(MIC_MUTE, sizeof(MIC_MUTE) / sizeof(MIC_MUTE[0]))
        : apply_list(MIC_ON, sizeof(MIC_ON) / sizeof(MIC_ON[0]));
    ca->mic = mute ? 0 : 1;
    sd_bus_emit_properties_changed(ca->bus, OBJ_PATH, BUS_NAME, "MicState", NULL);
    printf("MuteMic(%s) -> %s\n", mute ? "True" : "False", ok ? "True" : "False");
    fflush(stdout);
    return sd_bus_reply_method_return(m, "b", ok);
}

static int prop_get_u32(sd_bus *bus, const char *path, const char *iface,
                        const char *prop, sd_bus_message *reply, void *userdata,
                        sd_bus_error *err)
{
    (void)bus; (void)path; (void)iface; (void)err;
    struct callaudio *ca = userdata;
    uint32_t val = 0;
    if (strcmp(prop, "AudioMode") == 0)
        val = ca->mode;
    else if (strcmp(prop, "SpeakerState") == 0)
        val = ca->speaker;
    else if (strcmp(prop, "MicState") == 0)
        val = ca->mic;
    return sd_bus_message_append(reply, "u", val);
}

static const sd_bus_vtable vtable[] = {
    SD_BUS_VTABLE_START(0),
    SD_BUS_METHOD("SelectMode", "u", "b", method_select_mode, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("EnableSpeaker", "b", "b", method_enable_speaker, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_METHOD("MuteMic", "b", "b", method_mute_mic, SD_BUS_VTABLE_UNPRIVILEGED),
    SD_BUS_PROPERTY("AudioMode", "u", prop_get_u32, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_PROPERTY("SpeakerState", "u", prop_get_u32, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_PROPERTY("MicState", "u", prop_get_u32, 0, SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE),
    SD_BUS_VTABLE_END
};

int main(void)
{
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    struct callaudio ca = {
        .mode = 0,
        .speaker = 0,
        .mic = 1,
        .call_volume = 1.0,
    };

    int r = sd_bus_default_user(&ca.bus);
    if (r < 0) {
        fprintf(stderr, "sd_bus_default_user: %s\n", strerror(-r));
        return 1;
    }

    r = sd_bus_add_object_vtable(ca.bus, NULL, OBJ_PATH, BUS_NAME, vtable, &ca);
    if (r < 0) {
        fprintf(stderr, "sd_bus_add_object_vtable: %s\n", strerror(-r));
        goto out;
    }

    r = sd_bus_request_name(ca.bus, BUS_NAME, 0);
    if (r < 0) {
        fprintf(stderr, "could not own %s: %s\n", BUS_NAME, strerror(-r));
        goto out;
    }

    while (g_running) {
        while ((r = sd_bus_process(ca.bus, NULL)) > 0)
            ;
        if (r < 0)
            break;

        if (ca.mode == 1 && ca.next_poll_ms && monotonic_ms() >= ca.next_poll_ms) {
            double v = 0.0;
            bool m = false;
            if (sink_volume(&v, &m) &&
                (!ca.has_volume || fabs(v - ca.volume) > 0.004 || m != ca.muted)) {
                printf("call volume %.2f%s\n", v, m ? " muted" : "");
                fflush(stdout);
                apply_volume(&ca, v, m);
            }
            ca.next_poll_ms = monotonic_ms() + POLL_MS;
        } else if (ca.mode != 1) {
            ca.next_poll_ms = 0;
        }

        int timeout_ms = -1;
        if (ca.next_poll_ms) {
            int64_t rem = ca.next_poll_ms - monotonic_ms();
            timeout_ms = rem <= 0 ? 0 : (int)rem;
        }

        struct pollfd pfd = {
            .fd = sd_bus_get_fd(ca.bus),
            .events = (short)sd_bus_get_events(ca.bus),
        };
        if (poll(&pfd, 1, timeout_ms) < 0 && errno != EINTR)
            break;
    }

out:
    sd_bus_unref(ca.bus);
    return r < 0 ? 1 : 0;
}
