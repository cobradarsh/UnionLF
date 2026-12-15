// SPDX-License-Identifier: GPL-3.0-only
// Aura Glass Plus: a circuit breaker for the live renderer.
//
// The renderer runs inside backboardd, the process that draws the screen. If it crashes there,
// iOS restarts backboardd and SpringBoard with it; if it crashes every time, the phone sits in a
// respring loop that only removing the package ends. This file makes the renderer stand down by
// itself instead:
//
//   strikes   The risky stretches of the renderer (start-up, and the first draws of every kind of
//             surface and of each hooked Core Animation function) raise a counter in a small
//             shared file while they run. If backboardd starts and finds the counter still raised,
//             the last run died inside one of those stretches. Three such deaths in 24 hours
//             pause the renderer.
//   restarts  Whatever the cause, four starts of backboardd within 90 seconds pause it too.
//
// Paused means: the library still loads, registers nothing and hooks nothing; SpringBoard sees
// "no live renderer" and shows its still glass. Settings > Aura Glass shows the state and has
// the button that clears it. A new build of the package starts clean.
//
// After the first draws the guard writes nothing more, so the file is not kept dirty.
//
// Plain C and free of globals so that tests/renderer_guard_test.c can drive it with its own file
// and clock.

#ifndef LG_RENDERER_GUARD_H
#define LG_RENDERER_GUARD_H

#include <fcntl.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define LG_RENDERER_GUARD_PATH "/var/mobile/Library/Accessibility/auraglass-renderer-guard.bin"
#define LG_RENDERER_GUARD_MAGIC 0x41474744u
#define LG_RENDERER_GUARD_VERSION 2u

// Darwin notification whose state value is the guard's verdict (LGRendererGuardVerdict).
static const char LGRendererGuardNotification[] = "io.github.ratnik00.auraglass.live.guard";
// Posted by Settings to clear a pause; backboardd clears the file, a restart then tries again.
static const char LGRendererGuardRetryNotification[] = "io.github.ratnik00.auraglass/renderer.retry";

enum LGRendererGuardVerdict {
    LGRendererGuardRunning = 0,
    LGRendererGuardPausedCrashes = 1,
    LGRendererGuardPausedRestarts = 2,
};

enum LGRendererGuardSite {
    LGRendererGuardSiteSetup = 1,
    LGRendererGuardSiteDraw = 2,
    LGRendererGuardSiteStockRender = 3,
    LGRendererGuardSiteIdentity = 4,
    LGRendererGuardSiteEdgeInfo = 5,
};

enum {
    LGRendererGuardStrikeLimit = 3,
    LGRendererGuardStrikeWindow = 24 * 60 * 60,
    LGRendererGuardRapidStarts = 4,
    LGRendererGuardRapidWindow = 90,
    LGRendererGuardHistory = 4,
};

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t verdict;     // LGRendererGuardVerdict; stays until cleared
    uint32_t active;      // guarded stretches running now; not 0 at a start = the last run died in one
    uint32_t lastSite;    // LGRendererGuardSite entered last
    uint32_t lastAtom;    // Core Animation filter atom it was for (0 = none)
    uint64_t build;       // identifies the build that wrote this; another build starts clean
    uint64_t strikes[LGRendererGuardHistory];   // times of the last deaths inside a guarded stretch
    uint64_t starts[LGRendererGuardHistory];    // times of the last starts
} LGRendererGuardState;

_Static_assert(sizeof(LGRendererGuardState) == 96, "agdiag reads this layout");
_Static_assert(LGRendererGuardRapidStarts <= LGRendererGuardHistory, "start history too short");
_Static_assert(LGRendererGuardStrikeLimit <= LGRendererGuardHistory, "strike history too short");

// Maps the state file for reading and writing, creating it if needed. NULL when that is not
// possible; every other function accepts NULL and then does nothing.
static inline LGRendererGuardState *LGRendererGuardMap(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0666);
    if (fd < 0) return NULL;
    struct stat info;
    memset(&info, 0, sizeof(info));
    if (fstat(fd, &info) != 0 || !S_ISREG(info.st_mode) ||
        (info.st_size != (off_t)sizeof(LGRendererGuardState) &&
         ftruncate(fd, (off_t)sizeof(LGRendererGuardState)) != 0)) {
        close(fd);
        return NULL;
    }
    void *mapping = mmap(NULL, sizeof(LGRendererGuardState), PROT_READ | PROT_WRITE,
                         MAP_SHARED, fd, 0);
    close(fd);
    return mapping == MAP_FAILED ? NULL : (LGRendererGuardState *)mapping;
}

static inline void LGRendererGuardClear(LGRendererGuardState *state, uint64_t build) {
    if (!state) return;
    uint32_t active = state->active;     // stretches of this very run stay counted
    memset(state, 0, sizeof(*state));
    state->magic = LG_RENDERER_GUARD_MAGIC;
    state->version = LG_RENDERER_GUARD_VERSION;
    state->build = build;
    state->active = active;
}

static inline void LGRendererGuardPush(uint64_t *history, uint64_t value) {
    memmove(history, history + 1, (LGRendererGuardHistory - 1) * sizeof(uint64_t));
    history[LGRendererGuardHistory - 1] = value ? value : 1;
}

// Call once when the process starts, before anything risky. Returns the verdict for this run.
static inline uint32_t LGRendererGuardRecordStart(LGRendererGuardState *state, uint64_t now,
                                                  uint64_t build) {
    if (!state) return LGRendererGuardRunning;
    if (state->magic != LG_RENDERER_GUARD_MAGIC || state->version != LG_RENDERER_GUARD_VERSION ||
        state->build != build) {
        state->active = 0;
        LGRendererGuardClear(state, build);
    }
    if (state->active != 0) {
        LGRendererGuardPush(state->strikes, now);
        state->active = 0;
    }
    LGRendererGuardPush(state->starts, now);
    if (state->verdict != LGRendererGuardRunning) return state->verdict;

    unsigned recentStrikes = 0, recentStarts = 0;
    for (int i = 0; i < LGRendererGuardHistory; i++) {
        // A time ahead of the clock (the clock was set back) counts as recent.
        uint64_t strike = state->strikes[i], start = state->starts[i];
        if (strike && (strike > now || now - strike < (uint64_t)LGRendererGuardStrikeWindow)) recentStrikes++;
        if (start && (start > now || now - start <= (uint64_t)LGRendererGuardRapidWindow)) recentStarts++;
    }
    if (recentStrikes >= (unsigned)LGRendererGuardStrikeLimit) state->verdict = LGRendererGuardPausedCrashes;
    else if (recentStarts >= (unsigned)LGRendererGuardRapidStarts) state->verdict = LGRendererGuardPausedRestarts;
    return state->verdict;
}

static inline void LGRendererGuardEnter(LGRendererGuardState *state, uint32_t site, uint32_t atom) {
    if (!state) return;
    state->lastSite = site;
    state->lastAtom = atom;
    __sync_fetch_and_add(&state->active, 1);
}

static inline void LGRendererGuardLeave(LGRendererGuardState *state) {
    if (!state) return;
    __sync_fetch_and_sub(&state->active, 1);
}

// The first `limit` calls through a counter are on probation (guarded); later ones are not.
// Counters are bytes owned by the caller; a lost update between threads only lengthens probation.
static inline bool LGRendererGuardOnProbation(uint8_t *counter, uint8_t limit) {
    uint8_t seen = *counter;
    if (seen >= limit) return false;
    *counter = (uint8_t)(seen + 1);
    return true;
}

// Identifies a build from a string such as __DATE__ " " __TIME__ (FNV-1a).
static inline uint64_t LGRendererGuardBuildStamp(const char *text) {
    uint64_t hash = 1469598103934665603ull;
    for (const unsigned char *c = (const unsigned char *)text; *c; c++) {
        hash ^= *c;
        hash *= 1099511628211ull;
    }
    return hash ? hash : 1;
}

#endif
