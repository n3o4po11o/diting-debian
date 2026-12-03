/* Minimal Wayland client for KDE's org_kde_kwin_dpms protocol.
 * Speaks directly to kwin_wayland without loading Qt6 / kscreen-doctor.
 */
#define _GNU_SOURCE
#include "dpms-client.h"

#include <stdlib.h>
#include <string.h>
#include <wayland-client.h>

/* Inline protocol definitions matching plasma-wayland-protocols dpms.xml v1 */
static const struct wl_interface org_kde_kwin_dpms_interface;

static const struct wl_interface *dpms_manager_get_types[] = {
    &org_kde_kwin_dpms_interface,
    &wl_output_interface,
};

static const struct wl_message dpms_manager_requests[] = {
    { "get", "no", dpms_manager_get_types },
};

static const struct wl_interface org_kde_kwin_dpms_manager_interface = {
    "org_kde_kwin_dpms_manager", 1,
    1, dpms_manager_requests,
    0, NULL,
};

static const struct wl_interface *dpms_null_types[] = { NULL };

static const struct wl_message dpms_requests[] = {
    { "set", "u", dpms_null_types },
    { "release", "", dpms_null_types },
};

static const struct wl_message dpms_events[] = {
    { "supported", "u", dpms_null_types },
    { "mode", "u", dpms_null_types },
    { "done", "", dpms_null_types },
};

static const struct wl_interface org_kde_kwin_dpms_interface = {
    "org_kde_kwin_dpms", 1,
    2, dpms_requests,
    3, dpms_events,
};

#define DPMS_MANAGER_GET 0
#define DPMS_SET         0
#define DPMS_RELEASE     1

#define MAX_OUTPUTS 8

struct dpms_state {
    struct wl_proxy *manager;
    struct wl_output *outputs[MAX_OUTPUTS];
    int n_outputs;
};

static void dpms_handle_supported(void *data, struct wl_proxy *proxy, uint32_t supported)
{
    (void)data; (void)proxy; (void)supported;
}

static void dpms_handle_mode(void *data, struct wl_proxy *proxy, uint32_t mode)
{
    (void)data; (void)proxy; (void)mode;
}

static void dpms_handle_done(void *data, struct wl_proxy *proxy)
{
    (void)data; (void)proxy;
}

struct dpms_listener {
    void (*supported)(void *data, struct wl_proxy *proxy, uint32_t supported);
    void (*mode)(void *data, struct wl_proxy *proxy, uint32_t mode);
    void (*done)(void *data, struct wl_proxy *proxy);
};

static const struct dpms_listener k_dpms_listener = {
    .supported = dpms_handle_supported,
    .mode = dpms_handle_mode,
    .done = dpms_handle_done,
};

static void registry_global(void *data, struct wl_registry *reg,
                            uint32_t name, const char *interface, uint32_t version)
{
    struct dpms_state *st = data;
    (void)version;

    if (strcmp(interface, "org_kde_kwin_dpms_manager") == 0 && !st->manager) {
        st->manager = wl_registry_bind(reg, name, &org_kde_kwin_dpms_manager_interface, 1);
    } else if (strcmp(interface, wl_output_interface.name) == 0 && st->n_outputs < MAX_OUTPUTS) {
        st->outputs[st->n_outputs++] = wl_registry_bind(reg, name, &wl_output_interface, 1);
    }
}

static void registry_global_remove(void *data, struct wl_registry *reg, uint32_t name)
{
    (void)data; (void)reg; (void)name;
}

static const struct wl_registry_listener k_registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

int diting_dpms_set(const char *xdg_runtime_dir,
                    const char *wayland_display,
                    uint32_t mode)
{
    if (xdg_runtime_dir && xdg_runtime_dir[0])
        setenv("XDG_RUNTIME_DIR", xdg_runtime_dir, 1);
    if (wayland_display && wayland_display[0])
        setenv("WAYLAND_DISPLAY", wayland_display, 1);

    struct wl_display *display = wl_display_connect(wayland_display);
    if (!display)
        return -1;

    struct dpms_state st;
    memset(&st, 0, sizeof(st));

    struct wl_registry *registry = wl_display_get_registry(display);
    if (!registry) {
        wl_display_disconnect(display);
        return -1;
    }
    wl_registry_add_listener(registry, &k_registry_listener, &st);
    wl_display_roundtrip(display);

    int rc = -1;
    if (st.manager && st.n_outputs > 0) {
        struct wl_proxy *dpms_objs[MAX_OUTPUTS];
        memset(dpms_objs, 0, sizeof(dpms_objs));

        for (int i = 0; i < st.n_outputs; i++) {
            dpms_objs[i] = wl_proxy_marshal_flags(
                st.manager, DPMS_MANAGER_GET, &org_kde_kwin_dpms_interface,
                wl_proxy_get_version(st.manager), 0, NULL, st.outputs[i]);
            if (dpms_objs[i]) {
                wl_proxy_add_listener(dpms_objs[i], (void (**)(void))&k_dpms_listener, NULL);
                wl_proxy_marshal_flags(
                    dpms_objs[i], DPMS_SET, NULL,
                    wl_proxy_get_version(dpms_objs[i]), 0, mode);
            }
        }

        if (wl_display_roundtrip(display) >= 0)
            rc = 0;

        for (int i = 0; i < st.n_outputs; i++) {
            if (dpms_objs[i]) {
                wl_proxy_marshal_flags(
                    dpms_objs[i], DPMS_RELEASE, NULL,
                    wl_proxy_get_version(dpms_objs[i]), WL_MARSHAL_FLAG_DESTROY);
            }
        }
        wl_display_flush(display);
    }

    for (int i = 0; i < st.n_outputs; i++)
        wl_output_destroy(st.outputs[i]);
    if (st.manager)
        wl_proxy_destroy(st.manager);
    wl_registry_destroy(registry);
    wl_display_disconnect(display);
    return rc;
}
