/*  WAPanel.m — the Wingman keyboard, as one view.

    Top row     the screenshot it will read (picture, age) and how many to use: Typed, 1, 2 or 3
    Second row  Short / Longer, and Dating / Chat (a keyboard is not told which app it is in)
    Middle      the vibes, or the three replies once they are written
    Bottom row  back to your own keyboard, delete, return, and the button that does the work
    Camera      the round button over the vibes: takes the screen as it is now, through Wingman's screen
                broadcast when one is running (WACapture.h). iOS lets a keyboard take no screenshot itself.

    "Typed" writes from the words in the text box alone, with no screenshot. That is the way in for screens an
    app will not let anyone capture (Hinge profiles in India): type what her profile shows, pick a vibe.

    With a screenshot, anything typed in the box is passed along as a hint ("MY CONTEXT" in the prompt).
    A tapped reply is typed into the box; tapping another one swaps it.

    The same view sits inside the app under "Try it here", so it can be tried (and photographed by the
    build's self-test) without the keyboard being switched on.                                             */

#import "WAShared.h"

static CGFloat const kPad = 8;
static CGFloat const kTopH = 46;
static CGFloat const kRowH = 30;
static CGFloat const kBottomH = 42;
static NSTimeInterval const kStaleAfter = 600;      // a screenshot older than this is flagged

static NSString *const kWAModeKey   = @"wa.mode";
static NSString *const kWAKindKey   = @"wa.dating";
static NSString *const kWACountKey  = @"wa.count";
static NSString *const kWAPStyleKey = @"wa.photoStyle";
static NSString *const kWAVisKey    = @"wa.visible";     // when the keyboard was on screen: [[from, to], ...]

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

@implementation WAPanel {
    __weak id<WAPanelHost> _host;
    UIImageView *_thumb;
    UILabel *_line1, *_line2;
    UISegmentedControl *_countSeg, *_lengthSeg, *_kindSeg;
    UIScrollView *_scroll;
    UIView *_content;                 // everything in the scroll view lives in here, so it can be swapped whole
    UIButton *_abc, *_del, *_ret, *_back, *_go, *_cam;
    UIImage *_captured;               // the screen taken with the camera button, keyboard already cut off
    NSDate *_capturedAt;
    BOOL _capturing;

    WMReplyMode _mode;
    NSInteger _photoStyle;
    NSArray<WAShot *> *_shots;
    NSString *_thumbID;
    NSString *_thumbProblem;          // what the small-picture check found for _thumbID (each refresh makes new WAShots)
    NSTimer *_tick;
    NSTimer *_delRepeat;
    NSInteger _ticks;
    BOOL _busy, _showingReplies;
    NSArray<NSString *> *_replies;
    NSString *_lastInserted, *_draftUsed;
    NSString *_status;
    UIColor *_statusColor;
    CGFloat _builtWidth;
    NSDate *_shownAt;
}

// Plus and Pro Max screens (926 points tall and up, held upright) have room for a taller panel, so more of the
// three replies shows without scrolling. Every other screen, and any phone on its side, keeps 324.
+ (CGFloat)preferredHeight {
    CGSize s = [UIScreen mainScreen].bounds.size;
    return (s.height >= 926 && s.height > s.width) ? 372 : 324;
}

- (instancetype)initWithHost:(id<WAPanelHost>)host {
    self = [super initWithFrame:CGRectMake(0, 0, 390, [WAPanel preferredHeight])];
    if (!self) return nil;
    _host = host;
    self.backgroundColor = WA_BG;
    self.clipsToBounds = YES;

    NSUserDefaults *ud = [WAStore defaults];
    id m = [ud objectForKey:kWAModeKey];
    _mode = m ? (WMReplyMode)[m integerValue] : WMReplyModeRizz;
    if (_mode < 0 || _mode >= WMReplyModeCount) _mode = WMReplyModeRizz;
    _photoStyle = [ud integerForKey:kWAPStyleKey];
    if (_photoStyle < 0 || _photoStyle >= (NSInteger)[WAVibes photoStyleLabels].count) _photoStyle = 0;
    id dating = [ud objectForKey:kWAKindKey];
    [WMApps wa_setDating:(dating ? [dating boolValue] : YES)];

    _thumb = [UIImageView new];
    _thumb.contentMode = UIViewContentModeScaleAspectFill;
    _thumb.clipsToBounds = YES;
    _thumb.layer.cornerRadius = 5;
    _thumb.backgroundColor = WA_CARD;
    _thumb.layer.borderWidth = 1;
    _thumb.layer.borderColor = WA_STROKE.CGColor;
    [self addSubview:_thumb];

    _line1 = [UILabel new];
    _line1.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    _line1.textColor = WA_TEXT;
    _line1.adjustsFontSizeToFitWidth = YES;
    _line1.minimumScaleFactor = 0.8;
    [self addSubview:_line1];

    _line2 = [UILabel new];
    _line2.font = [UIFont systemFontOfSize:11.5];
    _line2.textColor = WA_SUBTEXT;
    _line2.numberOfLines = 2;
    _line2.adjustsFontSizeToFitWidth = YES;
    _line2.minimumScaleFactor = 0.85;
    [self addSubview:_line2];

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
    [self addSubview:_scroll];

    _abc  = [self _key:@"ABC" action:@selector(_next)];
    _del  = [self _key:@"⌫" action:@selector(_delete)];
    _ret  = [self _key:@"⏎" action:@selector(_return)];
    _back = [self _key:@"Vibes" action:@selector(_showVibes)];
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_holdDelete:)];
    hold.minimumPressDuration = 0.35;
    [_del addGestureRecognizer:hold];

    _go = [UIButton buttonWithType:UIButtonTypeCustom];
    _go.backgroundColor = WA_ACCENT;
    _go.layer.cornerRadius = kBottomH / 2;
    _go.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    [_go setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [_go addTarget:self action:@selector(_goTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_go];

    _cam = [UIButton buttonWithType:UIButtonTypeCustom];
    [_cam setTitle:@"📸" forState:UIControlStateNormal];
    _cam.titleLabel.font = [UIFont systemFontOfSize:22];
    _cam.backgroundColor = WA_CARD;
    _cam.layer.cornerRadius = 24;
    _cam.layer.borderWidth = 1.5;
    _cam.layer.borderColor = WA_ACCENT.CGColor;
    _cam.layer.shadowColor = UIColor.blackColor.CGColor;
    _cam.layer.shadowOpacity = 0.22;
    _cam.layer.shadowRadius = 5;
    _cam.layer.shadowOffset = CGSizeMake(0, 2);
    _cam.accessibilityLabel = @"Capture the screen";
    [_cam addTarget:self action:@selector(_captureTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_cam];

    [self _styleBottom];
    return self;
}

- (UISegmentedControl *)_segment:(NSArray<NSString *> *)items action:(SEL)action {
    UISegmentedControl *s = [[UISegmentedControl alloc] initWithItems:items];
    s.selectedSegmentTintColor = WA_ACCENT;
    [s setTitleTextAttributes:@{ NSForegroundColorAttributeName: WA_TEXT,
                                 NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium] }
                     forState:UIControlStateNormal];
    [s setTitleTextAttributes:@{ NSForegroundColorAttributeName: UIColor.whiteColor,
                                 NSFontAttributeName: [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold] }
                     forState:UIControlStateSelected];
    [s addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [self addSubview:s];
    return s;
}

- (UIButton *)_key:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:WA_TEXT forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    b.backgroundColor = WA_CARD;
    b.layer.cornerRadius = 9;
    b.layer.borderWidth = 1;
    b.layer.borderColor = WA_STROKE.CGColor;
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
    _thumb.frame = CGRectMake(kPad, kPad, 30, kTopH);
    _countSeg.frame = CGRectMake(W - kPad - segW, kPad + (kTopH - kRowH) / 2, segW, kRowH);
    CGFloat tx = kPad + 30 + 8, tw = CGRectGetMinX(_countSeg.frame) - tx - 8;
    _line1.frame = CGRectMake(tx, kPad + 1, tw, 17);
    _line2.frame = CGRectMake(tx, kPad + 18, tw, 28);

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

    CGFloat ym = y2 + kRowH + 6;
    _scroll.frame = CGRectMake(0, ym, W, MAX(40, yb - 6 - ym));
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
    _content = [[UIView alloc] initWithFrame:CGRectZero];
    [_scroll addSubview:_content];
    CGFloat W = self.bounds.size.width;
    _builtWidth = W;
    CGFloat y = 2;
    if (_showingReplies) y = [self _addReplies:y];
    else {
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
        foot.textColor = WA_SUBTEXT;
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
    l.textColor = WA_SUBTEXT;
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

// One wrapping grid of pill chips. Returns the y below it.
- (CGFloat)_addChips:(NSArray<NSString *> *)titles tags:(NSArray<NSNumber *> *)tags selected:(NSInteger)selected
              action:(SEL)action at:(CGFloat)y {
    CGFloat W = self.bounds.size.width, h = 32, gap = 6, cx = kPad, cy = y;
    UIFont *font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    for (NSUInteger i = 0; i < titles.count; i++) {
        NSInteger tag = tags[i].integerValue;
        CGFloat w = ceil([titles[i] sizeWithAttributes:@{ NSFontAttributeName: font }].width) + 24;
        w = MIN(w, W - 2 * kPad);
        if (cx + w > W - kPad && cx > kPad) { cx = kPad; cy += h + gap; }
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(cx, cy, w, h);
        b.tag = tag;
        b.titleLabel.font = font;
        [b setTitle:titles[i] forState:UIControlStateNormal];
        BOOL sel = (tag == selected);
        b.backgroundColor = sel ? WA_ACCENT : WA_CARD;
        [b setTitleColor:(sel ? UIColor.whiteColor : WA_TEXT) forState:UIControlStateNormal];
        b.layer.cornerRadius = h / 2;
        b.layer.borderWidth = sel ? 0 : 1;
        b.layer.borderColor = WA_STROKE.CGColor;
        [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        [_content addSubview:b];
        cx += w + gap;
    }
    return cy + h + 10;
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
    card.backgroundColor = WA_CARD;
    card.layer.cornerRadius = 12;
    card.layer.borderWidth = 1;
    card.layer.borderColor = WA_WARN.CGColor;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(10, 10, tw, th)];
    l.numberOfLines = 0;
    l.font = font;
    l.textColor = WA_TEXT;
    l.text = text;
    [card addSubview:l];
    if (offerImport) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(10, 10 + th + 8, 150, 30);
        b.backgroundColor = WA_ACCENT;
        b.layer.cornerRadius = 15;
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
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
        NSString *r = _replies[i];
        CGFloat th = ceil([r boundingRectWithSize:CGSizeMake(tw, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin
                                       attributes:@{ NSFontAttributeName: font } context:nil].size.height);
        CGFloat h = 10 + th + 5 + 14 + 9;
        UIButton *card = [UIButton buttonWithType:UIButtonTypeCustom];
        card.frame = CGRectMake(kPad, y, W - 2 * kPad, h);
        card.tag = (NSInteger)i;
        card.backgroundColor = WA_CARD;
        card.layer.cornerRadius = 14;
        card.layer.borderWidth = 1;
        card.layer.borderColor = WA_STROKE.CGColor;
        [card addTarget:self action:@selector(_useReply:) forControlEvents:UIControlEventTouchUpInside];

        UILabel *txt = [[UILabel alloc] initWithFrame:CGRectMake(12, 10, tw, th)];
        txt.numberOfLines = 0;
        txt.font = font;
        txt.textColor = WA_TEXT;
        txt.text = r;
        txt.userInteractionEnabled = NO;
        [card addSubview:txt];

        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(12, 10 + th + 5, tw, 14)];
        hint.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        hint.userInteractionEnabled = NO;
        BOOL over = cap > 0 && (NSInteger)r.length > cap;
        hint.textColor = over ? WA_WARN : WA_ACCENT;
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
    [self _refreshLabels];
}

- (void)_refreshShots {
    NSInteger want = _countSeg.selectedSegmentIndex;
    _shots = (want > 0) ? [WAShots latest:want] : @[];
    WAShot *first = _shots.firstObject;
    // A captured screen is used until a newer screenshot turns up, or it gets old.
    if (_captured && (-[_capturedAt timeIntervalSinceNow] > kStaleAfter
                      || (first.date && [first.date compare:_capturedAt] == NSOrderedDescending))) {
        _captured = nil; _capturedAt = nil; _thumbID = nil; _thumb.image = nil;
    }
    if (_captured) { [self _refreshLabels]; return; }
    NSString *ident = first.asset.localIdentifier;
    if (!first) { _thumb.image = nil; _thumbID = nil; _thumbProblem = nil; }
    else if (![ident isEqualToString:_thumbID]) {
        _status = nil;                              // a new screenshot clears the previous capture error
        _thumbID = ident;
        _thumbProblem = nil;
        __weak WAPanel *weak = self;
        [WAShots thumbnailFor:first side:30 completion:^(UIImage *image) {
            WAPanel *me = weak;
            if (me && [me->_thumbID isEqualToString:ident]) {
                me->_thumb.image = image;
                me->_thumbProblem = first.loadProblem;   // kept here: the next refresh replaces `first`
                [me _refreshLabels];
            }
        }];
    }
    [self _refreshLabels];
}

- (void)_refreshLabels {
    NSInteger want = _countSeg.selectedSegmentIndex;
    WAShot *first = _shots.firstObject;
    UIColor *c1 = WA_TEXT;
    NSString *t1, *hint;
    _thumb.alpha = (want == 0) ? 0.35 : 1;
    if (want == 0) {
        t1 = @"Writing from what you typed";
        hint = @"Type what she said or what her profile shows, then pick a vibe.";
    } else if (_captured) {
        t1 = [NSString stringWithFormat:@"Captured screen · %@", WAAge(_capturedAt)];
        hint = @"Pick a vibe and tap Get replies. Typed words are used as a hint.";
    } else if (![WAShots canRead]) {
        t1 = @"Photos access needed";
        c1 = WA_WARN;
        hint = @"Open the Wingman app to allow it, or use Typed.";
    } else if (!first) {
        t1 = @"No screenshot yet";
        hint = @"Take a screenshot of the chat, or tap 📸 with screen capture on.";
    } else if (first.loadProblem.length || _thumbProblem.length) {
        t1 = @"Screenshot cannot be used";
        c1 = WA_ERROR;
        hint = first.loadProblem.length ? first.loadProblem : _thumbProblem;
    } else {
        NSString *noun = first.isScreenshot ? @"Screenshot" : @"Latest picture";
        t1 = (_shots.count > 1)
            ? [NSString stringWithFormat:@"%lu %@ · newest %@", (unsigned long)_shots.count,
               first.isScreenshot ? @"screenshots" : @"pictures", WAAge(first.date)]
            : [NSString stringWithFormat:@"%@ · %@", noun, WAAge(first.date)];
        BOOL stale = -[first.date timeIntervalSinceNow] > kStaleAfter;
        if (stale) c1 = WA_WARN;
        hint = stale ? @"That one is old. Take a new screenshot, or tap 📸."
                     : @"Pick a vibe and tap Get replies. Typed words are used as a hint.";
    }
    _line1.text = t1;
    _line1.textColor = c1;
    _line2.text = _status ?: hint;
    _line2.textColor = _status ? (_statusColor ?: WA_SUBTEXT) : WA_SUBTEXT;
}

#pragma mark - appearing

- (void)panelWillAppear {
    _shownAt = [NSDate date];
    _lengthSeg.selectedSegmentIndex = 0;                 // Short every time; Longer only when tapped
    _status = nil;
    [[WMSettings shared] reload];
    NSUserDefaults *ud = [WAStore defaults];
    if ([WAStore isExtension]) {
        [ud setBool:[_host panelHasFullAccess] forKey:@"wa.kbFullAccess"];
        [ud setDouble:[NSDate date].timeIntervalSince1970 forKey:@"wa.kbSeen"];
        static BOOL logged;
        if (!logged) {
            logged = YES;
            [WAStore log:[NSString stringWithFormat:@"keyboard opened: full access %@, photos %@, %@, %@",
                          [_host panelHasFullAccess] ? @"on" : @"off", [WAShots statusText],
                          [WAStore isShared] ? @"store shared" : @"store not shared", [WAEngine readerNote]]];
        }
    }
    [self _refreshShots];
    [self _rebuildMiddle];
    [self _styleBottom];
    [_tick invalidate];
    __weak WAPanel *weak = self;
    _tick = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) { [weak _onTick]; }];
}

- (void)_onTick {
    _ticks++;
    if (_busy) return;
    if (_ticks % 2 == 0) [self _refreshShots];          // a new screenshot shows up by itself
    else [self _refreshLabels];                         // the age counts up
}

- (void)panelDidDisappear {
    [_tick invalidate];
    _tick = nil;
    [_delRepeat invalidate];
    _delRepeat = nil;
    if (_shownAt && [WAStore isExtension]) {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSMutableArray *spans = [([ud arrayForKey:kWAVisKey] ?: @[]) mutableCopy];
        [spans addObject:@[ @(_shownAt.timeIntervalSince1970), @([NSDate date].timeIntervalSince1970) ]];
        while (spans.count > 12) [spans removeObjectAtIndex:0];
        [ud setObject:spans forKey:kWAVisKey];
    }
    _shownAt = nil;
}

// Was this keyboard on screen when that screenshot was taken? Then the bottom of the picture is the keyboard.
- (BOOL)_wasVisibleAt:(NSDate *)d {
    if (![WAStore isExtension] || !d) return NO;
    NSTimeInterval t = d.timeIntervalSince1970;
    if (_shownAt && t >= _shownAt.timeIntervalSince1970 - 0.5) return YES;
    for (NSArray *span in [[NSUserDefaults standardUserDefaults] arrayForKey:kWAVisKey]) {
        if (![span isKindOfClass:[NSArray class]] || span.count != 2) continue;
        if (t >= [span[0] doubleValue] - 0.5 && t <= [span[1] doubleValue] + 0.5) return YES;
    }
    return NO;
}

- (CGFloat)_keyboardShareOfScreen {
    CGFloat screenH = MAX([UIScreen mainScreen].bounds.size.height, [UIScreen mainScreen].bounds.size.width);
    if (screenH < 400) return 0;
    CGFloat below = screenH >= 800 ? 84 : 0;             // the system's own row under a keyboard on Face ID phones
    return MIN(0.6, (self.bounds.size.height + below) / screenH);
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
    if ([WAStore importSettingsFromClipboard]) [self _say:@"Settings imported." color:WA_OK];
    else [self _say:@"Nothing to import: tap Copy settings to the keyboard in the Wingman app first." color:WA_ERROR];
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
        [self _say:@"Allow Full Access is off: see the note below." color:WA_ERROR];
        return;
    }
    WMSettings *s = [WMSettings shared];
    [s reload];
    if ([s keyForProvider:s.provider].length == 0) {
        [self _showVibes];
        [self _say:@"No API key yet: see the note below." color:WA_ERROR];
        return;
    }
    NSInteger want = _countSeg.selectedSegmentIndex;
    NSString *draft = [self _draft];
    if (want == 0) {
        if (!draft.length) {
            [self _say:@"Type a few words in the box first: what she wrote, or what her profile shows." color:WA_ERROR];
            return;
        }
        [self _runWithFrames:@[] draft:draft];
        return;
    }
    [self _refreshShots];
    if (_captured) { [self _runWithFrames:@[ _captured ] draft:draft]; return; }
    if (![WAShots canRead]) { [self _say:@"Photos access is needed: open the Wingman app, or use Typed." color:WA_ERROR]; return; }
    if (!_shots.count) { [self _say:@"No screenshot found. Take one of the chat first." color:WA_ERROR]; return; }

    _busy = YES;
    [self _styleBottom];
    [self _say:@"Opening the screenshot…" color:WA_SUBTEXT];
    CGFloat share = [self _keyboardShareOfScreen];
    [WAShots loadImagesFor:_shots completion:^(NSArray<WAShot *> *loaded) {
        NSMutableArray<UIImage *> *frames = [NSMutableArray array];
        NSInteger cut = 0;
        for (WAShot *shot in loaded) {
            UIImage *img = shot.image;
            shot.image = nil;
            if (!img) continue;
            if (share > 0 && [self _wasVisibleAt:shot.date]) { img = [WAShots image:img withoutBottom:share]; cut++; }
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
                 color:WA_ERROR];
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

#pragma mark - the camera button

// Asks Wingman's screen broadcast for the screen as it is now. The frame comes back as a file in the App Group
// within a moment; with no broadcast running nothing comes, and the way to start one is said instead.
- (void)_captureTapped {
    if (_busy || _capturing) return;
    if (![_host panelHasFullAccess]) { [self _say:@"Allow Full Access is off: see the note below." color:WA_ERROR]; return; }
    NSURL *file = WACaptureFile();
    if (!file) {
        [self _say:@"This copy was signed without shared storage, so 📸 cannot work. Take a screenshot instead." color:WA_ERROR];
        return;
    }
    [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
    _capturing = YES;
    _cam.alpha = 0.5;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(WA_CAPTURE_REQUEST), NULL, NULL, true);
    [self _say:@"Capturing the screen…" color:WA_SUBTEXT];
    [self _awaitCapture:file tries:0];
}

- (void)_awaitCapture:(NSURL *)file tries:(NSInteger)tries {
    __weak WAPanel *weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        WAPanel *me = weak;
        if (!me) return;
        NSData *d = [NSData dataWithContentsOfURL:file];
        UIImage *img = d.length ? [UIImage imageWithData:d] : nil;
        if (!img && tries < 16) { [me _awaitCapture:file tries:tries + 1]; return; }     // about two seconds
        [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
        me->_capturing = NO;
        me->_cam.alpha = 1;
        if (!img) {
            [me _say:(WACaptureRunning() ? @"The capture did not arrive. Tap 📸 once more."
                                         : @"Screen capture is off. Start it in the Wingman app, or take a screenshot (Back Tap does it).")
               color:WA_ERROR];
            return;
        }
        CGFloat share = [WAStore isExtension] ? [me _keyboardShareOfScreen] : 0;
        if (share > 0) img = [WAShots image:img withoutBottom:share];           // this keyboard is in the picture
        NSString *problem = [WAShots validationProblemForImage:img];
        if (problem) { [me _say:problem color:WA_ERROR]; return; }
        me->_captured = img;
        me->_capturedAt = [NSDate date];
        me->_thumbID = nil;
        CGSize ts = CGSizeMake(60, 92);
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
        f.scale = 1; f.opaque = YES;
        me->_thumb.image = [[[UIGraphicsImageRenderer alloc] initWithSize:ts format:f]
                            imageWithActions:^(UIGraphicsImageRendererContext *c) {
            CGFloat k = MAX(ts.width / img.size.width, ts.height / img.size.height);
            [img drawInRect:CGRectMake(0, 0, img.size.width * k, img.size.height * k)];
        }];
        [WAStore log:@"screen captured through the broadcast"];
        me->_status = nil;
        [me _refreshLabels];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    });
}

- (void)_runWithFrames:(NSArray<UIImage *> *)frames draft:(NSString *)draft {
    _busy = YES;
    _draftUsed = draft.length ? draft : nil;
    [self _styleBottom];
    [WMApps wa_setDating:(_kindSeg.selectedSegmentIndex == 0)];
    WMReplyLength length = (_lengthSeg.selectedSegmentIndex == 1) ? WMReplyLengthLong : WMReplyLengthShort;
    __weak WAPanel *weak = self;
    [WAEngine repliesForFrames:frames mode:_mode length:length context:draft photoStyle:_photoStyle
                      progress:^(NSString *status) { [weak _say:status color:WA_SUBTEXT]; }
                    completion:^(NSArray<NSString *> *replies, NSString *error) {
        WAPanel *me = weak;
        if (!me) return;
        me->_busy = NO;
        if (error.length || replies.count == 0) {
            [me _say:(error.length ? error : @"No replies came back. Try again.") color:WA_ERROR];
            [me _styleBottom];
            return;
        }
        [me showReplies:replies];
        [me _say:([WMPrompts isTalkingPointsMode:me->_mode] ? @"Tap a card to type it." : @"Tap a reply to type it.")
           color:WA_SUBTEXT];
    }];
}

- (void)showReplies:(NSArray<NSString *> *)replies {
    _replies = [replies copy];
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
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _say:@"Typed into the box. Tap another to swap it." color:WA_OK];
}

@end
