// SPDX-License-Identifier: GPL-3.0-only
// Drives the renderer's crash guard through start-ups, crashes and clears with its own state
// file and clock, and checks the jailbreak-root helper on sample paths.
#include "../LiveRenderer/LGJBRoot.h"
#include "../LiveRenderer/LGRendererGuard.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static const uint64_t kBuild = 1111, kOtherBuild = 2222;

// One run of backboardd: start, optionally die inside a guarded stretch.
static uint32_t run(const char *path, uint64_t now, uint64_t build, bool diesWhileDrawing) {
    LGRendererGuardState *state = LGRendererGuardMap(path);
    assert(state);
    uint32_t verdict = LGRendererGuardRecordStart(state, now, build);
    if (verdict == LGRendererGuardRunning) {
        // a finished stretch leaves nothing behind
        LGRendererGuardEnter(state, LGRendererGuardSiteSetup, 0);
        LGRendererGuardLeave(state);
        assert(state->active == 0);
        if (diesWhileDrawing) LGRendererGuardEnter(state, LGRendererGuardSiteDraw, 0x1234);
    }
    munmap(state, sizeof(*state));   // the process is gone; the file keeps what it wrote
    return verdict;
}

int main(void) {
    char path[] = "/tmp/auraglass-guard-test.XXXXXX";
    int fd = mkstemp(path);
    assert(fd >= 0);
    close(fd);

    // No state file: everything is a no-op and the renderer runs.
    assert(LGRendererGuardRecordStart(NULL, 1000, kBuild) == LGRendererGuardRunning);
    LGRendererGuardEnter(NULL, LGRendererGuardSiteDraw, 1);
    LGRendererGuardLeave(NULL);
    LGRendererGuardClear(NULL, kBuild);
    assert(LGRendererGuardMap("/nonexistent-folder/guard.bin") == NULL);

    // Healthy restarts spaced apart never pause it, however many there are.
    uint64_t now = 100000;
    for (int i = 0; i < 20; i++, now += 600) assert(run(path, now, kBuild, false) == LGRendererGuardRunning);

    // Two crashes while drawing are tolerated; the start after the third pauses the renderer.
    assert(run(path, now += 600, kBuild, true) == LGRendererGuardRunning);
    assert(run(path, now += 600, kBuild, true) == LGRendererGuardRunning);
    assert(run(path, now += 600, kBuild, true) == LGRendererGuardRunning);
    assert(run(path, now += 600, kBuild, false) == LGRendererGuardPausedCrashes);
    // ... and it stays paused across restarts, days later too.
    assert(run(path, now += 5, kBuild, false) == LGRendererGuardPausedCrashes);
    assert(run(path, now += 7 * 24 * 3600, kBuild, false) == LGRendererGuardPausedCrashes);
    {
        LGRendererGuardState *state = LGRendererGuardMap(path);
        assert(state && state->lastSite == LGRendererGuardSiteDraw && state->lastAtom == 0x1234);
        // Settings' "try again" clears it.
        LGRendererGuardClear(state, kBuild);
        assert(state->verdict == LGRendererGuardRunning && state->strikes[3] == 0 && state->starts[3] == 0);
        munmap(state, sizeof(*state));
    }
    assert(run(path, now += 600, kBuild, false) == LGRendererGuardRunning);

    // Crashes spread over more than a day do not add up.
    assert(run(path, now += 600, kBuild, true) == LGRendererGuardRunning);
    assert(run(path, now += 13 * 3600, kBuild, true) == LGRendererGuardRunning);
    assert(run(path, now += 13 * 3600, kBuild, true) == LGRendererGuardRunning);
    assert(run(path, now += 13 * 3600, kBuild, false) == LGRendererGuardRunning);

    // A new build of the package starts clean, also from a paused state.
    assert(run(path, now += 60, kBuild, true) == LGRendererGuardRunning);
    assert(run(path, now += 60, kBuild, false) == LGRendererGuardPausedCrashes);
    assert(run(path, now += 60, kOtherBuild, false) == LGRendererGuardRunning);

    // Four starts within 90 seconds pause it whatever the cause; three do not.
    now += 100000;
    assert(run(path, now, kOtherBuild, false) == LGRendererGuardRunning);
    assert(run(path, now += 20, kOtherBuild, false) == LGRendererGuardRunning);
    assert(run(path, now += 20, kOtherBuild, false) == LGRendererGuardRunning);
    assert(run(path, now += 200, kOtherBuild, false) == LGRendererGuardRunning);
    assert(run(path, now += 20, kOtherBuild, false) == LGRendererGuardRunning);
    assert(run(path, now += 20, kOtherBuild, false) == LGRendererGuardRunning);
    assert(run(path, now += 20, kOtherBuild, false) == LGRendererGuardPausedRestarts);

    // A damaged or foreign file is replaced, not trusted.
    {
        FILE *file = fopen(path, "wb");
        assert(file);
        for (int i = 0; i < 300; i++) fputc(0xA5, file);
        fclose(file);
        assert(run(path, now += 1000, kOtherBuild, false) == LGRendererGuardRunning);
        LGRendererGuardState *state = LGRendererGuardMap(path);
        assert(state && state->magic == LG_RENDERER_GUARD_MAGIC && state->active == 0);
        munmap(state, sizeof(*state));
    }

    // Probation: the first calls through a counter are guarded, later ones are not.
    uint8_t counter = 0;
    int guarded = 0;
    for (int i = 0; i < 1000; i++) guarded += LGRendererGuardOnProbation(&counter, 12);
    assert(guarded == 12 && counter == 12);

    assert(LGRendererGuardBuildStamp("Dec 15 2026 10:00:00") != LGRendererGuardBuildStamp("Dec 15 2026 10:00:01"));
    assert(LGRendererGuardBuildStamp("") != 0);
    unlink(path);

    // The jailbreak root is read from the library's own path.
    char prefix[PATH_MAX];
    LGJBRootFromLibraryPath("/private/var/containers/Bundle/Application/.jbroot-0123456789ABCDEF/usr/lib/TweakInject/AuraGlassRenderer.dylib",
                            prefix, sizeof(prefix));
    assert(!strcmp(prefix, "/private/var/containers/Bundle/Application/.jbroot-0123456789ABCDEF"));
    LGJBRootFromLibraryPath("/usr/lib/TweakInject/AuraGlassRenderer.dylib", prefix, sizeof(prefix));
    assert(!strcmp(prefix, ""));
    LGJBRootFromLibraryPath("AuraGlassRenderer.dylib", prefix, sizeof(prefix));
    assert(!strcmp(prefix, ""));
    LGJBRootFromLibraryPath(NULL, prefix, sizeof(prefix));
    assert(!strcmp(prefix, ""));
    char tiny[8];
    LGJBRootFromLibraryPath("/a/.jbroot-0123456789ABCDEF/usr/lib/x.dylib", tiny, sizeof(tiny));
    assert(!strcmp(tiny, ""));   // does not fit: nothing, never a cut-off path
    char buffer[PATH_MAX];
    assert(strstr(LGJBRootPath("/usr/lib/libellekit.dylib", buffer, sizeof(buffer)), "/usr/lib/libellekit.dylib"));

    puts("renderer guard: passed");
    return 0;
}
