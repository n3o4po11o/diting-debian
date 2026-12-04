/* Host the IMS data service (QMI 0x302) for the modem and bring the IMS
 * bearer up when requested, as the Android daemon does.
 * Native C replacement for diting-imshelper.py + diting-dcm.py.
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/qrtr.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef AF_QIPCRTR
#define AF_QIPCRTR 42
#endif

#define PORT_CTRL   0xFFFFFFFEU
#define QMI_REQ     0x00
#define QMI_RESP    0x02
#define QMI_IND     0x04
#define SERVICE_WDS 0x01
#define REAL_DEV    "rmnet_ipa0"
#define IFACE_ID    1

static volatile sig_atomic_t g_stopping = 0;

static void on_sig(int sig)
{
    (void)sig;
    g_stopping = 1;
}

static void stamp_str(char *buf, size_t cap)
{
    time_t now = time(NULL);
    struct tm tm;
    localtime_r(&now, &tm);
    strftime(buf, cap, "%T", &tm);
}

static void log_msg(const char *msg)
{
    char ts[16];
    stamp_str(ts, sizeof(ts));
    printf("%s %s\n", ts, msg);
    fflush(stdout);
}

/* --- little-endian helpers --- */
static inline void put_u16(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v & 0xff);
    p[1] = (uint8_t)(v >> 8);
}

static inline void put_u32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xff);
    p[1] = (uint8_t)((v >> 8) & 0xff);
    p[2] = (uint8_t)((v >> 16) & 0xff);
    p[3] = (uint8_t)((v >> 24) & 0xff);
}

static inline uint16_t get_u16(const uint8_t *p)
{
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t get_u32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

struct buf {
    uint8_t data[65536];
    size_t len;
};

static void buf_add_tlv(struct buf *b, uint8_t type, const void *val, uint16_t len)
{
    if (b->len + 3 + len > sizeof(b->data))
        return;
    b->data[b->len++] = type;
    put_u16(b->data + b->len, len);
    b->len += 2;
    if (len > 0 && val)
        memcpy(b->data + b->len, val, len);
    b->len += len;
}

static void buf_add_result(struct buf *b, uint16_t code, uint16_t error)
{
    uint8_t v[4];
    put_u16(v, code);
    put_u16(v + 2, error);
    buf_add_tlv(b, 0x02, v, 4);
}

static void buf_add_addr_info(struct buf *b, uint8_t tlv_type, uint32_t family, const char *addr)
{
    size_t alen = strlen(addr);
    if (alen > 250)
        alen = 250;
    uint8_t tmp[260];
    put_u32(tmp, family);
    tmp[4] = (uint8_t)alen;
    memcpy(tmp + 5, addr, alen);
    buf_add_tlv(b, tlv_type, tmp, (uint16_t)(5 + alen));
}

static bool find_tlv(const uint8_t *body, size_t body_len, uint8_t type,
                     const uint8_t **val_out, uint16_t *len_out)
{
    size_t off = 0;
    while (off + 3 <= body_len) {
        uint8_t t = body[off];
        uint16_t l = get_u16(body + off + 1);
        if (off + 3 + l > body_len)
            break;
        if (t == type) {
            *val_out = body + off + 3;
            *len_out = l;
            return true;
        }
        off += 3 + l;
    }
    return false;
}

static int qrtr_bind_local(int sock)
{
    for (uint32_t node = 1; node < 16; node++) {
        struct sockaddr_qrtr sa = {
            .sq_family = AF_QIPCRTR,
            .sq_node = node,
            .sq_port = 0,
        };
        if (bind(sock, (struct sockaddr *)&sa, sizeof(sa)) == 0)
            return 0;
    }
    return -1;
}

static void qrtr_send_qmi(int sock, uint32_t node, uint32_t port,
                          uint8_t flags, uint16_t txn, uint16_t msg_id,
                          const uint8_t *body, size_t body_len)
{
    uint8_t pkt[65536];
    if (7 + body_len > sizeof(pkt))
        return;
    pkt[0] = flags;
    put_u16(pkt + 1, txn);
    put_u16(pkt + 3, msg_id);
    put_u16(pkt + 5, (uint16_t)body_len);
    if (body_len > 0 && body)
        memcpy(pkt + 7, body, body_len);

    struct sockaddr_qrtr dst = {
        .sq_family = AF_QIPCRTR,
        .sq_node = node,
        .sq_port = port,
    };
    sendto(sock, pkt, 7 + body_len, 0, (struct sockaddr *)&dst, sizeof(dst));
}

static int run_cmd(const char *const argv[], char *out, size_t cap)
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
            int dn = open("/dev/null", O_RDWR);
            if (dn >= 0) {
                dup2(dn, STDOUT_FILENO);
                close(dn);
            }
        }
        int dn = open("/dev/null", O_RDWR);
        if (dn >= 0) {
            dup2(dn, STDERR_FILENO);
            close(dn);
        }
        execvp(argv[0], (char *const *)argv);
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

static bool lookup_wds(uint32_t *node_out, uint32_t *port_out)
{
    char out[16384] = {0};
    const char *argv[] = {"timeout", "5", "qrtr-lookup", NULL};
    if (run_cmd(argv, out, sizeof(out)) != 0)
        return false;

    char *save = NULL;
    for (char *line = strtok_r(out, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
        unsigned int svc = 0, ver = 0, inst = 0, node = 0, port = 0;
        if (sscanf(line, " %u %u %u %u %u", &svc, &ver, &inst, &node, &port) == 5) {
            if (svc == SERVICE_WDS && node == 0) {
                *node_out = node;
                *port_out = port;
                return true;
            }
        }
    }
    return false;
}

struct wds_client {
    int sock;
    uint32_t node;
    uint32_t port;
    uint16_t txn;
};

static struct wds_client *wds_open(void)
{
    uint32_t node = 0, port = 0;
    if (!lookup_wds(&node, &port))
        return NULL;

    int sock = socket(AF_QIPCRTR, SOCK_DGRAM, 0);
    if (sock < 0)
        return NULL;
    if (qrtr_bind_local(sock) < 0) {
        close(sock);
        return NULL;
    }

    struct wds_client *c = calloc(1, sizeof(*c));
    if (!c) {
        close(sock);
        return NULL;
    }
    c->sock = sock;
    c->node = node;
    c->port = port;
    return c;
}

static void wds_close(struct wds_client *c)
{
    if (!c)
        return;
    close(c->sock);
    free(c);
}

static int wds_call(struct wds_client *c, uint16_t msg_id,
                    const struct buf *req, uint8_t *resp, size_t *resp_len, int wait_sec)
{
    c->txn++;
    qrtr_send_qmi(c->sock, c->node, c->port, QMI_REQ, c->txn, msg_id,
                  req ? req->data : NULL, req ? req->len : 0);

    time_t deadline = time(NULL) + wait_sec;
    while (time(NULL) < deadline) {
        struct pollfd pfd = { .fd = c->sock, .events = POLLIN };
        int r = poll(&pfd, 1, 1000);
        if (r <= 0)
            continue;

        uint8_t buf[65536];
        struct sockaddr_qrtr src;
        socklen_t slen = sizeof(src);
        ssize_t n = recvfrom(c->sock, buf, sizeof(buf), 0, (struct sockaddr *)&src, &slen);
        if (n < 7 || src.sq_port == PORT_CTRL)
            continue;
        uint8_t flags = buf[0];
        uint16_t seen_txn = get_u16(buf + 1);
        uint16_t size = get_u16(buf + 5);
        if (seen_txn == c->txn && (flags & 3) != 0) {
            size_t copy = size;
            if ((size_t)n - 7 < copy)
                copy = (size_t)n - 7;
            memcpy(resp, buf + 7, copy);
            *resp_len = copy;
            return 0;
        }
    }
    return -ETIMEDOUT;
}

static int wds_result(struct wds_client *c, uint16_t msg_id, const struct buf *req,
                      const char *name, uint8_t *resp, size_t *resp_len, uint16_t *code_out)
{
    int r = wds_call(c, msg_id, req, resp, resp_len, 30);
    if (r < 0)
        return r;
    const uint8_t *val = NULL;
    uint16_t vlen = 0;
    if (!find_tlv(resp, *resp_len, 0x02, &val, &vlen) || vlen < 4)
        return -EPROTO;
    uint16_t code = get_u16(val);
    uint16_t err = get_u16(val + 2);
    char ts[16];
    stamp_str(ts, sizeof(ts));
    printf("%s %s: result %u error %u\n", ts, name, code, err);
    fflush(stdout);
    *code_out = code;
    return 0;
}

#define MAX_CLIENTS 16
struct qrtr_peer {
    uint32_t node;
    uint32_t port;
};

struct ims_helper {
    int sock;
    struct sockaddr_qrtr me;
    int mux;
    char link[32];
    bool has_reg;
    uint32_t reg;
    uint8_t pdp_id;
    char address[64];

    pthread_mutex_t lock;
    struct qrtr_peer clients[MAX_CLIENTS];
    size_t nclients;
    struct wds_client *wds;
    bool has_handle;
    uint8_t handle[16];
    uint16_t handle_len;
};

struct activate_args {
    struct ims_helper *h;
    bool has_seq;
    uint8_t seq[4];
    bool has_inst;
    uint8_t inst[4];
};

static void send_notify(struct ims_helper *h, const uint8_t *seq, bool has_seq,
                        const uint8_t *inst, bool has_inst)
{
    struct buf b = { .len = 0 };
    buf_add_result(&b, 0, 0);
    buf_add_tlv(&b, 0x01, &h->pdp_id, 1);

    uint8_t zero[4] = {0, 0, 0, 0};
    buf_add_tlv(&b, 0x10, has_seq ? seq : zero, 4);

    if (h->address[0])
        buf_add_addr_info(&b, 0x11, 1, h->address);
    if (has_inst)
        buf_add_tlv(&b, 0x12, inst, 4);

    pthread_mutex_lock(&h->lock);
    for (size_t i = 0; i < h->nclients; i++) {
        qrtr_send_qmi(h->sock, h->clients[i].node, h->clients[i].port,
                      QMI_IND, 0, 0x20, b.data, b.len);
    }
    pthread_mutex_unlock(&h->lock);

    char msg[128];
    snprintf(msg, sizeof(msg), "indication 0x0020 sent (pdp=%u addr=%s)",
             h->pdp_id, h->address[0] ? h->address : "(none)");
    log_msg(msg);
}

static void get_port_flags(char flags_out[][32], size_t max_flags, size_t *nflags)
{
    *nflags = 0;
    char out[8192] = {0};
    const char *argv[] = {"ip", "-d", "-o", "link", "show", "type", "rmnet", NULL};
    if (run_cmd(argv, out, sizeof(out)) == 0) {
        char *save = NULL;
        for (char *line = strtok_r(out, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) {
            if (!strstr(line, "@" REAL_DEV ":"))
                continue;
            char *p = strstr(line, "rmnet mux_id ");
            if (!p)
                continue;
            char *lt = strchr(p, '<');
            char *gt = lt ? strchr(lt + 1, '>') : NULL;
            if (lt && gt) {
                *gt = '\0';
                char *fsave = NULL;
                for (char *tok = strtok_r(lt + 1, ",", &fsave); tok; tok = strtok_r(NULL, ",", &fsave)) {
                    while (*tok == ' ') tok++;
                    if (*tok && *nflags < max_flags)
                        snprintf(flags_out[(*nflags)++], 32, "%s", tok);
                }
                if (*nflags > 0)
                    return;
            }
        }
    }
    static const char *defaults[] = {
        "INGRESS_DEAGGREGATION", "INGRESS_MAP_CKSUMV5", "EGRESS_MAP_CKSUMV5"
    };
    for (size_t i = 0; i < 3 && i < max_flags; i++)
        snprintf(flags_out[(*nflags)++], 32, "%s", defaults[i]);
}

static bool has_flag(char flags[][32], size_t nflags, const char *name)
{
    for (size_t i = 0; i < nflags; i++) {
        if (strcmp(flags[i], name) == 0)
            return true;
    }
    return false;
}

static void *bring_up_thread(void *arg)
{
    struct activate_args *aa = arg;
    struct ims_helper *h = aa->h;

    pthread_mutex_lock(&h->lock);
    if (h->wds) {
        pthread_mutex_unlock(&h->lock);
        log_msg("the bearer is already up");
        free(aa);
        return NULL;
    }

    struct wds_client *c = wds_open();
    if (!c) {
        pthread_mutex_unlock(&h->lock);
        log_msg("the bearer could not be started: WDS lookup failed");
        free(aa);
        return NULL;
    }

    uint8_t resp[65536];
    size_t rlen = 0;
    uint16_t code = 0;
    struct buf req;
    bool ok = false;

    /* 0x00AF bind subscription */
    req.len = 0;
    uint8_t sub[4]; put_u32(sub, 1);
    buf_add_tlv(&req, 0x01, sub, 4);
    if (wds_result(c, 0x00AF, &req, "bind subscription", resp, &rlen, &code) < 0)
        goto fail;

    /* 0x00A2 bind mux data port */
    req.len = 0;
    uint8_t ep[8]; put_u32(ep, 4); put_u32(ep + 4, IFACE_ID);
    uint8_t mux_b = (uint8_t)h->mux;
    buf_add_tlv(&req, 0x10, ep, 8);
    buf_add_tlv(&req, 0x11, &mux_b, 1);
    if (wds_result(c, 0x00A2, &req, "bind mux data port", resp, &rlen, &code) < 0)
        goto fail;

    /* 0x004D ip family 6 */
    req.len = 0;
    uint8_t fam = 6;
    buf_add_tlv(&req, 0x01, &fam, 1);
    if (wds_result(c, 0x004D, &req, "ip family 6", resp, &rlen, &code) < 0)
        goto fail;

    /* 0x0020 start network */
    req.len = 0;
    uint8_t ipf = 6, etp = 2, prof = 255, ctype = 1;
    buf_add_tlv(&req, 0x19, &ipf, 1);
    buf_add_tlv(&req, 0x31, &etp, 1);
    buf_add_tlv(&req, 0x32, &prof, 1);
    buf_add_tlv(&req, 0x35, &ctype, 1);
    if (wds_result(c, 0x0020, &req, "start network", resp, &rlen, &code) < 0 || code != 0)
        goto fail;

    const uint8_t *hval = NULL;
    uint16_t hlen = 0;
    if (!find_tlv(resp, rlen, 0x01, &hval, &hlen) || hlen > sizeof(h->handle))
        goto fail;

    h->wds = c;
    memcpy(h->handle, hval, hlen);
    h->handle_len = hlen;
    h->has_handle = true;
    ok = true;

fail:
    pthread_mutex_unlock(&h->lock);
    if (!ok) {
        wds_close(c);
        free(aa);
        return NULL;
    }

    /* 0x002D get current settings */
    if (wds_call(c, 0x002D, NULL, resp, &rlen, 30) == 0) {
        const uint8_t *addr_tlv = NULL;
        uint16_t alen = 0;
        if (find_tlv(resp, rlen, 0x25, &addr_tlv, &alen) && alen >= 17)
            inet_ntop(AF_INET6, addr_tlv, h->address, sizeof(h->address));
    }

    char msg[256];
    snprintf(msg, sizeof(msg), "bearer up, assigned address %s",
             h->address[0] ? h->address : "(none)");
    log_msg(msg);

    char pflags[16][32];
    size_t npflags = 0;
    get_port_flags(pflags, 16, &npflags);

    char mux_str[16];
    snprintf(mux_str, sizeof(mux_str), "%d", h->mux);

    static const char *const fmt_map[][2] = {
        {"INGRESS_DEAGGREGATION", "ingress-deaggregation"},
        {"INGRESS_MAP_COMMANDS", "ingress-commands"},
        {"INGRESS_MAP_CKSUMV4", "ingress-mapv4-checksum"},
        {"EGRESS_MAP_CKSUMV4", "egress-mapv4-checksum"},
        {"INGRESS_MAP_CKSUMV5", "ingress-mapv5-checksum"},
        {"EGRESS_MAP_CKSUMV5", "egress-mapv5-checksum"},
    };
    const char *add_argv[32];
    int argc_i = 0;
    add_argv[argc_i++] = "ip";
    add_argv[argc_i++] = "link";
    add_argv[argc_i++] = "add";
    add_argv[argc_i++] = "link";
    add_argv[argc_i++] = REAL_DEV;
    add_argv[argc_i++] = "name";
    add_argv[argc_i++] = h->link;
    add_argv[argc_i++] = "type";
    add_argv[argc_i++] = "rmnet";
    add_argv[argc_i++] = "mux_id";
    add_argv[argc_i++] = mux_str;
    for (size_t i = 0; i < 6; i++) {
        add_argv[argc_i++] = fmt_map[i][1];
        add_argv[argc_i++] = has_flag(pflags, npflags, fmt_map[i][0]) ? "on" : "off";
    }
    add_argv[argc_i] = NULL;

    if (run_cmd(add_argv, NULL, 0) == 0) {
        const char *nm_argv[] = {"nmcli", "dev", "set", h->link, "managed", "no", NULL};
        const char *ag_argv[] = {"ip", "link", "set", h->link, "addrgenmode", "none", NULL};
        const char *up_argv[] = {"ip", "link", "set", h->link, "up", NULL};
        run_cmd(nm_argv, NULL, 0);
        run_cmd(ag_argv, NULL, 0);
        run_cmd(up_argv, NULL, 0);
        if (h->address[0]) {
            char cidr[80];
            snprintf(cidr, sizeof(cidr), "%s/64", h->address);
            const char *addr_argv[] = {"ip", "-6", "addr", "add", cidr, "dev", h->link, "nodad", NULL};
            run_cmd(addr_argv, NULL, 0);
        }
        snprintf(msg, sizeof(msg), "link %s up with the port's flags", h->link);
        log_msg(msg);
    } else {
        log_msg("the link could not be set up");
    }

    send_notify(h, aa->seq, aa->has_seq, aa->inst, aa->has_inst);
    free(aa);
    return NULL;
}

static void take_down_sync(struct ims_helper *h)
{
    pthread_mutex_lock(&h->lock);
    struct wds_client *c = h->wds;
    h->wds = NULL;
    uint8_t handle[16];
    uint16_t hlen = h->handle_len;
    bool has_h = h->has_handle;
    if (has_h)
        memcpy(handle, h->handle, hlen);
    h->has_handle = false;
    pthread_mutex_unlock(&h->lock);

    if (!c)
        return;

    if (has_h) {
        struct buf req = { .len = 0 };
        buf_add_tlv(&req, 0x01, handle, hlen);
        uint8_t resp[65536];
        size_t rlen = 0;
        uint16_t code = 0;
        wds_result(c, 0x0021, &req, "stop network", resp, &rlen, &code);
    }
    wds_close(c);

    const char *del_argv[] = {"ip", "link", "del", h->link, NULL};
    run_cmd(del_argv, NULL, 0);
    h->address[0] = '\0';

    char msg[128];
    snprintf(msg, sizeof(msg), "link %s deleted", h->link);
    log_msg(msg);
}

static void *take_down_thread(void *arg)
{
    take_down_sync(arg);
    return NULL;
}

static void handle_request(struct ims_helper *h, const struct sockaddr_qrtr *src,
                           uint16_t txn, uint16_t msg_id,
                           const uint8_t *body, size_t body_len)
{
    char msg[128];
    snprintf(msg, sizeof(msg), "request 0x%04x from %u:%u txn %u",
             msg_id, src->sq_node, src->sq_port, txn);
    log_msg(msg);

    struct buf resp = { .len = 0 };
    buf_add_result(&resp, 0, 0);

    const uint8_t *v10 = NULL, *v13 = NULL, *v01 = NULL;
    uint16_t l10 = 0, l13 = 0, l01 = 0;

    if (msg_id == 0x2e && h->has_reg) {
        uint8_t rv[4]; put_u32(rv, h->reg);
        buf_add_tlv(&resp, 0x10, rv, 4);
    } else if (msg_id == 0x20) {
        buf_add_tlv(&resp, 0x10, &h->pdp_id, 1);
        if (find_tlv(body, body_len, 0x10, &v10, &l10))
            buf_add_tlv(&resp, 0x11, v10, l10);
        if (find_tlv(body, body_len, 0x13, &v13, &l13))
            buf_add_tlv(&resp, 0x12, v13, l13);
    } else if (msg_id == 0x21) {
        if (find_tlv(body, body_len, 0x01, &v01, &l01))
            buf_add_tlv(&resp, 0x10, v01, l01);
        if (find_tlv(body, body_len, 0x10, &v10, &l10))
            buf_add_tlv(&resp, 0x11, v10, l10);
    } else if (msg_id == 0x22 && h->address[0]) {
        buf_add_addr_info(&resp, 0x10, 1, h->address);
        if (find_tlv(body, body_len, 0x10, &v10, &l10))
            buf_add_tlv(&resp, 0x11, v10, l10);
    }

    qrtr_send_qmi(h->sock, src->sq_node, src->sq_port, QMI_RESP, txn, msg_id,
                  resp.data, resp.len);

    if (msg_id == 0x20) {
        struct activate_args *aa = calloc(1, sizeof(*aa));
        if (aa) {
            aa->h = h;
            if (find_tlv(body, body_len, 0x10, &v10, &l10) && l10 >= 4) {
                aa->has_seq = true;
                memcpy(aa->seq, v10, 4);
            }
            if (find_tlv(body, body_len, 0x13, &v13, &l13) && l13 >= 4) {
                aa->has_inst = true;
                memcpy(aa->inst, v13, 4);
            }
            pthread_t th;
            if (pthread_create(&th, NULL, bring_up_thread, aa) == 0)
                pthread_detach(th);
            else
                free(aa);
        }
    } else if (msg_id == 0x21) {
        pthread_t th;
        if (pthread_create(&th, NULL, take_down_thread, h) == 0)
            pthread_detach(th);
    }
}

static void handle_command(struct ims_helper *h, char *line)
{
    while (*line && isspace((unsigned char)*line)) line++;
    if (!*line)
        return;

    char *save = NULL;
    char *cmd = strtok_r(line, " \t\r\n", &save);
    if (!cmd)
        return;

    if (strcmp(cmd, "quit") == 0) {
        log_msg("quitting on request");
        take_down_sync(h);
        g_stopping = 1;
    } else if (strcmp(cmd, "notify") == 0) {
        uint8_t inst[4] = {1, 0, 0, 0};
        send_notify(h, NULL, false, inst, true);
    } else if (strcmp(cmd, "pdp") == 0) {
        char *arg = strtok_r(NULL, " \t\r\n", &save);
        if (arg)
            h->pdp_id = (uint8_t)strtoul(arg, NULL, 0);
    } else if (strcmp(cmd, "reg") == 0) {
        char *arg = strtok_r(NULL, " \t\r\n", &save);
        if (arg) {
            if (strcmp(arg, "none") == 0) {
                h->has_reg = false;
            } else {
                h->has_reg = true;
                h->reg = (uint32_t)strtoul(arg, NULL, 0);
            }
        }
    } else if (strcmp(cmd, "addr") == 0) {
        char *arg = strtok_r(NULL, " \t\r\n", &save);
        if (arg) {
            if (strcmp(arg, "none") == 0)
                h->address[0] = '\0';
            else
                snprintf(h->address, sizeof(h->address), "%s", arg);
        }
    } else if (strcmp(cmd, "note") == 0) {
        char *rest = strtok_r(NULL, "\r\n", &save);
        if (rest)
            log_msg(rest);
    }
}

int main(int argc, char **argv)
{
    if (argc < 2) {
        fprintf(stderr, "usage: %s MUX-ID [SECONDS] [COMMAND-FILE] [--reg HEX|none] [--pdp NUMBER]\n", argv[0]);
        return 1;
    }

    int mux = atoi(argv[1]);
    int seconds = 300;
    const char *cmd_path = "/tmp/diting-dcm.cmd";
    bool has_reg = false;
    uint32_t reg = 0;
    uint8_t pdp_id = 20;

    int pos = 0;
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--reg") == 0 && i + 1 < argc) {
            i++;
            if (strcmp(argv[i], "none") == 0) {
                has_reg = false;
            } else {
                has_reg = true;
                reg = (uint32_t)strtoul(argv[i], NULL, 0);
            }
        } else if (strcmp(argv[i], "--pdp") == 0 && i + 1 < argc) {
            pdp_id = (uint8_t)strtoul(argv[++i], NULL, 0);
        } else {
            if (pos == 0)
                seconds = atoi(argv[i]);
            else if (pos == 1)
                cmd_path = argv[i];
            pos++;
        }
    }

    signal(SIGINT, on_sig);
    signal(SIGTERM, on_sig);

    int sock = socket(AF_QIPCRTR, SOCK_DGRAM, 0);
    if (sock < 0) {
        perror("socket AF_QIPCRTR");
        return 1;
    }
    if (qrtr_bind_local(sock) < 0) {
        perror("bind QRTR");
        close(sock);
        return 1;
    }

    struct sockaddr_qrtr me = {0};
    socklen_t melen = sizeof(me);
    getsockname(sock, (struct sockaddr *)&me, &melen);

    /* Publish QMI service 0x302 version 1 instance 0 */
    uint8_t pub[20];
    put_u32(pub, 4); /* QRTR_TYPE_NEW_SERVER */
    put_u32(pub + 4, 0x302);
    put_u32(pub + 8, (0U << 8) | 1U);
    put_u32(pub + 12, me.sq_node);
    put_u32(pub + 16, me.sq_port);
    struct sockaddr_qrtr ctrl = {
        .sq_family = AF_QIPCRTR,
        .sq_node = me.sq_node,
        .sq_port = PORT_CTRL,
    };
    sendto(sock, pub, sizeof(pub), 0, (struct sockaddr *)&ctrl, sizeof(ctrl));

    struct ims_helper h = {
        .sock = sock,
        .me = me,
        .mux = mux,
        .has_reg = has_reg,
        .reg = reg,
        .pdp_id = pdp_id,
        .lock = PTHREAD_MUTEX_INITIALIZER,
    };
    snprintf(h.link, sizeof(h.link), "ims%d", mux);

    char msg[256];
    snprintf(msg, sizeof(msg),
             "hosting service 0x302 version 1 instance 0 at %u:%u for %d s; commands in %s",
             me.sq_node, me.sq_port, seconds, cmd_path);
    log_msg(msg);

    mkfifo(cmd_path, 0666);
    chmod(cmd_path, 0666);
    int cmd_fd = open(cmd_path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);

    time_t end_at = (seconds <= 0) ? 0 : time(NULL) + seconds;
    char cmd_buf[4096];
    size_t cmd_len = 0;

    while (!g_stopping && (!end_at || time(NULL) < end_at)) {
        struct pollfd pfds[2] = {
            { .fd = sock, .events = POLLIN },
            { .fd = cmd_fd, .events = POLLIN },
        };
        int nfds = (cmd_fd >= 0) ? 2 : 1;
        int r = poll(pfds, (nfds_t)nfds, 1000);
        if (r < 0) {
            if (errno == EINTR)
                continue;
            break;
        }

        if (cmd_fd >= 0 && (pfds[1].revents & POLLIN)) {
            ssize_t n = read(cmd_fd, cmd_buf + cmd_len, sizeof(cmd_buf) - 1 - cmd_len);
            if (n > 0) {
                cmd_len += (size_t)n;
                cmd_buf[cmd_len] = '\0';
                char *start = cmd_buf;
                char *nl;
                while ((nl = strchr(start, '\n')) != NULL) {
                    *nl = '\0';
                    handle_command(&h, start);
                    start = nl + 1;
                }
                size_t rem = (size_t)(cmd_buf + cmd_len - start);
                memmove(cmd_buf, start, rem);
                cmd_len = rem;
            }
        }

        if (pfds[0].revents & POLLIN) {
            uint8_t buf[65536];
            struct sockaddr_qrtr src;
            socklen_t slen = sizeof(src);
            ssize_t n = recvfrom(sock, buf, sizeof(buf), 0, (struct sockaddr *)&src, &slen);
            if (n < 7 || src.sq_port == PORT_CTRL || src.sq_node == me.sq_node)
                continue;

            uint8_t flags = buf[0];
            uint16_t txn = get_u16(buf + 1);
            uint16_t msg_id = get_u16(buf + 3);
            uint16_t size = get_u16(buf + 5);
            if ((flags & 3) != QMI_REQ)
                continue;
            if ((size_t)n - 7 < size)
                size = (uint16_t)((size_t)n - 7);

            pthread_mutex_lock(&h.lock);
            bool seen = false;
            for (size_t i = 0; i < h.nclients; i++) {
                if (h.clients[i].node == src.sq_node && h.clients[i].port == src.sq_port) {
                    seen = true;
                    break;
                }
            }
            if (!seen && h.nclients < MAX_CLIENTS) {
                h.clients[h.nclients].node = src.sq_node;
                h.clients[h.nclients].port = src.sq_port;
                h.nclients++;
            }
            pthread_mutex_unlock(&h.lock);

            handle_request(&h, &src, txn, msg_id, buf + 7, size);
        }
    }

    take_down_sync(&h);
    if (cmd_fd >= 0)
        close(cmd_fd);
    unlink(cmd_path);
    close(sock);
    log_msg("done");
    return 0;
}
