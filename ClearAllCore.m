/*  ClearAllCore.m — the log, and safe ways to call SpringBoard's private methods.

    Every private method is looked up by name at run time and its shape (number of arguments,
    return type) is checked before it is called, so a method that is missing or different on some
    iOS version is skipped with a line in the log instead of taking SpringBoard down.

    The log: /var/mobile/Library/Logs/ClearAll.log. Lines are kept in memory and written together
    within two seconds (one small write per clearing, one per respring). The file is started
    afresh once it passes 64 KB.                                                                 */

#import "ClearAll.h"
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>

#pragma mark - files

NSString *ClearAllLogDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
#if TARGET_OS_SIMULATOR
        const char *env = getenv("CLEARALL_DIR");
        dir = (env && env[0]) ? @(env) : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs"];
#else
        dir = @"/var/mobile/Library/Logs";
#endif
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return dir;
}

BOOL ClearAllTestMode(void) {
    static BOOL on;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        on = access([ClearAllLogDir() stringByAppendingPathComponent:@"clearall_test"].fileSystemRepresentation, F_OK) == 0;
    });
    return on;
}

void ClearAllAfter(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0, seconds) * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

#pragma mark - the log

static dispatch_queue_t ClearAllLogQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.adarsh.clearall.log", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static NSMutableString *gPending;       // on the log queue only
static BOOL gArmed;

static void ClearAllLogWriteLocked(void) {
    gArmed = NO;
    if (gPending.length == 0) return;
    NSData *bytes = [gPending dataUsingEncoding:NSUTF8StringEncoding];
    [gPending setString:@""];
    NSString *path = [ClearAllLogDir() stringByAppendingPathComponent:@"ClearAll.log"];
    struct stat st;
    BOOL fresh = stat(path.fileSystemRepresentation, &st) == 0 && st.st_size > 64 * 1024;
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | (fresh ? O_TRUNC : O_APPEND), 0644);
    if (fd < 0) return;
    const char *p = bytes.bytes;
    size_t left = bytes.length;
    while (left > 0) {
        ssize_t n = write(fd, p, left);
        if (n <= 0) break;
        p += n;
        left -= (size_t)n;
    }
    close(fd);
}

void ClearAllLog(NSString *fmt, ...) {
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
#if TARGET_OS_SIMULATOR
    NSLog(@"[ClearAll] %@", text);
#endif
    dispatch_async(ClearAllLogQueue(), ^{
        if (!gPending) gPending = [NSMutableString string];
        [gPending appendString:line];
        if (gArmed) return;
        gArmed = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), ClearAllLogQueue(), ^{ ClearAllLogWriteLocked(); });
    });
}

void ClearAllLogFlush(void) {
    dispatch_sync(ClearAllLogQueue(), ^{ ClearAllLogWriteLocked(); });
}

#pragma mark - calling private methods safely

static const char *ClearAllBareType(const char *t) {        // skip const / in / out / oneway...
    while (t && *t && strchr("rnNoORV", *t)) t++;
    return t;
}

// The method exists, takes `args` arguments and returns one of the types in `returns`
// (Objective-C type codes: v void, @ object, B BOOL, q long long...).
BOOL ClearAllShape(id target, SEL sel, const char *returns, NSUInteger args) {
    if (!target || !sel) return NO;
    @try {
        if (![target respondsToSelector:sel]) return NO;
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != args + 2) return NO;
        const char *r = ClearAllBareType(sig.methodReturnType);
        return r && *r && strchr(returns, *r) != NULL;
    } @catch (__unused id e) {}
    return NO;
}

BOOL ClearAllArgIs(id target, SEL sel, NSUInteger index, const char *types) {
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments <= index) return NO;
        const char *t = ClearAllBareType([sig getArgumentTypeAtIndex:index]);
        return t && *t && strchr(types, *t) != NULL;
    } @catch (__unused id e) {}
    return NO;
}

// Return types that come back in a register, so the result can simply be ignored.
static const char *const kPlainReturns = "v@#BcCqQiIlLsSfd";

id ClearAllMsg(id target, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, "@#", 0)) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(target, s); } @catch (NSException *e) { ClearAllLog(@"%@ threw %@", selName, e.reason); }
    return nil;
}

id ClearAllMsgObj(id target, NSString *selName, id arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, "@#", 1) || !ClearAllArgIs(target, s, 2, "@#")) return nil;
    @try { return ((id (*)(id, SEL, id))objc_msgSend)(target, s, arg); } @catch (NSException *e) { ClearAllLog(@"%@ threw %@", selName, e.reason); }
    return nil;
}

NSString *ClearAllStr(id target, NSString *selName) {
    id v = ClearAllMsg(target, selName);
    return [v isKindOfClass:NSString.class] ? v : nil;
}

BOOL ClearAllBoolMsg(id target, NSString *selName, BOOL fallback) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, "Bc", 0)) return fallback;
    @try { return ((BOOL (*)(id, SEL))objc_msgSend)(target, s); } @catch (__unused id e) {}
    return fallback;
}

long long ClearAllIntMsg(id target, NSString *selName, long long fallback) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, "qQiIlLsSBc", 0)) return fallback;
    @try {
        const char *r = ClearAllBareType([target methodSignatureForSelector:s].methodReturnType);
        switch (*r) {
            case 'q': case 'Q': return ((long long (*)(id, SEL))objc_msgSend)(target, s);
            case 'i': case 'I': case 'l': case 'L': return ((int (*)(id, SEL))objc_msgSend)(target, s);
            case 's': case 'S': return ((short (*)(id, SEL))objc_msgSend)(target, s);
            default: return ((BOOL (*)(id, SEL))objc_msgSend)(target, s) ? 1 : 0;
        }
    } @catch (__unused id e) {}
    return fallback;
}

BOOL ClearAllSend(id target, NSString *selName) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, kPlainReturns, 0)) return NO;
    @try { ((void (*)(id, SEL))objc_msgSend)(target, s); return YES; } @catch (NSException *e) { ClearAllLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL ClearAllSendObj(id target, NSString *selName, id arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, kPlainReturns, 1) || !ClearAllArgIs(target, s, 2, "@#")) return NO;
    @try { ((void (*)(id, SEL, id))objc_msgSend)(target, s, arg); return YES; } @catch (NSException *e) { ClearAllLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL ClearAllSendBool(id target, NSString *selName, BOOL arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, kPlainReturns, 1) || !ClearAllArgIs(target, s, 2, "Bc")) return NO;
    @try { ((void (*)(id, SEL, BOOL))objc_msgSend)(target, s, arg); return YES; } @catch (NSException *e) { ClearAllLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

BOOL ClearAllSendInt(id target, NSString *selName, long long arg) {
    SEL s = NSSelectorFromString(selName);
    if (!ClearAllShape(target, s, kPlainReturns, 1) || !ClearAllArgIs(target, s, 2, "qQiIlL")) return NO;
    @try {
        const char *t = ClearAllBareType([[target methodSignatureForSelector:s] getArgumentTypeAtIndex:2]);
        if (*t == 'q' || *t == 'Q') ((void (*)(id, SEL, long long))objc_msgSend)(target, s, arg);
        else ((void (*)(id, SEL, int))objc_msgSend)(target, s, (int)arg);
        return YES;
    } @catch (NSException *e) { ClearAllLog(@"%@ threw %@", selName, e.reason); }
    return NO;
}

id ClearAllIvar(id target, const char *name) {
    if (!target) return nil;
    Ivar iv = class_getInstanceVariable([target class], name);
    if (!iv) return nil;
    const char *type = ivar_getTypeEncoding(iv);
    if (!type || type[0] != '@') return nil;
    return object_getIvar(target, iv);
}

id ClearAllShared(NSString *className) {
    Class cls = NSClassFromString(className);
    if (!cls) return nil;
    id it = ClearAllMsg(cls, @"sharedInstanceIfExists");
    return it ?: ClearAllMsg(cls, @"sharedInstance");
}

// An instance method replaced with the Objective-C runtime alone: the same few calls a hooking
// library makes. The library links nothing but iOS's own libraries, and the simulator build is the
// same code.
BOOL ClearAllHook(NSString *className, NSString *selName, IMP replacement, IMP *original) {
    Class c = NSClassFromString(className);
    SEL s = NSSelectorFromString(selName);
    Method m = c ? class_getInstanceMethod(c, s) : NULL;
    if (!m) {
        ClearAllLog(@"hook skipped: -[%@ %@] not found", className, selName);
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
