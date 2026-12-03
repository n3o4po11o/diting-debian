/* Standalone lightweight Wayland DPMS CLI replacing kscreen-doctor --dpms. */
#include "dpms-client.h"

#include <stdio.h>
#include <string.h>

int main(int argc, char **argv)
{
    uint32_t mode = DITING_DPMS_OFF;

    if (argc == 2) {
        if (strcmp(argv[1], "off") == 0) {
            mode = DITING_DPMS_OFF;
        } else if (strcmp(argv[1], "on") == 0) {
            mode = DITING_DPMS_ON;
        } else if (strcmp(argv[1], "standby") == 0) {
            mode = DITING_DPMS_STANDBY;
        } else if (strcmp(argv[1], "suspend") == 0) {
            mode = DITING_DPMS_SUSPEND;
        } else {
            fprintf(stderr, "Usage: %s [off|on|standby|suspend]\n", argv[0]);
            return 2;
        }
    } else if (argc != 1) {
        fprintf(stderr, "Usage: %s [off|on|standby|suspend]\n", argv[0]);
        return 2;
    }

    if (diting_dpms_set(NULL, NULL, mode) != 0) {
        fprintf(stderr, "diting-dpms: failed to set DPMS mode %u\n", mode);
        return 1;
    }
    return 0;
}
