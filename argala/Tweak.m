/*  Tweak.m — Argala: chosen apps are left out when the App Store updates everything, by hand or by itself.

    Loaded into appstored only. "Update All" and automatic updates both run -[PerformUpdatesTask main], with a list of apps
    (orderedBundleIDs) or, when that is empty, with every app that has an update. The list is set here before it runs, without
    the locked apps. The Update button of a single app takes another way and works as before. No other method is touched.   */

#import "ArgalaLocks.h"
#import <notify.h>

static BOOL gHooked;
static int gState = NOTIFY_TOKEN_INVALID;

// appstored may not write files here, so Settings gets the numbers through a notification's state:
// 1 bit: the hook is in, 31 bits: apps that may be updated the last time, 32 bits: apps left out the last time
static void ArgalaSay(NSUInteger allowed, NSUInteger left) {
    if (gState == NOTIFY_TOKEN_INVALID && notify_register_check(KIT_NOTE("service"), &gState) != NOTIFY_STATUS_OK) return;
    notify_set_state(gState, ((uint64_t)gHooked << 63) | ((uint64_t)(allowed & 0x7fffffff) << 32) | (uint32_t)left);
    notify_post(KIT_NOTE("status"));
}

static NSArray<NSString *> *ArgalaInstalled(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (id app in KitMsg(KitMsg(NSClassFromString(@"LSApplicationWorkspace"), @"defaultWorkspace"), @"allInstalledApplications") ?: @[]) {
        NSString *bid = KitStr(app, @"applicationIdentifier") ?: KitStr(app, @"bundleIdentifier");
        if (bid) [out addObject:bid];
    }
    return out;
}

// Gives the task its list. Without a locked app nothing is changed at all.
static void ArgalaPrepare(id task) {
    if (!ArgalaIsOn()) return;
    NSArray *asked = KitMsg(task, @"orderedBundleIDs");
    if (asked && ![asked isKindOfClass:NSArray.class]) return;
    NSArray *installed = ArgalaInstalled(), *all = asked.count ? asked : installed;
    if (all.count == 0) return;                                // the apps could not be listed: leave it to iOS
    __block NSUInteger left = 0;
    NSArray *allowed = ArgalaAllowed(asked, installed, ^BOOL(NSString *bid) { BOOL is = ArgalaLocked(bid); left += is; return is; });
    if (left == 0) { ArgalaSay(all.count, 0); return; }
    if (!KitSendObj(task, @"setOrderedBundleIDs:", allowed)) return;
    ArgalaSay(allowed.count, left);
    NSLog(@"Argala: %lu apps may be updated, %lu are locked", (unsigned long)allowed.count, (unsigned long)left);
}

static void (*orig_main)(id, SEL);
static void hook_main(id self, SEL _cmd) {
    @try { ArgalaPrepare(self); } @catch (NSException *e) { NSLog(@"Argala: %@", e.reason); }
    orig_main(self, _cmd);
}

@interface ArgalaTryTask : NSObject                            // stands in for the App Store's task: shows the numbers, updates nothing
@property (nonatomic, copy) NSArray *orderedBundleIDs;
@end
@implementation ArgalaTryTask
@end

__attribute__((constructor)) static void ArgalaInit(void) {
    @autoreleasepool {
        if (![NSProcessInfo.processInfo.processName isEqualToString:@"appstored"] && !KitTestDir()) return;
        gHooked = KitHook(@"PerformUpdatesTask", @"main", (IMP)hook_main, (IMP *)&orig_main);
        ArgalaSay(0, 0);
        KitListen(KIT_NOTE("look"), ^{ ArgalaPrepare([ArgalaTryTask new]); });
    }
}
