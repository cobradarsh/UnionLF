// SPDX-License-Identifier: GPL-3.0-only
// agdiag: reads Aura Glass's shared state on the phone. A root command-line tool for checking an
// install over SSH; it is NOT part of the package and changes nothing unless told to.
//
//   agdiag status              renderer state published by backboardd, plus the crash guard file
//   agdiag get <name>          state value of any Darwin notification name
//   agdiag post <name>         post a Darwin notification
//   agdiag set <name> <value>  set a state value and post (to try a setting without Settings)
#include <fcntl.h>
#include <inttypes.h>
#include <notify.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define STATUS_NAME "io.github.ratnik00.auraglass.live.status"
#define ACCENT_NAME "io.github.ratnik00.auraglass.live.accent"
#define GUARD_PATH "/var/mobile/Library/Accessibility/auraglass-renderer-guard.bin"

static int read_state(const char *name, uint64_t *value) {
    int token = 0;
    if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return -1;
    int ok = notify_get_state(token, value) == NOTIFY_STATUS_OK;
    notify_cancel(token);
    return ok ? 0 : -1;
}

static int write_state(const char *name, uint64_t value) {
    int token = 0;
    if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return -1;
    int ok = notify_set_state(token, value) == NOTIFY_STATUS_OK;
    notify_cancel(token);
    return ok && notify_post(name) == NOTIFY_STATUS_OK ? 0 : -1;
}

static void print_guard(void) {
    // Layout written by LiveRenderer/LGRendererGuard.h: magic, version, count, disabled, 4 x start time.
    struct {
        uint32_t magic, version, rapidStarts, disabled;
        uint64_t starts[4];
        uint64_t healthyAt;
    } g;
    memset(&g, 0, sizeof(g));
    int fd = open(GUARD_PATH, O_RDONLY);
    if (fd < 0) {
        printf("guard file: none (%s)\n", GUARD_PATH);
        return;
    }
    ssize_t n = read(fd, &g, sizeof(g));
    close(fd);
    if (n < (ssize_t)sizeof(g) || g.magic != 0x41474744u) {
        printf("guard file: unreadable (%zd bytes, magic 0x%x)\n", n, g.magic);
        return;
    }
    printf("guard file: version %u, rapid starts %u, renderer %s, last healthy at %" PRIu64 "\n",
           g.version, g.rapidStarts, g.disabled ? "DISABLED by the guard" : "allowed", g.healthyAt);
    for (int i = 0; i < 4; i++) printf("  start[%d] = %" PRIu64 "\n", i, g.starts[i]);
}

int main(int argc, char **argv) {
    const char *command = argc > 1 ? argv[1] : "status";
    if (!strcmp(command, "status")) {
        uint64_t value = 0;
        if (read_state(STATUS_NAME, &value) != 0) {
            printf("renderer status: could not read\n");
            return 1;
        }
        printf("renderer status: %" PRIu64 " (0 = live renderer not active; 1-4 = active, protocol version)\n", value);
        if (read_state(ACCENT_NAME, &value) == 0) printf("accent state: 0x%" PRIx64 "\n", value);
        print_guard();
        return 0;
    }
    if (!strcmp(command, "get") && argc == 3) {
        uint64_t value = 0;
        if (read_state(argv[2], &value) != 0) return 1;
        printf("%" PRIu64 "\n", value);
        return 0;
    }
    if (!strcmp(command, "post") && argc == 3) return notify_post(argv[2]) == NOTIFY_STATUS_OK ? 0 : 1;
    if (!strcmp(command, "set") && argc == 4) return write_state(argv[2], strtoull(argv[3], NULL, 0)) == 0 ? 0 : 1;
    fprintf(stderr, "usage: agdiag status | get <name> | post <name> | set <name> <value>\n");
    return 2;
}
