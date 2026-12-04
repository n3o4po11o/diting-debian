/* Move a Wi-Fi connection from 2.4 GHz back to 5/6 GHz of the same network.
 * Native C replacement for diting-wifi-band-steer (bash + sed + awk + sort + head).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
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

static int run_wpa_cli(const char *iface, const char *cmd, const char *arg,
                       char *out, size_t cap)
{
    int pfd[2] = {-1, -1};
    if (out && cap > 0 && pipe(pfd) < 0)
        return -1;

    pid_t pid = fork();
    if (pid == 0) {
        if (out && cap > 0) {
            close(pfd[0]);
            dup2(pfd[1], STDOUT_FILENO);
            close(pfd[1]);
        } else {
            int dn = open("/dev/null", 2);
            if (dn >= 0) {
                dup2(dn, STDOUT_FILENO);
                close(dn);
            }
        }
        int dn = open("/dev/null", 2);
        if (dn >= 0) {
            dup2(dn, STDERR_FILENO);
            close(dn);
        }
        if (arg)
            execlp("wpa_cli", "wpa_cli", "-i", iface, cmd, arg, (char *)NULL);
        else
            execlp("wpa_cli", "wpa_cli", "-i", iface, cmd, (char *)NULL);
        _exit(127);
    }

    if (out && cap > 0) {
        close(pfd[1]);
        size_t total = 0;
        while (total + 1 < cap) {
            ssize_t n = read(pfd[0], out + total, cap - 1 - total);
            if (n <= 0)
                break;
            total += (size_t)n;
        }
        out[total] = '\0';
        close(pfd[0]);
    }

    int st = 0;
    if (pid > 0 && waitpid(pid, &st, 0) > 0 && WIFEXITED(st))
        return WEXITSTATUS(st);
    return -1;
}

int main(void)
{
    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    const char *iface = env_or("STEER_IFACE", "wlp1s0");
    int min_dbm = atoi(env_or("STEER_MIN_DBM", "-72"));
    int interval = atoi(env_or("STEER_INTERVAL", "60"));
    if (interval < 5)
        interval = 60;

    char buf[65536];
    while (g_running) {
        for (int s = 0; s < interval && g_running; s++)
            sleep(1);
        if (!g_running)
            break;

        if (run_wpa_cli(iface, "status", NULL, buf, sizeof(buf)) != 0)
            continue;

        bool completed = false;
        int freq = 0;
        char ssid[256] = {0};

        char *save = NULL;
        for (char *line = strtok_r(buf, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
            if (strcmp(line, "wpa_state=COMPLETED") == 0)
                completed = true;
            else if (strncmp(line, "freq=", 5) == 0)
                freq = atoi(line + 5);
            else if (strncmp(line, "ssid=", 5) == 0)
                snprintf(ssid, sizeof(ssid), "%s", line + 5);
        }

        if (!completed || !ssid[0] || freq <= 0 || freq >= 3000)
            continue;

        run_wpa_cli(iface, "scan", NULL, NULL, 0);
        for (int s = 0; s < 5 && g_running; s++)
            sleep(1);
        if (!g_running)
            break;

        if (run_wpa_cli(iface, "scan_results", NULL, buf, sizeof(buf)) != 0)
            continue;

        int best_sig = INT_MIN;
        char best_bssid[64] = {0};

        save = NULL;
        bool first = true;
        for (char *line = strtok_r(buf, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
            if (first) {
                first = false;
                continue;
            }
            /* bssid \t frequency \t signal \t flags \t ssid */
            char *t1 = strchr(line, '\t');
            if (!t1) continue;
            *t1 = '\0';
            char *t2 = strchr(t1 + 1, '\t');
            if (!t2) continue;
            *t2 = '\0';
            char *t3 = strchr(t2 + 1, '\t');
            if (!t3) continue;
            *t3 = '\0';
            char *t4 = strchr(t3 + 1, '\t');
            if (!t4) continue;
            *t4 = '\0';

            const char *bssid = line;
            int ap_freq = atoi(t1 + 1);
            int sig = atoi(t2 + 1);
            const char *ap_ssid = t4 + 1;

            if (strcmp(ap_ssid, ssid) == 0 && ap_freq > 4900 && sig >= min_dbm) {
                if (sig > best_sig) {
                    best_sig = sig;
                    snprintf(best_bssid, sizeof(best_bssid), "%s", bssid);
                }
            }
        }

        if (!best_bssid[0])
            continue;

        printf("roaming from %d MHz to a %d dBm 5/6 GHz access point of the same network\n",
               freq, best_sig);
        fflush(stdout);
        run_wpa_cli(iface, "roam", best_bssid, NULL, 0);
    }
    return 0;
}
