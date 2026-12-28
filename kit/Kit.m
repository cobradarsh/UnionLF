/*  Kit.m — files, log, settings and safe calls. See Kit.h.                                                    */

#import "Kit.h"
#import <TargetConditionals.h>
#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <limits.h>
#import <notify.h>
#import <sys/stat.h>
#import <unistd.h>

#if TARGET_OS_SIMULATOR || TARGET_OS_OSX
#define KIT_TESTS 1
#else
#define KIT_TESTS 0
#endif

#pragma mark - places

extern int proc_pidpath(int pid, void *buffer, uint32_t size);

static NSString *KitRootIn(const char *path) {
    const char *folder = path ? strstr(path, "/.jbroot-") : NULL, *end = folder ? strchr(folder + 1, '/') : NULL;
    return end ? [[NSString alloc] initWithBytes:path length:(NSUInteger)(end - path) encoding:NSUTF8StringEncoding] : nil;
}

NSString *KitRoot(void) {
    static NSString *root;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Dl_info me;
        if (dladdr(&once, &me)) root = KitRootIn(me.dli_fname);
        char path[4 * PATH_MAX] = "";
        if (!root && proc_pidpath(getpid(), path, sizeof path) > 0) root = KitRootIn(path);
        if (!root) root = @"";
    });
    return root;
}

NSString *KitPath(NSString *inside) { return [KitRoot() stringByAppendingString:inside]; }

NSString *KitTestDir(void) {
#if KIT_TESTS
    const char *env = getenv("SAPTA_DIR");
    if (env && env[0]) return @(env);
#endif
    return nil;
}

// root makes a folder that the user's own processes (SpringBoard, Settings) write to as well
static void KitMakeFolder(NSString *path) {
    const char *p = path.fileSystemRepresentation;
    if (access(p, F_OK) == 0) return;
    [[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    if (geteuid() == 0) (void)chown(p, 501, 501);
    chmod(p, 0700);
}

NSString *KitDataDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *test = KitTestDir();
        dir = test ? [test stringByAppendingPathComponent:KIT_NSNAME] : KitPath([@"/var/mobile/Library/" stringByAppendingString:KIT_NSNAME]);
        KitMakeFolder(dir);
    });
    return dir;
}

NSString *KitDataFile(NSString *name) { return [KitDataDir() stringByAppendingPathComponent:name]; }

NSString *KitLogDir(void) { return KitTestDir() ?: @"/var/mobile/Library/Logs"; }

NSString *KitLogFile(void) { return [KitLogDir() stringByAppendingPathComponent:[KIT_NSNAME stringByAppendingString:@".log"]]; }

BOOL KitWriteFile(NSString *path, NSData *data, mode_t mode) {
    NSString *temp = [path stringByAppendingFormat:@".%d.tmp", getpid()];
    const char *t = temp.fileSystemRepresentation, *p = path.fileSystemRepresentation;
    int fd = open(t, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600);
    if (fd < 0) return NO;
    BOOL ok = YES;
    const char *bytes = data.bytes;
    size_t left = data.length;
    while (left > 0) {
        ssize_t n = write(fd, bytes, left);
        if (n <= 0) { ok = NO; break; }
        bytes += n;
        left -= (size_t)n;
    }
    fchmod(fd, mode);
    if (geteuid() == 0) (void)fchown(fd, 501, 501);
    close(fd);
    if (ok && rename(t, p) == 0) return YES;
    unlink(t);
    return NO;
}

#pragma mark - small things

void KitAfter(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0, seconds) * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

void KitListen(const char *name, dispatch_block_t block) {
    int token = 0;
    NSString *said = @(name);
    notify_register_dispatch(name, &token, dispatch_get_main_queue(), ^(__unused int t) {
        @try { block(); } @catch (NSException *e) { KitLog(@"%@ handler threw %@", said, e.reason); }
    });
}

NSString *KitWhole(NSString *text) {                           // apps cut emoji in half
    NSMutableString *fixed = nil;
    for (NSUInteger i = 0, n = text.length; i < n; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < 0xD800 || c > 0xDFFF) continue;
        if (c < 0xDC00 && i + 1 < n && ([text characterAtIndex:i + 1] & 0xFC00) == 0xDC00) { i++; continue; }      // both halves
        if (!fixed) fixed = [text mutableCopy];
        [fixed replaceCharactersInRange:NSMakeRange(i, 1) withString:@"\uFFFD"];
    }
    return fixed ?: text;
}

double KitNow(void) { return [NSDate date].timeIntervalSince1970; }

NSString *KitClock(double when) {
    static NSDateFormatter *df;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ df = [NSDateFormatter new]; df.dateFormat = @"HH:mm"; });
    @synchronized (df) { return [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:when]]; }
}

BOOL KitNoteIsNew(double when, double started, double now) { return when >= started || (now - started >= 5 && now - when <= 120); }

// Seen before: the same text with about the same date. An app that says the same thing every day has a new date each time.
BOOL KitNoteSeen(NSMutableDictionary<NSString *, NSNumber *> *seen, NSString *key, double when) {
    NSNumber *was = seen[key];
    if (was && fabs(when - was.doubleValue) < 600) return YES;
    seen[key] = @(when);
    if (seen.count > 1500) {
        for (NSString *k in seen.allKeys) if (when - seen[k].doubleValue > 86400) [seen removeObjectForKey:k];
        if (seen.count > 1500) { [seen removeAllObjects]; seen[key] = @(when); }
    }
    return NO;
}

void KitMemoryLimit(int megabytes) {
#if KIT_TESTS
    (void)megabytes;
#else
    int (*control)(uint32_t, int32_t, uint32_t, void *, size_t) = dlsym(RTLD_DEFAULT, "memorystatus_control");
    if (!control || control(6 /* MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT */, getpid(), (uint32_t)megabytes, NULL, 0) != 0) KitLog(@"the memory limit stays as it is (%s)", strerror(errno));
#endif
}

#pragma mark - the log

static dispatch_queue_t KitLogQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.adarsh." KIT_STR(KIT_ID) ".log", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static NSMutableString *gPending;       // on the log queue only
static BOOL gArmed;

static void KitLogWriteLocked(void) {
    gArmed = NO;
    if (gPending.length == 0) return;
    NSData *bytes = [KitWhole(gPending) dataUsingEncoding:NSUTF8StringEncoding];
    [gPending setString:@""];
    const char *path = KitLogFile().fileSystemRepresentation;
    struct stat st;
    BOOL fresh = stat(path, &st) == 0 && st.st_size > 64 * 1024;
    int fd = open(path, O_WRONLY | O_CREAT | O_NOFOLLOW | (fresh ? O_TRUNC : O_APPEND), 0644);
    if (fd < 0) return;
    (void)write(fd, bytes.bytes, bytes.length);
    if (geteuid() == 0) (void)fchown(fd, 501, 501);
    close(fd);
}

void KitLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *text = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    static NSDateFormatter *df;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    });
    NSString *line;
    @synchronized (df) { line = [NSString stringWithFormat:@"%@ %@\n", [df stringFromDate:[NSDate date]], text]; }
    dispatch_async(KitLogQueue(), ^{
        if (!gPending) gPending = [NSMutableString string];
        if (gPending.length < 256 * 1024) [gPending appendString:line];
        if (gArmed) return;
        gArmed = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), KitLogQueue(), ^{ KitLogWriteLocked(); });
    });
}

void KitLogFlush(void) { dispatch_sync(KitLogQueue(), ^{ KitLogWriteLocked(); }); }

#pragma mark - settings

static NSDictionary *gPrefs;

static NSDictionary *KitPrefsRead(void) {
    NSString *file = [NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist", KIT_DOMAIN];
    NSString *test = KitTestDir();
    if (test) return [NSDictionary dictionaryWithContentsOfFile:[test stringByAppendingPathComponent:file.lastPathComponent]] ?: @{};
    // What cfprefsd holds is newer than the file. As root, ask for the user's.
    CFStringRef user = geteuid() == 0 ? CFSTR("mobile") : kCFPreferencesCurrentUser;
    CFStringRef domain = (__bridge CFStringRef)KIT_DOMAIN;
    CFPreferencesSynchronize(domain, user, kCFPreferencesAnyHost);
    NSArray *keys = CFBridgingRelease(CFPreferencesCopyKeyList(domain, user, kCFPreferencesAnyHost));
    NSDictionary *held = keys.count ? CFBridgingRelease(CFPreferencesCopyMultiple((__bridge CFArrayRef)keys, domain, user, kCFPreferencesAnyHost)) : nil;
    if ([held isKindOfClass:NSDictionary.class] && held.count) return held;
    return [NSDictionary dictionaryWithContentsOfFile:KitPath(file)] ?: @{};
}

void KitPrefsReload(void) {
    @synchronized (KIT_DOMAIN) { gPrefs = nil; }
}

id KitPref(NSString *key) {
    @synchronized (KIT_DOMAIN) {
        if (!gPrefs) gPrefs = KitPrefsRead();
        return gPrefs[key];
    }
}

BOOL KitBool(NSString *key, BOOL fallback) {
    id v = KitPref(key);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : fallback;
}

double KitNumber(NSString *key, double fallback) {
    id v = KitPref(key);
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : fallback;
}

NSSet<NSString *> *KitHiddenApps(void) {
    static NSSet<NSString *> *held;
    static double read;
    @synchronized (KIT_DOMAIN) {
        if (held && KitNow() - read < 60) return held;
        NSMutableSet<NSString *> *hidden = [NSMutableSet set];
        CFStringRef dom = CFSTR("com.adarsh.sporex");
        CFPreferencesAppSynchronize(dom);
        id on = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("Enabled"), dom));
        id list = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("HiddenApps"), dom));
        if (!list) {
            NSDictionary *file = [NSDictionary dictionaryWithContentsOfFile:KitTestDir() ? [KitTestDir() stringByAppendingPathComponent:@"com.adarsh.sporex.plist"]
                                                                                         : KitPath(@"/var/mobile/Library/Preferences/com.adarsh.sporex.plist")];
            on = file[@"Enabled"];
            list = file[@"HiddenApps"];
        }
        if (!([on respondsToSelector:@selector(boolValue)] && ![on boolValue])) {
            if ([list isKindOfClass:NSArray.class]) {
                for (id bid in (NSArray *)list) if ([bid isKindOfClass:NSString.class]) [hidden addObject:bid];
            } else if ([list isKindOfClass:NSDictionary.class]) {
                [(NSDictionary *)list enumerateKeysAndObjectsUsingBlock:^(id key, id value, __unused BOOL *stop) {
                    if ([key isKindOfClass:NSString.class] && (![value respondsToSelector:@selector(boolValue)] || [value boolValue])) [hidden addObject:key];
                }];
            }
        }
        held = hidden;
        read = KitNow();
        return held;
    }
}

#pragma mark - the status the Settings page shows

static NSMutableDictionary *gStatus;
static BOOL gStatusArmed;

static void KitStatusWrite(void) {
    NSDictionary *now;
    @synchronized (KIT_NSNAME) {
        gStatusArmed = NO;
        now = [gStatus copy];
    }
    if (!now) return;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:now format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    if (data && KitWriteFile(KitDataFile(@"status.plist"), data, 0600)) notify_post(KIT_NOTE("status"));
}

void KitStatus(NSString *key, id value) {
    @synchronized (KIT_NSNAME) {
        if (!gStatus) gStatus = [NSMutableDictionary dictionaryWithContentsOfFile:KitDataFile(@"status.plist")] ?: [NSMutableDictionary dictionary];
        if (value ? [gStatus[key] isEqual:value] : !gStatus[key]) return;
        gStatus[key] = value;
        if (gStatusArmed) return;
        gStatusArmed = YES;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ KitStatusWrite(); });
}

void KitStatusFlush(void) { KitStatusWrite(); }

#pragma mark - the start-up guard

static NSString *KitBootFile(void) { return [KitLogDir() stringByAppendingPathComponent:[KIT_NSNAME stringByAppendingString:@".boot"]]; }

static NSInteger KitBootCount(void) { return MAX(0, [NSString stringWithContentsOfFile:KitBootFile() encoding:NSUTF8StringEncoding error:nil].integerValue); }

void KitBootTry(void) { KitWriteFile(KitBootFile(), [[NSString stringWithFormat:@"%ld\n", (long)KitBootCount() + 1] dataUsingEncoding:NSUTF8StringEncoding], 0644); }

KitBoot KitBootStart(void) {
#if KIT_TESTS
    if (getenv("SAPTA_NO_GUARD")) return KitBootNow;
#endif
    NSInteger n = KitBootCount();
    if (n >= 3) return n < 6 ? KitBootLate : KitBootNever;
    KitBootTry();
    return KitBootNow;
}

void KitBootGood(void) { unlink(KitBootFile().fileSystemRepresentation); }

#pragma mark - test commands

BOOL KitTestMode(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        on = access([KitLogDir() stringByAppendingPathComponent:@KIT_STR(KIT_ID) "_test"].fileSystemRepresentation, F_OK) == 0;
    });
    return on;
}

static void KitRunLines(NSMutableArray<NSString *> *lines, double (^handler)(NSArray<NSString *> *, NSString *), dispatch_block_t done) {
    if (lines.count == 0) { done(); return; }
    NSString *line = [lines[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [lines removeObjectAtIndex:0];
    double wait = 0;
    if (line.length) {
        NSArray<NSString *> *words = [[line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
                                      filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
        if ([words[0] isEqualToString:@"wait"]) wait = words.count > 1 ? MIN(600, words[1].doubleValue) : 1;
        else if ([words[0] isEqualToString:@"mark"]) { KitLog(@"mark: %@", words.count > 1 ? words[1] : @""); KitLogFlush(); }
        else @try { wait = handler(words, line); } @catch (NSException *e) { KitLog(@"command %@ threw %@", words[0], e.reason); }
    }
    KitAfter(wait, ^{ KitRunLines(lines, handler, done); });
}

static void KitCommandsTick(double (^handler)(NSArray<NSString *> *, NSString *)) {
    NSString *file = [KitLogDir() stringByAppendingPathComponent:@KIT_STR(KIT_ID) "_cmd.txt"];
    NSString *text = access(file.fileSystemRepresentation, F_OK) == 0 ? [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil] : nil;
    if (!text) { KitAfter(0.5, ^{ KitCommandsTick(handler); }); return; }
    unlink(file.fileSystemRepresentation);
    if ([text hasPrefix:@"end"]) { KitLog(@"test commands off"); return; }     // no more looking until the next start
    KitRunLines([[text componentsSeparatedByString:@"\n"] mutableCopy], handler, ^{ KitCommandsTick(handler); });
}

void KitCommands(double (^handler)(NSArray<NSString *> *, NSString *)) {
    if (!KitTestMode()) return;
    KitLog(@"test commands on");
    KitAfter(0.5, ^{ KitCommandsTick(handler); });
}

#pragma mark - safe calls

static const char *KitBareType(const char *t) {                // skip const / in / out / oneway…
    while (t && *t && strchr("rnNoORV", *t)) t++;
    return t;
}

BOOL KitShape(id target, SEL sel, const char *returns, NSUInteger args) {
    if (!target || !sel) return NO;
    @try {
        if (![target respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != args + 2) return NO;
        const char *r = KitBareType(sig.methodReturnType);
        return r && *r && strchr(returns, *r) != NULL;
    } @catch (__unused id e) {}
    return NO;
}

BOOL KitArgIs(id target, SEL sel, NSUInteger index, const char *types) {
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments <= index) return NO;
        const char *t = KitBareType([sig getArgumentTypeAtIndex:index]);
        return t && *t && strchr(types, *t) != NULL;
    } @catch (__unused id e) {}
    return NO;
}

static const char *const kPlainReturns = "v@#BcCqQiIlLsSfd";   // these come back in a register: the result can be ignored

id KitMsg(id target, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (!KitShape(target, s, "@#", 0)) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(target, s); } @catch (NSException *e) { KitLog(@"%@ threw %@", selName, e.reason); }
    return nil;
}

id KitMsgObj(id target, NSString *selName, id arg) {
    SEL s = NSSelectorFromString(selName);
    if (!KitShape(target, s, "@#", 1) || !KitArgIs(target, s, 2, "@#")) return nil;
    @try { return ((id (*)(id, SEL, id))objc_msgSend)(target, s, arg); } @catch (NSException *e) { KitLog(@"%@ threw %@", selName, e.reason); }
    return nil;
}

NSString *KitStr(id target, NSString *selName) {
    id v = KitMsg(target, selName);
    if ([v isKindOfClass:NSAttributedString.class]) v = [(NSAttributedString *)v string];
    return [v isKindOfClass:NSString.class] ? v : nil;
}

BOOL KitBoolMsg(id target, NSString *selName, BOOL fallback) {
    SEL s = NSSelectorFromString(selName);
    if (!KitShape(target, s, "Bc", 0)) return fallback;
    @try { return ((BOOL (*)(id, SEL))objc_msgSend)(target, s); } @catch (__unused id e) {}
    return fallback;
}

long long KitIntMsg(id target, NSString *selName, long long fallback) {
    SEL s = NSSelectorFromString(selName);
    if (!KitShape(target, s, "qQiIlLsSBc", 0)) return fallback;
    @try {
        switch (*KitBareType([target methodSignatureForSelector:s].methodReturnType)) {
            case 'q': case 'Q': return ((long long (*)(id, SEL))objc_msgSend)(target, s);
            case 'i': case 'I': case 'l': case 'L': return ((int (*)(id, SEL))objc_msgSend)(target, s);
            case 's': case 'S': return ((short (*)(id, SEL))objc_msgSend)(target, s);
            default: return ((BOOL (*)(id, SEL))objc_msgSend)(target, s) ? 1 : 0;
        }
    } @catch (__unused id e) {}
    return fallback;
}

BOOL KitSend(id target, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (!KitShape(target, s, kPlainReturns, 0)) return NO;
    @try { ((void (*)(id, SEL))objc_msgSend)(target, s); return YES; } @catch (NSException *e) { KitLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL KitSendObj(id target, NSString *selName, id arg) {
    SEL s = NSSelectorFromString(selName);
    if (!KitShape(target, s, kPlainReturns, 1) || !KitArgIs(target, s, 2, "@#")) return NO;
    @try { ((void (*)(id, SEL, id))objc_msgSend)(target, s, arg); return YES; } @catch (NSException *e) { KitLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL KitSendBool(id target, NSString *selName, BOOL arg) {
    SEL s = NSSelectorFromString(selName);
    if (!KitShape(target, s, kPlainReturns, 1) || !KitArgIs(target, s, 2, "Bc")) return NO;
    @try { ((void (*)(id, SEL, BOOL))objc_msgSend)(target, s, arg); return YES; } @catch (NSException *e) { KitLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

id KitIvar(id target, const char *name) {
    Ivar iv = target ? class_getInstanceVariable([target class], name) : NULL;
    const char *type = iv ? ivar_getTypeEncoding(iv) : NULL;
    return type && type[0] == '@' ? object_getIvar(target, iv) : nil;
}

// An instance method replaced with the Objective-C runtime alone, the same few calls a hooking library makes: nothing
// but iOS's own libraries is linked, and the simulator runs the same code.
BOOL KitHook(NSString *className, NSString *selName, IMP replacement, IMP *original) {
    Class c = NSClassFromString(className);
    SEL s = NSSelectorFromString(selName);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) {
        KitLog(@"hook skipped: -[%@ %@] not found", className, selName);
        return NO;
    }
    *original = method_getImplementation(m);
    // an inherited method gets an override on this class; its own method gets the new code
    if (!class_addMethod(c, s, replacement, method_getTypeEncoding(m))) *original = method_setImplementation(class_getInstanceMethod(c, s), replacement);
    return YES;
}
