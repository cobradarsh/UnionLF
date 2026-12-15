// SPDX-License-Identifier: GPL-3.0-only
// agdiag: reads Aura Glass's state on the phone. A root command-line tool for checking an install
// over SSH; it is NOT part of the package and changes nothing unless told to (set / post).
//
//   agdiag status              renderer state published by backboardd, the crash guard, and which
//                              Aura Glass libraries are loaded into which process
//   agdiag watch [seconds]     CPU time, wake-ups, memory and disk writes of the four processes
//                              Aura Glass loads into, over a stretch of time (default 20 s)
//   agdiag get <name>          state value of any Darwin notification name
//   agdiag post <name>         post a Darwin notification
//   agdiag set <name> <value>  set a state value and post (to try a setting without Settings)
//   agdiag threads <process> [seconds]   which threads of a process used the CPU over a stretch
//   agdiag pref get|set|del <key> [value]   read or change one Aura Glass setting and tell the
//                              tweak, as Settings would. Run it as mobile, the user the settings
//                              belong to; value is a number, true or false
#include <CoreFoundation/CoreFoundation.h>
#include <fcntl.h>
#include <inttypes.h>
#include <mach/mach_time.h>
#include <notify.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>

#include "../GlassPreferences.h"
#include "../LiveRenderer/LGRendererGuard.h"
#include "../LiveRenderer/RendererStatus.h"

// libproc: in libSystem on iOS, but its headers are not in the iOS SDK.
int proc_listallpids(void *buffer, int buffersize);
int proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize);
int proc_pidpath(int pid, void *buffer, uint32_t buffersize);
int proc_pid_rusage(int pid, int flavor, rusage_info_t *buffer);

// The kernel's structures for two proc_pidinfo() calls (xnu, bsd/sys/proc_info.h), which the iOS
// SDK does not carry; sizes are checked at compile time against what the kernel expects.
#define AG_PROC_PIDTBSDINFO 3
#define AG_PROC_PIDTHREADINFO 5
#define AG_PROC_PIDLISTTHREADS 6
#define AG_PROC_PIDREGIONPATHINFO2 22

struct ag_threadinfo {
    uint64_t user_time, system_time;    // nanoseconds
    int32_t cpu_usage, policy, run_state, flags, sleep_time, curpri, priority, maxpriority;
    char name[64];
};
_Static_assert(sizeof(struct ag_threadinfo) == 112, "proc_threadinfo");

struct ag_bsdinfo {
    uint32_t flags, status, xstatus, pid, ppid, uid, gid, ruid, rgid, svuid, svgid, rfu;
    char comm[16];
    char name[32];
    uint32_t nfiles, pgid, pjobc, tdev, tpgid;
    int32_t nice;
    uint64_t start_sec, start_usec;
};

struct ag_regioninfo {
    uint32_t protection, max_protection, inheritance, flags;
    uint64_t offset;
    uint32_t behavior, user_wired_count, user_tag, pages_resident, pages_shared_now_private,
        pages_swapped_out, pages_dirtied, ref_count, shadow_depth, share_mode,
        private_pages_resident, shared_pages_resident, obj_id, depth;
    uint64_t address, size;
};

struct ag_vinfo_stat {
    uint32_t dev;
    uint16_t mode, nlink;
    uint64_t ino;
    uint32_t uid, gid;
    int64_t atime, atimensec, mtime, mtimensec, ctime, ctimensec, birthtime, birthtimensec, size, blocks;
    int32_t blksize;
    uint32_t flags, gen, rdev;
    int64_t qspare[2];
};

struct ag_regionwithpath {
    struct ag_regioninfo region;
    struct ag_vinfo_stat stat;
    int32_t type, pad, fsid[2];
    char path[1024];
};

_Static_assert(sizeof(struct ag_bsdinfo) == 136, "proc_bsdinfo");
_Static_assert(sizeof(struct ag_regioninfo) == 96, "proc_regioninfo");
_Static_assert(sizeof(struct ag_regionwithpath) == 1272, "proc_regionwithpathinfo");

static const char *const kProcesses[] = {"backboardd", "SpringBoard", "Spotlight", "Preferences"};
enum { kProcessCount = 4, kMaxPids = 4096 };

struct reading {
    int pid;
    uint64_t cpu;       // mach time units, user + system
    uint64_t wakeups;
    uint64_t footprint, peak, written, started;
};

static int find_pid(const char *want) {
    static int pids[kMaxPids];
    int n = proc_listallpids(pids, (int)sizeof(pids));
    for (int i = 0; i < n; i++) {
        if (pids[i] <= 0) continue;
        char path[MAXPATHLEN];
        if (proc_pidpath(pids[i], path, sizeof(path)) <= 0) continue;
        const char *base = strrchr(path, '/');
        if (!strcmp(base ? base + 1 : path, want)) return pids[i];
    }
    return 0;
}

static int take_reading(const char *name, struct reading *r) {
    memset(r, 0, sizeof(*r));
    r->pid = find_pid(name);
    if (!r->pid) return -1;
    struct rusage_info_v4 ri;
    memset(&ri, 0, sizeof(ri));
    if (proc_pid_rusage(r->pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) != 0) return -1;
    r->cpu = ri.ri_user_time + ri.ri_system_time;
    r->wakeups = ri.ri_pkg_idle_wkups + ri.ri_interrupt_wkups;
    r->footprint = ri.ri_phys_footprint;
    r->peak = ri.ri_lifetime_max_phys_footprint;
    r->written = ri.ri_diskio_byteswritten;
    struct ag_bsdinfo bsd;
    memset(&bsd, 0, sizeof(bsd));
    if (proc_pidinfo(r->pid, AG_PROC_PIDTBSDINFO, 0, &bsd, (int)sizeof(bsd)) == (int)sizeof(bsd))
        r->started = bsd.start_sec;
    return 0;
}

// Prints the Aura Glass libraries mapped into a process (file-backed mappings, by name).
static void print_libraries(int pid) {
    uint64_t address = 0;
    char seen[8][64];
    int count = 0, scanned = 0;
    struct ag_regionwithpath info;
    for (int guard = 0; guard < 6000; guard++) {
        memset(&info, 0, sizeof(info));
        if (proc_pidinfo(pid, AG_PROC_PIDREGIONPATHINFO2, address, &info, (int)sizeof(info)) <= 0) break;
        scanned = 1;
        uint64_t next = info.region.address + info.region.size;
        if (next <= address) break;
        address = next;
        const char *base = strrchr(info.path, '/');
        base = base ? base + 1 : info.path;
        if (!strstr(base, "AuraGlass") && !strstr(base, "LiquidAss") && !strstr(base, "LiquidGlass")) continue;
        int known = 0;
        for (int i = 0; i < count; i++) if (!strcmp(seen[i], base)) known = 1;
        if (!known && count < 8) strlcpy(seen[count++], base, sizeof(seen[0]));
    }
    if (!scanned) { printf("could not be looked into"); return; }
    if (!count) { printf("no Aura Glass library loaded"); return; }
    for (int i = 0; i < count; i++) printf("%s%s", i ? ", " : "", seen[i]);
}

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

static const char *stage_name(uint64_t stage) {
    switch (stage) {
        case LGRendererStageNotLoaded: return "nothing has reported";
        case LGRendererStageLoaded: return "library loaded, not registered";
        case LGRendererStageRegistering: return "waiting for Core Animation's filter table";
        case LGRendererStageRegistered: return "registered, nothing drawn yet";
        case LGRendererStageDrawing: return "drawing";
        case LGRendererStageUnsupportedSystem: return "this iOS version is not supported";
        case LGRendererStagePaused: return "paused by the crash guard";
        case LGRendererStageNoQuartzCore: return "QuartzCore not found";
        case LGRendererStageSymbolsMissing: return "QuartzCore symbols not found";
        case LGRendererStageLayoutUnknown: return "QuartzCore layout not recognised";
        case LGRendererStageRegistrationFailed: return "registration failed";
        case LGRendererStageShaderFailed: return "the Metal shader did not compile";
        case LGRendererStageHooksFailed: return "the hooks could not be installed";
        default: return "unknown";
    }
}

static void print_guard(void) {
    LGRendererGuardState g;
    memset(&g, 0, sizeof(g));
    int fd = open(LG_RENDERER_GUARD_PATH, O_RDONLY);
    if (fd < 0) {
        printf("guard file: none yet\n");
        return;
    }
    ssize_t n = read(fd, &g, sizeof(g));
    close(fd);
    if (n < (ssize_t)sizeof(g) || g.magic != LG_RENDERER_GUARD_MAGIC) {
        printf("guard file: not readable (%zd bytes, magic 0x%x)\n", n, g.magic);
        return;
    }
    time_t now = time(NULL);
    printf("guard file: layout %u, verdict %u (%s), stretches open now %u, last site %u atom 0x%x\n",
           g.version, g.verdict,
           g.verdict == LGRendererGuardRunning ? "running" : g.verdict == LGRendererGuardPausedCrashes
               ? "PAUSED: crashes while drawing" : "PAUSED: restarting too fast",
           g.active, g.lastSite, g.lastAtom);
    for (int i = 0; i < LGRendererGuardHistory; i++)
        if (g.strikes[i]) printf("  crash noted %lld s ago\n", (long long)now - (long long)g.strikes[i]);
    for (int i = 0; i < LGRendererGuardHistory; i++)
        if (g.starts[i]) printf("  start %lld s ago\n", (long long)now - (long long)g.starts[i]);
}

static int status(void) {
    uint64_t value = 0;
    if (read_state(LGRendererStatusNotification, &value) != 0) printf("renderer status: could not be read\n");
    else printf("renderer status: %" PRIu64 "  (0 = live renderer not active; otherwise the protocol version it speaks)\n", value);
    if (read_state(LGRendererStageNotification, &value) == 0)
        printf("renderer stage: %" PRIu64 "  (%s; only the Plus build reports this)\n", value, stage_name(value));
    if (read_state(LGRendererGuardNotification, &value) == 0)
        printf("guard verdict: %" PRIu64 "  (0 = running or not reported, 1 = paused for crashes, 2 = paused for restarts)\n", value);
    print_guard();
    time_t now = time(NULL);
    for (int i = 0; i < kProcessCount; i++) {
        struct reading r;
        if (take_reading(kProcesses[i], &r) != 0) {
            printf("%-12s not running\n", kProcesses[i]);
            continue;
        }
        printf("%-12s pid %d, up %lld s: ", kProcesses[i], r.pid, r.started ? (long long)now - (long long)r.started : -1LL);
        print_libraries(r.pid);
        printf("\n");
    }
    return 0;
}

static int watch(int seconds) {
    if (seconds < 1) seconds = 1;
    if (seconds > 600) seconds = 600;
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    struct reading before[kProcessCount], after[kProcessCount];
    int have[kProcessCount];
    for (int i = 0; i < kProcessCount; i++) have[i] = take_reading(kProcesses[i], &before[i]) == 0;
    uint64_t t0 = mach_absolute_time();
    sleep((unsigned)seconds);
    double elapsed = (double)(mach_absolute_time() - t0) * tb.numer / tb.denom / 1e9;
    printf("%.1f s\n%-12s %7s %9s %7s %10s %8s %8s %11s\n", elapsed, "process", "pid", "cpu ms", "%core", "wake-ups/s", "now MB", "peak MB", "written KB");
    for (int i = 0; i < kProcessCount; i++) {
        if (!have[i] || take_reading(kProcesses[i], &after[i]) != 0) {
            printf("%-12s not running\n", kProcesses[i]);
            continue;
        }
        if (after[i].pid != before[i].pid) {
            printf("%-12s restarted during the stretch (pid %d -> %d)\n", kProcesses[i], before[i].pid, after[i].pid);
            continue;
        }
        double ms = (double)(after[i].cpu - before[i].cpu) * tb.numer / tb.denom / 1e6;
        printf("%-12s %7d %9.1f %7.2f %10.1f %8.1f %8.1f %11.1f\n", kProcesses[i], after[i].pid, ms,
               ms / (elapsed * 10.0), (double)(after[i].wakeups - before[i].wakeups) / elapsed,
               after[i].footprint / 1048576.0, after[i].peak / 1048576.0,
               (double)(after[i].written - before[i].written) / 1024.0);
    }
    return 0;
}

// CPU time by thread over a stretch. The kernel gives each thread's name when it has one; the
// first thread listed is the one the process started with (the main thread).
static int threads(const char *name, int seconds) {
    enum { kMaxThreads = 1024 };
    static uint64_t ids[kMaxThreads], later[kMaxThreads], before[kMaxThreads], delta[kMaxThreads];
    static struct ag_threadinfo info[kMaxThreads];
    if (seconds < 1) seconds = 1;
    if (seconds > 600) seconds = 600;
    int pid = find_pid(name);
    if (!pid) {
        printf("%s is not running\n", name);
        return 1;
    }
    int count = proc_pidinfo(pid, AG_PROC_PIDLISTTHREADS, 0, ids, (int)sizeof(ids)) / (int)sizeof(uint64_t);
    if (count <= 0) {
        printf("could not list the threads of %s (pid %d)\n", name, pid);
        return 1;
    }
    for (int i = 0; i < count; i++) {
        struct ag_threadinfo t;
        memset(&t, 0, sizeof(t));
        before[i] = proc_pidinfo(pid, AG_PROC_PIDTHREADINFO, ids[i], &t, (int)sizeof(t)) == (int)sizeof(t)
            ? t.user_time + t.system_time : UINT64_MAX;
    }
    uint64_t firstThread = ids[0];
    sleep((unsigned)seconds);
    int laterCount = proc_pidinfo(pid, AG_PROC_PIDLISTTHREADS, 0, later, (int)sizeof(later)) / (int)sizeof(uint64_t);
    if (laterCount <= 0) {
        printf("%s (pid %d) went away during the stretch\n", name, pid);
        return 1;
    }
    double total = 0.0;
    int fresh = 0;
    for (int i = 0; i < laterCount; i++) {
        memset(&info[i], 0, sizeof(info[i]));
        delta[i] = 0;
        if (proc_pidinfo(pid, AG_PROC_PIDTHREADINFO, later[i], &info[i], (int)sizeof(info[i])) != (int)sizeof(info[i])) continue;
        uint64_t now = info[i].user_time + info[i].system_time, was = 0;
        int known = 0;
        for (int j = 0; j < count; j++) {
            if (ids[j] == later[i] && before[j] != UINT64_MAX) {
                was = before[j];
                known = 1;
                break;
            }
        }
        if (!known) fresh++;
        delta[i] = now > was ? now - was : 0;
        total += (double)delta[i] / 1e6;
    }
    printf("%s pid %d, %d s: %d threads (%d started during the stretch), %.1f ms of CPU in all = %.2f %% of a core\n",
           name, pid, seconds, laterCount, fresh, total, total / (seconds * 10.0));
    for (int shown = 0; shown < 12; shown++) {
        int best = -1;
        for (int i = 0; i < laterCount; i++) if (delta[i] > 0 && (best < 0 || delta[i] > delta[best])) best = i;
        if (best < 0 || (double)delta[best] / 1e6 < 0.5) break;
        printf("  %8.1f ms  %5.2f %%  %s%s\n", (double)delta[best] / 1e6, (double)delta[best] / 1e6 / (seconds * 10.0),
               info[best].name[0] ? info[best].name : "(no name)", later[best] == firstThread ? "  [first thread = main]" : "");
        delta[best] = 0;
    }
    return 0;
}

static int pref(int argc, char **argv) {
    if (argc < 4) return 2;
    const char *verb = argv[2];
    CFStringRef key = CFStringCreateWithCString(kCFAllocatorDefault, argv[3], kCFStringEncodingUTF8);
    CFStringRef domain = LGGlassPreferencesDomain();
    if (!key) return 2;
    CFPreferencesAppSynchronize(domain);
    if (!strcmp(verb, "get") && argc == 4) {
        CFPropertyListRef value = CFPreferencesCopyAppValue(key, domain);
        if (!value) {
            printf("%s: not set (the default applies)\n", argv[3]);
            return 0;
        }
        char text[256] = "?";
        CFStringRef description = CFCopyDescription(value);
        if (description) {
            CFStringGetCString(description, text, sizeof(text), kCFStringEncodingUTF8);
            CFRelease(description);
        }
        printf("%s: %s\n", argv[3], text);
        CFRelease(value);
        return 0;
    }
    CFPropertyListRef value = NULL;
    if (!strcmp(verb, "set") && argc == 5) {
        if (!strcmp(argv[4], "true")) value = kCFBooleanTrue;
        else if (!strcmp(argv[4], "false")) value = kCFBooleanFalse;
        else {
            char *end = NULL;
            double number = strtod(argv[4], &end);
            if (!end || *end || end == argv[4]) return 2;
            value = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &number);
        }
    } else if (strcmp(verb, "del") || argc != 4) {
        return 2;
    }
    CFPreferencesSetAppValue(key, value, domain);
    if (!CFPreferencesAppSynchronize(domain)) {
        printf("the setting could not be saved (run this as mobile)\n");
        return 1;
    }
    notify_post(LGGlassPreferencesChanged);
    printf("%s %s; Aura Glass told (uid %d)\n", argv[3], value ? "set" : "removed", (int)getuid());
    return 0;
}

int main(int argc, char **argv) {
    const char *command = argc > 1 ? argv[1] : "status";
    if (!strcmp(command, "status")) return status();
    if (!strcmp(command, "watch")) return watch(argc > 2 ? atoi(argv[2]) : 20);
    if (!strcmp(command, "threads") && argc >= 3) return threads(argv[2], argc > 3 ? atoi(argv[3]) : 10);
    if (!strcmp(command, "pref")) {
        int result = pref(argc, argv);
        if (result != 2) return result;
    }
    if (!strcmp(command, "get") && argc == 3) {
        uint64_t value = 0;
        if (read_state(argv[2], &value) != 0) return 1;
        printf("%" PRIu64 "\n", value);
        return 0;
    }
    if (!strcmp(command, "post") && argc == 3) return notify_post(argv[2]) == NOTIFY_STATUS_OK ? 0 : 1;
    if (!strcmp(command, "set") && argc == 4) return write_state(argv[2], strtoull(argv[3], NULL, 0)) == 0 ? 0 : 1;
    fprintf(stderr, "usage: agdiag status | watch [seconds] | threads <process> [seconds] | pref get|set|del <key> [value]\n"
                    "              | get <name> | post <name> | set <name> <value>\n");
    return 2;
}
