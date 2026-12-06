/*  Tweak.x — Wingman Plus entry point (SpringBoard only).

    No logos code-injection directive here on purpose: one drags in CydiaSubstrate
    headers the RootHide Linux toolchain doesn't ship. We don't need it — a plain
    constructor plus the app-launch notification is enough to start the bubble
    once SpringBoard's UI is up. The dylib is only ever loaded into SpringBoard
    (WingmanPlus.plist), never into a dating app.                              */

#import "WPlus.h"

static NSTimer *gVisTimer;

static void WPEvaluate(void) {
    @try { [[WPBubble shared] evaluateVisibility]; } @catch (__unused id e) {}
}

static void WPStart(void) {
    if (gVisTimer) return;                                   // already running
    NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
    if (![bid isEqualToString:@"com.apple.springboard"]) return;
    @try {
        [[WPBubble shared] start];
        [WPSelfTest start];                                   // on-device checks over USB SSH
        // Show over enabled apps; hide elsewhere and under the lock screen, Notification Centre and Control
        // Centre. Four times a second (once a second up to 1.0.58) and in every run-loop mode, a finger
        // dragging included, so the bubble is gone while the cover is still coming down.
        gVisTimer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) { WPEvaluate(); }];
        gVisTimer.tolerance = 0.05;
        [[NSRunLoop mainRunLoop] addTimer:gVisTimer forMode:NSRunLoopCommonModes];
        // SpringBoard announces its cover sheet (lock screen, Notification Centre) coming and going; where
        // these names exist the check runs at once instead of at the next timer beat.
        for (NSString *name in @[ @"SBCoverSheetWillPresentNotification", @"SBCoverSheetDidPresentNotification",
                                  @"SBCoverSheetWillDismissNotification", @"SBCoverSheetDidDismissNotification" ]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(NSNotification *n) { WPEvaluate(); }];
        }
    } @catch (__unused id e) {}
}

__attribute__((constructor))
static void WPInit(void) {
    @autoreleasepool {
        // Start once SpringBoard finishes launching…
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ WPStart(); });
        }];
        // …or, if it had already launched before we loaded, start a bit later anyway.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ WPStart(); });
    }
}
