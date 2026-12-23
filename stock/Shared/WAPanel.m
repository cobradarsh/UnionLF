/*  WAPanel.m — the Wingman keyboard's vibes: the screen it reads, the vibes, the replies.

    Top row     what it will read (a small picture of every screen that is sent, and its age) and how many to use:
                Typed, 1, 2 or 3. A second or third screenshot counts only when it was taken within three minutes of
                the newest (WAShots.m). A tap on the pictures drops a captured screen, or takes your latest picture
                when there is no screenshot at all.
    Second row  Short / Longer, and Dating / Chat (a keyboard is not told which app it is in)
    Middle      the vibes, or the three replies once they are written. "Last replies" above the vibes brings the
                last ones back for ten minutes, also after the keyboard was closed (WALast.m)
    Bottom row  back to the letters (ABC), delete, return, and the button that does the work
    Camera      the round button over the vibes: takes the screen as it is now, through Wingman's screen
                broadcast when one is running (WACapture.h). iOS lets a keyboard take no screenshot itself.
                The button at the top right of the letters (WAKeys.m) does the same, then opens this view.

    Since 1.0.15 it wears the look of the letters, the OLED Keyboard tweak's: black, gold, rims that glow.

    "Typed" writes from the words in the text box alone, with no screenshot. That is the way in for screens an
    app will not let anyone capture (Hinge profiles in India): type what her profile shows, pick a vibe.

    With a screenshot, anything typed in the box is passed along as a hint ("MY CONTEXT" in the prompt).
    A tapped reply is typed into the box; tapping another one swaps it.

    When the keyboard closes, nothing of that chat goes along to the next one by itself (keyboardClosed): the
    captured screen is dropped and the vibes are back in place of the replies.

    The same view sits inside the app under "Try it here", so it can be tried (and photographed by the
    build's self-test) without the keyboard being switched on.                                             */

#import "WAShared.h"

static CGFloat const kPad = 8;
static CGFloat const kTopH = 46;
static CGFloat const kRowH = 30;
static CGFloat const kBottomH = 42;
static NSTimeInterval const kStaleAfter = 600;      // a screenshot older than this is flagged
static NSUInteger const kMostCards = 15;            // Again adds to the replies on show, up to this many

static NSString *const kWAModeKey   = @"wa.mode";
static NSString *const kWAKindKey   = @"wa.dating";
static NSString *const kWACountKey  = @"wa.count";
static NSString *const kWAPStyleKey = @"wa.photoStyle";
static NSString *const kWAVisKey    = @"wa.visible";     // when the keyboard was on screen: [[from, to, height], ...]

// the OLED look: gold on black
static UIColor *WKGold(CGFloat alpha) { return [WA_GOLD colorWithAlphaComponent:alpha]; }
#define WK_INK  WA_GOLD
#define WK_SUB  WKGold(0.62)
#define WK_OK   WAHex(0x9BE7A8)
#define WK_ERR  WAHex(0xFF8A80)
#define WK_WARN WAHex(0xFFC46B)

// A gold glow around a view's edge: its layer's shadow, drawn from a path so it costs next to nothing.
static void WKGlow(UIView *v, CGFloat radius, CGFloat opacity) {
    v.layer.shadowColor = WA_GOLD.CGColor;
    v.layer.shadowRadius = radius;
    v.layer.shadowOpacity = (float)opacity;
    v.layer.shadowOffset = CGSizeZero;
    v.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:v.bounds cornerRadius:v.layer.cornerRadius].CGPath;
}

static void WKGlowPath(UIView *v) {
    if (v.layer.shadowOpacity > 0)
        v.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:v.bounds cornerRadius:v.layer.cornerRadius].CGPath;
}

// Letters that glow, as on the keys.
static void WKTextGlow(UIView *v, CGFloat radius, CGFloat opacity) {
    v.layer.shadowColor = WA_GOLD.CGColor;
    v.layer.shadowRadius = radius;
    v.layer.shadowOpacity = (float)opacity;
    v.layer.shadowOffset = CGSizeZero;
}

static NSString *WAAge(NSDate *d) {
    NSTimeInterval s = MAX(0, -[d timeIntervalSinceNow]);
    if (s < 60)    return [NSString stringWithFormat:@"%.0f s ago", s];
    if (s < 3600)  return [NSString stringWithFormat:@"%.0f min ago", floor(s / 60)];
    if (s < 86400) return [NSString stringWithFormat:@"%.0f h ago", floor(s / 3600)];
    return [NSString stringWithFormat:@"%.0f d ago", floor(s / 86400)];
}

static NSUInteger WAComposedLength(NSString *s) {
    __block NSUInteger n = 0;
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *sub, NSRange r, NSRange er, BOOL *stop) { n++; }];
    return n;
}

// ── segments in gold: a rim that glows, the chosen one filled ──
@interface WASeg : UIControl
@property (nonatomic) NSInteger selectedSegmentIndex;
- (instancetype)initWithItems:(NSArray<NSString *> *)items;
- (void)setWidth:(CGFloat)width forSegmentAtIndex:(NSUInteger)index;      // 0: share what is left
@end

@implementation WASeg {
    NSArray<UILabel *> *_labels;
    NSMutableArray<NSNumber *> *_widths;
    CAShapeLayer *_rim;
    UIView *_thumb;
}

- (instancetype)initWithItems:(NSArray<NSString *> *)items {
    self = [super initWithFrame:CGRectZero];
    if (!self) return nil;
    self.backgroundColor = UIColor.blackColor;
    self.layer.cornerRadius = 9;
    _rim = [CAShapeLayer layer];
    _rim.fillColor = nil;
    _rim.strokeColor = WKGold(0.35).CGColor;
    _rim.lineWidth = 1;
    _rim.shadowColor = WA_GOLD.CGColor;
    _rim.shadowRadius = 3;
    _rim.shadowOpacity = 0.6;
    _rim.shadowOffset = CGSizeZero;
    [self.layer addSublayer:_rim];
    _thumb = [UIView new];
    _thumb.backgroundColor = WA_GOLD;
    _thumb.layer.cornerRadius = 7;
    _thumb.userInteractionEnabled = NO;
    [self addSubview:_thumb];
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    _widths = [NSMutableArray array];
    for (NSString *t in items) {
        UILabel *l = [UILabel new];
        l.text = t;
        l.textAlignment = NSTextAlignmentCenter;
        l.userInteractionEnabled = NO;
        l.adjustsFontSizeToFitWidth = YES;
        l.minimumScaleFactor = 0.8;
        [self addSubview:l];
        [labels addObject:l];
        [_widths addObject:@0];
    }
    _labels = labels;
    [self _restyle];
    return self;
}

- (void)setWidth:(CGFloat)width forSegmentAtIndex:(NSUInteger)index {
    if (index < _widths.count) _widths[index] = @(width);
    [self setNeedsLayout];
}

- (CGRect)_segmentRect:(NSUInteger)i {
    CGFloat W = self.bounds.size.width, fixed = 0;
    NSUInteger shared = 0;
    for (NSNumber *w in _widths) { if (w.doubleValue > 0) fixed += w.doubleValue; else shared++; }
    CGFloat each = shared ? MAX(0, (W - fixed) / shared) : 0, x = 0;
    for (NSUInteger k = 0; k < _widths.count; k++) {
        CGFloat w = _widths[k].doubleValue > 0 ? _widths[k].doubleValue : each;
        if (k == i) return CGRectMake(x, 0, w, self.bounds.size.height);
        x += w;
    }
    return CGRectZero;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _rim.frame = self.bounds;
    _rim.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds, 0.5, 0.5) cornerRadius:9].CGPath;
    for (NSUInteger i = 0; i < _labels.count; i++) _labels[i].frame = CGRectInset([self _segmentRect:i], 4, 0);
    _thumb.frame = CGRectInset([self _segmentRect:(NSUInteger)MAX(0, _selectedSegmentIndex)], 2, 2);
    _thumb.hidden = _selectedSegmentIndex < 0 || _selectedSegmentIndex >= (NSInteger)_labels.count;
}

- (void)_restyle {
    for (NSUInteger i = 0; i < _labels.count; i++) {
        UILabel *l = _labels[i];
        BOOL sel = ((NSInteger)i == _selectedSegmentIndex);
        l.font = [UIFont systemFontOfSize:12.5 weight:(sel ? UIFontWeightSemibold : UIFontWeightMedium)];
        l.textColor = sel ? UIColor.blackColor : WK_INK;
        WKTextGlow(l, 3, sel ? 0 : 0.75);
        l.accessibilityTraits = UIAccessibilityTraitButton | (sel ? UIAccessibilityTraitSelected : 0);
    }
}

- (void)setSelectedSegmentIndex:(NSInteger)i {
    _selectedSegmentIndex = i;
    [self _restyle];
    [self setNeedsLayout];
}

- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { return YES; }

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    CGPoint p = [touch locationInView:self];
    if (!CGRectContainsPoint(CGRectInset(self.bounds, -10, -10), p)) return;
    for (NSUInteger i = 0; i < _labels.count; i++) {
        if (p.x < CGRectGetMaxX([self _segmentRect:i]) || i == _labels.count - 1) {
            if ((NSInteger)i != _selectedSegmentIndex) {
                [UIView animateWithDuration:0.16 animations:^{
                    self.selectedSegmentIndex = (NSInteger)i;
                    [self layoutIfNeeded];
                }];
                [self sendActionsForControlEvents:UIControlEventValueChanged];
            }
            return;
        }
    }
}

@end

// the keyboard on screen since then (seconds since 1970), this tall; 0 = not on screen. The keyboard process only.
static NSTimeInterval gOnFrom;
static CGFloat gOnHeight;

static NSInteger gWriting;               // requests on their way in this process, of any panel

// Asks iOS to let this process run on until the replies are in, even if the keyboard closes meanwhile. Call the
// block it returns once they are. iOS may say no, or end it early: then the replies do not arrive.
static void (^WAHoldOpen(void))(void) {
    dispatch_semaphore_t in = dispatch_semaphore_create(0);
    [[NSProcessInfo processInfo] performExpiringActivityWithReason:@"Wingman is writing replies" usingBlock:^(BOOL expired) {
        if (expired) dispatch_semaphore_signal(in);
        else dispatch_semaphore_wait(in, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_SEC)));
    }];
    return ^{ dispatch_semaphore_signal(in); };
}

@implementation WAPanel {
    __weak id<WAPanelHost> _host;
    UIControl *_top;                  // over the pictures and the two lines beside them: _topTapped
    NSArray<UIImageView *> *_thumbs;  // three: every screen that will be sent, the oldest on the left
    UILabel *_line1, *_line2;
    WASeg *_countSeg, *_lengthSeg, *_kindSeg;
    UIScrollView *_scroll;
    UIView *_content;                 // everything in the scroll view lives in here, so it can be swapped whole
    CAGradientLayer *_fade;           // the vibes fade into black above the bottom row
    UIButton *_abc, *_del, *_ret, *_back, *_go, *_cam;
    UIImage *_captured;               // the screen taken with a camera button, keyboard already cut off
    NSDate *_capturedAt;
    BOOL _capturing;
    NSInteger _captureRun, _run;      // the capture and the request that belong to this opening of the keyboard

    WMReplyMode _mode;
    NSInteger _photoStyle;
    NSArray<WAShot *> *_shots;
    WAShot *_photo;                   // an ordinary picture, because you tapped for it
    NSArray<NSString *> *_thumbIDs;   // the pictures on show in _thumbs, the newest last
    NSString *_thumbProblem;          // what the small-picture check found for the newest (each refresh makes new WAShots)
    UIButton *_lastChip;              // "Last replies", above the vibes
    NSTimer *_tick;
    NSTimer *_delRepeat;
    NSInteger _ticks;
    BOOL _busy, _showingReplies;
    NSArray<NSString *> *_replies;
    NSUInteger _fresh;                       // so many of them, at the top, are new: the others are from before Again
    NSString *_lastInserted, *_draftUsed;
    NSString *_status;
    UIColor *_statusColor;
    BOOL _keepStatus;                 // said while out of sight: still shown the next time the panel opens
    CGFloat _builtWidth;
}

// Plus and Pro Max screens (926 points tall and up, held upright) have room for a taller panel, so more of the
// three replies shows without scrolling. Every other screen, and any phone on its side, keeps 324.
+ (CGFloat)preferredHeight {
    CGSize s = [UIScreen mainScreen].bounds.size;
    return (s.height >= 926 && s.height > s.width) ? 372 : 324;
}

// The keyboard came on screen: the app's status page shows that it ran and whether it has Full Access.
+ (void)noteKeyboardOpened:(BOOL)fullAccess {
    if (![WAStore isExtension]) return;
    NSUserDefaults *ud = [WAStore defaults];
    [ud setBool:fullAccess forKey:@"wa.kbFullAccess"];
    [ud setDouble:[NSDate date].timeIntervalSince1970 forKey:@"wa.kbSeen"];
    NSURL *left = WACaptureFile();                       // a picture of a chat that the keyboard before this one never fetched
    if (left) [[NSFileManager defaultManager] removeItemAtURL:left error:NULL];
    static BOOL logged;
    if (!logged) {
        logged = YES;
        [WAStore log:[NSString stringWithFormat:@"keyboard opened: full access %@, photos %@, %@, %@",
                      fullAccess ? @"on" : @"off", [WAShots statusText],
                      [WAStore isShared] ? @"store shared" : @"store not shared", [WAEngine readerNote]]];
    }
}

// From now the keyboard covers this much of the bottom of the screen (0: it is gone). A screenshot taken while it
// was up has it in the picture, and as tall as it was then: the letters are shorter than the vibes.
+ (void)noteKeyboardHeight:(CGFloat)height {
    if (![WAStore isExtension]) return;
    if (gOnFrom > 0 && fabs(height - gOnHeight) < 0.5) return;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (gOnFrom > 0) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSMutableArray *spans = [([ud arrayForKey:kWAVisKey] ?: @[]) mutableCopy];
        [spans addObject:@[ @(gOnFrom), @(now), @(gOnHeight) ]];
        while (spans.count > 16) [spans removeObjectAtIndex:0];
        [ud setObject:spans forKey:kWAVisKey];
    }
    gOnFrom = height > 0 ? now : 0;
    gOnHeight = height > 0 ? height : 0;
}

- (instancetype)initWithHost:(id<WAPanelHost>)host {
    self = [super initWithFrame:CGRectMake(0, 0, 390, [WAPanel preferredHeight])];
    if (!self) return nil;
    _host = host;
    self.backgroundColor = UIColor.blackColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.clipsToBounds = YES;

    NSUserDefaults *ud = [WAStore defaults];
    id m = [ud objectForKey:kWAModeKey];
    _mode = m ? (WMReplyMode)[m integerValue] : WMReplyModeRizz;
    if (_mode < 0 || _mode >= WMReplyModeCount) _mode = WMReplyModeRizz;
    _photoStyle = [ud integerForKey:kWAPStyleKey];
    if (_photoStyle < 0 || _photoStyle >= (NSInteger)[WAVibes photoStyleLabels].count) _photoStyle = 0;
    id dating = [ud objectForKey:kWAKindKey];
    [WMApps wa_setDating:(dating ? [dating boolValue] : YES)];

    _thumbIDs = @[];
    _lastInserted = [WALast current].typed;                  // typed before iOS ended the last keyboard process
    NSMutableArray<UIImageView *> *thumbs = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UIImageView *v = [UIImageView new];
        v.contentMode = UIViewContentModeScaleAspectFill;
        v.clipsToBounds = YES;
        v.layer.cornerRadius = 5;
        v.backgroundColor = UIColor.blackColor;
        v.layer.borderWidth = 1;
        v.layer.borderColor = WKGold(0.35).CGColor;
        [self addSubview:v];
        [thumbs addObject:v];
    }
    _thumbs = thumbs;

    _line1 = [UILabel new];
    _line1.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    _line1.textColor = WK_INK;
    _line1.adjustsFontSizeToFitWidth = YES;
    _line1.minimumScaleFactor = 0.8;
    WKTextGlow(_line1, 2.5, 0.6);
    [self addSubview:_line1];

    _line2 = [UILabel new];
    _line2.font = [UIFont systemFontOfSize:11.5];
    _line2.textColor = WK_SUB;
    _line2.numberOfLines = 2;
    _line2.adjustsFontSizeToFitWidth = YES;
    _line2.minimumScaleFactor = 0.85;
    [self addSubview:_line2];

    _top = [UIControl new];                                  // (VoiceOver reads the two lines under it)
    [_top addTarget:self action:@selector(_topTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_top];

    _countSeg = [self _segment:@[@"Typed", @"1", @"2", @"3"] action:@selector(_countChanged)];
    [_countSeg setWidth:60 forSegmentAtIndex:0];             // a word next to three digits: the rest share what is left
    id c = [ud objectForKey:kWACountKey];
    NSInteger count = c ? [c integerValue] : 1;
    _countSeg.selectedSegmentIndex = (count < 0 || count > 3) ? 1 : count;

    _lengthSeg = [self _segment:@[@"Short", @"Longer"] action:@selector(_lengthChanged)];
    _lengthSeg.selectedSegmentIndex = 0;                     // Short is always the default

    _kindSeg = [self _segment:@[@"Dating", @"Chat"] action:@selector(_kindChanged)];
    _kindSeg.selectedSegmentIndex = [WMApps wa_isDating] ? 0 : 1;

    _scroll = [UIScrollView new];
    _scroll.alwaysBounceVertical = YES;
    _scroll.showsVerticalScrollIndicator = YES;
    _scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [self addSubview:_scroll];
    _fade = [CAGradientLayer layer];
    _fade.colors = @[ (id)[UIColor colorWithWhite:0 alpha:0].CGColor, (id)UIColor.blackColor.CGColor ];
    [self.layer insertSublayer:_fade above:_scroll.layer];

    _abc  = [self _key:@"ABC" action:@selector(_next)];
    _del  = [self _key:@"⌫" action:@selector(_delete)];
    _ret  = [self _key:@"⏎" action:@selector(_return)];
    _back = [self _key:@"Vibes" action:@selector(_showVibes)];
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_holdDelete:)];
    hold.minimumPressDuration = 0.35;
    [_del addGestureRecognizer:hold];

    _go = [UIButton buttonWithType:UIButtonTypeCustom];
    _go.backgroundColor = WA_GOLD;
    _go.layer.cornerRadius = kBottomH / 2;
    _go.titleLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightBold];
    [_go setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
    [_go addTarget:self action:@selector(_goTapped) forControlEvents:UIControlEventTouchUpInside];
    WKGlow(_go, 6, 0.45);
    [self addSubview:_go];

    _cam = [UIButton buttonWithType:UIButtonTypeCustom];
    [_cam setImage:WACaptureIconImage() forState:UIControlStateNormal];
    _cam.backgroundColor = UIColor.blackColor;
    _cam.layer.cornerRadius = 24;
    _cam.accessibilityLabel = @"Capture the screen";
    [_cam addTarget:self action:@selector(_captureTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_cam];

    [self _styleBottom];
    return self;
}

- (WASeg *)_segment:(NSArray<NSString *> *)items action:(SEL)action {
    WASeg *s = [[WASeg alloc] initWithItems:items];
    [s addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [self addSubview:s];
    return s;
}

- (UIButton *)_key:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:WK_INK forState:UIControlStateNormal];
    [b setTitleColor:WKGold(0.45) forState:UIControlStateHighlighted];
    b.titleLabel.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold];
    WKTextGlow(b.titleLabel, 3, 0.8);
    b.backgroundColor = UIColor.blackColor;
    b.layer.cornerRadius = 9;
    b.layer.borderWidth = 1;
    b.layer.borderColor = WKGold(0.45).CGColor;
    WKGlow(b, 3, 0.55);
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:b];
    return b;
}

#pragma mark - layout

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    if (W < 100 || H < 150) return;

    CGFloat segW = 180;
    NSUInteger shown = _captured ? 1 : MAX((NSUInteger)1, MIN(_shots.count, _thumbs.count));
    CGFloat each = shown > 1 ? 22 : 30;                       // two or three stand closer, so the words keep their room
    for (NSUInteger i = 0; i < _thumbs.count; i++) {
        _thumbs[i].hidden = i >= shown;
        _thumbs[i].frame = CGRectMake(kPad + (CGFloat)i * (each + 3), kPad, each, kTopH);
    }
    _countSeg.frame = CGRectMake(W - kPad - segW, kPad + (kTopH - kRowH) / 2, segW, kRowH);
    CGFloat tx = kPad + (CGFloat)shown * (each + 3) - 3 + 8, tw = CGRectGetMinX(_countSeg.frame) - tx - 8;
    _line1.frame = CGRectMake(tx, kPad + 1, tw, 17);
    _line2.frame = CGRectMake(tx, kPad + 18, tw, 28);
    _top.frame = CGRectMake(0, 0, CGRectGetMinX(_countSeg.frame) - 4, kPad + kTopH + 3);

    CGFloat y2 = kPad + kTopH + 6;
    _lengthSeg.frame = CGRectMake(kPad, y2, 150, kRowH);
    _kindSeg.frame = CGRectMake(W - kPad - 150, y2, 150, kRowH);

    CGFloat yb = H - kPad - kBottomH, x = kPad;
    _abc.frame = CGRectMake(x, yb, 50, kBottomH);  x += 50 + 6;
    _del.frame = CGRectMake(x, yb, 44, kBottomH);  x += 44 + 6;
    _ret.frame = CGRectMake(x, yb, 44, kBottomH);  x += 44 + 6;
    _back.hidden = !_showingReplies;
    if (_showingReplies) { _back.frame = CGRectMake(x, yb, 62, kBottomH); x += 62 + 6; }
    _go.frame = CGRectMake(x, yb, W - kPad - x, kBottomH);
    for (UIView *v in @[ _abc, _del, _ret, _back, _go ]) WKGlowPath(v);

    CGFloat ym = y2 + kRowH + 6;
    _scroll.frame = CGRectMake(0, ym, W, MAX(40, yb - 6 - ym));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _fade.frame = CGRectMake(0, CGRectGetMaxY(_scroll.frame) - 14, W, 14);
    [CATransaction commit];
    _cam.frame = CGRectMake(W - kPad - 48, yb - 6 - 48 - 2, 48, 48);     // over the vibes, bottom right
    _cam.hidden = _showingReplies || _countSeg.selectedSegmentIndex == 0;
    [self bringSubviewToFront:_cam];
    if (fabs(W - _builtWidth) > 0.5) [self _rebuildMiddle];
}

- (void)_styleBottom {
    NSString *t = _busy ? @"Working…"
        : _showingReplies ? @"↻  Again"
        : (_countSeg.selectedSegmentIndex == 0) ? @"✨  Write from my text" : @"✨  Get replies";
    [_go setTitle:t forState:UIControlStateNormal];
    _go.enabled = !_busy;
    _go.alpha = _busy ? 0.55 : 1;
    [self setNeedsLayout];
}

#pragma mark - the middle: vibes or replies

- (void)_rebuildMiddle {
    [_content removeFromSuperview];
    _lastChip = nil;
    _content = [[UIView alloc] initWithFrame:CGRectZero];
    [_scroll addSubview:_content];
    CGFloat W = self.bounds.size.width;
    _builtWidth = W;
    CGFloat y = 4;
    if (_showingReplies) y = [self _addReplies:y];
    else {
        y = [self _addLast:y];
        y = [self _addNotices:y];
        if (_mode == WMReplyModePhotoOpener) {
            y = [self _addHeading:@"Photo style" at:y];
            NSArray<NSString *> *labels = [WAVibes photoStyleLabels];
            NSMutableArray *tags = [NSMutableArray array];
            for (NSUInteger i = 0; i < labels.count; i++) [tags addObject:@(i)];
            y = [self _addChips:labels tags:tags selected:_photoStyle action:@selector(_photoStyleTapped:) at:y];
        }
        y = [self _addHeading:@"Dating & flirt" at:y];
        y = [self _addModeChips:[WAVibes datingModes] at:y];
        y = [self _addHeading:@"Pick a vibe" at:y];
        y = [self _addModeChips:[WAVibes generalModes] at:y];
        UILabel *foot = [[UILabel alloc] initWithFrame:CGRectMake(kPad + 2, y, W - 2 * kPad - 4, 30)];
        foot.numberOfLines = 2;
        foot.font = [UIFont systemFontOfSize:10.5];
        foot.textColor = WKGold(0.45);
        foot.text = [NSString stringWithFormat:@"Wingman %@ · %@ · Photos: %@ · %@", WA_VERSION,
                     [WAStore isShared] ? @"settings shared with the app" : @"settings not shared",
                     [WAShots statusText], [WAEngine readerNote]];
        [_content addSubview:foot];
        y += 34 + 50;                                   // the camera button floats over the last 50 points
    }
    _content.frame = CGRectMake(0, 0, W, y + 4);
    _scroll.contentSize = CGSizeMake(W, y + 4);
}

- (CGFloat)_addHeading:(NSString *)t at:(CGFloat)y {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(kPad + 2, y, self.bounds.size.width - 2 * kPad, 15)];
    l.text = t;
    l.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    l.textColor = WKGold(0.6);
    [_content addSubview:l];
    return y + 19;
}

- (CGFloat)_addModeChips:(NSArray<NSNumber *> *)modes at:(CGFloat)y {
    NSMutableArray *titles = [NSMutableArray array];
    for (NSNumber *n in modes) {
        WMReplyMode md = (WMReplyMode)n.integerValue;
        [titles addObject:[NSString stringWithFormat:@"%@ %@", [WMPrompts emojiForMode:md], [WMPrompts labelForMode:md]]];
    }
    return [self _addChips:titles tags:modes selected:_mode action:@selector(_modeTapped:) at:y];
}

// One wrapping grid of pill chips with gold rims; the chosen one filled gold. Returns the y below it.
- (CGFloat)_addChips:(NSArray<NSString *> *)titles tags:(NSArray<NSNumber *> *)tags selected:(NSInteger)selected
              action:(SEL)action at:(CGFloat)y {
    CGFloat W = self.bounds.size.width, h = 32, gap = 6, cx = kPad, cy = y;
    UIFont *font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    UIFont *bold = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSInteger tag = tags[i].integerValue;
        BOOL sel = (tag == selected);
        CGFloat w = ceil([titles[i] sizeWithAttributes:@{ NSFontAttributeName: (sel ? bold : font) }].width) + 24;
        w = MIN(w, W - 2 * kPad);
        if (cx + w > W - kPad && cx > kPad) { cx = kPad; cy += h + gap; }
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(cx, cy, w, h);
        b.tag = tag;
        b.titleLabel.font = sel ? bold : font;
        [b setTitle:titles[i] forState:UIControlStateNormal];
        b.backgroundColor = sel ? WA_GOLD : UIColor.blackColor;
        [b setTitleColor:(sel ? UIColor.blackColor : WK_INK) forState:UIControlStateNormal];
        [b setTitleColor:(sel ? [UIColor colorWithWhite:0 alpha:0.5] : WKGold(0.45)) forState:UIControlStateHighlighted];
        b.layer.cornerRadius = h / 2;
        b.layer.borderWidth = sel ? 0 : 1;
        b.layer.borderColor = WKGold(0.4).CGColor;
        WKGlow(b, sel ? 5 : 2.5, sel ? 0.6 : 0.4);
        [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        [_content addSubview:b];
        cx += w + gap;
    }
    return cy + h + 10;
}

// What the chip above the vibes says; nil: there is nothing to bring back. Minutes and seconds count up in place.
- (NSString *)_lastTitle {
    BOOL more = gWriting > (_busy ? 1 : 0);                   // asked before the keyboard closed (one is this opening's own)
    WALast *last = [WALast current];
    if (last) return [NSString stringWithFormat:@"↩\uFE0E  Last replies · %@ %@ · %@%@", [WMPrompts emojiForMode:last.mode],
                      [WMPrompts labelForMode:last.mode], WAAge(last.at), more ? @" · more coming" : @""];
    return more ? @"↩\uFE0E  The last replies are still being written…" : nil;
}

// The last replies, for ten minutes: a closed keyboard, the Vibes button or another chat no longer throws them away.
- (CGFloat)_addLast:(CGFloat)y {
    NSString *t = [self _lastTitle];
    if (!t) return y;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(kPad, y, self.bounds.size.width - 2 * kPad, 32);
    b.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.75;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
    [b setTitle:t forState:UIControlStateNormal];
    [b setTitleColor:WK_INK forState:UIControlStateNormal];
    [b setTitleColor:WKGold(0.45) forState:UIControlStateHighlighted];
    b.backgroundColor = UIColor.blackColor;
    b.layer.cornerRadius = 16;
    b.layer.borderWidth = 1;
    b.layer.borderColor = WKGold(0.8).CGColor;
    WKGlow(b, 4, 0.55);
    [b addTarget:self action:@selector(_callBack) forControlEvents:UIControlEventTouchUpInside];
    [_content addSubview:b];
    _lastChip = b;
    [self _enableLast];
    return y + 32 + 10;
}

- (void)_enableLast {
    BOOL here = [WALast current] != nil;                      // else they are still being written
    _lastChip.enabled = here;
    _lastChip.alpha = here ? 1 : 0.6;
}

// Every second while the panel is open: the age counts up, replies that were still being written come in, and after
// ten minutes the chip goes.
- (void)_refreshLast {
    if (_showingReplies) return;
    NSString *t = [self _lastTitle];
    if ((t != nil) != (_lastChip != nil)) {
        if (_scroll.isTracking || _scroll.isDecelerating) return;      // never under a finger: the next second does
        CGPoint off = _scroll.contentOffset;
        [self _rebuildMiddle];
        _scroll.contentOffset = CGPointMake(0, MIN(off.y, MAX(0, _scroll.contentSize.height - _scroll.bounds.size.height)));
        return;
    }
    if (!t) return;
    [_lastChip setTitle:t forState:UIControlStateNormal];
    [self _enableLast];
}

- (void)_callBack {
    WALast *last = [WALast current];
    if (!last) { [self _refreshLast]; return; }
    _mode = last.mode;                                        // so Again writes more of the same
    _photoStyle = last.photoStyle;
    _lengthSeg.selectedSegmentIndex = last.longer ? 1 : 0;
    if (last.typed.length) _lastInserted = last.typed;        // still in the box: another card swaps it
    [self showReplies:last.replies];
    [self _say:[NSString stringWithFormat:@"Your replies from %@. Tap one to type it.", WAAge(last.at)] color:WK_SUB];
}

- (NSString *)selfTestState {
    NSString *what = _showingReplies ? [NSString stringWithFormat:@"%lu replies", (unsigned long)_replies.count] : @"vibes";
    return _lastChip ? [NSString stringWithFormat:@"%@, %@", what, _lastChip.currentTitle] : what;
}
- (void)selfTestCallBack { [_lastChip sendActionsForControlEvents:UIControlEventTouchUpInside]; }
- (void)selfTestTapCard:(NSInteger)index {
    UIButton *card = [UIButton buttonWithType:UIButtonTypeCustom];
    card.tag = index;
    [self _useReply:card];
}

// What still has to be switched on before the keyboard can work, said where it is needed.
- (CGFloat)_addNotices:(CGFloat)y {
    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    BOOL offerImport = NO;
    if (![_host panelHasFullAccess])
        [notes addObject:@"Turn on Allow Full Access: Settings › General › Keyboard › Keyboards › Wingman. "
                          "The keyboard needs it to reach the AI and to see your screenshot."];
    WMSettings *s = [WMSettings shared];
    [s reload];
    if ([s keyForProvider:s.provider].length == 0) {
        if ([WAStore isShared]) [notes addObject:@"No API key yet. Open the Wingman app and add it under AI."];
        else {
            [notes addObject:@"No settings here yet. In the Wingman app tap Copy settings to the keyboard, then tap Import below."];
            offerImport = YES;
        }
    }
    if (![WAShots canRead] || [WAShots status] == PHAuthorizationStatusLimited)
        [notes addObject:[NSString stringWithFormat:@"Photos: %@. Open the Wingman app and allow full access to "
                           "Photos, or the keyboard cannot see a new screenshot. Typed still works.", [WAShots statusText]]];
    if (!notes.count) return y;

    CGFloat W = self.bounds.size.width, tw = W - 2 * kPad - 20;
    UIFont *font = [UIFont systemFontOfSize:12.5];
    NSString *text = [notes componentsJoinedByString:@"\n\n"];
    CGFloat th = ceil([text boundingRectWithSize:CGSizeMake(tw, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:@{ NSFontAttributeName: font } context:nil].size.height);
    CGFloat h = 10 + th + 10 + (offerImport ? 38 : 0);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(kPad, y, W - 2 * kPad, h)];
    card.backgroundColor = UIColor.blackColor;
    card.layer.cornerRadius = 12;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [WK_WARN colorWithAlphaComponent:0.8].CGColor;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(10, 10, tw, th)];
    l.numberOfLines = 0;
    l.font = font;
    l.textColor = WKGold(0.92);
    l.text = text;
    [card addSubview:l];
    if (offerImport) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(10, 10 + th + 8, 150, 30);
        b.backgroundColor = WA_GOLD;
        b.layer.cornerRadius = 15;
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        [b setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
        [b setTitle:@"Import settings" forState:UIControlStateNormal];
        [b addTarget:self action:@selector(_import) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:b];
    }
    [_content addSubview:card];
    return y + h + 10;
}

- (CGFloat)_addReplies:(CGFloat)y {
    CGFloat W = self.bounds.size.width, tw = W - 2 * kPad - 24;
    UIFont *font = [UIFont systemFontOfSize:15];
    BOOL dating = [WMApps wa_isDating] && ![WMPrompts isTalkingPointsMode:_mode];
    NSInteger cap = dating ? (_lengthSeg.selectedSegmentIndex == 1 ? 245 : 170) : 0;
    for (NSUInteger i = 0; i < _replies.count; i++) {
        if (i == _fresh) y = [self _addHeading:@"Earlier" at:y + 4];
        NSString *r = _replies[i];
        CGFloat th = ceil([r boundingRectWithSize:CGSizeMake(tw, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin
                                       attributes:@{ NSFontAttributeName: font } context:nil].size.height);
        CGFloat h = 10 + th + 5 + 14 + 9;
        UIButton *card = [UIButton buttonWithType:UIButtonTypeCustom];
        card.frame = CGRectMake(kPad, y, W - 2 * kPad, h);
        card.tag = (NSInteger)i;
        card.backgroundColor = UIColor.blackColor;
        card.layer.cornerRadius = 14;
        card.layer.borderWidth = 1;
        card.layer.borderColor = WKGold(0.42).CGColor;
        WKGlow(card, 3, 0.45);
        [card addTarget:self action:@selector(_useReply:) forControlEvents:UIControlEventTouchUpInside];

        UILabel *txt = [[UILabel alloc] initWithFrame:CGRectMake(12, 10, tw, th)];
        txt.numberOfLines = 0;
        txt.font = font;
        txt.textColor = WK_INK;
        txt.text = r;
        txt.userInteractionEnabled = NO;
        [card addSubview:txt];

        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(12, 10 + th + 5, tw, 14)];
        hint.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        hint.userInteractionEnabled = NO;
        BOOL over = cap > 0 && (NSInteger)r.length > cap;
        hint.textColor = over ? WK_WARN : WKGold(0.6);
        hint.text = over ? [NSString stringWithFormat:@"Tap to type it · %lu characters, over %ld",
                            (unsigned long)r.length, (long)cap]
                         : [NSString stringWithFormat:@"Tap to type it · %lu characters", (unsigned long)r.length];
        [card addSubview:hint];

        [_content addSubview:card];
        y += h + 8;
    }
    return y;
}

#pragma mark - the top row

- (void)_say:(NSString *)text color:(UIColor *)color {
    _status = text;
    _statusColor = color;
    if (self.hidden || !self.window) _keepStatus = YES;     // said while the letters show: kept for when this opens
    [self _refreshLabels];
}

- (void)_refreshShots {
    NSInteger want = _countSeg.selectedSegmentIndex;
    _shots = (want > 0) ? [WAShots latest:want] : @[];
    if (want == 0 || _shots.count) _photo = nil;              // a screenshot has turned up: that is what is read
    if (_photo) _shots = @[ _photo ];
    WAShot *first = _shots.firstObject;
    // A captured screen is used until a newer screenshot turns up, it gets old, you tap it away or the keyboard closes.
    if (_captured && (-[_capturedAt timeIntervalSinceNow] > kStaleAfter
                      || (first.date && [first.date compare:_capturedAt] == NSOrderedDescending))) [self _dropCaptured];
    if (!_captured) [self _showThumbs];
    [self _refreshLabels];
}

- (void)_dropCaptured {
    _captured = nil;
    _capturedAt = nil;
    _thumbIDs = @[];
    for (UIImageView *v in _thumbs) v.image = nil;
    [self setNeedsLayout];
}

// A small picture of every screen that will be sent, the oldest on the left (the order they are read in).
- (void)_showThumbs {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (WAShot *s in _shots.reverseObjectEnumerator) [ids addObject:s.asset.localIdentifier ?: @""];
    if ([ids isEqualToArray:_thumbIDs]) return;
    if (![ids.lastObject isEqual:_thumbIDs.lastObject]) {
        if (ids.count && !_keepStatus) _status = nil;         // a new screenshot clears the previous capture error
        _thumbProblem = nil;
    }
    NSMutableDictionary<NSString *, UIImage *> *have = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < _thumbIDs.count; i++) if (_thumbs[i].image) have[_thumbIDs[i]] = _thumbs[i].image;
    _thumbIDs = ids;
    for (NSUInteger i = 0; i < _thumbs.count; i++) _thumbs[i].image = i < ids.count ? have[ids[i]] : nil;
    [self setNeedsLayout];
    for (WAShot *s in _shots) {
        NSString *ident = s.asset.localIdentifier;
        if (!ident.length || have[ident]) continue;
        __weak WAPanel *weak = self;
        [WAShots thumbnailFor:s side:30 completion:^(UIImage *image) {
            WAPanel *me = weak;
            NSUInteger at = me ? [me->_thumbIDs indexOfObject:ident] : NSNotFound;
            if (at == NSNotFound) return;                     // others are on show by now
            me->_thumbs[at].image = image;
            if (at + 1 == me->_thumbIDs.count) me->_thumbProblem = s.loadProblem;   // kept here: the next refresh makes new WAShots
            [me _refreshLabels];
        }];
    }
}

// The pictures and the lines beside them. A tap lets go of the screen that was captured. With no screenshot at all
// it takes your latest picture, and a second tap leaves it out again: a photo is never sent by itself.
- (void)_topTapped {
    if (_busy || _capturing || _countSeg.selectedSegmentIndex == 0) return;
    if (_captured) [self _dropCaptured];
    else if (_photo) _photo = nil;
    else if (!_shots.count && [WAShots canRead]) {
        _photo = [WAShots latestPicture];
        if (!_photo) { [self _say:@"There is no picture in Photos yet." color:WK_ERR]; return; }
    } else return;
    _status = nil;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _refreshShots];
}

- (void)_refreshLabels {
    NSInteger want = _countSeg.selectedSegmentIndex, have = (NSInteger)_shots.count;
    WAShot *first = _shots.firstObject;
    UIColor *c1 = WK_INK;
    NSString *t1, *hint;
    for (UIImageView *v in _thumbs) v.alpha = (want == 0) ? 0.35 : 1;
    if (want == 0) {
        t1 = @"Writing from what you typed";
        hint = @"Type what she said or what her profile shows, then pick a vibe.";
    } else if (_captured) {
        t1 = [NSString stringWithFormat:@"Captured screen · %@", WAAge(_capturedAt)];
        hint = @"Pick a vibe, then Get replies. Tap here to drop it.";
    } else if (![WAShots canRead]) {
        t1 = @"Photos access needed";
        c1 = WK_WARN;
        hint = @"Open the Wingman app to allow it, or use Typed.";
    } else if (!first) {
        t1 = @"No screenshot yet";
        hint = @"Take one, tap 📸, or tap here to use your latest picture.";
    } else if (first.loadProblem.length || _thumbProblem.length) {
        t1 = _photo ? @"Picture cannot be used" : @"Screenshot cannot be used";
        c1 = WK_ERR;
        hint = first.loadProblem.length ? first.loadProblem : _thumbProblem;
    } else if (_photo) {
        t1 = [NSString stringWithFormat:@"Latest picture · %@", WAAge(first.date)];
        hint = @"This picture will be sent. Tap here to leave it out.";
    } else {
        NSString *age = WAAge(first.date);
        t1 = have < want ? [NSString stringWithFormat:@"%ld of %ld screens · %@", (long)have, (long)want, age]
           : have > 1    ? [NSString stringWithFormat:@"%ld screenshots · %@", (long)have, age]
                         : [NSString stringWithFormat:@"Screenshot · %@", age];
        BOOL stale = -[first.date timeIntervalSinceNow] > kStaleAfter;
        if (stale) c1 = WK_WARN;
        hint = stale ? (have > 1 ? @"Those are old. Take new ones, or tap 📸."
                                 : @"That one is old. Take a new screenshot, or tap 📸.")
             : have < want ? @"Another is used only if taken within 3 minutes of it."
             : have > 1    ? @"All of them are read, the oldest first."
                           : @"Pick a vibe and tap Get replies. Typed words are used as a hint.";
    }
    _line1.text = t1;
    _line1.textColor = c1;
    _line2.text = _status ?: hint;
    _line2.textColor = _status ? (_statusColor ?: WK_SUB) : WK_SUB;
}

#pragma mark - appearing

- (void)panelWillAppear {
    _lengthSeg.selectedSegmentIndex = 0;                 // Short every time; Longer only when tapped
    if (!_keepStatus) _status = nil;
    [[WMSettings shared] reload];
    [self _refreshShots];
    _keepStatus = NO;
    [self _rebuildMiddle];
    [self _styleBottom];
    [_tick invalidate];
    __weak WAPanel *weak = self;
    _tick = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) { [weak _onTick]; }];
}

- (void)_onTick {
    _ticks++;
    if (_busy) return;
    [self _refreshLast];
    if (_ticks % 2 == 0) [self _refreshShots];          // a new screenshot shows up by itself
    else [self _refreshLabels];                         // the age counts up
}

- (void)panelDidDisappear {
    [_tick invalidate];
    _tick = nil;
    [_delRepeat invalidate];
    _delRepeat = nil;
}

// The keyboard has closed, and the next text box may be another chat. Nothing of this one goes along by itself: the
// captured screen (used for ten minutes, in any chat, up to 1.0.19) and a picked picture are let go, a capture still
// on its way is not waited for, and the vibes are back in place of the replies. The replies, also ones still being
// written, can be brought back from above the vibes.
- (void)keyboardClosed {
    _captureRun++;
    _capturing = NO;
    _cam.alpha = 1;
    [self _dropCaptured];
    _photo = nil;
    NSURL *file = WACaptureFile();                       // a picture of the chat is never left lying in the shared folder
    if (file) [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
    _run++;
    _busy = NO;
    _showingReplies = NO;
    _status = nil;
    _keepStatus = NO;
    [self _styleBottom];
}

// How tall this keyboard was on screen when that screenshot was taken; 0 = it was not up. Then the bottom of the
// picture is the keyboard: the letters (273 points on a Pro Max) or the vibes (372).
- (CGFloat)_heightAt:(NSDate *)d {
    if (![WAStore isExtension] || !d) return 0;
    NSTimeInterval t = d.timeIntervalSince1970;
    if (gOnFrom > 0 && t >= gOnFrom - 0.5) return gOnHeight;
    CGFloat found = 0;
    for (NSArray *span in [[NSUserDefaults standardUserDefaults] arrayForKey:kWAVisKey]) {
        if (![span isKindOfClass:[NSArray class]] || span.count < 2) continue;
        if (t >= [span[0] doubleValue] - 0.5 && t <= [span[1] doubleValue] + 0.5)      // the later span wins
            found = span.count > 2 ? (CGFloat)[span[2] doubleValue] : [WAPanel preferredHeight];   // 1.0.14 kept no height
    }
    return found;
}

// The part of a screenshot a keyboard this tall covers, with the system's own row under it on Face ID phones.
- (CGFloat)_shareForHeight:(CGFloat)height {
    CGFloat screenH = MAX([UIScreen mainScreen].bounds.size.height, [UIScreen mainScreen].bounds.size.width);
    if (screenH < 400 || height <= 0) return 0;
    CGFloat below = screenH >= 800 ? 84 : 0;
    return MIN(0.6, (height + below) / screenH);
}

#pragma mark - controls

- (void)_countChanged {
    [[WAStore defaults] setInteger:_countSeg.selectedSegmentIndex forKey:kWACountKey];
    _status = nil;
    [self _refreshShots];
    [self _styleBottom];
}

- (void)_lengthChanged { _status = nil; [self _refreshLabels]; }

- (void)_kindChanged {
    BOOL dating = (_kindSeg.selectedSegmentIndex == 0);
    [WMApps wa_setDating:dating];
    [[WAStore defaults] setBool:dating forKey:kWAKindKey];
    if (_showingReplies) [self _rebuildMiddle];
}

- (void)_modeTapped:(UIButton *)b {
    _mode = (WMReplyMode)b.tag;
    [[WAStore defaults] setInteger:_mode forKey:kWAModeKey];
    CGPoint off = _scroll.contentOffset;
    BOOL photo = (_mode == WMReplyModePhotoOpener);
    [self _rebuildMiddle];
    if (photo) [_scroll setContentOffset:CGPointZero animated:YES];     // its styles sit at the top
    else _scroll.contentOffset = CGPointMake(0, MIN(off.y, MAX(0, _scroll.contentSize.height - _scroll.bounds.size.height)));
}

- (void)_photoStyleTapped:(UIButton *)b {
    _photoStyle = b.tag;
    [[WAStore defaults] setInteger:_photoStyle forKey:kWAPStyleKey];
    CGPoint off = _scroll.contentOffset;
    [self _rebuildMiddle];
    _scroll.contentOffset = off;
}

- (void)_showVibes {
    _showingReplies = NO;
    _status = nil;
    [self _rebuildMiddle];
    [_scroll setContentOffset:CGPointZero animated:NO];
    [self _refreshLabels];
    [self _styleBottom];
}

- (void)_import {
    if ([WAStore importSettingsFromClipboard]) [self _say:@"Settings imported." color:WK_OK];
    else [self _say:@"Nothing to import: tap Copy settings to the keyboard in the Wingman app first." color:WK_ERR];
    [self _rebuildMiddle];
}

- (void)_next { [_host panelNextKeyboard]; }
- (void)_delete { [_host panelDeleteBackward]; }
- (void)_return { [_host panelReturn]; }

- (void)_holdDelete:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        [_delRepeat invalidate];
        __weak WAPanel *weak = self;
        _delRepeat = [NSTimer scheduledTimerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *t) { [weak _delete]; }];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled
               || g.state == UIGestureRecognizerStateFailed) {
        [_delRepeat invalidate];
        _delRepeat = nil;
    }
}

#pragma mark - writing replies

// What you typed in the box, unless it is only the reply Wingman put there.
- (NSString *)_draft {
    NSString *d = [[_host panelDraft] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!d.length) return nil;
    if (_lastInserted.length && ([_lastInserted hasSuffix:d] || [d hasSuffix:_lastInserted])) return nil;
    return d;
}

- (void)_goTapped {
    if (_busy) return;
    if (![_host panelHasFullAccess]) {
        [self _showVibes];
        [self _say:@"Allow Full Access is off: see the note below." color:WK_ERR];
        return;
    }
    WMSettings *s = [WMSettings shared];
    [s reload];
    if ([s keyForProvider:s.provider].length == 0) {
        [self _showVibes];
        [self _say:@"No API key yet: see the note below." color:WK_ERR];
        return;
    }
    NSInteger want = _countSeg.selectedSegmentIndex;
    NSString *draft = [self _draft];
    if (want == 0) {
        if (!draft.length) {
            [self _say:@"Type a few words in the box first: what she wrote, or what her profile shows." color:WK_ERR];
            return;
        }
        [self _runWithFrames:@[] draft:draft];
        return;
    }
    [self _refreshShots];
    if (_captured) { [self _runWithFrames:@[ _captured ] draft:draft]; return; }
    if (![WAShots canRead]) { [self _say:@"Photos access is needed: open the Wingman app, or use Typed." color:WK_ERR]; return; }
    if (!_shots.count) { [self _say:@"No screenshot found. Take one of the chat first." color:WK_ERR]; return; }

    _busy = YES;
    [self _styleBottom];
    [self _say:@"Opening the screenshot…" color:WK_SUB];
    NSInteger run = _run;
    [WAShots loadImagesFor:_shots completion:^(NSArray<WAShot *> *loaded) {
        if (self->_run != run) return;              // the keyboard closed meanwhile: nothing is sent
        NSMutableArray<UIImage *> *frames = [NSMutableArray array];
        NSInteger cut = 0;
        for (WAShot *shot in loaded) {
            UIImage *img = shot.image;
            shot.image = nil;
            if (!img) continue;
            CGFloat share = [self _shareForHeight:[self _heightAt:shot.date]];     // this keyboard was up when it was taken
            if (!shot.isScreenshot) share = 0;                                     // (a photo has no keyboard in it)
            if (share > 0) { img = [WAShots image:img withoutBottom:share]; cut++; }
            NSString *problem = [WAShots validationProblemForImage:img];
            if (problem) { shot.loadProblem = problem; continue; }
            [frames addObject:img];
        }
        WAShot *newest = self->_shots.firstObject;
        NSString *problem = newest.loadProblem;
        if (!problem.length) {
            for (WAShot *shot in self->_shots) if (shot.loadProblem.length) { problem = shot.loadProblem; break; }
        }
        // Never replace a blank newest capture with an older conversation. For multi-screen capture, usable
        // additional frames may still be used when the newest frame itself is good.
        if (!frames.count || newest.loadProblem.length) {
            self->_busy = NO;
            [self _styleBottom];
            [self _say:(problem.length ? problem : @"Could not open the screenshot. Try taking it again, or use Typed.")
                 color:WK_ERR];
            return;
        }
        self->_thumbProblem = nil;                  // the full-size picture opened and is not blank: that decides
        if (loaded.count < self->_shots.count)
            [WAStore log:[NSString stringWithFormat:@"rejected %lu unreadable or blank selected screenshot%@",
                          (unsigned long)(self->_shots.count - loaded.count),
                          self->_shots.count - loaded.count == 1 ? @"" : @"s"]];
        if (cut) [WAStore log:[NSString stringWithFormat:@"keyboard cut off %ld of %lu screenshots",
                               (long)cut, (unsigned long)frames.count]];
        [self _runWithFrames:frames draft:draft];
    }];
}

#pragma mark - the camera buttons

// The one over the vibes: the vibes themselves are the keyboard in the picture.
- (void)_captureTapped {
    [self captureScreenWithKeyboardHeight:self.bounds.size.height done:nil];
}

// Asks Wingman's screen broadcast for the screen as it is now. The frame comes back as a file in the App Group
// within a moment; with no broadcast running nothing comes, and the way to start one is said instead.
- (void)captureScreenWithKeyboardHeight:(CGFloat)height done:(void (^)(BOOL ok))done {
    if (_busy || _capturing) { if (done) done(NO); return; }
    if (![_host panelHasFullAccess]) {
        [self _say:@"Allow Full Access is off: see the note below." color:WK_ERR];
        if (done) done(NO);
        return;
    }
    NSURL *file = WACaptureFile();
    if (!file) {
        [self _say:@"This copy was signed without shared storage, so 📸 cannot work. Take a screenshot instead." color:WK_ERR];
        if (done) done(NO);
        return;
    }
    [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
    _capturing = YES;
    _cam.alpha = 0.5;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(WA_CAPTURE_REQUEST), NULL, NULL, true);
    [self _say:@"Capturing the screen…" color:WK_SUB];
    [self _awaitCapture:file tries:0 run:++_captureRun height:height done:done];
}

- (void)_awaitCapture:(NSURL *)file tries:(NSInteger)tries run:(NSInteger)run height:(CGFloat)height
                 done:(void (^)(BOOL ok))done {
    __weak WAPanel *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        WAPanel *me = weak;
        if (!me || me->_captureRun != run) return;       // closed meanwhile: that screen is not for the next chat
        NSData *d = [NSData dataWithContentsOfURL:file];
        UIImage *img = d.length ? [UIImage imageWithData:d] : nil;
        if (!img && tries < 16) {                        // about two seconds
            [me _awaitCapture:file tries:tries + 1 run:run height:height done:done];
            return;
        }
        [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
        me->_capturing = NO;
        me->_cam.alpha = 1;
        if (!img) {
            [me _say:(WACaptureRunning() ? @"The capture did not arrive. Tap 📸 once more."
                                         : @"Screen capture is off. Start it in the Wingman app, or take a screenshot (Back Tap does it).")
               color:WK_ERR];
            if (done) done(NO);
            return;
        }
        CGFloat share = [WAStore isExtension] ? [me _shareForHeight:height] : 0;
        if (share > 0) img = [WAShots image:img withoutBottom:share];           // this keyboard is in the picture
        NSString *problem = [WAShots validationProblemForImage:img];
        if (problem) { [me _say:problem color:WK_ERR]; if (done) done(NO); return; }
        [me _dropCaptured];                              // the one before it, or the screenshots' pictures
        me->_captured = img;
        me->_capturedAt = [NSDate date];
        me->_photo = nil;
        CGSize ts = CGSizeMake(60, 92);
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
        f.scale = 1; f.opaque = YES;
        me->_thumbs[0].image = [[[UIGraphicsImageRenderer alloc] initWithSize:ts format:f]
                                imageWithActions:^(UIGraphicsImageRendererContext *c) {
            CGFloat k = MAX(ts.width / img.size.width, ts.height / img.size.height);
            [img drawInRect:CGRectMake(0, 0, img.size.width * k, img.size.height * k)];
        }];
        [WAStore log:@"screen captured through the broadcast"];
        if (me->_countSeg.selectedSegmentIndex == 0) [me _useScreens];       // a captured screen is there to be read
        me->_status = nil;
        [me _refreshLabels];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        if (done) done(YES);
    });
}

// Typed -> 1: the camera buttons ask for the screen to be read.
- (void)_useScreens {
    _countSeg.selectedSegmentIndex = 1;
    [[WAStore defaults] setInteger:1 forKey:kWACountKey];
    [self _refreshShots];
    [self _styleBottom];
}

// The button on the letters was tapped with no screen broadcast to take the screen: the newest screenshot is read.
- (void)sayCaptureIsOff {
    if (_countSeg.selectedSegmentIndex == 0) [self _useScreens];
    if (_captured) { [self _dropCaptured]; [self _refreshShots]; }      // or that earlier screen would be read, not the newest
    if (![_host panelHasFullAccess]) { [self _say:@"Allow Full Access is off: see the note below." color:WK_ERR]; return; }
    WAShot *first = _shots.firstObject;
    BOOL fresh = first && -[first.date timeIntervalSinceNow] < 120;
    NSString *how = WACaptureFile() ? @"For one tap, start screen capture in the Wingman app."
                                    : @"This copy has no shared storage for screen capture.";
    [self _say:[NSString stringWithFormat:@"Screen capture is off, %@. %@",
                first ? @"so your newest screenshot is read" : @"and there is no screenshot yet", how]
         color:(fresh ? WK_SUB : WK_WARN)];
}

- (void)_runWithFrames:(NSArray<UIImage *> *)frames draft:(NSString *)draft {
    _busy = YES;
    _draftUsed = draft.length ? draft : nil;
    [self _styleBottom];
    [WMApps wa_setDating:(_kindSeg.selectedSegmentIndex == 0)];
    WMReplyMode mode = _mode;
    BOOL longer = (_lengthSeg.selectedSegmentIndex == 1);
    NSInteger style = _photoStyle, run = ++_run;
    NSArray<NSString *> *earlier = _showingReplies ? _replies : nil;          // Again
    NSDate *asked = [NSDate date];
    gWriting++;
    void (^letGo)(void) = WAHoldOpen();
    __weak WAPanel *weak = self;
    [WAEngine repliesForFrames:frames mode:mode length:(longer ? WMReplyLengthLong : WMReplyLengthShort)
                       context:draft photoStyle:style shown:earlier
                      progress:^(NSString *status) {
        WAPanel *me = weak;
        if (me && me->_run == run) [me _say:status color:WK_SUB];
    }
                    completion:^(NSArray<NSString *> *replies, NSString *error) {
        gWriting = MAX(0, gWriting - 1);
        NSMutableArray<NSString *> *all = [(replies ?: @[]) mutableCopy];     // the new ones on top, the earlier ones below
        if (replies.count) for (NSString *r in earlier) if (all.count < kMostCards && ![all containsObject:r]) [all addObject:r];
        if (replies.count) {                             // kept before anything else: they are paid for, and this panel may be gone
            WALast *last = [WALast new];
            last.replies = all;
            last.mode = mode;
            last.longer = longer;
            last.photoStyle = style;
            last.at = [NSDate date];
            [last keep];
        }
        letGo();
        WAPanel *me = weak;
        if (!me) return;
        if (me->_run != run) {                           // the keyboard closed meanwhile: offered above the vibes, not shown by itself
            [me _refreshLast];
            if (!replies.count && !me->_busy && -[asked timeIntervalSinceNow] < kStaleAfter)
                [me _say:[@"The last replies did not come. " stringByAppendingString:error ?: @""] color:WK_ERR];
            return;
        }
        me->_busy = NO;
        if (error.length || replies.count == 0) {
            [me _say:(error.length ? error : @"No replies came back. Try again.") color:WK_ERR];
            [me _styleBottom];
            return;
        }
        [me _show:all fresh:replies.count];
        [me _say:(all.count > replies.count ? @"The new ones are on top. Tap one to type it."
                  : [WMPrompts isTalkingPointsMode:me->_mode] ? @"Tap a card to type it." : @"Tap a reply to type it.")
           color:WK_SUB];
    }];
}

- (void)showReplies:(NSArray<NSString *> *)replies { [self _show:replies fresh:replies.count]; }

- (void)_show:(NSArray<NSString *> *)replies fresh:(NSUInteger)fresh {
    _replies = [replies copy];
    _fresh = fresh;
    _showingReplies = YES;
    [self _rebuildMiddle];
    [_scroll setContentOffset:CGPointZero animated:NO];
    [self _styleBottom];
}

// Type the reply into the box. A reply typed a moment ago, or the rough words it was written from, is
// taken out first, so tapping a second card swaps the text instead of adding to it.
- (void)_useReply:(UIButton *)card {
    if (card.tag < 0 || card.tag >= (NSInteger)_replies.count) return;
    NSString *text = _replies[card.tag];
    NSString *before = [_host panelDraft] ?: @"";
    NSString *trimmed = [before stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSUInteger remove = 0;
    if (_lastInserted.length && before.length && ([before hasSuffix:_lastInserted] || [_lastInserted hasSuffix:before]))
        remove = WAComposedLength(_lastInserted);
    else if (_draftUsed.length && [trimmed isEqualToString:_draftUsed])
        remove = WAComposedLength(before);
    for (NSUInteger i = 0; i < remove; i++) [_host panelDeleteBackward];
    [_host panelInsert:text];
    _lastInserted = text;
    _draftUsed = nil;
    WALast *last = [WALast current];
    if ([last.replies containsObject:text]) { last.typed = text; [last keep]; }
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _say:@"Typed into the box. Tap another to swap it." color:WK_OK];
}

@end
