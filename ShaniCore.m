/*  ShaniCore.m — the write allowance, the debug log, careful messaging, settings, the hook helper.  */

#import "Shani.h"
#import <stdatomic.h>
#import <errno.h>
#import <fcntl.h>
#import <os/lock.h>
#import <sys/resource.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

extern int proc_pid_rusage(int pid, int flavor, rusage_info_t *buffer);     // libproc; the iOS SDK has no header for it

static _Atomic(bool) gShaniDebugLog = true;
static _Atomic(long long) gShaniClockShift = 0;          // milliseconds; tests only

#pragma mark - the write allowance

/*  iOS keeps count of the file pages a process dirties, and files a report on SpringBoard (with
    everything loaded into it) at 1 GB in 24 hours of being awake. It counts whole memory pages:
    one more line in a file can cost 16 KB on an iPhone, and a file written anew costs all of it
    again. Shani 1.0.0 wrote its whole state file and an app's whole log for every notification:
    about 200 KB each time on the phone it was made for, and 120 times over after every respring.

    So everything Shani writes is counted here, in whole pages, against an allowance:
    kShaniBudgetRate bytes an hour, saved up to kShaniBudgetCap. A write that does not fit waits
    in memory until it does (ShaniDisk.m, the debug log below). The few that may not wait
    (Settings is showing the log, a test asks, 256 KB of log lines are waiting) are made at once
    and paid back afterwards. Without those that is 4 MB + 2 MB an hour at the very most, 52 MB
    a day, however many notifications come and however often SpringBoard restarts.            */

#define kShaniBudgetCap   (4.0 * 1024 * 1024)
#define kShaniBudgetStart (1.0 * 1024 * 1024)                           // what a fresh SpringBoard starts with
#define kShaniBudgetRate  (2.0 * 1024 * 1024 / 3600.0)                  // bytes a second

typedef struct { unsigned long long writes, bytes, cost, asked; } ShaniTally;
static os_unfair_lock gBudgetLock = OS_UNFAIR_LOCK_INIT;
static double gBudgetLeft = kShaniBudgetStart;
static double gBudgetAt;                                  // when it was last topped up
static ShaniTally gTally[ShaniWriteKindCount];

// Awake time: the clock the kernel's own count runs on.
double ShaniUptime(void) {
    return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

NSUInteger ShaniPageCost(NSUInteger bytes) {
    if (bytes == 0) return 0;
    NSUInteger page = (NSUInteger)getpagesize();
    return ((bytes + page - 1) / page) * page;
}

// Measured with tools/iocost.c: one line added to a file is charged the whole page it lands in,
// and a write that runs over into the next pages is charged those as well.
NSUInteger ShaniAppendCost(unsigned long long fileSize, NSUInteger bytes) {
    if (bytes == 0) return 0;
    unsigned long long page = (unsigned long long)getpagesize();
    return (NSUInteger)(((fileSize + bytes - 1) / page - fileSize / page + 1) * page);
}

static void ShaniBudgetTopUpLocked(void) {
    double now = ShaniUptime();
    if (gBudgetAt > 0 && now > gBudgetAt) gBudgetLeft = MIN(kShaniBudgetCap, gBudgetLeft + (now - gBudgetAt) * kShaniBudgetRate);
    gBudgetAt = now;
}

double ShaniBudgetWait(NSUInteger cost) {
    os_unfair_lock_lock(&gBudgetLock);
    ShaniBudgetTopUpLocked();
    double need = MIN((double)cost, kShaniBudgetCap);     // more than the whole allowance goes when the allowance is full
    double wait = gBudgetLeft >= need ? 0 : (need - gBudgetLeft) / kShaniBudgetRate;
    os_unfair_lock_unlock(&gBudgetLock);
    return wait;
}

void ShaniBudgetSpend(ShaniWriteKind kind, NSUInteger bytes, NSUInteger cost) {
    if (kind < 0 || kind >= ShaniWriteKindCount) return;
    os_unfair_lock_lock(&gBudgetLock);
    ShaniBudgetTopUpLocked();
    gBudgetLeft = MAX(gBudgetLeft - (double)cost, -kShaniBudgetCap);
    gTally[kind].writes++;
    gTally[kind].bytes += bytes;
    gTally[kind].cost += cost;
    os_unfair_lock_unlock(&gBudgetLock);
}

void ShaniBudgetAsked(ShaniWriteKind kind) {
    if (kind < 0 || kind >= ShaniWriteKindCount) return;
    os_unfair_lock_lock(&gBudgetLock);
    gTally[kind].asked++;
    os_unfair_lock_unlock(&gBudgetLock);
}

void ShaniBudgetDebugSet(double bytesLeft) {
    os_unfair_lock_lock(&gBudgetLock);
    gBudgetLeft = MAX(-kShaniBudgetCap, MIN(kShaniBudgetCap, bytesLeft));
    gBudgetAt = ShaniUptime();
    os_unfair_lock_unlock(&gBudgetLock);
}

// One line a test can take apart. For each kind of file: writes/bytes/bytes charged in whole pages.
// Then how often 1.0.0 would have written a whole log file and the whole state file, the allowance
// left, and the kernel's own count for the whole process (SpringBoard and every tweak in it) since
// it started.
NSString *ShaniBudgetReport(void) {
    static const char *const names[ShaniWriteKindCount] = { "lines", "compact", "state", "debuglog", "guard" };
    ShaniTally t[ShaniWriteKindCount];
    os_unfair_lock_lock(&gBudgetLock);
    ShaniBudgetTopUpLocked();
    memcpy(t, gTally, sizeof(t));
    double left = gBudgetLeft;
    os_unfair_lock_unlock(&gBudgetLock);
    NSMutableString *out = [NSMutableString string];
    unsigned long long bytes = 0, cost = 0;
    for (int i = 0; i < ShaniWriteKindCount; i++) {
        [out appendFormat:@"%s=%llu/%llu/%llu ", names[i], t[i].writes, t[i].bytes, t[i].cost];
        bytes += t[i].bytes;
        cost += t[i].cost;
    }
    [out appendFormat:@"total=%llu/%llu asked=lines:%llu,state:%llu left=%.0f page=%d", bytes, cost,
     t[ShaniWriteNoteLines].asked, t[ShaniWriteState].asked, left, getpagesize()];
    struct rusage_info_v4 ri;
    memset(&ri, 0, sizeof(ri));
    if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&ri) == 0) {
        [out appendFormat:@" kernel_logical=%llu kernel_disk=%llu", (unsigned long long)ri.ri_logical_writes, (unsigned long long)ri.ri_diskio_byteswritten];
    }
    return out;
}

#pragma mark - log

/*  The debug log: what Shani did, to which app. Never notification text.

    Lines wait in memory and go into the file together: when ShaniLogFlush is called (the start,
    every test command, Settings showing a Shani page), when 16 KB are waiting, when a line
    reports an exception, or five minutes after the first waiting line. If the allowance is
    used up they wait longer, and beyond 64 KB the oldest are left out (the log then says how
    many).                                                                                    */

static const double kShaniLogWait = 300.0;
static const NSUInteger kShaniLogEnough = 16 * 1024;
static const NSUInteger kShaniLogMost = 64 * 1024;
static const off_t kShaniLogFileMost = 384 * 1024;

static NSString *gLogPath;                                // everything here: log queue only
static NSMutableData *gLogPending;
static NSUInteger gLogDropped;
static unsigned long long gLogSize;                       // of the file, as last seen
static dispatch_source_t gLogTimer;
static BOOL gLogArmed;
static int gLogFD = -1;

static dispatch_queue_t ShaniLogQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.adarsh.shani.log", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static void ShaniLogWrite(BOOL now);

static void ShaniLogArm(double delay) {
    if (gLogArmed) return;                                // the first waiting line set the time
    if (!gLogTimer) {
        gLogTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, ShaniLogQueue());
        if (!gLogTimer) return;
        dispatch_source_set_event_handler(gLogTimer, ^{ gLogArmed = NO; ShaniLogWrite(NO); });
        dispatch_source_set_timer(gLogTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        dispatch_resume(gLogTimer);
    }
    dispatch_source_set_timer(gLogTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER,
                              (uint64_t)(MAX(0.2, delay * 0.1) * NSEC_PER_SEC));
    gLogArmed = YES;
}

static void ShaniLogDisarm(void) {
    if (!gLogArmed || !gLogTimer) return;
    dispatch_source_set_timer(gLogTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    gLogArmed = NO;
}

static BOOL ShaniLogWriteAll(int fd, const void *bytes, size_t length) {
    const char *p = bytes;
    while (length > 0) {
        ssize_t n = write(fd, p, length);
        if (n < 0) { if (errno == EINTR) continue; return NO; }
        p += n;
        length -= (size_t)n;
    }
    return YES;
}

static void ShaniLogWrite(BOOL now) {
    if (gLogPending.length == 0 || !gLogPath) return;
    if (!now) {
        double wait = ShaniBudgetWait(ShaniAppendCost(gLogSize, gLogPending.length));
        if (wait > 0) {
            if (gLogPending.length > kShaniLogMost) {     // leave out the older half, from a line's start
                const char *b = gLogPending.bytes;
                NSUInteger from = gLogPending.length / 2;
                const char *nl = memchr(b + from, '\n', gLogPending.length - from);
                if (nl) from = (NSUInteger)(nl - b) + 1;
                for (NSUInteger i = 0; i < from; i++) if (b[i] == '\n') gLogDropped++;
                [gLogPending replaceBytesInRange:NSMakeRange(0, from) withBytes:NULL length:0];
            }
            ShaniLogArm(MIN(wait + 1.0, 600.0));
            return;
        }
    }
    const char *path = gLogPath.fileSystemRepresentation;
    struct stat there, mine;
    // the file was removed, or the other process (SpringBoard / Settings) made it shorter: open the one that is there
    if (gLogFD >= 0 && (stat(path, &there) != 0 || fstat(gLogFD, &mine) != 0 || there.st_ino != mine.st_ino || there.st_dev != mine.st_dev)) {
        close(gLogFD);
        gLogFD = -1;
    }
    if (gLogFD < 0) gLogFD = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
#if !TARGET_OS_SIMULATOR
    if (gLogFD >= 0 && fstat(gLogFD, &mine) == 0 && mine.st_size > kShaniLogFileMost) {   // keep it small: drop the older half
        NSData *all = [NSData dataWithContentsOfFile:gLogPath];
        NSUInteger from = all.length / 2;
        const char *b = all.bytes;
        const char *nl = all.length ? memchr(b + from, '\n', all.length - from) : NULL;
        if (nl) from = (NSUInteger)(nl - b) + 1;
        NSData *tail = all.length ? [all subdataWithRange:NSMakeRange(from, all.length - from)] : nil;
        if (tail && [tail writeToFile:gLogPath atomically:YES]) {
            ShaniBudgetSpend(ShaniWriteDebugLog, tail.length, ShaniPageCost(tail.length));
            close(gLogFD);
            gLogFD = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
        }
    }
#endif
    if (gLogFD >= 0) {
        NSMutableData *out = gLogPending;
        if (gLogDropped) {
            NSString *note = [NSString stringWithFormat:@"                    (%lu older line(s) left out: Shani's write allowance was used up)\n", (unsigned long)gLogDropped];
            out = [[note dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
            [out appendData:gLogPending];
        }
        gLogSize = fstat(gLogFD, &mine) == 0 ? (unsigned long long)mine.st_size : 0;
        if (ShaniLogWriteAll(gLogFD, out.bytes, out.length)) {
            ShaniBudgetSpend(ShaniWriteDebugLog, out.length, ShaniAppendCost(gLogSize, out.length));
            gLogSize += out.length;
        }
    }
    gLogPending = nil;                                    // written, or there is nowhere to write: either way it does not pile up
    gLogDropped = 0;
    ShaniLogDisarm();
}

void ShaniLogFlush(void) {
    dispatch_sync(ShaniLogQueue(), ^{ ShaniLogWrite(YES); });
}

// Never notification text: only what Shani did, to which app.
void ShaniLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!atomic_load(&gShaniDebugLog)) return;

    NSDate *now = [NSDate date];
    BOOL atOnce = [msg rangeOfString:@"threw"].location != NSNotFound;      // an exception: in the file before anything else happens
    dispatch_async(ShaniLogQueue(), ^{
        static NSDateFormatter *df;
        static NSString *who;
        if (!df) {
            df = [NSDateFormatter new];
            df.dateFormat = @"MM-dd HH:mm:ss.SSS";
            gLogPath = [ShaniLogDir() stringByAppendingPathComponent:@"Shani.log"];
            // ShaniPrefs.dylib writes to the same file from the Settings app
            who = [[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.Preferences"] ? @"[Settings] " : @"";
        }
        NSString *line = [NSString stringWithFormat:@"%@  %@%@\n", [df stringFromDate:now], who, msg.length > 1400 ? [msg substringToIndex:1400] : msg];
        NSData *bytes = [line dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
        if (!bytes.length) return;
        if (!gLogPending) gLogPending = [NSMutableData data];
        [gLogPending appendData:bytes];
        if (atOnce) ShaniLogWrite(YES);
        else if (gLogPending.length >= kShaniLogEnough) ShaniLogWrite(NO);
        else ShaniLogArm(kShaniLogWait);
    });
}

void ShaniAfter(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

double ShaniNow(void) {
    return [[NSDate date] timeIntervalSince1970] + (double)atomic_load(&gShaniClockShift) / 1000.0;
}

void ShaniDebugShiftClock(double seconds) {
    atomic_fetch_add(&gShaniClockShift, (long long)(seconds * 1000.0));
}

#pragma mark - careful messaging

static const char *ShaniBareType(const char *t) {          // skip const / in / out / oneway…
    while (t && *t && strchr("rnNoORV", *t)) t++;
    return t;
}

// The method exists, takes `args` arguments and returns one of the types in `returns`
// (Objective-C type codes: v void, @ object, B BOOL, q long long…).
BOOL ShaniShape(id target, SEL sel, const char *returns, NSUInteger args) {
    if (!target || !sel) return NO;
    @try {
        if (![target respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != args + 2) return NO;
        const char *r = ShaniBareType(sig.methodReturnType);
        return r && *r && strchr(returns, *r) != NULL;
    } @catch (__unused id e) {}
    return NO;
}

BOOL ShaniArgIs(id target, SEL sel, NSUInteger index, const char *types) {
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments <= index) return NO;
        const char *t = ShaniBareType([sig getArgumentTypeAtIndex:index]);
        return t && *t && strchr(types, *t) != NULL;
    } @catch (__unused id e) {}
    return NO;
}

// Return types that come back in a register, so the result can simply be ignored.
static const char *const kShaniPlainReturns = "v@#BcCqQiIlLsSfd";

id ShaniMsg(id target, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, "@#", 0)) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(target, s); } @catch (__unused id e) {}
    return nil;
}

id ShaniMsgObj(id target, NSString *selName, id arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, "@#", 1) || !ShaniArgIs(target, s, 2, "@#")) return nil;
    @try { return ((id (*)(id, SEL, id))objc_msgSend)(target, s, arg); } @catch (NSException *e) { ShaniLog(@"%@ threw %@", selName, e.reason); }
    return nil;
}

NSString *ShaniStr(id target, NSString *selName) {
    id v = ShaniMsg(target, selName);
    return [v isKindOfClass:NSString.class] ? v : nil;
}

BOOL ShaniBoolMsg(id target, NSString *selName, BOOL fallback) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, "Bc", 0)) return fallback;
    @try { return ((BOOL (*)(id, SEL))objc_msgSend)(target, s); } @catch (__unused id e) {}
    return fallback;
}

long long ShaniIntMsg(id target, NSString *selName, long long fallback) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, "qQiIlLsSBc", 0)) return fallback;
    @try {
        const char *r = ShaniBareType([target methodSignatureForSelector:s].methodReturnType);
        switch (*r) {
            case 'q': case 'Q': return ((long long (*)(id, SEL))objc_msgSend)(target, s);
            case 'i': case 'I': case 'l': case 'L': return ((int (*)(id, SEL))objc_msgSend)(target, s);
            case 's': case 'S': return ((short (*)(id, SEL))objc_msgSend)(target, s);
            default: return ((BOOL (*)(id, SEL))objc_msgSend)(target, s) ? 1 : 0;
        }
    } @catch (__unused id e) {}
    return fallback;
}

BOOL ShaniSend(id target, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, kShaniPlainReturns, 0)) return NO;
    @try { ((void (*)(id, SEL))objc_msgSend)(target, s); return YES; } @catch (NSException *e) { ShaniLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL ShaniSendBool(id target, NSString *selName, BOOL arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, kShaniPlainReturns, 1) || !ShaniArgIs(target, s, 2, "Bc")) return NO;
    @try { ((void (*)(id, SEL, BOOL))objc_msgSend)(target, s, arg); return YES; } @catch (NSException *e) { ShaniLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL ShaniSendInt(id target, NSString *selName, long long arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, kShaniPlainReturns, 1) || !ShaniArgIs(target, s, 2, "qQiIlL")) return NO;
    @try {
        const char *t = ShaniBareType([[target methodSignatureForSelector:s] getArgumentTypeAtIndex:2]);
        if (*t == 'q' || *t == 'Q') ((void (*)(id, SEL, long long))objc_msgSend)(target, s, arg);
        else ((void (*)(id, SEL, int))objc_msgSend)(target, s, (int)arg);
        return YES;
    } @catch (NSException *e) { ShaniLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL ShaniSendObj(id target, NSString *selName, id arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ShaniShape(target, s, kShaniPlainReturns, 1) || !ShaniArgIs(target, s, 2, "@#")) return NO;
    @try { ((void (*)(id, SEL, id))objc_msgSend)(target, s, arg); return YES; } @catch (NSException *e) { ShaniLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

// An instance method replaced with the Objective-C runtime alone: the same few calls a hooking
// library makes for a message hook. Doing it here means the simulator build is the same code,
// and the library links nothing but iOS's own libraries.
BOOL ShaniHook(NSString *className, NSString *selName, IMP replacement, IMP *original) {
    Class c = NSClassFromString(className);
    SEL s = NSSelectorFromString(selName);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) {
        ShaniLog(@"hook skipped: -[%@ %@] not found", className, selName);
        return NO;
    }
    *original = method_getImplementation(m);
    // an inherited method gets an override on this class; its own method gets the new code
    if (!class_addMethod(c, s, replacement, method_getTypeEncoding(m))) {
        Method own = class_getInstanceMethod(c, s);
        *original = method_setImplementation(own, replacement);
    }
    return YES;
}

#pragma mark - settings

@implementation ShaniSettings {
    NSDictionary *_p;
}

+ (instancetype)shared {
    static ShaniSettings *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [ShaniSettings new]; s->_p = @{}; });
    return s;
}

// The hooks may run off the main thread: every read takes the dictionary as it is at that moment.
- (NSDictionary *)_now { @synchronized (self) { return _p; } }
- (BOOL)_b:(NSString *)k def:(BOOL)d { id v = [self _now][k]; return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : d; }
- (double)_d:(NSString *)k def:(double)d { id v = [self _now][k]; return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : d; }

- (void)reload {
    CFStringRef dom = (__bridge CFStringRef)SHANI_DOMAIN;
    CFPreferencesAppSynchronize(dom);
    NSDictionary *d = nil;
    CFArrayRef keys = CFPreferencesCopyKeyList(dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (keys) {
        d = CFBridgingRelease(CFPreferencesCopyMultiple(keys, dom, kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
        CFRelease(keys);
    }
    @synchronized (self) { _p = [d isKindOfClass:NSDictionary.class] ? d : @{}; }
    atomic_store(&gShaniDebugLog, (bool)self.debugLog);
}

- (void)setObject:(id)value forKey:(NSString *)key {
    if (key.length == 0) return;
    CFStringRef dom = (__bridge CFStringRef)SHANI_DOMAIN;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, dom);
    CFPreferencesAppSynchronize(dom);
    @synchronized (self) {
        NSMutableDictionary *m = [_p mutableCopy] ?: [NSMutableDictionary dictionary];
        if (value) m[key] = value; else [m removeObjectForKey:key];
        _p = m;
    }
    atomic_store(&gShaniDebugLog, (bool)self.debugLog);
}

- (BOOL)enabled            { return [self _b:@"enabled" def:YES]; }
- (BOOL)swipeButton        { return [self _b:@"swipeButton" def:YES]; }
- (BOOL)longPressButton    { return [self _b:@"longPressButton" def:YES]; }
- (BOOL)clearOnTap         { return [self _b:@"clearOnTap" def:YES]; }
- (BOOL)toast              { return [self _b:@"toast" def:YES]; }
- (BOOL)haptic             { return [self _b:@"haptic" def:YES]; }
- (BOOL)debugLog           { return [self _b:@"debugLog" def:YES]; }

// "Custom" (a number of minutes typed in) wins over the list when it is a sensible number.
- (NSInteger)minutes {
    id custom = [self _now][@"customMinutes"];
    double c = [custom respondsToSelector:@selector(doubleValue)] ? [custom doubleValue] : 0;
    if (c >= 1 && c <= 7 * 1440) return (NSInteger)c;
    double m = [self _d:@"minutes" def:60];
    return (m >= 1 && m <= 7 * 1440) ? (NSInteger)m : 60;
}

- (ShaniMode)mode {
    return ((NSInteger)[self _d:@"mode" def:0] == 1) ? ShaniModeOncePerTap : ShaniModeEveryTime;
}

- (ShaniReleaseStyle)releaseStyle {
    NSInteger v = (NSInteger)[self _d:@"release" def:0];
    return (v >= 0 && v <= 3) ? (ShaniReleaseStyle)v : ShaniReleaseOneAlert;
}

- (NSInteger)logLimit {
    NSInteger v = (NSInteger)[self _d:@"logLimit" def:300];
    return MAX(20, MIN(5000, v));
}

- (NSArray<NSString *> *)apps {
    return ShaniCleanList([self _now][@"apps"]);
}

- (void)setApps:(NSArray<NSString *> *)apps {
    [self setObject:ShaniCleanList(apps) forKey:@"apps"];
}

@end
