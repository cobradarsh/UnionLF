/*  WPSelfTest.m — on-device checks, run from a USB SSH session without anyone touching the phone.

    Write one command into /var/mobile/Library/WingmanPlus/cmd and SpringBoard runs it straight away (a vnode
    watch on the folder, no polling). Results are appended to /var/mobile/Library/WingmanPlus/log/selftest.log:
    counts and timings only, never any text from the screen.
      ocr      read the current screen with Vision (fast and accurate), then through the reply pipeline
      scroll   one synthetic swipe up the middle of the screen, logs whether the screen moved; only runs
               while Settings is in front, so a test swipe can never land in someone's chat
      autocapture  one whole auto-scroll capture (swipe, keep, repeat, stop at the end); logs how many
               screens and swipes and why it ended; Settings only, and no sheet opens
      ocrfile  read the images YOU put in .../WingmanPlus/test/ and write the transcript Wingman makes of each
               to log/ocrfile.txt. That file holds text from those images: delete both after checking.
      state    what Wingman thinks is on screen: the app in front, whether the lock screen, Notification
               Centre or Control Centre lies over it (with the raw SpringBoard flags), whether the bubble and
               the sheet are showing, the last cover changes, and SpringBoard's windows by level
      cover    pull Notification Centre and then Control Centre down over Settings with a synthetic swipe,
               log how soon each is noticed, and swipe it away again; Settings only
      bubble   bring the bubble up over Settings the way a capture does, check that it is really drawn (the
               screen changed where it sits) and that a synthetic tap on it arrives (the tap ends the
               capture); Settings only, no sheet opens
      look     how the bubble is drawn: the SnowBoard theme found and the colours read off it, the
               transparency; writes log/bubble_idle.png and log/bubble_capturing.png (the bubble only)
      hid      list the touch digitizers and the sender ID auto-scroll will use
      vibes    every vibe has a name, an emoji and a brief, and the code that works out which message a reply
               answers reads made-up chats correctly; one line per check
      ocrset <names>    the named pictures of test/ read as ONE capture, in that order (the order "taken"):
               which way round the screens were read, the transcript, what the prompt is told, to log/ocrset.txt
      gen <vibe name>[ | <typed in the context box>[ | <part of one picture's name>]]
               A fourth part takes options: "long" (the Longer length), "hour=7", "count=5" (that many replies
               are asked for, as the sheet does; without it, three), "like", "shorter" or "bolder" (a second
               round on the made-up reply in test/refine.txt), "again" (a new set, as the sheet asks for it when
               a vibe is tapped again: the replies of the last gen of this session go with it as already shown;
               one picture only) and "brief" (test/brief.txt is used as this vibe's brief for this run, so a
               wording can be tried on the made-up chats without a build).
               a REAL generation, with the provider, key and model set in Wingman, for each image in
               .../WingmanPlus/test/ (made-up chats put there for the check). It spends API credit, so it is
               only run when the owner has said so. The replies go to log/gen.txt, never into the log:
               delete that file and the images after checking.
      genlive <vibe name>[ | <typed>[ | <options>]]
               ONLY when the owner has asked for a live test. One auto-scroll capture of the dating app in front
               (the same capture a hold on the bubble makes; refused in any other app, or under a cover), then a
               REAL generation in that vibe. What my phone read off the screen and the replies go to
               log/gen.txt: that is the other person's profile, so the file is read once and deleted. The
               screens are kept in memory only, shrunk, for "reuse". Options, space separated:
                 long     the Longer length            reuse    the screens of the last capture, no new one
                 brief    use test/brief.txt as this vibe's brief for this run (a wording tried without a build)
               "genlive clear" forgets the kept screens and any test brief.
      tap <x> <y>   one synthetic tap, the point given as fractions of the screen (tap 0.5 0.18); Settings only
      shot <name> [from]   saves the lower part of the Settings screen (from half way down, or from the given
               fraction, never higher than 0.4) as log/<name>.png: the real keyboard, for the reader's checks.
               Settings only, so the picture can never hold a chat. Delete it after checking.
      kb       what SpringBoard itself knows about the keyboard an app has up (the keyboard notifications that
               reached it, UIKit's own keyboard bookkeeping): numbers and class names only; Settings only
      sheet    the reply sheet over Settings, on a made-up picture. Nothing on it reaches a model: a tap on a vibe
               gets made-up replies, so the layout, the glass and the buttons can be tried for free; Settings only
      sheetdo <step>   one step on that sheet: info (sizes, rows of vibes and how many end at the right edge, the
               order, the look), vibe <name> (what a tap on that chip does), top (the back-to-top button),
               bottom, scroll <points>, long, short, look, order (those two pages), back, refresh, close,
               behind <bright|dark|app> (a made-up bright or dark screen behind the glass, or the app again),
               all (unfold or fold the vibes under the favourites), cancel (the Cancel beside the status line),
               card <n> copy|open|like|shorter|bolder (a tap on the n-th card, or its ways to refine it),
               last (the button that brings back the sheet closed before this one)
      sheetshot <name>   the sheet as it is on the screen, with a strip of what is behind it, half size, as
               log/<name>.jpg; Settings only, so nothing of a chat can be in it. Delete it after checking.
      set <key> <number>   one of the sheet's look settings (plusPalette, plusGlass, plusGlassBlur,
               plusGlassClear, plusGlassSystem, plusTapWrites, plusReplyCount, plusVibeOrder, plusGlassAuto,
               plusStayOpen, plusFavourites), so each look can
               be tried without touching the phone; put the owner's own values back afterwards; Settings only   */

#import "WPlus.h"
#import <Vision/Vision.h>
#import <objc/message.h>
#include <fcntl.h>
#include <unistd.h>

extern NSString *const kWPVersion;      // WPSheet.m

static NSString *const kWPTestDir = @"/var/mobile/Library/WingmanPlus";
static dispatch_source_t gWatch;
static NSMutableArray<NSString *> *gRemembered;    // the last cover changes, in memory only (main thread)
static NSMutableArray<NSString *> *gKBNotes;       // the last keyboard notifications SpringBoard got (main thread)

@interface WPSelfTest ()
+ (void)_check;
+ (void)_ocr;
+ (void)_scroll;
+ (void)_autocapture;
+ (void)_ocrFiles;
+ (void)_state;
+ (void)_cover;
+ (void)_bubble;
+ (void)_look;
+ (void)_vibes;
+ (void)_gen:(NSString *)request;
+ (void)_genLive:(NSString *)request;
+ (void)_ocrSet:(NSString *)names;
+ (BOOL)_settingsInFront:(NSString *)what;
+ (void)_tap:(NSString *)args;
+ (void)_shot:(NSString *)args;
+ (void)_kb;
+ (void)_sheet;
+ (void)_sheetDo:(NSString *)step;
+ (void)_sheetShot:(NSString *)args;
+ (void)_set:(NSString *)args;
+ (void)_keyboardNote:(NSNotification *)n;
+ (void)_coverStep:(int)step;
+ (NSString *)_stateLine;
+ (NSString *)_windows;
+ (void)_log:(NSString *)line;
@end

@implementation WPSelfTest

+ (void)_log:(NSString *)line {
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ f = [NSDateFormatter new]; f.dateFormat = @"HH:mm:ss"; });
    NSString *row, *path = [kWPTestDir stringByAppendingPathComponent:@"log/selftest.log"];
    @synchronized (self) {
        row = [NSString stringWithFormat:@"%@ %@\n", [f stringFromDate:[NSDate date]], line];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!h) { [row writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; return; }
        [h seekToEndOfFile];
        [h writeData:[row dataUsingEncoding:NSUTF8StringEncoding]];
        [h closeFile];
    }
}

+ (void)note:(NSString *)line { if (line.length) [self _log:line]; }

+ (void)remember:(NSString *)line {
    if (line.length == 0) return;
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ f = [NSDateFormatter new]; f.dateFormat = @"HH:mm:ss"; gRemembered = [NSMutableArray array]; });
    [gRemembered addObject:[NSString stringWithFormat:@"%@ %@", [f stringFromDate:[NSDate date]], line]];
    while (gRemembered.count > 24) [gRemembered removeObjectAtIndex:0];
}

+ (void)start {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [[NSFileManager defaultManager] createDirectoryAtPath:[kWPTestDir stringByAppendingPathComponent:@"log"]
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        int fd = open(kWPTestDir.fileSystemRepresentation, O_EVTONLY);
        if (fd < 0) return;
        gWatch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE,
                                        dispatch_get_main_queue());
        if (!gWatch) { close(fd); return; }
        dispatch_source_set_event_handler(gWatch, ^{ [WPSelfTest _check]; });
        dispatch_source_set_cancel_handler(gWatch, ^{ close(fd); });
        dispatch_resume(gWatch);
        for (NSNotificationName name in @[ UIKeyboardWillShowNotification, UIKeyboardDidShowNotification,
                                           UIKeyboardWillHideNotification, UIKeyboardDidHideNotification,
                                           UIKeyboardDidChangeFrameNotification ])
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_keyboardNote:) name:name
                                                       object:nil];
        [WPSelfTest _log:[NSString stringWithFormat:@"self-test ready (Wingman Plus %@)", kWPVersion]];
        [WPSelfTest _check];                                    // a command written before the respring
    });
}

+ (void)_check {
    NSString *path = [kWPTestDir stringByAppendingPathComponent:@"cmd"];
    NSString *cmd = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!cmd) return;
    cmd = [cmd stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    static int emptyReads;
    if (cmd.length == 0 && ++emptyReads <= 10) {
        // Seen the moment the file was created, before its text was written (`echo x > cmd`): look again shortly.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [WPSelfTest _check];
        });
        return;
    }
    emptyReads = 0;
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    @try {
        if ([cmd isEqualToString:@"ocr"]) [self _ocr];
        else if ([cmd isEqualToString:@"scroll"]) [self _scroll];
        else if ([cmd isEqualToString:@"autocapture"]) [self _autocapture];
        else if ([cmd isEqualToString:@"ocrfile"]) [self _ocrFiles];
        else if ([cmd hasPrefix:@"ocrset "]) [self _ocrSet:[cmd substringFromIndex:7]];
        else if ([cmd isEqualToString:@"hid"]) [self _log:[@"hid: " stringByAppendingString:[WPScroll diagnostics]]];
        else if ([cmd isEqualToString:@"state"]) [self _state];
        else if ([cmd isEqualToString:@"cover"]) [self _cover];
        else if ([cmd isEqualToString:@"bubble"]) [self _bubble];
        else if ([cmd isEqualToString:@"look"]) [self _look];
        else if ([cmd isEqualToString:@"vibes"]) [self _vibes];
        else if ([cmd hasPrefix:@"gen "]) [self _gen:[cmd substringFromIndex:4]];
        else if ([cmd hasPrefix:@"genlive "]) [self _genLive:[cmd substringFromIndex:8]];
        else if ([cmd hasPrefix:@"tap "]) [self _tap:[cmd substringFromIndex:4]];
        else if ([cmd hasPrefix:@"shot "]) [self _shot:[cmd substringFromIndex:5]];
        else if ([cmd isEqualToString:@"kb"]) [self _kb];
        else if ([cmd isEqualToString:@"sheet"]) [self _sheet];
        else if ([cmd hasPrefix:@"sheetdo "]) [self _sheetDo:[cmd substringFromIndex:8]];
        else if ([cmd hasPrefix:@"sheetshot "]) [self _sheetShot:[cmd substringFromIndex:10]];
        else if ([cmd hasPrefix:@"set "]) [self _set:[cmd substringFromIndex:4]];
        else [self _log:@"unknown command (use ocr, ocrfile, scroll, autocapture, hid, state, cover, bubble, look, vibes, "
                         "ocrset <names>, gen <vibe name>, genlive <vibe name>, tap <x> <y>, shot <name>, kb, sheet, "
                         "sheetdo <step>, sheetshot <name> or set <key> <number>)"];
    } @catch (NSException *e) {
        [self _log:[@"failed: " stringByAppendingString:e.reason ?: @"exception"]];
    }
}

+ (void)_ocr {
    UIImage *img = [WPCapture captureNow];
    if (!img.CGImage) { [self _log:@"ocr: no screen image"]; return; }
    [self _log:[NSString stringWithFormat:@"ocr: front app %@, screen %zux%zu px", [WPHost frontmostBundleID] ?: @"(none)",
                CGImageGetWidth(img.CGImage), CGImageGetHeight(img.CGImage)]];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (int fast = 1; fast >= 0; fast--) {
            CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
            VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
            req.recognitionLevel = fast ? VNRequestTextRecognitionLevelFast : VNRequestTextRecognitionLevelAccurate;
            req.usesLanguageCorrection = NO;
            req.recognitionLanguages = @[@"en-US"];
            VNImageRequestHandler *h = [[VNImageRequestHandler alloc] initWithCGImage:img.CGImage options:@{}];
            NSError *err = nil;
            BOOL ok = [h performRequests:@[req] error:&err];
            [self _log:[NSString stringWithFormat:@"vision %@: ok=%d lines=%lu in %.0f ms%@", fast ? @"fast" : @"accurate",
                        ok, (unsigned long)req.results.count, (CFAbsoluteTimeGetCurrent() - t0) * 1000,
                        err ? [@", error: " stringByAppendingString:err.localizedDescription] : @""]];
        }
        for (int fast = 1; fast >= 0; fast--) {
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
            NSMutableString *raw = fast ? [NSMutableString string] : nil;
            if (raw) [WMOCR setDebugSink:raw];
            [WMOCR transcriptFromFrames:@[img] fast:(BOOL)fast completion:^(NSString *t, NSInteger n) {
                [self _log:[NSString stringWithFormat:@"pipeline %@: %ld messages, %lu characters in %.0f ms",
                            fast ? @"fast" : @"accurate", (long)n, (unsigned long)t.length,
                            (CFAbsoluteTimeGetCurrent() - t0) * 1000]];
                if (raw) {      // what the reader took each line for, counted: never a word of the screen
                    [WMOCR setDebugSink:nil];
                    NSString *keyboard = @"no keyboard";
                    NSCountedSet<NSString *> *kinds = [NSCountedSet set];
                    for (NSString *row in [raw componentsSeparatedByString:@"\n"]) {
                        NSString *line = [row stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                        if ([line hasPrefix:@"keyboard ("]) { keyboard = line; continue; }
                        NSRange bar = [line rangeOfString:@" | "];
                        if (bar.location == NSNotFound) continue;
                        NSString *head = [[line substringToIndex:bar.location]
                                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                        [kinds addObject:[head componentsSeparatedByString:@" "].lastObject ?: @"?"];
                    }
                    NSMutableArray<NSString *> *counts = [NSMutableArray array];
                    for (NSString *kind in [kinds.allObjects sortedArrayUsingSelector:@selector(compare:)])
                        [counts addObject:[NSString stringWithFormat:@"%@ %lu", kind, (unsigned long)[kinds countForObject:kind]]];
                    [self _log:[NSString stringWithFormat:@"reader: %@ | lines taken for: %@", keyboard,
                                counts.count ? [counts componentsJoinedByString:@", "] : @"(none)"]];
                }
                dispatch_semaphore_signal(done);
            }];
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)));
        }
    });
}

+ (void)_scroll {
    NSString *front = [WPHost frontmostBundleID] ?: @"(none)";
    if (![front isEqualToString:@"com.apple.Preferences"]) {
        [self _log:[NSString stringWithFormat:@"scroll: skipped, %@ is in front (open Settings first)", front]];
        return;
    }
    [self _log:[@"scroll: " stringByAppendingString:[WPScroll diagnostics]]];
    NSData *before = [WPCapture probeSignature];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL sent = [WPScroll swipeFrom:CGPointMake(0.5, 0.72) to:CGPointMake(0.5, 0.30) duration:0.30 hold:0.12];
        usleep(900000);
        dispatch_async(dispatch_get_main_queue(), ^{
            NSData *after = [WPCapture probeSignature];
            NSUInteger diff = 0, n = MIN(before.length, after.length);
            const uint8_t *a = before.bytes, *b = after.bytes;
            for (NSUInteger i = 0; i < n; i++) if (abs((int)a[i] - (int)b[i]) > 12) diff++;
            [self _log:[NSString stringWithFormat:@"scroll: sent=%d, %lu of %lu cells changed: %@", sent,
                        (unsigned long)diff, (unsigned long)n, diff > n / 20 ? @"THE SCREEN MOVED" : @"no movement"]];
        });
    });
}

+ (void)_autocapture {
    NSString *front = [WPHost frontmostBundleID] ?: @"(none)";
    if (![front isEqualToString:@"com.apple.Preferences"]) {
        [self _log:[NSString stringWithFormat:@"autocapture: skipped, %@ is in front (open Settings first)", front]];
        return;
    }
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    [self _log:@"autocapture: started"];
    [[WPBubble shared] selfTestAutoCapture:^(NSUInteger frames, NSInteger swipes, NSString *ended) {
        [WPSelfTest _log:[NSString stringWithFormat:@"autocapture: %lu screens, %ld swipes, ended by: %@, in %.1f s",
                          (unsigned long)frames, (long)swipes, ended, CFAbsoluteTimeGetCurrent() - t0]];
    }];
}

+ (NSString *)_stateLine {
    UIWindow *bubble = [WPBubble shared].window;
    CGFloat kb = [WPCapture keyboardTop];
    NSString *keyboard = kb < 0 ? @"unknown" : (kb >= 1 ? @"none" : [NSString stringWithFormat:@"from %.4f", (double)kb]);
    return [NSString stringWithFormat:@"front=%@ cover=%@ bubble=%@ sheet=%@ keyboard=%@ | %@",
            [WPHost frontmostBundleID] ?: @"(none)", [WPHost coverOverApp] ?: @"none",
            bubble ? (bubble.hidden ? @"hidden" : @"shown") : @"not built", [WPSheet windowState], keyboard,
            [WPHost coverDiagnostics]];
}

// Every window SpringBoard has, highest level first: class names and levels only.
+ (NSString *)_windows {
    NSMutableArray<NSString *> *rows = [NSMutableArray array];
    @try {
        SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
        NSArray<UIWindow *> *all = nil;
        if ([UIWindow respondsToSelector:s])
            all = ((id (*)(id, SEL, BOOL, BOOL))objc_msgSend)((id)[UIWindow class], s, YES, NO);
        all = [all sortedArrayUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
            if (a.windowLevel > b.windowLevel) return NSOrderedAscending;
            return a.windowLevel < b.windowLevel ? NSOrderedDescending : NSOrderedSame;
        }];
        for (UIWindow *w in all)
            [rows addObject:[NSString stringWithFormat:@"%g %@%@", (double)w.windowLevel, NSStringFromClass([w class]),
                             w.hidden ? @" (hidden)" : @""]];
    } @catch (__unused id e) {}
    return rows.count ? [rows componentsJoinedByString:@", "] : @"(no list)";
}

+ (void)_state {
    [self _log:[@"state: " stringByAppendingString:[self _stateLine]]];
    [self _log:[@"state: last cover changes: " stringByAppendingString:
                gRemembered.count ? [gRemembered componentsJoinedByString:@"; "] : @"(none since the respring)"]];
    [self _log:[@"state: windows by level: " stringByAppendingString:[self _windows]]];
}

+ (void)_cover {
    NSString *front = [WPHost frontmostBundleID] ?: @"(none)";
    if (![front isEqualToString:@"com.apple.Preferences"]) {
        [self _log:[NSString stringWithFormat:@"cover: skipped, %@ is in front (open Settings first)", front]];
        return;
    }
    NSString *already = [WPHost coverOverApp];
    if (already) {
        [self _log:[NSString stringWithFormat:@"cover: skipped, %@ is already over the app | %@", already,
                    [WPHost coverDiagnostics]]];
        return;
    }
    [self _log:[@"cover: before: " stringByAppendingString:[self _stateLine]]];
    [self _coverStep:0];
}

// Step 0: Notification Centre (a swipe down from the top edge, left of the island). Step 1: Control Centre (down
// from the top right corner). Each is timed from the moment the swipe begins, then swiped away from the bottom
// edge. Flags and timings only.
+ (void)_coverStep:(int)step {
    if (step > 1) { [self _log:[@"cover: after: " stringByAppendingString:[self _stateLine]]]; return; }
    NSString *front = [WPHost frontmostBundleID] ?: @"(none)";
    if (![front isEqualToString:@"com.apple.Preferences"]) {
        [self _log:[NSString stringWithFormat:@"cover: stopped, %@ is in front", front]];
        return;
    }
    NSString *what = step == 0 ? @"Notification Centre" : @"Control Centre";
    CGFloat x = step == 0 ? 0.25 : 0.92;
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    __block CFAbsoluteTime seenAt = 0;
    __block NSString *seenAs = nil;
    NSTimer *sampler = [NSTimer timerWithTimeInterval:0.04 repeats:YES block:^(NSTimer *t) {
        if (seenAt > 0) return;
        NSString *c = [WPHost coverOverApp];
        if (c) { seenAt = CFAbsoluteTimeGetCurrent(); seenAs = c; }
    }];
    [[NSRunLoop mainRunLoop] addTimer:sampler forMode:NSRunLoopCommonModes];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL sent = [WPScroll swipeFrom:CGPointMake(x, 0.001) to:CGPointMake(x, 0.80) duration:0.40 hold:0.15];
        usleep(1200000);
        dispatch_async(dispatch_get_main_queue(), ^{
            [sampler invalidate];
            NSString *now = [WPHost coverOverApp];
            NSString *seen = seenAt > 0
                ? [NSString stringWithFormat:@"seen as %@ %.2f s after the swipe began", seenAs, seenAt - t0]
                : @"NOT SEEN during the swipe";
            [self _log:[NSString stringWithFormat:@"cover: %@ pulled down (sent=%d): %@; now %@", what, (int)sent, seen,
                        [self _stateLine]]];
            if (!now) { [self _coverStep:step + 1]; return; }      // nothing came down: nothing to swipe away
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                [WPScroll swipeFrom:CGPointMake(0.5, 0.999) to:CGPointMake(0.5, 0.25) duration:0.30 hold:0.05];
                usleep(1200000);
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSString *left = [WPHost coverOverApp];
                    [self _log:[NSString stringWithFormat:@"cover: %@ swiped away: %@", what, [self _stateLine]]];
                    if (!left) [self _coverStep:step + 1];         // still covered: leave the phone alone
                });
            });
        });
    });
}

// Settings only. The bubble comes up the way a capture brings it up, and two things are checked at the window
// level it sits at: that it is really drawn (the fingerprint of the screen changed in the cells under it) and that
// a touch reaches it (a synthetic tap on it ends the capture: "ended by: tap"). The tap goes out well before the
// capture's first swipe (1 s in), so the two never share the synthetic finger.
+ (void)_bubble {
    NSString *front = [WPHost frontmostBundleID] ?: @"(none)";
    if (![front isEqualToString:@"com.apple.Preferences"]) {
        [self _log:[NSString stringWithFormat:@"bubble: skipped, %@ is in front (open Settings first)", front]];
        return;
    }
    if ([WPHost coverOverApp]) { [self _log:@"bubble: skipped, something lies over the app"]; return; }
    NSData *before = [WPCapture probeSignature];              // Settings is not a Wingman app: no bubble in this one
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    [[WPBubble shared] selfTestAutoCapture:^(NSUInteger frames, NSInteger swipes, NSString *ended) {
        [WPSelfTest _log:[NSString stringWithFormat:@"bubble: capture ended by: %@ after %.1f s, %ld swipes: %@", ended,
                          CFAbsoluteTimeGetCurrent() - t0, (long)swipes,
                          [ended isEqualToString:@"tap"] ? @"THE TAP REACHED THE BUBBLE" : @"the tap did not reach the bubble"]];
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIWindow *w = [WPBubble shared].window;
        CGSize screen = [UIScreen mainScreen].bounds.size;
        CGRect f = w.frame;
        NSData *after = [WPCapture probeSignature];
        NSUInteger under = 0, changed = 0, elsewhere = 0;
        if (before.length == 24 * 48 && after.length == 24 * 48 && screen.width > 1 && screen.height > 1) {
            const uint8_t *a = before.bytes, *b = after.bytes;
            int c0 = (int)floor(CGRectGetMinX(f) / screen.width * 24), c1 = (int)floor((CGRectGetMaxX(f) - 1) / screen.width * 24);
            int r0 = (int)floor(CGRectGetMinY(f) / screen.height * 48), r1 = (int)floor((CGRectGetMaxY(f) - 1) / screen.height * 48);
            for (int y = 0; y < 48; y++) {
                for (int x = 0; x < 24; x++) {
                    BOOL inside = x >= c0 && x <= c1 && y >= r0 && y <= r1;
                    BOOL differs = abs((int)a[y * 24 + x] - (int)b[y * 24 + x]) > 12;
                    if (inside) { under++; if (differs) changed++; }
                    else if (differs) elsewhere++;
                }
            }
        }
        [self _log:[NSString stringWithFormat:@"bubble: level %g, %@; %lu of the %lu cells under it changed when it came up "
                    @"(%lu elsewhere): %@", (double)w.windowLevel, w.hidden ? @"hidden" : @"showing", (unsigned long)changed,
                    (unsigned long)under, (unsigned long)elsewhere, changed > 0 ? @"IT IS DRAWN ON SCREEN" : @"not seen on screen"]];
        if (screen.width < 1 || screen.height < 1) return;
        CGPoint p = CGPointMake(CGRectGetMidX(f) / screen.width, CGRectGetMidY(f) / screen.height);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [WPScroll swipeFrom:p to:p duration:0.05 hold:0.0];    // down and up on the spot: a tap
        });
    });
}

+ (void)_look {
    [WPLook reload];
    [[WPBubble shared] refreshLook];
    [self _log:[@"look: " stringByAppendingString:[WPLook diagnostics]]];
    [WPStyle reload];
    [self _log:[@"look: the sheet: " stringByAppendingString:[WPStyle diagnostics]]];
    NSString *dir = [kWPTestDir stringByAppendingPathComponent:@"log"];
    int wrote = 0;
    for (int rec = 0; rec < 2; rec++) {
        UIImage *img = [WPLook bubbleImageOfSize:52 recording:(rec == 1)];
        NSData *png = img ? UIImagePNGRepresentation(img) : nil;
        NSString *name = rec ? @"bubble_capturing.png" : @"bubble_idle.png";
        if (png && [png writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES]) wrote++;
    }
    [self _log:[NSString stringWithFormat:@"look: %d pictures of the bubble written (log/bubble_idle.png, log/bubble_capturing.png)",
                wrote]];
}

// Every vibe has a name, an emoji and a brief, and the code that works out which message a reply answers gives
// the right reading for made-up chats. One line per check.
+ (void)_vibes {
    for (NSString *line in [[WMPrompts selfCheck] componentsSeparatedByString:@"\n"])
        if (line.length) [self _log:[@"vibes: " stringByAppendingString:line]];
}

// A real generation for each made-up chat in test/, with the provider, key and model set in Wingman: the whole
// path a tap on a chip takes (reader, prompt, the model, the reply cleaner). It spends API credit, so it is only
// run when the owner has said so. The replies go to log/gen.txt; the log itself gets counts only.
static NSArray<NSString *> *gWPLastGen;     // "gen ... again": what the last gen wrote, as if on the sheet (1.0.82)
+ (void)_gen:(NSString *)request {
    // "gen <vibe>", "gen <vibe> | <what I would type in the context box>", or with a third part,
    // "gen <vibe> | <typed, may be empty> | <part of a picture's name>", for one of the pictures only
    NSArray<NSString *> *parts = [request componentsSeparatedByString:@"|"];
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *vibe = [parts[0] stringByTrimmingCharactersInSet:spaces];
    NSString *typed = parts.count > 1 ? [parts[1] stringByTrimmingCharactersInSet:spaces] : @"";
    NSString *only = parts.count > 2 ? [parts[2] stringByTrimmingCharactersInSet:spaces] : @"";
    // a fourth part, options: "long" (the Longer length), "brief" (test/brief.txt as this vibe's brief for this run)
    NSArray<NSString *> *opts = parts.count > 3
        ? [[parts[3] lowercaseString] componentsSeparatedByCharactersInSet:spaces] : @[];
    BOOL longer = [opts containsObject:@"long"];
    NSInteger hour = -1;                    // "hour=7": the hour the prompt is told, for the vibes that go by the clock
    for (NSString *o in opts) if ([o hasPrefix:@"hour="]) hour = [[o substringFromIndex:5] integerValue];
    NSInteger count = 0;                    // "count=5": how many replies are asked for (0: the three of old)
    for (NSString *o in opts) if ([o hasPrefix:@"count="]) count = [[o substringFromIndex:6] integerValue];
    NSString *app = nil;                    // "app=whatsapp": the prompt is told the chat is in that app
    for (NSString *o in opts) if ([o hasPrefix:@"app="]) app = [o substringFromIndex:4];
    NSString *appID = [app isEqualToString:@"whatsapp"] ? @"net.whatsapp.WhatsApp" : (app.length ? app : nil);
    WMRefine refineHow = [opts containsObject:@"shorter"] ? WMRefineShorter : [opts containsObject:@"bolder"] ? WMRefineBolder
                       : [opts containsObject:@"like"] ? WMRefineLike : WMRefineNone;
    NSString *refineText = nil;             // a second round on a made-up reply, as the sheet's Refine does it
    if (refineHow != WMRefineNone) {
        refineText = [[NSString stringWithContentsOfFile:[kWPTestDir stringByAppendingPathComponent:@"test/refine.txt"]
                                                encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:spaces];
        if (refineText.length < 10) { [self _log:@"gen: test/refine.txt is missing or too short"]; return; }
    }
    NSString *testBrief = nil;
    if ([opts containsObject:@"brief"]) {
        testBrief = [[NSString stringWithContentsOfFile:[kWPTestDir stringByAppendingPathComponent:@"test/brief.txt"]
                                               encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:spaces];
        if (testBrief.length < 200) { [self _log:@"gen: test/brief.txt is missing or too short"]; return; }
    }
    BOOL again = [opts containsObject:@"again"];   // a new set: the replies the last gen wrote are shown already
    NSArray<NSString *> *shown = again ? gWPLastGen : nil;
    if (again && shown.count == 0) { [self _log:@"gen: again, but no earlier gen in this session to go on"]; return; }
    NSString *(^plain)(NSString *) = ^NSString *(NSString *t) {
        return [[t lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
    };
    NSInteger found = -1;
    for (NSInteger m = 0; m < WMReplyModeCount && found < 0; m++)
        if ([plain([WMPrompts labelForMode:(WMReplyMode)m]) isEqualToString:plain(vibe)]) found = m;
    if (found < 0) { [self _log:@"gen: no vibe with that name"]; return; }
    WMReplyMode mode = (WMReplyMode)found;
    NSString *label = [WMPrompts labelForMode:mode];
    NSString *dir = [kWPTestDir stringByAppendingPathComponent:@"test"];
    NSArray<NSString *> *names = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]
                                  sortedArrayUsingSelector:@selector(compare:)];
    NSString *outPath = [kWPTestDir stringByAppendingPathComponent:@"log/gen.txt"];
    WMAPIProvider provider = [WMSettings shared].provider;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableString *report = [NSMutableString string];
        NSString *before = [NSString stringWithContentsOfFile:outPath encoding:NSUTF8StringEncoding error:nil];
        if (before.length) [report appendString:before];
        NSUInteger asked = 0, answered = 0;
        for (NSString *name in names) {
            if (only.length && [name rangeOfString:only].location == NSNotFound) continue;
            UIImage *img = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:name]];
            if (!img.CGImage) continue;
            asked++;
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block NSArray<NSString *> *got = nil;
            __block NSString *why = nil;
            CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
            [WMOCR transcriptFromFrames:@[img] fast:(provider != WMAPIProviderDeepSeek)
                             completion:^(NSString *t, NSInteger linesRead) {
                [WMPrompts setTestBrief:testBrief forMode:mode];
                [WMPrompts setTestHour:hour];
                [WMApps setTestFrontApp:appID];
                [WMPrompts setReplyCount:count];     // the option (up to 1.0.76 the reader's own count, of the same name, hid it)
                [WMPrompts setRefine:refineText how:refineHow];
                [WMPrompts setShown:shown];
                [[WMAPIClient shared] generateRepliesWithProvider:provider frames:@[img] transcript:t ?: @""
                                                          context:typed mode:mode
                                                           length:longer ? WMReplyLengthLong : WMReplyLengthShort
                                                       completion:^(NSArray<NSString *> *replies, NSError *err) {
                    got = replies;
                    why = err.localizedDescription;
                    dispatch_semaphore_signal(done);
                }];
                [WMPrompts setRefine:nil how:WMRefineNone];      // the prompt was put together inside that call
                [WMPrompts setShown:nil];
            }];
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(150 * NSEC_PER_SEC)));
            if (got.count) answered++;
            if (got.count) gWPLastGen = shown.count ? [got arrayByAddingObjectsFromArray:shown] : [got copy];  // newest first
            [WMPrompts setTestBrief:nil forMode:mode];
            [WMPrompts setTestHour:-1];
            [WMApps setTestFrontApp:nil];
            [WMPrompts setReplyCount:0];
            [report appendFormat:@"=== %@ | %@ | %@%@ | %.0f s%@\n%@\n\n", label, name, longer ? @"long" : @"short",
             [NSString stringWithFormat:@"%@%@%@%@%@%@", testBrief ? @" | test brief" : @"",
              appID ? [NSString stringWithFormat:@" | in %@", appID] : @"",
              hour >= 0 ? [NSString stringWithFormat:@" | told it is %ld:30", (long)hour] : @"",
              count > 0 ? [NSString stringWithFormat:@" | %ld asked for, %lu came", (long)count, (unsigned long)got.count] : @"",
              refineHow == WMRefineShorter ? @" | second round, shorter" : refineHow == WMRefineBolder ? @" | second round, bolder"
              : refineHow == WMRefineLike ? @" | second round, more like it" : @"",
              shown.count ? [NSString stringWithFormat:@" | again, %lu already shown", (unsigned long)shown.count] : @""],
             CFAbsoluteTimeGetCurrent() - t0,
             typed.length ? [@" | typed: " stringByAppendingString:typed] : @"",
             got.count ? [got componentsJoinedByString:@"\n"]
                       : [@"(no replies) " stringByAppendingString:why ?: @"timed out"]];
        }
        [report writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [self _log:[NSString stringWithFormat:@"gen: %@, %lu made-up chats asked, %lu answered (replies in log/gen.txt)",
                    label, (unsigned long)asked, (unsigned long)answered]];
    });
}

#pragma mark - a live test in the dating app in front (only on the owner's word)

static NSArray<NSData *> *gLiveFrames;      // the last live capture, shrunk JPEGs, in memory only

+ (void)_genLive:(NSString *)request {
    NSArray<NSString *> *parts = [request componentsSeparatedByString:@"|"];
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *vibe = [parts[0] stringByTrimmingCharactersInSet:spaces];
    if ([vibe isEqualToString:@"clear"]) {
        gLiveFrames = nil;
        [WMPrompts setTestBrief:nil forMode:(WMReplyMode)0];
        [self _log:@"genlive: kept screens and test brief forgotten"];
        return;
    }
    NSString *typed = parts.count > 1 ? [parts[1] stringByTrimmingCharactersInSet:spaces] : @"";
    NSArray<NSString *> *opts = parts.count > 2
        ? [[parts[2] lowercaseString] componentsSeparatedByCharactersInSet:spaces] : @[];
    BOOL longer = [opts containsObject:@"long"], reuse = [opts containsObject:@"reuse"], brief = [opts containsObject:@"brief"];
    NSString *(^plain)(NSString *) = ^NSString *(NSString *t) {
        return [[t lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
    };
    NSInteger found = -1;
    for (NSInteger m = 0; m < WMReplyModeCount && found < 0; m++)
        if ([plain([WMPrompts labelForMode:(WMReplyMode)m]) isEqualToString:plain(vibe)]) found = m;
    if (found < 0) { [self _log:@"genlive: no vibe with that name"]; return; }
    WMReplyMode mode = (WMReplyMode)found;
    NSString *label = [WMPrompts labelForMode:mode];
    NSString *testBrief = nil;
    if (brief) {
        testBrief = [[NSString stringWithContentsOfFile:[kWPTestDir stringByAppendingPathComponent:@"test/brief.txt"]
                                               encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:spaces];
        if (testBrief.length < 200) { [self _log:@"genlive: test/brief.txt is missing or too short"]; return; }
    }
    WMReplyLength length = longer ? WMReplyLengthLong : WMReplyLengthShort;
    WMAPIProvider provider = [WMSettings shared].provider;
    NSString *outPath = [kWPTestDir stringByAppendingPathComponent:@"log/gen.txt"];

    void (^run)(NSArray<UIImage *> *, NSString *) = ^(NSArray<UIImage *> *frames, NSString *how) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block NSArray<NSString *> *got = nil;
            __block NSString *why = nil, *read = nil;
            CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
            [WMOCR readFrames:frames fast:(provider != WMAPIProviderDeepSeek)
                   completion:^(NSString *t, NSInteger count, NSArray<UIImage *> *ordered) {
                read = t;
                [WMPrompts setTestBrief:testBrief forMode:mode];
                [[WMAPIClient shared] generateRepliesWithProvider:provider frames:ordered ?: frames transcript:t ?: @""
                                                          context:typed mode:mode length:length
                                                       completion:^(NSArray<NSString *> *replies, NSError *err) {
                    got = replies;
                    why = err.localizedDescription;
                    dispatch_semaphore_signal(done);
                }];
            }];
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(170 * NSEC_PER_SEC)));
            [WMPrompts setTestBrief:nil forMode:mode];
            NSMutableString *report = [NSMutableString string];
            NSString *before = [NSString stringWithContentsOfFile:outPath encoding:NSUTF8StringEncoding error:nil];
            if (before.length) [report appendString:before];
            [report appendFormat:@"=== %@ | live, %lu screens (%@) | %@ | %.0f s%@%@\n", label, (unsigned long)frames.count, how,
             longer ? @"long" : @"short", CFAbsoluteTimeGetCurrent() - t0,
             testBrief ? @" | test brief" : @"", typed.length ? [@" | typed: " stringByAppendingString:typed] : @""];
            if (!reuse) [report appendFormat:@"--- what my phone read off the screens ---\n%@\n", read.length ? read : @"(nothing)"];
            [report appendString:@"--- replies ---\n"];
            if (got.count) for (NSString *r in got) [report appendFormat:@"[%lu characters] %@\n", (unsigned long)r.length, r];
            else [report appendFormat:@"(no replies) %@\n", why ?: @"timed out"];
            [report appendString:@"\n"];
            [report writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [self _log:[NSString stringWithFormat:@"genlive: %@, %lu screens, %lu replies (in log/gen.txt)", label,
                        (unsigned long)frames.count, (unsigned long)got.count]];
        });
    };

    if (reuse) {
        NSMutableArray<UIImage *> *frames = [NSMutableArray array];
        for (NSData *d in gLiveFrames) { UIImage *i = [UIImage imageWithData:d]; if (i) [frames addObject:i]; }
        if (!frames.count) { [self _log:@"genlive: no screens kept, run it without reuse first"]; return; }
        run(frames, @"kept");
        return;
    }
    NSString *front = [WPHost frontmostBundleID] ?: @"(none)";
    NSString *cover = [WPHost coverOverApp];
    if ([WMApps kindForBundleID:front] != WMAppKindDating || cover) {
        [self _log:[NSString stringWithFormat:@"genlive: skipped, %@ is in front%@ (open her profile in the dating app first)",
                    front, cover ? [@", under " stringByAppendingString:cover] : @""]];
        return;
    }
    [self _log:@"genlive: capture started"];
    [[WPBubble shared] selfTestLiveCapture:^(NSArray<UIImage *> *frames, NSInteger swipes, NSString *ended) {
        [WPSelfTest _log:[NSString stringWithFormat:@"genlive: %lu screens, %ld swipes, ended by: %@",
                          (unsigned long)frames.count, (long)swipes, ended]];
        if (!frames.count) return;
        NSMutableArray<NSData *> *keep = [NSMutableArray array];
        for (UIImage *f in frames) {
            @autoreleasepool {
                CGFloat k = MIN(1.0, 1568.0 / MAX(f.size.width * f.scale, f.size.height * f.scale));
                CGSize sz = CGSizeMake(floor(f.size.width * f.scale * k), floor(f.size.height * f.scale * k));
                UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
                fmt.scale = 1; fmt.opaque = YES;
                UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
                                  imageWithActions:^(UIGraphicsImageRendererContext *c) {
                    [f drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
                }];
                NSData *d = UIImageJPEGRepresentation(small, 0.85);
                if (d) [keep addObject:d];
            }
        }
        gLiveFrames = keep;
        run(frames, [NSString stringWithFormat:@"%ld swipes, ended by: %@", (long)swipes, ended]);
    }];
}

#pragma mark - the real keyboard (Settings only)

// Only while Settings is in front with nothing over it: a test touch or a test picture never meets a chat.
+ (BOOL)_settingsInFront:(NSString *)what {
    NSString *front = [WPHost frontmostBundleID] ?: @"(none)";
    NSString *cover = [WPHost coverOverApp];
    if ([front isEqualToString:@"com.apple.Preferences"] && !cover) return YES;
    [self _log:[NSString stringWithFormat:@"%@: skipped, %@ is in front%@ (open Settings first)", what, front,
                cover ? [@", under " stringByAppendingString:cover] : @""]];
    return NO;
}

+ (void)_tap:(NSString *)args {
    if (![self _settingsInFront:@"tap"]) return;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *a in [args componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])
        if (a.length) [parts addObject:a];
    CGFloat x = parts.count == 2 ? parts[0].doubleValue : 0, y = parts.count == 2 ? parts[1].doubleValue : 0;
    if (x <= 0 || x >= 1 || y <= 0 || y >= 1) { [self _log:@"tap: needs two numbers between 0 and 1"]; return; }
    CGPoint p = CGPointMake(x, y);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL sent = [WPScroll swipeFrom:p to:p duration:0.05 hold:0.0];     // down and up on the spot
        [self _log:[NSString stringWithFormat:@"tap: at %.3f %.3f, sent=%d", (double)x, (double)y, (int)sent]];
    });
}

+ (void)_shot:(NSString *)args {
    if (![self _settingsInFront:@"shot"]) return;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *a in [args componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])
        if (a.length) [parts addObject:a];
    NSMutableString *name = [NSMutableString string];
    NSCharacterSet *okay = [NSCharacterSet characterSetWithCharactersInString:
                            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
    NSString *raw = parts.count ? parts[0] : @"";
    for (NSUInteger i = 0; i < raw.length && name.length < 24; i++)
        if ([okay characterIsMember:[raw characterAtIndex:i]]) [name appendFormat:@"%C", [raw characterAtIndex:i]];
    if (name.length == 0) { [self _log:@"shot: needs a name (letters, digits, _)"]; return; }
    CGFloat from = parts.count > 1 ? parts[1].doubleValue : 0.5;
    from = MIN(0.9, MAX(0.4, from));           // never the top of the screen: Settings shows the owner's name there
    UIImage *img = [WPCapture captureNow];
    CGImageRef cg = img.CGImage;
    if (!cg) { [self _log:@"shot: no screen image"]; return; }
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    size_t y0 = (size_t)floor((double)h * from);
    CGImageRef part = CGImageCreateWithImageInRect(cg, CGRectMake(0, (CGFloat)y0, (CGFloat)w, (CGFloat)(h - y0)));
    NSData *png = part ? UIImagePNGRepresentation([UIImage imageWithCGImage:part]) : nil;
    if (part) CGImageRelease(part);
    NSString *path = [[kWPTestDir stringByAppendingPathComponent:@"log"]
                      stringByAppendingPathComponent:[name stringByAppendingString:@".png"]];
    BOOL ok = png && [png writeToFile:path atomically:YES];
    [self _log:[NSString stringWithFormat:@"shot: %@ log/%@.png, rows %zu to %zu of a %zu x %zu screen",
                ok ? @"wrote" : @"could NOT write", name, y0, h, w, h]];
}

#pragma mark - the reply sheet itself (Settings only, nothing sent to a model)

+ (void)_sheet {
    if (![self _settingsInFront:@"sheet"]) return;
    [WPSheet selfTestOpen];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self _log:[@"sheet: " stringByAppendingString:[WPSheet selfTestDo:@"info"]]];
    });
}

+ (void)_sheetDo:(NSString *)step {
    if (![self _settingsInFront:@"sheetdo"]) return;
    NSString *said = [WPSheet selfTestDo:step];
    [self _log:[NSString stringWithFormat:@"sheetdo %@: %@", step, said]];
}

+ (void)_sheetShot:(NSString *)args {
    if (![self _settingsInFront:@"sheetshot"]) return;
    CGRect f = [WPSheet selfTestFrame];
    if (CGRectIsEmpty(f)) { [self _log:@"sheetshot: no sheet is showing"]; return; }
    NSMutableString *name = [NSMutableString string];
    NSCharacterSet *okay = [NSCharacterSet characterSetWithCharactersInString:
                            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"];
    NSString *raw = [args stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    for (NSUInteger i = 0; i < raw.length && name.length < 24; i++)
        if ([okay characterIsMember:[raw characterAtIndex:i]]) [name appendFormat:@"%C", [raw characterAtIndex:i]];
    if (name.length == 0) { [self _log:@"sheetshot: needs a name (letters, digits, _)"]; return; }
    UIImage *img = [WPCapture captureNow];
    CGImageRef cg = img.CGImage;
    CGSize screen = [UIScreen mainScreen].bounds.size;
    if (!cg || screen.height < 1) { [self _log:@"sheetshot: no screen image"]; return; }
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    CGFloat k = (CGFloat)h / screen.height;
    size_t y0 = (size_t)floor(MAX(0, CGRectGetMinY(f) - 30) * k);     // with a strip of what is behind, above its top edge
    if (y0 >= h) { [self _log:@"sheetshot: the sheet is off the screen"]; return; }
    CGImageRef part = CGImageCreateWithImageInRect(cg, CGRectMake(0, (CGFloat)y0, (CGFloat)w, (CGFloat)(h - y0)));
    NSData *jpeg = nil;
    if (part) {
        CGSize half = CGSizeMake(floor((CGFloat)w / 2), floor((CGFloat)(h - y0) / 2));
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
        fmt.scale = 1;
        fmt.opaque = YES;
        UIImage *whole = [UIImage imageWithCGImage:part];
        jpeg = [[[UIGraphicsImageRenderer alloc] initWithSize:half format:fmt] JPEGDataWithCompressionQuality:0.85
                    actions:^(UIGraphicsImageRendererContext *rc) {
            [whole drawInRect:CGRectMake(0, 0, half.width, half.height)];
        }];
        CGImageRelease(part);
    }
    NSString *path = [[kWPTestDir stringByAppendingPathComponent:@"log"]
                      stringByAppendingPathComponent:[name stringByAppendingString:@".jpg"]];
    BOOL ok = jpeg && [jpeg writeToFile:path atomically:YES];
    [self _log:[NSString stringWithFormat:@"sheetshot: %@ log/%@.jpg, rows %zu to %zu of a %zu x %zu screen, at half size",
                ok ? @"wrote" : @"could NOT write", name, y0, h, w, h]];
}

+ (void)_set:(NSString *)args {
    if (![self _settingsInFront:@"set"]) return;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *a in [args componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])
        if (a.length) [parts addObject:a];
    NSArray<NSString *> *known = @[ @"plusPalette", @"plusGlass", @"plusGlassBlur", @"plusGlassClear", @"plusGlassSystem",
                                    @"plusTapWrites", @"plusReplyCount", @"plusVibeOrder", @"plusGlassAuto", @"plusStayOpen",
                                    @"plusFavourites" ];
    if (parts.count != 2 || ![known containsObject:parts[0]]) {
        [self _log:[@"set: needs one of these and a number: " stringByAppendingString:[known componentsJoinedByString:@", "]]];
        return;
    }
    [[WMSettings shared] setValue:@(parts[1].doubleValue) forSettingKey:parts[0]];
    [WPStyle reload];
    [self _log:[NSString stringWithFormat:@"set: %@ = %@; %@", parts[0], parts[1], [WPSheet selfTestDo:@"refresh"]]];
}

+ (void)_keyboardNote:(NSNotification *)n {
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ f = [NSDateFormatter new]; f.dateFormat = @"HH:mm:ss"; gKBNotes = [NSMutableArray array]; });
    NSValue *end = n.userInfo[UIKeyboardFrameEndUserInfoKey];
    id local = n.userInfo[@"UIKeyboardIsLocalUserInfoKey"];
    NSString *what = [[n.name stringByReplacingOccurrencesOfString:@"UIKeyboard" withString:@""]
                      stringByReplacingOccurrencesOfString:@"Notification" withString:@""];
    [gKBNotes addObject:[NSString stringWithFormat:@"%@ %@ end=%@ local=%@", [f stringFromDate:[NSDate date]], what,
                         end ? NSStringFromCGRect(end.CGRectValue) : @"-", local ?: @"-"]];
    while (gKBNotes.count > 8) [gKBNotes removeObjectAtIndex:0];
}

// What a method without arguments returns, as text: a BOOL, a number, a CGRect, a CGSize, or an object's class
// and the start of its description.
static NSString *WPCallText(id target, NSString *selName) {
    SEL sel = NSSelectorFromString(selName);
    if (!target) return @"(no object)";
    if (![target respondsToSelector:sel]) return @"n/a";
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2) return @"(takes arguments)";
    const char *rt = sig.methodReturnType;
    @try {
        if (!strcmp(rt, "B") || !strcmp(rt, "c"))
            return ((BOOL (*)(id, SEL))objc_msgSend)(target, sel) ? @"YES" : @"NO";
        if (!strcmp(rt, @encode(CGRect)))
            return NSStringFromCGRect(((CGRect (*)(id, SEL))objc_msgSend)(target, sel));
        if (!strcmp(rt, @encode(CGSize)))
            return NSStringFromCGSize(((CGSize (*)(id, SEL))objc_msgSend)(target, sel));
        if (!strcmp(rt, "d"))
            return [NSString stringWithFormat:@"%g", ((double (*)(id, SEL))objc_msgSend)(target, sel)];
        if (!strcmp(rt, "q") || !strcmp(rt, "Q"))
            return [NSString stringWithFormat:@"%lld", ((long long (*)(id, SEL))objc_msgSend)(target, sel)];
        if (!strcmp(rt, "i") || !strcmp(rt, "I"))
            return [NSString stringWithFormat:@"%d", ((int (*)(id, SEL))objc_msgSend)(target, sel)];
        if (rt[0] == '@') {
            id v = ((id (*)(id, SEL))objc_msgSend)(target, sel);
            if (!v) return @"nil";
            NSString *d = [v description] ?: @"";
            d = [[d componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
            if (d.length > 260) d = [[d substringToIndex:260] stringByAppendingString:@"..."];
            return [NSString stringWithFormat:@"<%@> %@", NSStringFromClass([v class]), d];
        }
    } @catch (__unused id e) { return @"(threw)"; }
    return [NSString stringWithFormat:@"(type %s)", rt];
}

static id WPCallObject(id target, NSString *selName) {
    SEL sel = NSSelectorFromString(selName);
    if (!target || ![target respondsToSelector:sel]) return nil;
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2 || sig.methodReturnType[0] != '@') return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(target, sel); } @catch (__unused id e) { return nil; }
}

+ (void)_kb {
    if (![self _settingsInFront:@"kb"]) return;
    [self _log:[NSString stringWithFormat:@"kb: screen %@; notifications that reached SpringBoard: %@",
                NSStringFromCGSize([UIScreen mainScreen].bounds.size),
                gKBNotes.count ? [gKBNotes componentsJoinedByString:@"; "] : @"(none since the respring)"]];
    NSArray<NSString *> *asks = @[ @"isOnScreen", @"keyboardVisible", @"keyboardActive", @"keyboardOnScreen",
        @"isKeyboardOnScreen", @"visiblePeripheralFrame", @"_inputViewRectToAvoid", @"keyboardFrameIncludingRemoteIAV",
        @"lastKnownKeyboardFrame", @"currentUIState", @"currentClientState", @"frame" ];
    NSArray<NSArray<NSString *> *> *objects = @[
        @[ @"UIKeyboard", @"" ], @[ @"UIKeyboard", @"activeKeyboard" ],
        @[ @"UIPeripheralHost", @"" ], @[ @"UIPeripheralHost", @"sharedInstance" ],
        @[ @"_UIRemoteKeyboards", @"sharedRemoteKeyboards" ],
        @[ @"_UIKeyboardArbiterClient", @"automaticSharedArbiterClient" ],
        @[ @"_UIKeyboardArbiterClient", @"automaticKeyboardArbiterClient" ],
        @[ @"UIKeyboardSceneDelegate", @"activeKeyboardSceneDelegate" ],
    ];
    for (NSArray<NSString *> *o in objects) {
        Class cls = NSClassFromString(o[0]);
        id target = o[1].length ? WPCallObject((id)cls, o[1]) : (id)cls;
        NSString *label = o[1].length ? [NSString stringWithFormat:@"[%@ %@]", o[0], o[1]] : o[0];
        if (!cls) { [self _log:[NSString stringWithFormat:@"kb: %@: no such class", label]]; continue; }
        if (!target) { [self _log:[NSString stringWithFormat:@"kb: %@: nil", label]]; continue; }
        NSMutableArray<NSString *> *got = [NSMutableArray array];
        for (NSString *ask in asks) {
            if ([ask isEqualToString:@"frame"] && target == (id)cls) continue;
            NSString *t = WPCallText(target, ask);
            if (![t isEqualToString:@"n/a"]) [got addObject:[NSString stringWithFormat:@"%@=%@", ask, t]];
        }
        @try {      // the two that take an argument
            SEL inter = NSSelectorFromString(@"intersectionHeightForWindowScene:");
            UIWindowScene *scene = [WPBubble shared].window.windowScene;
            if (scene && [target respondsToSelector:inter])
                [got addObject:[NSString stringWithFormat:@"intersectionHeightForWindowScene:=%g",
                                (double)((CGFloat (*)(id, SEL, id))objc_msgSend)(target, inter, scene)]];
            SEL vis = NSSelectorFromString(@"visibleFrameInView:");
            if ([target respondsToSelector:vis])
                [got addObject:[NSString stringWithFormat:@"visibleFrameInView:nil=%@",
                                NSStringFromCGRect(((CGRect (*)(id, SEL, id))objc_msgSend)(target, vis, nil))]];
        } @catch (__unused id e) { [got addObject:@"(an argument call threw)"]; }
        [self _log:[NSString stringWithFormat:@"kb: %@ <%@>: %@", label, NSStringFromClass([target class]),
                    got.count ? [got componentsJoinedByString:@", "] : @"answers none of the questions"]];
    }
    @try {      // what the keyboard's owner last told every process: the keyboard alone, and with the bar an app adds
        id client = WPCallObject((id)NSClassFromString(@"_UIKeyboardArbiterClient"), @"automaticSharedArbiterClient");
        id info = WPCallObject(client, @"currentClientState");
        NSString *d = [[[info description] componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]
                       componentsJoinedByString:@" "] ?: @"nil";
        if (d.length > 1500) d = [d substringToIndex:1500];
        [self _log:[NSString stringWithFormat:@"kb: client state: keyboardPosition=%@ keyboardPositionWithIAV=%@ "
                    "keyboardOnScreen=%@ | %@", WPCallText(info, @"keyboardPosition"),
                    WPCallText(info, @"keyboardPositionWithIAV"), WPCallText(info, @"keyboardOnScreen"), d]];
    } @catch (__unused id e) {}
    [self _log:[NSString stringWithFormat:@"kb: the capture would be told: keyboard top %.4f", (double)[WPCapture keyboardTop]]];
    // windows that have to do with the keyboard, with their frames
    NSMutableArray<NSString *> *wins = [NSMutableArray array];
    @try {
        SEL s = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
        NSArray<UIWindow *> *all = nil;
        if ([UIWindow respondsToSelector:s])
            all = ((id (*)(id, SEL, BOOL, BOOL))objc_msgSend)((id)[UIWindow class], s, YES, NO);
        for (UIWindow *w in all) {
            NSString *c = NSStringFromClass([w class]);
            if ([c containsString:@"Keyboard"] || [c containsString:@"TextEffects"] || [c containsString:@"InputWindow"])
                [wins addObject:[NSString stringWithFormat:@"%@ %@%@ level %g", c, NSStringFromCGRect(w.frame),
                                 w.hidden ? @" hidden" : @"", (double)w.windowLevel]];
        }
    } @catch (__unused id e) {}
    [self _log:[@"kb: keyboard windows in SpringBoard: " stringByAppendingString:
                wins.count ? [wins componentsJoinedByString:@"; "] : @"(none)"]];
}

// Several pictures from test/ read as ONE capture, in the order they are named (the order "taken"). Appends what
// came of it to log/ocrset.txt: which way round the screens were read, the transcript, what the prompt is told.
+ (void)_ocrSet:(NSString *)list {
    NSString *dir = [kWPTestDir stringByAppendingPathComponent:@"test"];
    NSMutableArray<UIImage *> *frames = [NSMutableArray array];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *name in [list componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]) {
        if (name.length == 0 || [name containsString:@"/"] || [name containsString:@".."]) continue;
        UIImage *img = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:name]];
        if (!img.CGImage) { [self _log:[NSString stringWithFormat:@"ocrset: no picture named %@", name]]; return; }
        [frames addObject:img];
        [names addObject:name];
    }
    if (frames.count < 1) { [self _log:@"ocrset: needs picture names from test/"]; return; }
    NSString *outPath = [kWPTestDir stringByAppendingPathComponent:@"log/ocrset.txt"];
    NSMutableString *raw = [NSMutableString string];
    [WMOCR setMaxParallelPasses:1];                 // the sink is one string: one frame at a time writes to it
    [WMOCR setDebugSink:raw];
    [WMOCR readFrames:frames fast:YES completion:^(NSString *t, NSInteger count, NSArray<UIImage *> *ordered) {
        [WMOCR setDebugSink:nil];
        [WMOCR setMaxParallelPasses:2];
        NSMutableArray<NSString *> *order = [NSMutableArray array];
        for (UIImage *img in ordered) {
            NSUInteger at = [frames indexOfObjectIdenticalTo:img];
            [order addObject:at == NSNotFound ? @"?" : names[at]];
        }
        NSString *screens = @"";
        for (NSString *row in [raw componentsSeparatedByString:@"\n"])
            if ([row containsString:@"screens:"])
                screens = [row stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *before = [NSString stringWithContentsOfFile:outPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
        NSString *entry = [NSString stringWithFormat:@"=== %@ (%ld messages)\ngiven to the model as: %@\n%@\n%@\n"
                           "--- what the prompt is told\n%@\n\n", [names componentsJoinedByString:@" "], (long)count,
                           [order componentsJoinedByString:@" "], screens, t ?: @"(nothing read)",
                           [WMPrompts standingForTranscript:t] ?: @"(no chat lines)"];
        [[before stringByAppendingString:entry] writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [self _log:[NSString stringWithFormat:@"ocrset: %lu pictures read as one capture, %ld messages (log/ocrset.txt)",
                    (unsigned long)frames.count, (long)count]];
    }];
}

+ (void)_ocrFiles {
    NSString *dir = [kWPTestDir stringByAppendingPathComponent:@"test"];
    NSArray<NSString *> *names = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]
                                  sortedArrayUsingSelector:@selector(compare:)];
    NSString *outPath = [kWPTestDir stringByAppendingPathComponent:@"log/ocrfile.txt"];
    // test/keyboard.txt, when there: "picture name, space, the keyboard's top (0-1, 1 = none)" a line. It stands in
    // for what SpringBoard tells a real capture. Pictures it does not list are read with the picture alone.
    NSMutableDictionary<NSString *, NSNumber *> *tops = [NSMutableDictionary dictionary];
    NSString *list = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"keyboard.txt"]
                                               encoding:NSUTF8StringEncoding error:nil];
    for (NSString *row in [list componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
        NSArray<NSString *> *two = [[row stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                                    componentsSeparatedByString:@" "];
        if (two.count == 2 && two[0].length) tops[two[0]] = @(two[1].doubleValue);
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableString *report = [NSMutableString string];
        NSUInteger read = 0, told = 0;
        for (NSString *name in names) {
            UIImage *img = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:name]];
            if (!img.CGImage) continue;
            read++;
            if (tops[name]) { [WMOCR noteKeyboardTop:tops[name].doubleValue forFrame:img]; told++; }
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            NSMutableString *raw = [NSMutableString string];
            [WMOCR setDebugSink:raw];
            [WMOCR transcriptFromFrames:@[img] fast:YES completion:^(NSString *t, NSInteger count) {
                [WMOCR setDebugSink:nil];
                [report appendFormat:@"=== %@ (%ld messages)\n%@\n--- what the prompt is told\n%@\n"
                                      "--- every line read (box, taken for)\n%@\n",
                 name, (long)count, t ?: @"(nothing read)",
                 [WMPrompts standingForTranscript:t] ?: @"(no chat lines)", raw];
                dispatch_semaphore_signal(done);
            }];
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)));
        }
        [report writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [self _log:[NSString stringWithFormat:@"ocrfile: %lu images read (%lu with the keyboard's place given), "
                    "transcripts written", (unsigned long)read, (unsigned long)told]];
    });
}

@end
