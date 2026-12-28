/*  Helper.m — goes into the simulator's SpringBoard next to the tweaks, for tools/sim_test.py. It is in no package.

      allow <bundle id>     that app may notify, with banners
      lock | unlock         the Lock Screen
      cover on|off          Notification Centre
      home                  the Home Screen
      has <Class> <selector>   is it there, and with which types                                                    */

#import "../kit/Kit.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <sys/time.h>
#import <unistd.h>

@protocol HelperGateway <NSObject>                             // BulletinBoard's settings
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (void)getSectionInfoForSectionID:(NSString *)sectionID withCompletion:(void (^)(id info))completion;
- (void)setSectionInfo:(id)info forSectionID:(NSString *)sectionID;
@end

static void HelperSet(id target, NSString *sel, long long value) {
    SEL s = NSSelectorFromString(sel);
    if (KitShape(target, s, "v", 1)) ((void (*)(id, SEL, long long))objc_msgSend)(target, s, value);
}

static void HelperAllow(NSString *bid) {
    static id<HelperGateway> gate;
    if (!gate) gate = [(id<HelperGateway>)[NSClassFromString(@"BBSettingsGateway") alloc] initWithQueue:dispatch_get_main_queue()];
    [gate getSectionInfoForSectionID:bid withCompletion:^(id info) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!info) { KitLog(@"allow %@: it has not asked yet", bid); return; }
            HelperSet(info, @"setAuthorizationStatus:", 2);
            HelperSet(info, @"setAllowsNotifications:", YES);
            HelperSet(info, @"setAlertType:", 1);
            HelperSet(info, @"setLockScreenSetting:", 2);
            HelperSet(info, @"setNotificationCenterSetting:", 2);
            [gate setSectionInfo:info forSectionID:bid];
            KitLog(@"allowed %@: %lld", bid, KitIntMsg(info, @"authorizationStatus", -1));
        });
    }];
}

static void HelperLock(BOOL on) {
    id m = KitMsg(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance");
    SEL lock = NSSelectorFromString(@"lockUIFromSource:withOptions:"), open = NSSelectorFromString(@"unlockUIFromSource:withOptions:");
    if (on && KitShape(m, lock, "vB", 2)) ((void (*)(id, SEL, int, id))objc_msgSend)(m, lock, 1, nil);
    else if (!on && KitShape(m, open, "vB", 2)) {                          // the screen on, then what a swipe up asks for
        ((void (*)(id, SEL, int, id))objc_msgSend)(m, open, 17, @{ @"SBUIUnlockOptionsTurnOnScreenFirstKey": @YES, @"SBUIUnlockOptionsStartFadeInAnimation": @NO });
        KitAfter(0.8, ^{ KitMsg(m, @"lockScreenViewControllerRequestsUnlock"); });
        KitAfter(2, ^{
            SEL finish = NSSelectorFromString(@"_finishUIUnlockFromSource:withOptions:");
            if (!KitLocked() || !KitShape(m, finish, "vB", 2)) return;
            KitLog(@"asking did not unlock, doing it");
            ((void (*)(id, SEL, int, id))objc_msgSend)(m, finish, 24, nil);
        });
    } else KitLog(@"no way to %@", on ? @"lock" : @"unlock");
    KitAfter(on ? 1.5 : 3.5, ^{ KitLog(@"%@: %d", on ? @"lock" : @"unlock", KitLocked()); });
}

static double gLongest;                                        // seconds that the main thread kept a knock waiting

static double HelperCommand(NSArray<NSString *> *w) {
    NSString *what = w[0], *a = w.count > 1 ? w[1] : @"", *b = w.count > 2 ? w[2] : @"";
    if ([what isEqualToString:@"allow"]) { HelperAllow(a); return 1; }
    if ([what isEqualToString:@"pulse"]) { KitLog(@"pulse: %.0f ms", gLongest * 1000); gLongest = 0; return 0.1; }
    if ([what isEqualToString:@"lock"] || [what isEqualToString:@"unlock"]) { HelperLock([what isEqualToString:@"lock"]); return [what isEqualToString:@"lock"] ? 2.5 : 4.5; }
    if ([what isEqualToString:@"cover"]) {
        id m = KitMsg(NSClassFromString(@"SBCoverSheetPresentationManager"), @"sharedInstance");
        SEL s = NSSelectorFromString(@"setCoverSheetPresented:animated:withCompletion:");
        if (KitShape(m, s, "v", 3)) ((void (*)(id, SEL, BOOL, BOOL, id))objc_msgSend)(m, s, [a isEqualToString:@"on"], YES, nil);
        return 1.5;
    }
    if ([what isEqualToString:@"home"]) {
        SEL s = NSSelectorFromString(@"_simulateHomeButtonPressWithCompletion:");
        if (KitShape(UIApplication.sharedApplication, s, "v", 1)) ((void (*)(id, SEL, id))objc_msgSend)(UIApplication.sharedApplication, s, nil);
        return 1.5;
    }
    if ([what isEqualToString:@"has"]) {
        Class c = NSClassFromString(a);
        Method m = class_getInstanceMethod(c, NSSelectorFromString(b));
        BOOL onClass = !m && (m = class_getClassMethod(c, NSSelectorFromString(b)));
        KitLog(@"has %@ %@: %@%s", a, b, !c ? @"no such class" : !m ? @"no" : onClass ? @"on the class, " : @"yes, ", m ? method_getTypeEncoding(m) : "");
        return 0.05;
    }
    KitLog(@"unknown command %@", what);
    return 0;
}

// The test's watchman looks at how old these files are: one is touched by the main thread, the other by a thread behind it.
static void HelperBeat(NSString *name) {
    int fd = open([KitLogDir() stringByAppendingPathComponent:name].fileSystemRepresentation, O_WRONLY | O_CREAT, 0644);
    if (fd < 0) return;
    futimes(fd, NULL);
    close(fd);
}

// Knocks at the main thread ten times a second and notes the longest wait: a tweak that makes SpringBoard wait shows here.
static void HelperKnock(void) {
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 10, NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        static int ticks;
        if (ticks++ % 10 == 0) HelperBeat(@"heartbeat-behind");
        double knocked = KitNow();
        dispatch_async(dispatch_get_main_queue(), ^{
            static int knocks;
            gLongest = MAX(gLongest, KitNow() - knocked);
            if (knocks++ % 10 == 0) HelperBeat(@"heartbeat");
        });
    });
    dispatch_resume(timer);
}

__attribute__((constructor)) static void HelperInit(void) {
    @autoreleasepool {
        KitStart(^{
            for (NSString *f in @[ @"BulletinBoard", @"TelephonyUtilities", @"IMCore", @"PersistentConnection" ]) dlopen([NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@", f, f].UTF8String, RTLD_LAZY);
            HelperKnock();
            KitCommands(^double(NSArray<NSString *> *words, __unused NSString *line) { return HelperCommand(words); });
        });
    }
}
