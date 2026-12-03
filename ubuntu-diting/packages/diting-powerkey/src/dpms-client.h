#ifndef DITING_DPMS_CLIENT_H
#define DITING_DPMS_CLIENT_H

#include <stdint.h>

#define DITING_DPMS_ON      0u
#define DITING_DPMS_STANDBY 1u
#define DITING_DPMS_SUSPEND 2u
#define DITING_DPMS_OFF     3u

/* Connect to the Wayland compositor (using xdg_runtime_dir/wayland_display if
 * non-NULL, else current environment) and set org_kde_kwin_dpms mode on all
 * bound wl_outputs. Returns 0 on success, -1 on error. */
int diting_dpms_set(const char *xdg_runtime_dir,
                    const char *wayland_display,
                    uint32_t mode);

#endif /* DITING_DPMS_CLIENT_H */
