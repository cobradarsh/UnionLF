/*  WPHost.m — SpringBoard-side helpers.

    None of this touches a dating app's process. Frontmost-app detection uses
    SpringBoard's own accessibility helper; the installed-app list uses
    LSApplicationWorkspace (same list the App Switcher uses).                 */

#import "WPlus.h"
#import <objc/message.h>
#include <notify.h>

// minimal private surface we rely on (all resolved defensively)
@interface LSApplicationProxy : NSObject
@property (nonatomic, readonly) NSString *applicationIdentifier;
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly) NSString *applicationType;   // @"User" / @"System"
@end
@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (NSArray<LSApplicationProxy *> *)allApplications;
@end

// The last few third-party bundle ids SpringBoard reported in front (newest first). The app picker
// lists them so an app can be enabled by the EXACT id the detector sees, even an unusual one
// (TrollStore builds, dual installs). Main thread only (the 1 s timer and the picker).
static NSMutableArray<NSString *> *gRecentFront;

// A no-argument YES/NO getter of a SpringBoard object, looked up at run time. *known is set when the object has it.
static BOOL WPFlag(id obj, NSString *name, BOOL *known) {
    SEL s = NSSelectorFromString(name);
    if (!obj || !s || ![obj respondsToSelector:s]) return NO;
    if (known) *known = YES;
    return ((BOOL (*)(id, SEL))objc_msgSend)(obj, s);
}

// A SpringBoard singleton by class name; not created here when the class can hand out "the one that exists".
static id WPShared(NSString *cls) {
    Class c = NSClassFromString(cls);
    if (!c) return nil;
    SEL s = NSSelectorFromString(@"sharedInstanceIfExists");
    if (![c respondsToSelector:s]) s = NSSelectorFromString(@"sharedInstance");
    if (![c respondsToSelector:s]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)((id)c, s);
}

// The lock state SpringBoard publishes for every process (not 0 = locked). Only asked when SBLockScreenManager
// can't say.
static BOOL WPLockStateLocked(void) {
    static int token;
    static BOOL have;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        have = notify_register_check("com.apple.springboard.lockstate", &token) == NOTIFY_STATUS_OK;
    });
    uint64_t state = 0;
    return have && notify_get_state(token, &state) == NOTIFY_STATUS_OK && state != 0;
}

@implementation WPHost

+ (NSString *)frontmostAppName {
    @try {
        id app = [UIApplication sharedApplication];
        SEL sel = @selector(_accessibilityFrontMostApplication);
        if (![app respondsToSelector:sel]) return nil;
        id front = ((id(*)(id, SEL))objc_msgSend)(app, sel);
        if (front && [front respondsToSelector:NSSelectorFromString(@"displayName")]) {
            id n = [front valueForKey:@"displayName"];
            if ([n isKindOfClass:[NSString class]] && [n length]) return n;
        }
    } @catch (__unused id e) {}
    return nil;
}

+ (NSString *)frontmostBundleID {
    @try {
        id app = [UIApplication sharedApplication];
        SEL sel = @selector(_accessibilityFrontMostApplication);
        if (![app respondsToSelector:sel]) return nil;
        id front = ((id(*)(id, SEL))objc_msgSend)(app, sel);
        if (!front) return nil;                       // home screen / SpringBoard itself
        NSString *bid = nil;
        if ([front respondsToSelector:@selector(bundleIdentifier)]) bid = [front bundleIdentifier];
        // some SBApplication builds only expose it as displayIdentifier
        if (bid.length == 0 && [front respondsToSelector:NSSelectorFromString(@"displayIdentifier")])
            bid = (NSString *)[front valueForKey:@"displayIdentifier"];
        return bid.length ? bid : nil;
    } @catch (__unused id e) {}
    return nil;
}

+ (void)_noteFront:(NSString *)bid {
    if (bid.length == 0 || [bid hasPrefix:@"com.apple."]) return;
    if (!gRecentFront) gRecentFront = [NSMutableArray array];
    if ([gRecentFront.firstObject isEqualToString:bid]) return;
    [gRecentFront removeObject:bid];
    [gRecentFront insertObject:bid atIndex:0];
    while (gRecentFront.count > 10) [gRecentFront removeLastObject];
}

+ (NSArray<NSString *> *)recentFrontmostApps { return gRecentFront ? [gRecentFront copy] : @[]; }

+ (BOOL)wingmanEnabledForFrontmost {
    NSString *bid = [self frontmostBundleID];
    if (bid.length == 0) return NO;                   // nothing in front -> no bubble
    [self _noteFront:bid];
    return [WMApps kindForBundleID:bid] != WMAppKindNone && ![[WMSettings shared].hiddenApps containsObject:bid];
}

// What lies over the app in front, if anything: the lock screen, Notification Centre (the same cover sheet,
// pulled down over an app) or Control Centre. The app underneath stays "frontmost" the whole time, which is why
// up to 1.0.58 the bubble and the sheet stayed on screen over all three. nil = the app itself is what you see.
+ (NSString *)coverOverApp {
    @try {
        BOOL known = NO;
        BOOL locked = WPFlag(WPShared(@"SBLockScreenManager"), @"isUILocked", &known);
        // One name for both: they are the same cover sheet, and with Notification Centre pulled down over an app
        // iOS 16.5 reports the UI as locked too (seen with the `cover` self-test).
        if (locked || (!known && WPLockStateLocked())) return @"the lock screen or Notification Centre";
        id sheet = WPShared(@"SBCoverSheetPresentationManager");
        if (WPFlag(sheet, @"isVisible", NULL) || WPFlag(sheet, @"isPresented", NULL))
            return @"the lock screen or Notification Centre";
        id cc = WPShared(@"SBControlCenterController");
        if (WPFlag(cc, @"isVisible", NULL) || WPFlag(cc, @"isPresented", NULL)) return @"Control Centre";
    } @catch (__unused id e) {}
    return nil;
}

// The raw answers behind coverOverApp, for the self-test log: 1, 0, or ? when this iOS has no such getter.
+ (NSString *)coverDiagnostics {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    @try {
        NSArray<NSArray<NSString *> *> *asks = @[
            @[ @"SBLockScreenManager", @"isUILocked" ], @[ @"SBLockScreenManager", @"isLockScreenVisible" ],
            @[ @"SBCoverSheetPresentationManager", @"isVisible" ], @[ @"SBCoverSheetPresentationManager", @"isPresented" ],
            @[ @"SBCoverSheetPresentationManager", @"isTransitioning" ],
            @[ @"SBControlCenterController", @"isVisible" ], @[ @"SBControlCenterController", @"isPresented" ],
        ];
        for (NSArray<NSString *> *a in asks) {
            BOOL known = NO;
            BOOL v = WPFlag(WPShared(a[0]), a[1], &known);
            [parts addObject:[NSString stringWithFormat:@"%@.%@=%@", a[0], a[1], known ? (v ? @"1" : @"0") : @"?"]];
        }
        [parts addObject:[NSString stringWithFormat:@"lockstate=%d", (int)WPLockStateLocked()]];
    } @catch (__unused id e) {}
    return [parts componentsJoinedByString:@" "];
}

+ (NSArray<NSDictionary *> *)installedApps {
    NSMutableArray *out = [NSMutableArray array];
    @try {
        Class cls = NSClassFromString(@"LSApplicationWorkspace");
        LSApplicationWorkspace *ws = [cls defaultWorkspace];
        for (LSApplicationProxy *p in [ws allApplications]) {
            NSString *bid = p.applicationIdentifier, *nm = p.localizedName;
            if (bid.length == 0) continue;
            BOOL isApple = [bid hasPrefix:@"com.apple."];
            BOOL isUser  = [p.applicationType isEqualToString:@"User"];
            // Keep normal App Store apps (type "User") AND TrollStore / sideloaded apps
            // (TrollStore registers them as "System" for persistence, but they are never
            // com.apple.*). Skip only genuine Apple system apps.
            if (!isUser && isApple) continue;
            [out addObject:@{ @"id": bid, @"name": nm.length ? nm : bid }];
        }
    } @catch (__unused id e) {}
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] caseInsensitiveCompare:b[@"name"]];
    }];
    return out;
}

+ (void)copyToClipboard:(NSString *)text {
    if (text.length) [UIPasteboard generalPasteboard].string = text;
}

// SpringBoard has more than one foreground UIWindowScene. On Dynamic Island iPhones the island
// has its own, SBSystemApertureCurtainWindowScene, next to the main SBWindowScene. Up to 1.0.23
// the bubble and the sheet took "the first foreground scene" of connectedScenes, an unordered
// set, so they landed in the main scene on some boots and in the island's on others. Asking
// SpringBoard to lock keyboard focus to the island's scene crashes it (three resprings on
// 13 Nov 2026), so the scene is ranked instead of left to set order: class exactly SBWindowScene
// first, then anything that isn't the island's, then the main screen, then foreground-active.
+ (BOOL)isMainScene:(UIWindowScene *)scene {
    Class main = NSClassFromString(@"SBWindowScene");
    return scene && main && [scene class] == main;
}

+ (UIWindowScene *)mainScene {
    UIWindowScene *best = nil;
    NSUInteger bestRank = NSUIntegerMax;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        NSUInteger rank = 0;
        if (![self isMainScene:ws]) rank += 8;
        if ([NSStringFromClass([ws class]) containsString:@"Aperture"]) rank += 4;
        if (ws.screen != UIScreen.mainScreen) rank += 2;
        if (ws.activationState != UISceneActivationStateForegroundActive) rank += 1;
        if (rank < bestRank) { bestRank = rank; best = ws; }
    }
    return best;
}

@end
