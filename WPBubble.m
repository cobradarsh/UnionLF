/*  WPBubble.m — the floating Wingman bubble, owned by SpringBoard.

    Uses a CLASSIC UIWindow (initWithFrame:, no UIWindowScene). In SpringBoard a
    scene-based window can fail to find a usable scene; a plain high-level window
    reliably composites over whatever app is in front, the same way the volume
    HUD does, while the app underneath never sees it. The window is only
    bubble-sized, so touches outside it still reach the app.                    */

#import "WPlus.h"

// How the bubble is drawn (classic disc, or in the colours of the icon theme in use) lives in WPLook.m.

static CGFloat   const kBubbleSize = 52;
static NSString *const kPosKey     = @"com.adarsh.wingmanplus.bubblePos";
// Above the app, its keyboard and the status bar (999), and BELOW what SpringBoard puts up for the lock screen and
// Notification Centre: the wallpaper window, lifted to 1035 while they show, and the cover sheet window at 1050;
// Control Centre is 1080. Levels read on iOS 16.5 with the `state` self-test. So iOS itself slides those over the
// bubble and the hint, with no delay. Up to 1.0.59 they sat at 100000, on top of everything, and were only taken
// away by the visibility check a moment later.
static UIWindowLevel const kBubbleLevel = 1020;
static NSTimeInterval const kScrollIdleSeconds = 90;  // a forgotten scroll-capture finishes this long after its last new screen
static NSTimeInterval const kScrollMaxSeconds  = 300; // ...and no session runs longer than this
static NSUInteger     const kScrollMaxFrames   = 12;  // frames kept per capture; past it the most repetitive one makes room
static NSTimeInterval const kToastSeconds      = 1.8;

// Marks the fingerprint cells (24 x 48) that `r` covers, plus one cell around it, in a probe mask.
static void WPMaskRect(uint8_t *m, CGRect r, CGSize screen) {
    if (screen.width < 1 || screen.height < 1 || CGRectIsEmpty(r)) return;
    int c0 = (int)floor(CGRectGetMinX(r) / screen.width  * 24) - 1, c1 = (int)floor(CGRectGetMaxX(r) / screen.width  * 24) + 1;
    int r0 = (int)floor(CGRectGetMinY(r) / screen.height * 48) - 1, r1 = (int)floor(CGRectGetMaxY(r) / screen.height * 48) + 1;
    for (int y = MAX(r0, 0); y <= MIN(r1, 47); y++)
        for (int x = MAX(c0, 0); x <= MIN(c1, 23); x++) m[y * 24 + x] = 1;
}

@interface WPBubble ()
@property (nonatomic, strong) UIView *dot;
@property (nonatomic, strong) UIImageView *art;     // the disc, ring and wing as WPLook draws them
@property (nonatomic, strong) UILabel *glyph;        // the 🪽 (idle) / frame count (capturing)
@property (nonatomic) CGPoint grabOffset;
@property (nonatomic) BOOL capturing;
@property (nonatomic) BOOL built;
@property (nonatomic) BOOL scrolling;                // scroll-capture session active
@property (nonatomic) BOOL busy;                     // re-entrancy guard for the tick
@property (nonatomic, strong) NSMutableArray<UIImage *> *scrollFrames;
@property (nonatomic, strong) WPScrollJudge *judge;  // decides when the screen is worth a frame
@property (nonatomic) CFAbsoluteTime lastKeep;       // when the last frame was kept
@property (nonatomic) CFAbsoluteTime toastUntil;     // a hint is on screen until then...
@property (nonatomic) CGRect toastRect;              // ...here (kept out of the change detector)
@property (nonatomic, strong) NSTimer *scrollTimer;
@property (nonatomic) CFAbsoluteTime scrollStart;    // when the scroll-capture session began
@property (nonatomic, weak) WPSheet *pendingSheet;   // set while adding screens to an open sheet
@property (nonatomic) BOOL autoScroll;               // the bubble scrolls the profile by itself (dating apps)
@property (nonatomic) BOOL swiping;                  // one of our swipes is in flight
@property (nonatomic) NSInteger swipes;              // swipes sent this session
@property (nonatomic) NSInteger autoKept;            // frames kept after one of our swipes
@property (nonatomic) NSInteger misses;              // swipes in a row that brought nothing new
@property (nonatomic) CFAbsoluteTime swipeDone;      // when the last swipe finished (0 = none yet)
@property (nonatomic) BOOL forceAuto;                // self-test: auto-scroll whatever the app
@property (nonatomic) BOOL fingerOnBubble;           // the long-press finger hasn't lifted yet
@property (nonatomic) CFAbsoluteTime fingerUpAt;     // when it lifted
@property (nonatomic, copy) NSString *endReason;     // why the capture ended (self-test log)
@property (nonatomic, copy) void (^testDone)(NSUInteger, NSInteger, NSString *);   // self-test: report, no sheet
@property (nonatomic, copy) void (^testFrames)(NSArray<UIImage *> *, NSInteger, NSString *);   // live test: the screens, no sheet
@property (nonatomic, copy) NSString *cover;         // what lies over the app right now (the lock screen, ...), or nil
@property (nonatomic, weak) UIWindow *toastWindow;   // the hint on screen, if there is one
#if WM_IN_APP
@property (nonatomic) CGFloat homeY;                 // where I left it; it sits higher while a keyboard would cover it
@property (nonatomic) BOOL dragged;                  // a finger is moving it
@property (nonatomic, weak) UIScrollView *list;      // during a capture: the chat, ...
@property (nonatomic) CGFloat listY, listKeptY;      // ... where it was at the last probe, and on the screen kept last
@property (nonatomic) CFAbsoluteTime listSince;      // and since when it has stood there
#endif
@end

@implementation WPBubble

+ (instancetype)shared {
    static WPBubble *b; static dispatch_once_t t;
    dispatch_once(&t, ^{ b = [WPBubble new]; });
    return b;
}

- (void)start { [self evaluateVisibility]; }

#pragma mark - build (classic window, no scene)

- (void)_build {
    CGRect screen = [UIScreen mainScreen].bounds;

    CGFloat x = screen.size.width - kBubbleSize - 10;
    CGFloat y = screen.size.height * 0.4;
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kPosKey];
    if (saved.length) {
        CGPoint p = CGPointFromString(saved);
        if (CGRectContainsPoint(CGRectInset(screen, -2, -2), p)) { x = p.x; y = p.y; }
    }

#if WM_IN_APP
    _homeY = y;
    _window = [[WPOverlayWindow alloc] initWithWindowScene:[WPHost mainScene]];     // only built once there is a scene
    _window.frame = CGRectMake(x, MIN(y, [self _lowestY]), kBubbleSize, kBubbleSize);
#else
    _window = [[UIWindow alloc] initWithFrame:CGRectMake(x, y, kBubbleSize, kBubbleSize)];
#endif
    _window.windowLevel = kBubbleLevel;
    _window.backgroundColor = UIColor.clearColor;
    _window.opaque = NO;
    _window.rootViewController = [WPOverlayRoot new];
    _window.rootViewController.view.backgroundColor = UIColor.clearColor;

    _dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kBubbleSize, kBubbleSize)];
    _dot.backgroundColor = UIColor.clearColor;
    _dot.layer.shadowColor = UIColor.blackColor.CGColor;
    _dot.layer.shadowOffset = CGSizeMake(0, 2);
    _dot.layer.shadowOpacity = 0.4;
    _dot.layer.shadowRadius = 5;
    [_window.rootViewController.view addSubview:_dot];

    _art = [[UIImageView alloc] initWithFrame:_dot.bounds];
    [_dot addSubview:_art];

    _glyph = [[UILabel alloc] initWithFrame:_dot.bounds];      // the frame count, only while capturing
    _glyph.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    _glyph.textAlignment = NSTextAlignmentCenter;
    [_dot addSubview:_glyph];
    [self _applyLook];

    [_dot addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_tap)]];
    [_dot addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_pan:)]];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(_longPress:)];
    lp.minimumPressDuration = 0.4;   // hold = start a scroll-capture session
    [_dot addGestureRecognizer:lp];
    _built = YES;
}

#pragma mark - visibility

// On iOS 13+ a UIWindow only actually displays when it belongs to a foreground
// UIWindowScene. A bare initWithFrame: window (what 1.0.x used) stays invisible in
// SpringBoard - which is why the bubble never appeared even though the dylib loaded
// (confirmed by wingmanplus_loaded.txt). Attaching the window to SpringBoard's main
// scene (WPHost mainScene, the same one the sheet uses) is what makes it render.
- (void)evaluateVisibility {
    // Nothing of Wingman shows while the lock screen, Notification Centre or Control Centre lies over the app. The
    // app underneath still counts as "in front" then, so up to 1.0.58 the bubble floated on top of all three.
    NSString *cover = [WPHost coverOverApp];
    if (cover != _cover && ![cover isEqualToString:_cover])
        [WPSelfTest remember:cover ? [@"covered by " stringByAppendingString:cover] : @"cover gone"];
    _cover = cover;
    [WPSheet setCovered:(cover != nil)];
    if (cover) {
        if (_built) _window.hidden = YES;
        _toastWindow.hidden = YES;
        // A capture ends with what it has. Not from inside a tick or a shot (this runs while they wait for the
        // screen to settle): the next tick ends it.
        if (_scrolling && !_busy && !_capturing) { _endReason = cover; [self _finishScrollCapture]; }
        return;
    }
    // Show only over the apps that should get Wingman (dating + chat auto-detected,
    // plus anything picked in Settings); hidden on the home screen and everywhere else.
    // Stay visible during a scroll-capture session (it's in a dating app anyway).
    BOOL wanted = _scrolling || [WPHost wingmanEnabledForFrontmost];
    if (!wanted) { if (_built) _window.hidden = YES; return; }
    if (!_built) [self _build];
    // Attach to SpringBoard's main scene so the window renders.
    UIWindowScene *scene = [WPHost mainScene];
    if (scene && _window.windowScene != scene) _window.windowScene = scene;
    if (!_capturing && !_busy) _window.hidden = NO;   // don't un-hide mid clean shot
}

// After a clean shot: back on screen, unless the lock screen or Notification Centre came up meanwhile.
- (void)_unhideBubble { if (!_cover) _window.hidden = NO; }

#pragma mark - tap -> capture -> sheet

- (void)beginAppendTo:(WPSheet *)sheet {
    _pendingSheet = sheet;
    [sheet dismissForAppend];        // hide the sheet so the user can scroll the app
    [self evaluateVisibility];       // make sure the bubble is back for the next tap
}

// "Add another screen" is on: the new screens go to the sheet that waits for them, from a tap and from a hold alike
// (up to 1.0.104 a hold opened a new sheet, and the one waiting was lost with its replies). A sheet closes when you
// leave its app: then nothing waits any more, and a new one opens (up to 1.0.104 the closed one could take the screen,
// and the tap seemed to do nothing).
- (BOOL)_addedToWaitingSheet:(NSArray<UIImage *> *)shots {
    WPSheet *sheet = _pendingSheet;
    _pendingSheet = nil;
    if (![sheet isUp]) return NO;
    for (UIImage *shot in shots) [sheet appendImage:shot];
    [sheet reshowAfterAppend];
    return YES;
}

- (void)_tap {
    if (_capturing) return;
    if ([WPHost coverOverApp]) return;                         // never a shot of the lock screen or the notifications
    if (_scrolling) { [self _finishScrollCapture]; return; }   // tap ends an active session
    _capturing = YES;
    __weak typeof(self) ws = self;
    UIImage *shot = [WPCapture captureScreenHiding:^{ ws.window.hidden = YES; }
                                           restore:^{ [ws _unhideBubble]; }];
    _capturing = NO;
    if (!shot) { [self _toast:@"Couldn't read the screen. Try again."]; return; }
    if ([self _addedToWaitingSheet:@[ shot ]]) return;
    WPSheet *sheet = [[WPSheet alloc] initWithImage:shot];
    [sheet presentGlobally];
}

#pragma mark - hold to start, flick through, tap to finish (scroll-capture)

- (void)_longPress:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled ||
        g.state == UIGestureRecognizerStateFailed) {
        _fingerOnBubble = NO; _fingerUpAt = CFAbsoluteTimeGetCurrent();
        return;
    }
    if (g.state != UIGestureRecognizerStateBegan) return;
    _fingerOnBubble = YES;
    if (_capturing || _scrolling) return;
    if ([WPHost coverOverApp]) return;
    [WPScroll watchForRealTouch];        // this finger tells auto-scroll which touchscreen to speak for
    [self _startScrollCapture];
}

- (void)_startScrollCapture {
    _scrolling = YES;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    _scrollStart = now; _lastKeep = now;
    _scrollFrames = [NSMutableArray array];
    [self _setRecordingLook:YES];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    // The starting screen first and the hint after it, so the hint can't end up in the screenshot. Busy while
    // the shot waits for the bubble to leave the screen, so the visibility check leaves it hidden.
    __weak typeof(self) ws = self;
    _busy = YES;
    UIImage *first = [WPCapture captureScreenHiding:^{ ws.window.hidden = YES; }
                                            restore:^{ [ws _unhideBubble]; }];
    _busy = NO;
    if (first) [_scrollFrames addObject:first];
    _judge = [[WPScrollJudge alloc] initWithFirst:(first ? [WPCapture signatureOf:first] : nil) now:now];
#if WM_IN_APP
    if (first) _judge = [[WPScrollJudge alloc] initWithFirst:[WPCapture probeSignature] now:now];    // drawn as every probe is
    [self _listAtNewPlace];
    _listKeptY = _listY;
#endif
    // In a dating app the bubble scrolls the profile itself; if the app doesn't move, it hands over to you.
    _autoScroll = (_forceAuto || ([WMSettings shared].autoScroll && [WMApps currentKind] == WMAppKindDating))
                  && [WPScroll available];
    _forceAuto = NO; _endReason = @"tap";
    {
        WMAppKind kind = [WMApps currentKind];
        NSArray *kinds = @[@"other", @"chat", @"dating", @"picked by you"];
        [WPSelfTest note:[NSString stringWithFormat:@"capture: started in %@ (%@), auto-scroll %@",
                          [WPHost frontmostBundleID] ?: @"(none)", kinds[MIN((NSUInteger)kind, kinds.count - 1)],
                          _autoScroll ? @"on" : @"off"]];
    }
    _swiping = NO; _swipes = 0; _autoKept = 0; _misses = 0; _swipeDone = 0;
#if WM_IN_APP
    [self _toast:[WMApps currentIsMessaging] ? @"Capturing. Scroll through the chat, tap 🪽 to finish."
                                             : @"Capturing. Scroll the profile or the chat, tap 🪽 to finish."];
#else
    [self _toast:_autoScroll ? @"Scrolling the profile for you. Tap 🪽 to stop."
                             : @"Capturing — scroll the profile, tap 🪽 to finish."];
#endif
    [self _updateCount];
    if (_autoScroll) {
        __weak typeof(self) ws = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [ws _autoSwipe];
        });
    }
    _scrollTimer = [NSTimer scheduledTimerWithTimeInterval:0.35 target:self
                                                  selector:@selector(_scrollTick) userInfo:nil repeats:YES];
}

// The cells of a probe that show our own overlays (the bubble with its frame count, a hint while it is up), so
// they never count as the screen changing.
- (NSData *)_probeMask {
    NSMutableData *mask = [NSMutableData dataWithLength:24 * 48];
    CGSize screen = [UIScreen mainScreen].bounds.size;
    WPMaskRect(mask.mutableBytes, _window.frame, screen);
    if (CFAbsoluteTimeGetCurrent() < _toastUntil) WPMaskRect(mask.mutableBytes, _toastRect, screen);
    return mask;
}

// Each tick a quick probe (bubble left visible) goes to the judge, which says when the screen has come to REST
// on NEW content; only then do we take one clean shot (bubble hidden) and keep it. So you get one frame per
// resting position as you flick down, with almost no bubble flicker, and a video playing on the page neither
// repeats one screen over and over nor stops the screens after it from being kept.
- (void)_scrollTick {
    if (!_scrolling || _busy) return;
    // The lock screen, Notification Centre or Control Centre came up: the capture ends with what it has, so no
    // frame of them is ever kept and no swipe of ours lands on them.
    NSString *cover = [WPHost coverOverApp];
    if (cover) { _endReason = cover; [self _finishScrollCapture]; return; }
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // Only a forgotten session ends by itself. Reaching the frame limit used to end it too: a video filled the
    // limit with repeats of one screen, and the capture stopped in the middle of the profile.
    if (now - _lastKeep > kScrollIdleSeconds || now - _scrollStart > kScrollMaxSeconds) {
        _endReason = @"idle or time limit"; [self _finishScrollCapture]; return;
    }
    // Auto-scroll: the judge watches every probe, our swipes included (it has to see the page move, or the screen
    // a swipe lands on never counts as new), but nothing is kept while a swipe runs or just after it.
    BOOL holdOff = NO;
    if (_autoScroll) {
        if (_scrollFrames.count >= kScrollMaxFrames) {                                         // full: stop here
            _endReason = @"frame limit"; [self _finishScrollCapture]; return;
        }
        holdOff = _swiping || _swipeDone == 0 || now - _swipeDone < 0.6;                     // let the page land
    }
    _busy = YES;
    NSData *sig = [WPCapture probeSignature];   // fingerprint only; no frame is kept for a probe
    NSData *mask = [self _probeMask];
    BOOL want = sig && [_judge wantsFrame:sig mask:mask now:now];
#if WM_IN_APP
    if ([self _listAtNewPlace] && sig && !want) {
        want = [_judge takeFrame:sig mask:mask];
        if (!want) _listKeptY = _listY;          // the same picture: only the numbers moved
    }
#endif
    if (want && !holdOff) {
        NSInteger drop = NSNotFound;
        BOOL keep = YES;
        if (_scrollFrames.count >= kScrollMaxFrames) {   // full: the most repetitive frame makes room, or this one is it
            drop = [_judge frameToReplace];
            keep = (drop != NSNotFound);
        }
        UIImage *clean = nil;
        if (keep) {
            __weak typeof(self) ws = self;
            clean = [WPCapture captureScreenHiding:^{ ws.window.hidden = YES; }
                                           restore:^{ [ws _unhideBubble]; }];
        }
        if (clean && _scrollFrames) {
            if (drop != NSNotFound && drop >= 0 && (NSUInteger)drop < _scrollFrames.count)
                [_scrollFrames removeObjectAtIndex:(NSUInteger)drop];
            [_scrollFrames addObject:clean];
            _lastKeep = now;
#if WM_IN_APP
            _listKeptY = _listY;
#endif
            if (_autoScroll && _swipeDone > 0) _autoKept++;
            [self _updateCount];
            [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        }
        if (clean || !keep) [_judge settleKept:(clean != nil) replacing:drop now:now];   // a failed shot is tried again
    }
    _busy = NO;
    if (_autoScroll && _scrolling && !_swiping && _swipeDone > 0 && now - _swipeDone >= 0.6) {
        if (_lastKeep >= _swipeDone) {                        // that swipe brought a new screen: the next one
            _misses = 0;
            if (now - _lastKeep >= 0.3) [self _autoSwipe];
        } else if (now - _swipeDone > 2.4) {                  // nothing new since the swipe
            _misses++;
            if (_autoKept == 0) [self _autoHandOver];         // never moved: this app ignores our swipes
            else if (_misses >= 2) { _endReason = @"end of the page"; [self _finishScrollCapture]; }   // the end
            else [self _autoSwipe];                           // once more (a slow page, a sticky card)
        }
    }
}

// One swipe up the middle of the screen, about two thirds of its height, with no fling: the page moves a
// fixed amount, so consecutive screens overlap a little and nothing is skipped.
- (void)_autoSwipe {
    if (!_scrolling || !_autoScroll || _swiping) return;
    if ([WPHost coverOverApp]) return;                         // no swipe on the lock screen; the next tick ends the capture
    // Not while your finger is still on the bubble: a synthetic finger from the same touchscreen would join that
    // touch (which began on the bubble) instead of starting its own on the page.
    if (_fingerOnBubble || CFAbsoluteTimeGetCurrent() - _fingerUpAt < 0.35) {
        __weak typeof(self) wait = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [wait _autoSwipe];
        });
        return;
    }
    _swiping = YES; _swipes++;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL sent = [WPScroll swipeFrom:CGPointMake(0.5, 0.76) to:CGPointMake(0.5, 0.12) duration:0.38 hold:0.12];
        dispatch_async(dispatch_get_main_queue(), ^{
            WPBubble *ss = ws;
            if (!ss) return;
            ss.swiping = NO;
            ss.swipeDone = CFAbsoluteTimeGetCurrent();
            if (!sent) [ss _autoHandOver];
        });
    });
}

- (void)selfTestAutoCapture:(void (^)(NSUInteger, NSInteger, NSString *))done {
    if (_capturing || _scrolling || !done) return;
    _testDone = done;
    _forceAuto = YES;
    [self _startScrollCapture];
}

- (void)selfTestLiveCapture:(void (^)(NSArray<UIImage *> *, NSInteger, NSString *))done {
    if (_capturing || _scrolling || !done) return;
    _testFrames = done;
    _forceAuto = YES;
    [self _startScrollCapture];
}

// The app didn't move for our swipes: carry on as a normal hold-and-scroll capture.
- (void)_autoHandOver {
    if (!_autoScroll) return;
    _autoScroll = NO;
    [WPSelfTest note:[NSString stringWithFormat:@"capture: auto-scroll handed over after %ld swipes (the page didn't move)",
                      (long)_swipes]];
    if (_testDone || _testFrames) { _endReason = @"handed over: the page never moved"; [self _finishScrollCapture]; return; }
    [self _toast:@"This app didn't scroll by itself. Scroll it yourself, tap 🪽 to finish."];
}

- (void)_finishScrollCapture {
    [WPSelfTest note:[NSString stringWithFormat:@"capture: ended by %@, %lu screens, %ld swipes, %ld screens after swipes",
                      _endReason ?: @"tap", (unsigned long)_scrollFrames.count, (long)_swipes, (long)_autoKept]];
    [_scrollTimer invalidate]; _scrollTimer = nil;
    _scrolling = NO; _busy = NO;
    _autoScroll = NO; _swiping = NO;
    _judge = nil;
    [self _setRecordingLook:NO];
    NSArray<UIImage *> *frames = [_scrollFrames copy]; _scrollFrames = nil;
    if (_testDone) {                                     // self-test: report, keep nothing, open nothing
        void (^done)(NSUInteger, NSInteger, NSString *) = _testDone; _testDone = nil;
        done(frames.count, _swipes, _endReason ?: @"?");
        return;
    }
    if (_testFrames) {                                   // live test the owner asked for: hand the screens over
        void (^done)(NSArray<UIImage *> *, NSInteger, NSString *) = _testFrames; _testFrames = nil;
        done(frames, _swipes, _endReason ?: @"?");
        return;
    }
    if (frames.count == 0) { [self _toast:@"Nothing captured. Try again."]; return; }
    if ([self _addedToWaitingSheet:frames]) return;
    WPSheet *sheet = [[WPSheet alloc] initWithImage:frames.firstObject];
    for (NSUInteger k = 1; k < frames.count; k++) [sheet appendImage:frames[k]];
    [sheet presentGlobally];
}

- (void)_setRecordingLook:(BOOL)on { [self _applyLook]; }

// Classic or in the theme's colours, idle or capturing, and as see-through as Settings says (solid while it
// counts frames, so the number can be read).
- (void)_applyLook {
    _art.image = [WPLook bubbleImageOfSize:kBubbleSize recording:_scrolling];
    _dot.alpha = _scrolling ? 1.0 : [WPLook bubbleAlpha];
    _glyph.textColor = [WPLook countColor];
    [self _updateCount];
}

- (void)refreshLook { if (_built) [self _applyLook]; }

- (void)_updateCount {
    _glyph.text = _scrolling ? [NSString stringWithFormat:@"%lu", (unsigned long)_scrollFrames.count] : @"";
}

- (void)_toast:(NSString *)msg {
    if ([WPHost coverOverApp]) return;                         // no hint over the lock screen or the notifications
    CGRect b = [UIScreen mainScreen].bounds;
    UILabel *t = [[UILabel alloc] init];
    t.text = msg; t.textColor = UIColor.whiteColor;
    t.backgroundColor = [UIColor colorWithWhite:0 alpha:0.85];
    t.font = [UIFont systemFontOfSize:14]; t.textAlignment = NSTextAlignmentCenter;
    t.numberOfLines = 0; t.layer.cornerRadius = 10; t.clipsToBounds = YES;
    t.frame = CGRectMake(40, b.size.height - 160, b.size.width - 80, 44);
#if WM_IN_APP
    t.frame = CGRectMake(40, MIN(b.size.height - 160, [WIApp keyboardTop] - 124), b.size.width - 80, 44);   // above the box to type in
#endif
    _toastRect = t.frame;                                              // the hint, in screen points
    _toastUntil = CFAbsoluteTimeGetCurrent() + kToastSeconds + 0.5;    // a little past its removal
    UIWindowScene *scene = [WPHost mainScene];
    UIWindow *w = scene ? [[WPOverlayWindow alloc] initWithWindowScene:scene] : [[WPOverlayWindow alloc] initWithFrame:b];
    w.frame = t.frame;                    // only as big as the hint: touches beside it go to the app
    t.frame = (CGRect){CGPointZero, t.frame.size};
    w.windowLevel = kBubbleLevel + 1; w.backgroundColor = UIColor.clearColor;
    w.userInteractionEnabled = NO;
    w.rootViewController = [WPOverlayRoot new];
    [w.rootViewController.view addSubview:t];
    w.hidden = NO;
    _toastWindow = w;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kToastSeconds*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ w.hidden = YES; (void)w; });
}

#pragma mark - drag

- (void)_pan:(UIPanGestureRecognizer *)pan {
#if WM_IN_APP
    _dragged = pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged;
#endif
    CGPoint p = [pan locationInView:_window];
    p = CGPointMake(p.x + _window.frame.origin.x, p.y + _window.frame.origin.y);
    CGRect f = _window.frame;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            _grabOffset = CGPointMake(p.x - f.origin.x, p.y - f.origin.y); break;
        case UIGestureRecognizerStateChanged:
            f.origin = CGPointMake(p.x - _grabOffset.x, p.y - _grabOffset.y);
            _window.frame = f; break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: [self _snap]; break;
        default: break;
    }
}

- (void)_snap {
    CGRect screen = [UIScreen mainScreen].bounds;
    CGRect f = _window.frame;
    CGFloat x = (CGRectGetMidX(f) < screen.size.width/2) ? 8 : screen.size.width - f.size.width - 8;
    CGFloat y = MAX(60, MIN(f.origin.y, screen.size.height - f.size.height - 80));
#if WM_IN_APP
    y = MIN(y, [self _lowestY]);
    _homeY = y;
#endif
    [UIView animateWithDuration:0.25 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.5
                        options:0 animations:^{ self.window.frame = CGRectMake(x, y, f.size.width, f.size.height); }
                     completion:^(BOOL d) {
        [[NSUserDefaults standardUserDefaults] setObject:NSStringFromCGPoint(CGPointMake(x,y)) forKey:kPosKey];
    }];
}

#if WM_IN_APP
#pragma mark - inside an app: out of the keyboard's way

// Inside an app the keyboard lies above every window, whatever its level (over SpringBoard's it did not): the lowest
// place that keeps the bubble in sight, above the keyboard and the box to type in.
- (CGFloat)_lowestY {
    CGFloat H = [UIScreen mainScreen].bounds.size.height, keys = [WIApp keyboardTop];
    CGFloat y = keys < H - 1 ? keys - kBubbleSize - 72 : H - kBubbleSize - 80;
    return MAX(60, y);
}

// The keyboard came, went or changed its size: up with it, and back to where I left the bubble once there is room.
- (void)keyboardMoved {
    if (!_built || _dragged) return;
    CGRect f = _window.frame, screen = [UIScreen mainScreen].bounds;
    CGFloat x = MAX(0, MIN(f.origin.x, screen.size.width - kBubbleSize)), y = MIN(_homeY, [self _lowestY]);
    if (fabs(f.origin.y - y) < 0.5 && fabs(f.origin.x - x) < 0.5) return;
    CGRect to = CGRectMake(x, y, kBubbleSize, kBubbleSize);
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ self.window.frame = to; } completion:nil];
}

- (void)sayInApp:(NSString *)words { [self _toast:words]; }

// The tweak can only compare pictures of the screen, and two pages of short messages can look alike in a few rows: then
// the second was left out. In here the chat itself says where it stands: at rest since the last probe, and more than a
// tenth of the screen from where the screen kept last was. (A chat that loads older messages moves its numbers without
// moving anything: then the picture is the same, and takeFrame says no.)
- (BOOL)_listAtNewPlace {
    UIScrollView *list = [WIApp mainScroll];
    CGFloat y = list.contentOffset.y;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // (A phone that is busy looks twice within a moment: a page still on its way stands at one place for both.)
    if (list != _list || fabs(y - _listY) >= 1) _listSince = now;
    _list = list;
    _listY = y;
    return list && now - _listSince > 0.25 && fabs(y - _listKeptY) > [UIScreen mainScreen].bounds.size.height * 0.1;
}
#endif

@end
