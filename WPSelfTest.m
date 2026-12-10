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
      gen <vibe name>   a REAL generation, with the provider, key and model set in Wingman, for each image in
               .../WingmanPlus/test/ (made-up chats put there for the check). It spends API credit, so it is
               only run when the owner has said so. The replies go to log/gen.txt, never into the log:
               delete that file and the images after checking.                                             */

#import "WPlus.h"
#import <Vision/Vision.h>
#import <objc/message.h>
#include <fcntl.h>
#include <unistd.h>

extern NSString *const kWPVersion;      // WPSheet.m

static NSString *const kWPTestDir = @"/var/mobile/Library/WingmanPlus";
static dispatch_source_t gWatch;
static NSMutableArray<NSString *> *gRemembered;    // the last cover changes, in memory only (main thread)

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
+ (void)_gen:(NSString *)vibe;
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
        else if ([cmd isEqualToString:@"hid"]) [self _log:[@"hid: " stringByAppendingString:[WPScroll diagnostics]]];
        else if ([cmd isEqualToString:@"state"]) [self _state];
        else if ([cmd isEqualToString:@"cover"]) [self _cover];
        else if ([cmd isEqualToString:@"bubble"]) [self _bubble];
        else if ([cmd isEqualToString:@"look"]) [self _look];
        else if ([cmd isEqualToString:@"vibes"]) [self _vibes];
        else if ([cmd hasPrefix:@"gen "]) [self _gen:[cmd substringFromIndex:4]];
        else [self _log:@"unknown command (use ocr, ocrfile, scroll, autocapture, hid, state, cover, bubble, look, vibes or gen <vibe name>)"];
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
            [WMOCR transcriptFromFrames:@[img] fast:(BOOL)fast completion:^(NSString *t, NSInteger n) {
                [self _log:[NSString stringWithFormat:@"pipeline %@: %ld messages, %lu characters in %.0f ms",
                            fast ? @"fast" : @"accurate", (long)n, (unsigned long)t.length,
                            (CFAbsoluteTimeGetCurrent() - t0) * 1000]];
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
    return [NSString stringWithFormat:@"front=%@ cover=%@ bubble=%@ sheet=%@ | %@",
            [WPHost frontmostBundleID] ?: @"(none)", [WPHost coverOverApp] ?: @"none",
            bubble ? (bubble.hidden ? @"hidden" : @"shown") : @"not built", [WPSheet windowState],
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
+ (void)_gen:(NSString *)vibe {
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
            UIImage *img = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:name]];
            if (!img.CGImage) continue;
            asked++;
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            __block NSArray<NSString *> *got = nil;
            __block NSString *why = nil;
            CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
            [WMOCR transcriptFromFrames:@[img] fast:(provider != WMAPIProviderDeepSeek)
                             completion:^(NSString *t, NSInteger count) {
                [[WMAPIClient shared] generateRepliesWithProvider:provider frames:@[img] transcript:t ?: @""
                                                          context:@"" mode:mode length:WMReplyLengthShort
                                                       completion:^(NSArray<NSString *> *replies, NSError *err) {
                    got = replies;
                    why = err.localizedDescription;
                    dispatch_semaphore_signal(done);
                }];
            }];
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(150 * NSEC_PER_SEC)));
            if (got.count) answered++;
            [report appendFormat:@"=== %@ | %@ | %.0f s\n%@\n\n", label, name, CFAbsoluteTimeGetCurrent() - t0,
             got.count ? [got componentsJoinedByString:@"\n"]
                       : [@"(no replies) " stringByAppendingString:why ?: @"timed out"]];
        }
        [report writeToFile:outPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [self _log:[NSString stringWithFormat:@"gen: %@, %lu made-up chats asked, %lu answered (replies in log/gen.txt)",
                    label, (unsigned long)asked, (unsigned long)answered]];
    });
}

+ (void)_ocrFiles {
    NSString *dir = [kWPTestDir stringByAppendingPathComponent:@"test"];
    NSArray<NSString *> *names = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]
                                  sortedArrayUsingSelector:@selector(compare:)];
    NSString *outPath = [kWPTestDir stringByAppendingPathComponent:@"log/ocrfile.txt"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableString *report = [NSMutableString string];
        NSUInteger read = 0;
        for (NSString *name in names) {
            UIImage *img = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:name]];
            if (!img.CGImage) continue;
            read++;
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
        [self _log:[NSString stringWithFormat:@"ocrfile: %lu images read, transcripts written", (unsigned long)read]];
    });
}

@end
