/*  Tweak.m — Clear All's start in SpringBoard.

    The constructor replaces the two icon-launch methods (ClearAllHooks.m); they act only for the
    Clear All icon. Nothing of SpringBoard's is touched while it starts.

      a tap on the Clear All icon             -> clear everything (ClearAllEngine.m)
      com.adarsh.clearall/clear               the Clear All app was started some other way: same,
                                              then com.adarsh.clearall/done so it steps back

    Start-up guard: each start adds one to <log dir>/ClearAll.boot and the file goes once
    SpringBoard has been up for 25 s. If three starts in a row never got that far, the fourth puts
    no hook in (the icon then opens the app, which says so). Reinstalling the package clears it.  */

#import "ClearAll.h"
#import <fcntl.h>
#import <notify.h>
#import <unistd.h>

static BOOL gHooked;

static NSString *ClearAllBootPath(void) { return [ClearAllLogDir() stringByAppendingPathComponent:@"ClearAll.boot"]; }

static NSInteger ClearAllBootCount(void) {
    NSString *s = [NSString stringWithContentsOfFile:ClearAllBootPath() encoding:NSUTF8StringEncoding error:nil];
    return MAX(0, s.integerValue);
}

static void ClearAllSetBootCount(NSInteger n) {
    const char *path = ClearAllBootPath().fileSystemRepresentation;
    if (n <= 0) { unlink(path); return; }
    char text[32];
    int length = snprintf(text, sizeof(text), "%ld\n", (long)n);
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return;
    if (length > 0) (void)write(fd, text, (size_t)length);
    close(fd);
}

static BOOL ClearAllGuardOn(void) {
#if TARGET_OS_SIMULATOR
    if (getenv("CLEARALL_NO_GUARD")) return NO;
#endif
    return YES;
}

static void ClearAllListen(const char *name, dispatch_block_t block) {
    int token = 0;
    notify_register_dispatch(name, &token, dispatch_get_main_queue(), ^(__unused int t) {
        @try { block(); } @catch (NSException *e) { ClearAllLog(@"%s handler threw %@", name, e.reason); }
    });
}

__attribute__((constructor)) static void ClearAllInit(void) {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"com.apple.springboard"]) return;
        NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
        NSInteger boots = ClearAllGuardOn() ? ClearAllBootCount() : 0;
        ClearAllLog(@"Clear All %@ in SpringBoard (pid %d), iOS %ld.%ld.%ld, start %ld since the last good one%@", CLEARALL_VERSION, (int)getpid(),
                    (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion, (long)boots + 1, ClearAllTestMode() ? @", test commands on" : @"");
        if (ClearAllGuardOn() && boots >= 3) {
            ClearAllLog(@"SpringBoard restarted right after the last three starts: Clear All stays out of the way until it is reinstalled");
            ClearAllLogFlush();
            return;
        }
        if (ClearAllGuardOn()) ClearAllSetBootCount(boots + 1);
        if (v.majorVersion < 15) {
            ClearAllLog(@"this iOS is older than Clear All knows: nothing is hooked");
            ClearAllLogFlush();
            return;
        }
        @try { gHooked = ClearAllInstallHooks(); } @catch (NSException *e) { ClearAllLog(@"hooks threw %@", e.reason); }
        ClearAllLog(@"started: %@", gHooked ? @"the icon clears notifications" : @"icon NOT hooked yet (tried again when SpringBoard has started)");
        ClearAllLogFlush();

        ClearAllListen(CLEARALL_NOTE_CLEAR, ^{
            [[ClearAllEngine shared] clearFrom:@"app" done:^(__unused NSUInteger cleared, __unused NSUInteger left) {
                notify_post(CLEARALL_NOTE_DONE);
            }];
        });
        ClearAllListen("com.apple.springboard.finishedstartup", ^{
            if (!gHooked) {
                @try { gHooked = ClearAllInstallHooks(); } @catch (NSException *e) { ClearAllLog(@"hooks threw %@", e.reason); }
            }
            ClearAllAfter(25.0, ^{
                if (ClearAllGuardOn()) ClearAllSetBootCount(0);
                ClearAllLog(@"up for 25 s%@", gHooked ? @"" : @", icon still NOT hooked");
                ClearAllLogFlush();
            });
        });
        if (ClearAllTestMode()) dispatch_async(dispatch_get_main_queue(), ^{ ClearAllDebugStart(); });
#if TARGET_OS_SIMULATOR
        // the simulator's SpringBoard may have finished starting before the library came in
        ClearAllAfter(20.0, ^{ if (ClearAllGuardOn()) ClearAllSetBootCount(0); });
#endif
    }
}
