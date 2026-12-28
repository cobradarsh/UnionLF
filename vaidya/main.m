/*  main.m — vaidyad, the program behind Vaidya. launchd keeps it running as root, outside SpringBoard, so a tweak that
    takes SpringBoard down does not take it along. It waits for SpringBoard to end (a kernel event, no polling) and looks
    at how it ended. After three quick bad starts it turns off the tweak that changed last; if that does not help, or
    nothing changed lately, it turns that one on again and asks ElleKit for safe mode. Tweaks that stepped aside in the
    loop by themselves may start again then.

      vaidyad                 the service
      vaidyad list            the tweaks that load into SpringBoard, the newest change first (nothing is changed)
      vaidyad off <library>   turn one off by hand, and on <library> on again; takes effect at the next respring     */

#import "../kit/Kit.h"
#import "VaidyaLogic.h"
#import "VaidyaPick.h"
#import <dlfcn.h>
#import <fcntl.h>
#import <signal.h>
#import <sys/event.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <sys/wait.h>
#import <unistd.h>

static VaidyaState gState;
static VaidyaPick *gPick;
static int gQueue = -1;
static pid_t gPid;                                             // the SpringBoard that is running
static double gStarted;
static BOOL gSafe;
static BOOL gOver;                                             // it has ended, the next one is on its way
static double gActed;                                          // when Vaidya last did something about a loop: a SpringBoard
                                                               // that started before that may have loaded everything still
static BOOL gRedo;                                             // it was done while the next one was on its way

static NSString *VaidyaTestValue(const char *name) {
    const char *v = KitTestDir() ? getenv(name) : NULL;
    return v ? @(v) : nil;
}
static NSString *VaidyaBoard(void) { return VaidyaTestValue("SAPTA_PROCESS") ?: @"SpringBoard"; }
static NSString *VaidyaRoot(void) { return KitTestDir() ? [KitTestDir() stringByAppendingPathComponent:@"root"] : KitRoot(); }
static NSString *VaidyaSafeFile(void) { return [VaidyaRoot() stringByAppendingString:@"/var/mobile/.eksafemode"]; }
static NSString *VaidyaReports(void) { return KitTestDir() ? [VaidyaRoot() stringByAppendingString:@"/reports"] : @"/var/mobile/Library/Logs/CrashReporter"; }
static BOOL VaidyaThere(NSString *path) { return access(path.fileSystemRepresentation, F_OK) == 0; }

#pragma mark - what is kept over a restart

static void VaidyaSave(void) { KitWriteFile(KitDataFile(@"loop"), [NSData dataWithBytes:&gState length:sizeof gState], 0600); }

static void VaidyaLoad(void) {
    NSData *d = [NSData dataWithContentsOfFile:KitDataFile(@"loop")];
    if (d.length == sizeof gState) memcpy(&gState, d.bytes, sizeof gState);
    if (gState.bad < 0 || gState.bad > VAIDYA_MOST || gState.stage < 0 || gState.stage > 2) memset(&gState, 0, sizeof gState);
}

// The tweak that was turned off in this loop, in case it was not the reason.
static NSString *VaidyaSuspectFile(void) { return KitDataFile(@"suspect.plist"); }

static void VaidyaNewStory(void) {                             // the loop is over, or the user has decided
    memset(&gState, 0, sizeof gState);
    unlink(VaidyaSuspectFile().fileSystemRepresentation);
    VaidyaSave();
}

static NSString *VaidyaDay(double when) {
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.locale = [NSLocale localeWithLocaleIdentifier:@"en_GB"]; df.dateFormat = @"d MMM, HH:mm"; }
    return [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:when]];
}

static void VaidyaShow(void) {
    [gPick tidy];
    KitStatus(@"state", KitBool(@"enabled", YES) ? @"Watching" : @"Off");
    NSArray<NSString *> *off = [gPick turnedOff];
    KitStatus(@"off", off.count ? [off componentsJoinedByString:@", "] : @"Nothing");
}

#pragma mark - SpringBoard

static pid_t VaidyaFind(double *started) {
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0) return 0;
    size += size / 4;
    struct kinfo_proc *list = malloc(size);
    pid_t found = 0;
    if (list && sysctl(mib, 3, list, &size, NULL, 0) == 0) {
        const char *want = VaidyaBoard().UTF8String;
        for (size_t i = 0; i < size / sizeof *list; i++) {
            if (strncmp(list[i].kp_proc.p_comm, want, MAXCOMLEN) != 0 || list[i].kp_proc.p_stat == SZOMB) continue;
            double t = (double)list[i].kp_proc.p_starttime.tv_sec + list[i].kp_proc.p_starttime.tv_usec / 1e6;
            if (!found || t > *started) { found = list[i].kp_proc.p_pid; *started = t; }
        }
    }
    free(list);
    return found;
}

static void VaidyaRespring(NSString *why) {
    KitLog(@"%@: %@", gOver ? @"the next SpringBoard comes" : @"respring", why);
    KitLogFlush();
    if (gPid > 0 && !gOver) kill(gPid, SIGTERM); else gRedo = YES;
}

static void VaidyaWhenUp(double seconds, dispatch_block_t block);

// The kind of alert that system services show. iOS has the functions, but its SDK marks them as not for apps: looked up by name.
// SpringBoard shows it only for programs with the entitlement com.apple.springboard.CFUserNotification and turns it down at
// once for others (answer 3: nobody pressed a button). Without the option below iOS closes it when the phone is unlocked, which
// is just what happens after a respring. If iOS takes it away all the same, it is shown again, a few times at most.
static void VaidyaAsk(NSString *header, NSString *text, NSString *other, dispatch_block_t otherChosen, int again) {
    CFTypeRef (*create)(CFAllocatorRef, CFTimeInterval, CFOptionFlags, SInt32 *, CFDictionaryRef) = (CFTypeRef (*)(CFAllocatorRef, CFTimeInterval, CFOptionFlags, SInt32 *, CFDictionaryRef))dlsym(RTLD_DEFAULT, "CFUserNotificationCreate");
    SInt32 (*answerOf)(CFTypeRef, CFTimeInterval, CFOptionFlags *) = (SInt32 (*)(CFTypeRef, CFTimeInterval, CFOptionFlags *))dlsym(RTLD_DEFAULT, "CFUserNotificationReceiveResponse");
    if (!create || !answerOf) { KitLog(@"no alerts here"); return; }
    double acted = gActed;
    KitLog(@"alert shown: %@", header);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary *d = [@{ @"AlertHeader": header, @"AlertMessage": text, @"DefaultButtonTitle": other ? @"Keep it off" : @"OK",
                                     @"SBUserNotificationDontDismissOnUnlock": @YES } mutableCopy];
        if (other) d[@"AlternateButtonTitle"] = other;
        SInt32 error = 0;
        CFTypeRef alert = create(NULL, 0, 0, &error, (__bridge CFDictionaryRef)d);
        if (!alert) { KitLog(@"the alert could not be shown (%d)", (int)error); return; }
        CFOptionFlags answer = 0;
        SInt32 got = answerOf(alert, 0, &answer);
        CFRelease(alert);
        KitLog(@"alert answered: %d, %lu", (int)got, (unsigned long)answer);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (got == 0 && (answer & 3) == 1 && otherChosen) otherChosen();
            if (got != 0 || (answer & 3) != 3 || again <= 0) return;
            KitAfter(3, ^{ VaidyaWhenUp(12, ^{ if (gActed == acted) VaidyaAsk(header, text, other, otherChosen, again - 1); }); });
        });
    });
}

static void VaidyaAlert(NSString *header, NSString *text, NSString *other, dispatch_block_t otherChosen) {
    if (KitTestDir()) { KitLog(@"alert: %@: %@ [%@]", header, text, other); return; }
    VaidyaAsk(header, text, other, otherChosen, 5);
}

// Once SpringBoard has been up for a while: an alert in one that goes down again would be lost.
static void VaidyaWhenUp(double seconds, dispatch_block_t block) {
    if (gPid > 0 && !gOver && KitNow() - gStarted >= seconds) { block(); return; }
    KitAfter(1, ^{ VaidyaWhenUp(seconds, block); });
}

#pragma mark - what is done about a loop

// Some tweaks watch over their own starts: after three that did not last they step aside, most of them until a setting is
// changed. They count in <log folder>/<Name>.boot (Chakra, Shani, Clear All, HyperTrade, Mudra, Dwarpal). In a loop that
// another tweak made they have all stepped aside. This gives each of them one more start: if it lasts, the count goes away
// by itself; if one of them was the reason after all, it steps aside again right after it.
static void VaidyaOneMoreStart(void) {
    NSMutableArray<NSString *> *who = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:KitLogDir() error:nil]) {
        if (![name hasSuffix:@".boot"]) continue;
        int fd = open([KitLogDir() stringByAppendingPathComponent:name].fileSystemRepresentation, O_RDWR | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0) continue;
        char text[16] = "";
        ssize_t n = read(fd, text, sizeof text - 1);
        // written in place, so that the file stays the user's: SpringBoard has to be able to change it
        if (n > 0 && n < 8 && atoi(text) >= 3 && pwrite(fd, "2\n", 2, 0) == 2 && ftruncate(fd, 2) == 0) [who addObject:name.stringByDeletingPathExtension];
        close(fd);
    }
    if (who.count) KitLog(@"stepped aside by themselves, may start again: %@", [who componentsJoinedByString:@", "]);
}

static void VaidyaGoSafe(NSString *because) {
    VaidyaOneMoreStart();                                       // for the first start after safe mode
    unlink(VaidyaSuspectFile().fileSystemRepresentation);
    gState.stage = 2;
    VaidyaSave();
    KitWriteFile(VaidyaSafeFile(), nil, 0644);
    KitStatus(@"trouble", [NSString stringWithFormat:@"%@: safe mode", VaidyaDay(KitNow())]);
    gActed = KitNow();
    KitLog(@"safe mode: %@", because);
    VaidyaRespring(@"safe mode");
    VaidyaWhenUp(12, ^{ VaidyaAlert(@"All tweaks are off", [NSString stringWithFormat:@"SpringBoard kept stopping. %@ Remove the tweak you suspect, then respring.", because], nil, nil); });
}

static void VaidyaDidNotHelp(void) {
    NSDictionary *suspect = [NSDictionary dictionaryWithContentsOfFile:VaidyaSuspectFile()];
    NSString *name = suspect[@"name"];
    if (!name) { VaidyaGoSafe(@"It is not clear which tweak it is."); return; }
    BOOL on = [gPick turnOn:suspect[@"libraries"] ?: @[]];
    KitLog(@"%@ was not the reason%@", name, on ? @": turned on again" : @"");
    VaidyaShow();
    VaidyaGoSafe([NSString stringWithFormat:@"%@ changed last, but turning it off did not help%@.", name, on ? @", so it will be on again after safe mode" : @""]);
}

static void VaidyaBreak(void) {
    VaidyaOneMoreStart();                                       // at once: the next SpringBoard is starting already
    double now = KitNow(), days = KitNumber(@"days", 3);
    VaidyaTweak *last = nil;
    for (VaidyaTweak *t in [gPick tweaks]) if (now - t.changed <= days * 86400) { last = t; break; }
    if (!last) { VaidyaGoSafe([NSString stringWithFormat:@"No tweak was changed in the last %.0f days, so it is not clear which one it is.", days]); return; }
    if (![gPick turnOff:last]) { VaidyaGoSafe([NSString stringWithFormat:@"%@ changed last but could not be turned off.", last.name]); return; }
    unlink(VaidyaSafeFile().fileSystemRepresentation);          // the other tweaks may load
    gActed = KitNow();
    KitWriteFile(VaidyaSuspectFile(), [NSPropertyListSerialization dataWithPropertyList:@{ @"name": last.name, @"libraries": last.libraries } format:NSPropertyListXMLFormat_v1_0 options:0 error:nil], 0600);
    KitLog(@"turned off %@ (%@), changed %@: %@", last.name, last.package.length ? last.package : @"loose file", VaidyaDay(last.changed), [last.libraries componentsJoinedByString:@", "]);
    KitStatus(@"trouble", [NSString stringWithFormat:@"%@: %@", VaidyaDay(now), last.name]);
    VaidyaSave();
    VaidyaShow();
    VaidyaRespring(@"without it");
    VaidyaWhenUp(12, ^{
        if (![[gPick turnedOff] containsObject:last.libraries[0]]) return;        // it did not help: another message says so
        VaidyaAlert([NSString stringWithFormat:@"%@ is off", last.name],
                    [NSString stringWithFormat:@"SpringBoard stopped several times in a row right after it started. Vaidya turned off the tweak that changed last (%@). Its settings are kept. You can turn it on again in Settings.", VaidyaDay(last.changed)],
                    @"Turn it back on", ^{
            [gPick turnOn:last.libraries];
            VaidyaNewStory();
            VaidyaShow();
            VaidyaRespring([last.name stringByAppendingString:@" is wanted back"]);
        });
    });
}

#pragma mark - how it ended

static BOOL VaidyaFresh(NSString *path, double since) {
    struct stat st;
    return stat(path.fileSystemRepresentation, &st) == 0 && (double)MAX(st.st_mtimespec.tv_sec, st.st_birthtimespec.tv_sec) >= since - 1;
}

// Is it about that process, not about the SpringBoard that came after it? (One without any process number is taken as it is.)
static BOOL VaidyaAbout(NSString *text, pid_t pid) {
    return [text rangeOfString:[NSString stringWithFormat:@"\"pid\"\\s*:\\s*%d\\b", pid] options:NSRegularExpressionSearch].location != NSNotFound
        || [text rangeOfString:@"\"pid\""].location == NSNotFound;
}

// A report about this run: a crash or a hang, or a memory report that names SpringBoard as the one that was killed.
static NSString *VaidyaReport(double since, pid_t pid) {
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:VaidyaReports() error:nil]) {
        BOOL crash = [name hasPrefix:@"SpringBoard-"];
        NSString *path = [VaidyaReports() stringByAppendingPathComponent:name];
        if ((!crash && ![name hasPrefix:@"JetsamEvent-"]) || !VaidyaFresh(path, since)) continue;
        @autoreleasepool {
            NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
            if (crash && (!text || VaidyaAbout(text, pid))) return @"a crash report";
            if (crash || !text) continue;
            NSRange line = [text rangeOfString:@"\n"];
            if (line.location == NSNotFound) continue;
            NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[[text substringFromIndex:line.location] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            NSArray *all = [d isKindOfClass:NSDictionary.class] ? d[@"processes"] : nil;
            for (NSDictionary *p in [all isKindOfClass:NSArray.class] ? all : @[]) {
                if (![p isKindOfClass:NSDictionary.class] || ![p[@"name"] isEqual:@"SpringBoard"] || !p[@"reason"]) continue;
                if (!p[@"pid"] || [p[@"pid"] isEqual:@(pid)]) return [NSString stringWithFormat:@"a memory report (%@)", p[@"reason"]];
            }
        }
    }
    return nil;
}

static void VaidyaJudge(VaidyaRun run, NSString *how) {
    KitLog(@"SpringBoard lived %.0f s%@: %@", run.ended - run.started, run.safe ? @" in safe mode" : @"", how);
    if (!KitBool(@"enabled", YES)) return;
    if (run.started < gActed) {
        if (run.end == VaidyaEndCrash) KitLog(@"it had started before something was done: does not count");
        return;
    }
    VaidyaOrder order = vaidya_ended(&gState, run, (int)KitNumber(@"most", 3));
    if (gState.bad) KitLog(@"bad starts in a row: %d", gState.bad);
    VaidyaSave();
    if (order == VaidyaTurnOff) VaidyaBreak();
    else if (order == VaidyaSafeMode) VaidyaDidNotHelp();
}

// The watchdog kills a SpringBoard that hangs, and leaves a report; someone who resprings by hand does not. A busy phone takes
// its time to write one: it is looked for four times in twenty seconds.
static void VaidyaAwaitReport(VaidyaRun run, pid_t pid, int looks) {
    KitAfter(5, ^{
        NSString *report = VaidyaReport(run.started, pid);
        if (!report && looks < 4) { VaidyaAwaitReport(run, pid, looks + 1); return; }
        VaidyaRun r = run;
        r.end = report ? VaidyaEndCrash : VaidyaEndUnknown;
        VaidyaJudge(r, report ? [@"it was killed, there is " stringByAppendingString:report] : @"it was stopped, no report");
    });
}

static void VaidyaEnded(uint32_t data) {
    gOver = YES;
    if (gStarted < gActed) VaidyaOneMoreStart();                // the next one is the first without the tweak
    VaidyaRun run = { gStarted, KitNow(), VaidyaEndUnknown, gSafe };
    int status = (int)(data & 0xffff), sig = WIFSIGNALED(status) ? WTERMSIG(status) : 0;
    BOOL memory = (data & NOTE_EXIT_MEMORY) != 0;
    switch (sig) {
        case SIGILL: case SIGTRAP: case SIGABRT: case SIGFPE: case SIGBUS: case SIGSEGV: case SIGSYS:
            run.end = VaidyaEndCrash;
            VaidyaJudge(run, [NSString stringWithFormat:@"it crashed (signal %d)", sig]);
            return;
        case SIGKILL: {
            if (memory) { run.end = VaidyaEndCrash; VaidyaJudge(run, @"it was killed for its memory"); return; }
            if (KitTestMode()) { run.end = VaidyaEndCrash; VaidyaJudge(run, @"it was killed (counts because of the test marker)"); return; }
            // after a good start it does not matter how it ended; judged late, it would wipe out what the next ones did
            if (run.ended - run.started >= VAIDYA_QUICK) VaidyaJudge(run, @"it was stopped"); else VaidyaAwaitReport(run, gPid, 1);
            return;
        }
        default: VaidyaJudge(run, sig ? [NSString stringWithFormat:@"it was stopped (signal %d)", sig] : [NSString stringWithFormat:@"it ended (%d)", WEXITSTATUS(status)]);
    }
}

static void VaidyaWatch(int looks) {
    double started = 0;
    pid_t pid = VaidyaFind(&started);
    if (pid <= 0 || pid == gPid) { KitAfter(looks < 200 ? 0.3 : 3, ^{ VaidyaWatch(looks + 1); }); return; }
    struct kevent ev;
    EV_SET(&ev, (uintptr_t)pid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT | NOTE_EXITSTATUS | NOTE_EXIT_DETAIL, 0, NULL);
    gPid = pid;
    gOver = NO;
    gStarted = started;
    gSafe = VaidyaThere(VaidyaSafeFile());
    if (kevent(gQueue, &ev, 1, NULL, 0, NULL) != 0) {
        if (errno != ESRCH) { KitLog(@"cannot watch SpringBoard: %s", strerror(errno)); KitStatus(@"state", @"Cannot watch"); }
        KitAfter(errno == ESRCH ? 0.3 : 30, ^{ gPid = 0; VaidyaWatch(0); });
        return;
    }
    KitLog(@"SpringBoard is %d%@", pid, gSafe ? @" (safe mode)" : @"");
    BOOL redo = gRedo && started < gActed;                     // it began a moment too early, with everything still loaded
    gRedo = NO;                                                // once: a clock that jumps must not make a loop
    if (redo) { VaidyaRespring(@"it had started just before"); return; }
    KitAfter(MAX(0, VAIDYA_QUICK - (KitNow() - started)) + 1, ^{
        if (gPid != pid || gStarted < gActed || !vaidya_lives(&gState, gStarted, KitNow(), gSafe)) return;
        KitLog(@"it is up for good");
        VaidyaNewStory();
    });
}

static void VaidyaServe(void) {
    KitLog(@"Vaidya %@ (pid %d)", KIT_NSVERSION, getpid());
    KitMemoryLimit(30);
    VaidyaLoad();
    gQueue = kqueue();
    dispatch_source_t events = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)gQueue, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(events, ^{
        struct kevent ev;
        struct timespec now = { 0, 0 };
        while (kevent(gQueue, NULL, 0, &ev, 1, &now) == 1) {
            if (ev.filter != EVFILT_PROC || (pid_t)ev.ident != gPid || !(ev.fflags & NOTE_EXIT)) continue;
            uint32_t data = (uint32_t)ev.data | (ev.fflags & NOTE_EXIT_DETAIL_MASK);
            VaidyaEnded(data);
            VaidyaWatch(0);                                    // the next one
        }
        (void)events;
    });
    dispatch_resume(events);
    KitListen(KIT_NOTE("prefs"), ^{ KitAfter(0.7, ^{ KitPrefsReload(); VaidyaShow(); }); });
    KitListen(KIT_NOTE("look"), ^{
        VaidyaShow();
        VaidyaTweak *t = [gPick tweaks].firstObject;
        KitStatus(@"newest", t ? [NSString stringWithFormat:@"%@ (%@)", t.name, VaidyaDay(t.changed)] : nil);
    });
    KitListen(KIT_NOTE("on"), ^{
        [gPick tidy];
        NSArray *off = [gPick turnedOff];
        if (!off.count || ![gPick turnOn:off]) { VaidyaShow(); return; }
        KitLog(@"turned on again: %@", [off componentsJoinedByString:@", "]);
        VaidyaNewStory();
        VaidyaShow();
        KitStatusFlush();
        VaidyaRespring(@"turned on in Settings");
    });
    KitListen(KIT_NOTE("alert"), ^{ if (KitTestMode()) VaidyaAlert(@"Test Tweak is off", @"This is a test of Vaidya's alert. Nothing was turned off.", @"Turn it back on", ^{ KitLog(@"test alert: wanted back"); }); });
    VaidyaShow();
    VaidyaWatch(0);
    CFRunLoopRun();
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        gPick = [[VaidyaPick alloc] initWithRoot:VaidyaRoot()];
        NSString *what = argc > 1 ? @(argv[1]) : @"serve";
        if ([what isEqualToString:@"serve"]) { VaidyaServe(); return 0; }
        if ([what isEqualToString:@"list"]) {
            for (VaidyaTweak *t in [gPick tweaks]) printf("%s  %-28s %-40s %s\n", VaidyaDay(t.changed).UTF8String, t.name.UTF8String, t.package.length ? t.package.UTF8String : "(loose file)", [t.libraries componentsJoinedByString:@" "].UTF8String);
            for (NSString *lib in [gPick turnedOff]) printf("off: %s\n", lib.UTF8String);
            return 0;
        }
        if (argc == 3 && ([what isEqualToString:@"off"] || [what isEqualToString:@"on"])) {
            VaidyaTweak *t = [VaidyaTweak new];
            t.libraries = @[ @(argv[2]) ];
            BOOL ok = [what isEqualToString:@"off"] ? [gPick turnOff:t] : [gPick turnOn:t.libraries];
            printf(ok ? "done, takes effect at the next respring\n" : "nothing changed\n");
            return ok ? 0 : 1;
        }
        fprintf(stderr, "vaidyad [list | off <library> | on <library>]\n");
        return 2;
    }
}
