/*  WAKeys.m — the Wingman keyboard's letters: tap or swipe to type, a suggestion bar, and at its right the button
    that takes the screen and opens the vibes.

    Look        the OLED Keyboard tweak's: pure black, gold (#F2CE85) letters that glow, faint gold rims that glow.
                Every key is drawn once into one picture per page and case (Core Graphics, the tweak's own shadow
                settings), so typing only moves a highlight and the swipe trail.
    Typing      a letter types when the finger lifts, or as soon as the next finger comes down (fast thumbs).
                Shift (twice quickly: caps lock), 123 and #+= pages, delete that repeats and then takes whole
                words, two spaces for ". ", the space bar dragged sideways moves the cursor, capitals at the start
                of a sentence (as the text box asks), the return key named as the text box names it.
    Swipe       a finger that leaves its key by more than half a key draws a glowing trail; when it lifts, the
                word is read from the path (wa_lex.c) and typed with a space before it. The bar offers the next
                two readings; delete straight after takes the whole word, as on iOS.
    Suggestions while a word is typed: corrections and completions from the same list. When a typed word is
                not a word and one fix clearly stands out, the bar shows it in the middle and space puts it in;
                delete straight after brings back what you typed (and the keyboard learns that word). With the
                cursor inside a word they are for all of it and take its place, and space corrects nothing.
    The button  with Wingman's screen broadcast running: the screen is taken, the letters cut off, the vibes
                open with it. Without one: the vibes open and use your newest screenshot. A gold dot on the button
                shows the broadcast is running.                                                         */

#import "WAShared.h"
#include <math.h>

// sizes, in points: 273 tall on a phone held upright (the iPhone 18 Pro Max: keys 38 x 45)
static CGFloat const kBarH = 46, kKeyH = 45, kGapX = 6, kGapY = 11, kSide = 3, kBottom = 8, kRadius = 8;
static CGFloat const kSideBarH = 38, kSideKeyH = 34, kSideGapY = 6, kSideBottom = 4;      // held on its side
static CGFloat const kIconW = 52;

typedef NS_ENUM(NSInteger, WAKind) { WAKindChar, WAKindShift, WAKindDelete, WAKindPage, WAKindSpace, WAKindReturn, WAKindGlobe };
typedef NS_ENUM(NSInteger, WAPage) { WAPageLetters, WAPageNumbers, WAPageSymbols };
typedef NS_ENUM(NSInteger, WABarDo) { WABarNothing, WABarKeep, WABarUse, WABarSwap, WABarUndo };

@interface WACap : NSObject
@property (nonatomic) WAKind kind;
@property (nonatomic) CGRect frame;
@property (nonatomic, copy) NSString *text;       // what a character key types (letters in lower case)
@property (nonatomic, copy) NSString *label;      // page keys: 123, ABC, #+=
@property (nonatomic) WAPage target;              // page keys: the page they open
@end
@implementation WACap
@end

@interface WAFinger : NSObject
@property (nonatomic, strong) WACap *cap;         // the key it came down on; nil on the bar
@property (nonatomic) NSInteger slot;             // the bar slot it came down on, or -1
@property (nonatomic) CGPoint start;
@property (nonatomic) BOOL swiping, typed, moving;   // typed: already typed (the next finger came down first)
@property (nonatomic) CGFloat cursorFrom;         // the space bar as a trackpad: where the cursor last moved
@property (nonatomic, strong) NSMutableData *path;   // the finger's path, x,y floats
@property (nonatomic, strong) CALayer *press;
@end
@implementation WAFinger
@end

static WACap *WACapMake(WAKind kind, CGRect frame, NSString *text) {
    WACap *c = [WACap new];
    c.kind = kind;
    c.frame = frame;
    c.text = text;
    return c;
}

static WACap *WACapPage(NSString *label, WAPage target) {
    WACap *c = WACapMake(WAKindPage, CGRectZero, nil);
    c.label = label;
    c.target = target;
    return c;
}

static NSUInteger WACount(NSString *s) {          // characters as delete counts them
    __block NSUInteger n = 0;
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *sub, NSRange r, NSRange er, BOOL *stop) { n++; }];
    return n;
}

static NSCharacterSet *WAWordChars(void) {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *m = [NSMutableCharacterSet letterCharacterSet];
        [m addCharactersInString:@"'\u2019-"];
        set = [m copy];
    });
    return set;
}

// The word the cursor is at the end of ("" after a space).
static NSString *WAWordBefore(NSString *b) {
    if (!b.length) return @"";
    NSCharacterSet *w = WAWordChars();
    NSInteger i = (NSInteger)b.length;
    while (i > 0 && [w characterIsMember:[b characterAtIndex:i - 1]]) i--;
    NSString *word = [b substringFromIndex:i];
    while (word.length && [@"'\u2019-" containsString:[word substringToIndex:1]]) word = [word substringFromIndex:1];
    return word;
}

// The rest of that word, when the cursor is inside it.
static NSString *WAWordAfter(NSString *a) {
    NSCharacterSet *w = WAWordChars();
    NSUInteger n = 0;
    while (n < a.length && [w characterIsMember:[a characterAtIndex:n]]) n++;
    while (n > 0 && [@"'\u2019-" containsString:[a substringWithRange:NSMakeRange(n - 1, 1)]]) n--;
    return n ? [a substringToIndex:n] : @"";
}

static NSString *WAQuoted(NSString *w) { return [NSString stringWithFormat:@"\u201C%@\u201D", w]; }

// ── made-up swipes for the self-test: aimed near each letter, corners cut a little, uneven speed, a slight shake
// (the same as stock/tools/make_swipes.py, which tuned the decoder) ──
static double WARand(uint32_t *s) { *s = *s * 1664525u + 1013904223u; return ((*s >> 8) & 0xFFFFFF) / 16777216.0; }
static double WAGauss(uint32_t *s) {
    double u1 = MAX(1e-9, WARand(s)), u2 = WARand(s);
    return sqrt(-2 * log(u1)) * cos(2 * M_PI * u2);
}

static NSMutableData *WAMadeUpSwipe(NSString *word, WAKeyGeom g, uint32_t seed, double noise) {
    uint32_t s = seed * 2654435761u + 12345u;
    char ks[40];
    int n = 0;
    for (NSUInteger i = 0; i < word.length && n < 39; i++) {
        unichar c = [word.lowercaseString characterAtIndex:i];
        if (c < 'a' || c > 'z') continue;
        if (n && ks[n - 1] == (char)c) continue;
        ks[n++] = (char)c;
    }
    NSMutableData *out = [NSMutableData data];
    if (n < 2) return out;
    double ax[40], ay[40], px[40], py[40];
    for (int i = 0; i < n; i++) {
        double edge = (i == 0 || i == n - 1) ? 1.3 : 1.0;
        ax[i] = g.x[ks[i] - 'a'] + WAGauss(&s) * noise * g.pitchX * edge;
        ay[i] = g.y[ks[i] - 'a'] + WAGauss(&s) * noise * g.pitchY * 0.8;
    }
    px[0] = ax[0]; py[0] = ay[0];
    for (int i = 1; i < n - 1; i++) {
        double mx = (ax[i - 1] + ax[i + 1]) / 2, my = (ay[i - 1] + ay[i + 1]) / 2;
        double d = hypot(mx - ax[i], my - ay[i]);
        if (d < 1e-6) d = 1;
        double move = MIN(d * WARand(&s) * 0.25, WARand(&s) * 0.35 * g.pitchX);
        px[i] = ax[i] + (mx - ax[i]) / d * move;
        py[i] = ay[i] + (my - ay[i]) / d * move;
    }
    px[n - 1] = ax[n - 1]; py[n - 1] = ay[n - 1];
    for (int i = 0; i < n - 1; i++) {                   // Catmull-Rom through the aimed points
        int i0 = MAX(0, i - 1), i3 = MIN(n - 1, i + 2);
        for (int k = 0; k < 20; k++) {
            double t = k / 20.0, t2 = t * t, t3 = t2 * t;
            double x = 0.5 * (2 * px[i] + (-px[i0] + px[i + 1]) * t + (2 * px[i0] - 5 * px[i] + 4 * px[i + 1] - px[i3]) * t2
                              + (-px[i0] + 3 * px[i] - 3 * px[i + 1] + px[i3]) * t3);
            double y = 0.5 * (2 * py[i] + (-py[i0] + py[i + 1]) * t + (2 * py[i0] - 5 * py[i] + 4 * py[i + 1] - py[i3]) * t2
                              + (-py[i0] + 3 * py[i] - 3 * py[i + 1] + py[i3]) * t3);
            if (out.length && WARand(&s) < 0.35) continue;
            float xy[2] = { (float)(x + WAGauss(&s) * 1.2), (float)(y + WAGauss(&s) * 1.2) };
            [out appendBytes:xy length:sizeof(xy)];
        }
    }
    float last[2] = { (float)px[n - 1], (float)py[n - 1] };
    [out appendBytes:last length:sizeof(last)];
    return out;
}

// ── drawing ──

static void WADrawText(NSString *t, UIFont *font, CGRect r, CGFloat dy, UIColor *color) {
    if (!t.length) return;
    NSDictionary *a = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: color };
    CGSize s = [t sizeWithAttributes:a];
    [t drawAtPoint:CGPointMake(CGRectGetMidX(r) - s.width / 2, CGRectGetMidY(r) - s.height / 2 + dy) withAttributes:a];
}

static void WADrawSymbol(NSString *name, CGFloat size, CGRect r, UIColor *color) {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:size weight:UIImageSymbolWeightRegular];
    UIImage *img = [[UIImage systemImageNamed:name withConfiguration:cfg] imageWithTintColor:color
                                                                               renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (!img) return;
    CGSize s = img.size;
    [img drawInRect:CGRectMake(CGRectGetMidX(r) - s.width / 2, CGRectGetMidY(r) - s.height / 2, s.width, s.height)];
}

static UIBezierPath *WAStar(CGFloat cx, CGFloat cy, CGFloat r, CGFloat inner) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    for (int i = 0; i < 8; i++) {
        CGFloat a = -M_PI_2 + i * M_PI_4, rr = (i % 2) ? r * inner : r;
        CGPoint pt = CGPointMake(cx + rr * cos(a), cy + rr * sin(a));
        if (i == 0) [p moveToPoint:pt];
        else [p addLineToPoint:pt];
    }
    [p closePath];
    return p;
}

static UIBezierPath *WATrailPath(const float *p, NSInteger a, NSInteger b) {
    UIBezierPath *path = [UIBezierPath bezierPath];
    if (b <= a) return path;
    [path moveToPoint:CGPointMake(p[2 * a], p[2 * a + 1])];
    for (NSInteger i = a + 1; i < b; i++)
        [path addQuadCurveToPoint:CGPointMake((p[2 * i] + p[2 * i + 2]) / 2, (p[2 * i + 1] + p[2 * i + 3]) / 2)
                     controlPoint:CGPointMake(p[2 * i], p[2 * i + 1])];
    [path addLineToPoint:CGPointMake(p[2 * b], p[2 * b + 1])];
    return path;
}

static UIGraphicsImageRendererFormat *WAFormat(BOOL opaque) {
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.opaque = opaque;
    f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;      // 4 bytes a pixel, not 8
    return f;
}

// The button at the top right of the letters, also over the vibes: a camera in a ring, with a spark for the vibes.
UIImage *WACaptureIconImage(void) {
    static UIImage *icon;
    if (icon) return icon;
    CGSize size = CGSizeMake(48, 46);
    UIGraphicsImageRendererFormat *f = WAFormat(NO);
    CGFloat scale = f.scale;
    UIColor *gold = WA_GOLD;
    icon = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGFloat cx = size.width / 2, cy = size.height / 2;
        CGContextSetShadowWithColor(c, CGSizeZero, 3.5 * scale, [gold colorWithAlphaComponent:0.9].CGColor);
        UIColor *ink = [gold colorWithAlphaComponent:0.95];
        [ink setStroke];
        [ink setFill];
        UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - 17, cy - 17, 34, 34)];
        ring.lineWidth = 1.3;
        [ring stroke];
        CGFloat s = 1.05, bx = cx - 1, by = cy + 0.8;            // a camera: body, the bump on top, the lens
        UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(bx - 8.5 * s, by - 4.5 * s, 17 * s, 12 * s)
                                                        cornerRadius:3 * s];
        body.lineWidth = 1.5;
        [body stroke];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(bx - 5 * s, by - 7.2 * s, 6.5 * s, 3 * s) cornerRadius:1.2 * s] fill];
        UIBezierPath *lens = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(bx - 3.6 * s, by + 1.5 * s - 3.6 * s, 7.2 * s, 7.2 * s)];
        lens.lineWidth = 1.5;
        [lens stroke];
        [[UIColor colorWithRed:1 green:240 / 255.0 blue:200 / 255.0 alpha:1] setFill];     // and a spark: the vibes
        [WAStar(cx + 8.2, cy - 8.6, 4.6, 0.26) fill];
    }];
    return icon;
}

@implementation WAKeys {
    __weak WAKeyboard *_kb;
    __weak id<WAKeyboardHost> _host;
    NSArray<WACap *> *_caps;
    WAPage _page;
    NSInteger _shift;                    // 0 off, 1 the next letter, 2 caps lock
    BOOL _shiftByHand;                   // set by a tap on shift: the sentence rules wait for the next key
    NSTimeInterval _shiftTapAt, _spaceAt;
    BOOL _typedOnPage;                   // something was typed on the 123 or #+= page
    UIKeyboardType _type;
    UIReturnKeyType _ret;
    BOOL _globe;
    CGSize _builtFor;
    CGFloat _barH;
    WAKeyGeom _geom;
    CALayer *_board;
    NSMutableDictionary<NSString *, UIImage *> *_boards;
    NSMutableArray<NSString *> *_boardOrder;
    UILabel *_slot[3];
    CALayer *_sep[3];
    NSArray<NSString *> *_barWords;      // what a tap on each slot puts in
    WABarDo _barDo[3];
    UIButton *_icon;
    CALayer *_dot;
    NSMapTable<UITouch *, WAFinger *> *_fingers;
    __weak WAFinger *_waiting;           // a letter that types when its finger lifts
    NSString *_swiped;                   // the word the last swipe typed, while the cursor is right after it
    NSArray<NSString *> *_alts;
    BOOL _spaceFirst;                    // after a swipe: a letter typed next starts a new word
    BOOL _autoSpace;                     // the space before the cursor came with a suggestion
    NSString *_fixFrom, *_fixTo;         // the last autocorrection, while it can be taken back
    BOOL _undoOffer;
    NSString *_correction;               // what space turns the word being typed into; nil = leave it
    BOOL _refreshQueued;
    NSTimer *_repeat;
    NSInteger _repeats;
    CALayer *_trail;
    CAShapeLayer *_glowLine, *_head, *_headCore;
    NSArray<CAShapeLayer *> *_bands;
    UIView *_pop;
    UIImageView *_popImage;
    UILabel *_popLabel;
    __weak WAFinger *_popOwner;
    UIImpactFeedbackGenerator *_haptic;
    NSTimer *_live;
    NSDictionary<NSString *, NSString *> *_replacements;
    BOOL _lexiconAsked;
}

+ (CGFloat)heightForWidth:(CGFloat)width {
    if (width > 500) return kSideBarH + 4 + 4 * kSideKeyH + 3 * kSideGapY + kSideBottom;
    return kBarH + 6 + 4 * kKeyH + 3 * kGapY + kBottom;                     // 273
}

- (instancetype)initWithKeyboard:(WAKeyboard *)keyboard host:(id<WAKeyboardHost>)host {
    self = [super initWithFrame:CGRectMake(0, 0, 390, 273)];
    if (!self) return nil;
    _kb = keyboard;
    _host = host;
    self.backgroundColor = UIColor.blackColor;
    self.multipleTouchEnabled = YES;
    _fingers = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality
                                     valueOptions:NSPointerFunctionsStrongMemory];
    _boards = [NSMutableDictionary dictionary];
    _boardOrder = [NSMutableArray array];
    _type = UIKeyboardTypeDefault;
    _ret = UIReturnKeyDefault;
    _barH = kBarH;
    _barWords = @[ @"", @"", @"" ];
    _replacements = @{};

    _board = [CALayer layer];
    _board.contentsGravity = kCAGravityResize;
    [self.layer addSublayer:_board];

    UIColor *gold = WA_GOLD;
    for (int i = 0; i < 3; i++) {
        UILabel *l = [UILabel new];
        l.textAlignment = NSTextAlignmentCenter;
        l.textColor = gold;
        l.font = [UIFont systemFontOfSize:17];
        l.adjustsFontSizeToFitWidth = YES;
        l.minimumScaleFactor = 0.6;
        l.lineBreakMode = NSLineBreakByTruncatingMiddle;
        l.layer.shadowColor = gold.CGColor;              // the tweak's glowing prediction words
        l.layer.shadowRadius = 3.5;
        l.layer.shadowOpacity = 0.85;
        l.layer.shadowOffset = CGSizeZero;
        l.userInteractionEnabled = NO;
        [self addSubview:l];
        _slot[i] = l;
        CALayer *sep = [CALayer layer];
        sep.backgroundColor = [gold colorWithAlphaComponent:0.22].CGColor;
        [self.layer addSublayer:sep];
        _sep[i] = sep;
    }

    _icon = [UIButton buttonWithType:UIButtonTypeCustom];
    [_icon setImage:WACaptureIconImage() forState:UIControlStateNormal];
    _icon.accessibilityLabel = @"Capture the screen and open the vibes";
    [_icon addTarget:self action:@selector(_iconTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_icon];
    _dot = [CALayer layer];
    _dot.backgroundColor = gold.CGColor;
    _dot.cornerRadius = 3.5;
    _dot.shadowColor = gold.CGColor;
    _dot.shadowRadius = 3;
    _dot.shadowOpacity = 0.9;
    _dot.shadowOffset = CGSizeZero;
    _dot.hidden = YES;
    [_icon.layer addSublayer:_dot];

    [self _makeTrail];
    _pop = [UIView new];
    _pop.userInteractionEnabled = NO;
    _pop.hidden = YES;
    _popImage = [UIImageView new];
    [_pop addSubview:_popImage];
    _popLabel = [UILabel new];
    _popLabel.textAlignment = NSTextAlignmentCenter;
    _popLabel.textColor = gold;
    _popLabel.font = [UIFont systemFontOfSize:34];
    _popLabel.layer.shadowColor = gold.CGColor;
    _popLabel.layer.shadowRadius = 4;
    _popLabel.layer.shadowOpacity = 0.9;
    _popLabel.layer.shadowOffset = CGSizeZero;
    [_pop addSubview:_popLabel];
    [self addSubview:_pop];

    _haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    return self;
}

- (WAKeyGeom)geometry { return _geom; }
- (NSArray<NSString *> *)barWords { return _barWords; }

#pragma mark - the keys

- (void)_buildCaps {
    CGFloat W = self.bounds.size.width;
    BOOL side = W > 500;
    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat left = MAX(kSide, safe.left), right = MAX(kSide, safe.right), avail = W - left - right;
    CGFloat keyH = side ? kSideKeyH : kKeyH, gy = side ? kSideGapY : kGapY;
    _barH = side ? kSideBarH : kBarH;
    CGFloat top = _barH + (side ? 4 : 6);
    CGFloat kw = floor((avail - 9 * kGapX) / 10 * 2) / 2;
    CGFloat fnW = round(kw * 1.316), pageW = round(kw * 2.42);

    // where the letters are, whichever page shows: the swipe decoder and the corrections need them
    NSArray<NSString *> *letterRows = @[ @"qwertyuiop", @"asdfghjkl", @"zxcvbnm" ];
    for (NSUInteger r = 0; r < 3; r++) {
        NSString *row = letterRows[r];
        CGFloat total = row.length * kw + (row.length - 1) * kGapX, x = left + (avail - total) / 2 + kw / 2;
        for (NSUInteger i = 0; i < row.length; i++, x += kw + kGapX) {
            unichar c = [row characterAtIndex:i];
            _geom.x[c - 'a'] = (float)x;
            _geom.y[c - 'a'] = (float)(top + r * (keyH + gy) + keyH / 2);
        }
    }
    _geom.pitchX = (float)(kw + kGapX);
    _geom.pitchY = (float)(keyH + gy);

    NSArray<NSString *> *rows;
    if (_page == WAPageLetters)
        rows = @[ @"q w e r t y u i o p", @"a s d f g h j k l", @"z x c v b n m" ];
    else if (_page == WAPageNumbers)
        rows = @[ @"1 2 3 4 5 6 7 8 9 0", @"- / : ; ( ) \u20B9 & @ \"", @". , ? ! '" ];
    else
        rows = @[ @"[ ] { } # % ^ * + =", @"_ \\ | ~ < > $ \u20AC \u00A3 \u2022", @". , ? ! '" ];
    NSMutableArray<WACap *> *caps = [NSMutableArray array];
    for (NSUInteger r = 0; r < 2; r++) {
        NSArray<NSString *> *row = [rows[r] componentsSeparatedByString:@" "];
        CGFloat total = row.count * kw + (row.count - 1) * kGapX, x = left + (avail - total) / 2, y = top + r * (keyH + gy);
        for (NSString *t in row) {
            [caps addObject:WACapMake(WAKindChar, CGRectMake(x, y, kw, keyH), t)];
            x += kw + kGapX;
        }
    }
    CGFloat y3 = top + 2 * (keyH + gy);
    if (_page == WAPageLetters) [caps addObject:WACapMake(WAKindShift, CGRectMake(left, y3, fnW, keyH), nil)];
    else {
        WACap *p = (_page == WAPageNumbers) ? WACapPage(@"#+=", WAPageSymbols) : WACapPage(@"123", WAPageNumbers);
        p.frame = CGRectMake(left, y3, fnW, keyH);
        [caps addObject:p];
    }
    NSArray<NSString *> *row3 = [rows[2] componentsSeparatedByString:@" "];
    if (_page == WAPageLetters) {
        CGFloat total = row3.count * kw + (row3.count - 1) * kGapX, x = left + (avail - total) / 2;
        for (NSString *t in row3) {
            [caps addObject:WACapMake(WAKindChar, CGRectMake(x, y3, kw, keyH), t)];
            x += kw + kGapX;
        }
    } else {
        CGFloat x0 = left + fnW + 2 * kGapX, x1 = W - right - fnW - 2 * kGapX;
        CGFloat w = (x1 - x0 - (row3.count - 1) * kGapX) / row3.count, x = x0;
        for (NSString *t in row3) {
            [caps addObject:WACapMake(WAKindChar, CGRectMake(x, y3, w, keyH), t)];
            x += w + kGapX;
        }
    }
    [caps addObject:WACapMake(WAKindDelete, CGRectMake(W - right - fnW, y3, fnW, keyH), nil)];

    CGFloat y4 = top + 3 * (keyH + gy), x = left;
    WACap *page = (_page == WAPageLetters) ? WACapPage(@"123", WAPageNumbers) : WACapPage(@"ABC", WAPageLetters);
    if (_globe) {
        CGFloat half = floor((pageW - kGapX) / 2);
        page.frame = CGRectMake(x, y4, half, keyH);
        [caps addObject:page];
        x += half + kGapX;
        [caps addObject:WACapMake(WAKindGlobe, CGRectMake(x, y4, half, keyH), nil)];
        x += half + kGapX;
    } else {
        page.frame = CGRectMake(x, y4, pageW, keyH);
        [caps addObject:page];
        x += pageW + kGapX;
    }
    NSArray<NSString *> *extra = @[];
    if (_page == WAPageLetters) {
        if (_type == UIKeyboardTypeEmailAddress) extra = @[ @"@", @"." ];
        else if (_type == UIKeyboardTypeURL || _type == UIKeyboardTypeWebSearch) extra = @[ @"/", @"." ];
        else if (_type == UIKeyboardTypeTwitter) extra = @[ @"@", @"#" ];
    }
    CGFloat retX = W - right - pageW;
    CGFloat spaceW = retX - kGapX - x - extra.count * (kw + kGapX);
    [caps addObject:WACapMake(WAKindSpace, CGRectMake(x, y4, spaceW, keyH), @" ")];
    x += spaceW + kGapX;
    for (NSString *t in extra) {
        [caps addObject:WACapMake(WAKindChar, CGRectMake(x, y4, kw, keyH), t)];
        x += kw + kGapX;
    }
    [caps addObject:WACapMake(WAKindReturn, CGRectMake(retX, y4, pageW, keyH), @"\n")];
    _caps = caps;
}

- (NSString *)_returnLabel {
    switch (_ret) {
        case UIReturnKeyGo: return @"go";
        case UIReturnKeyGoogle: case UIReturnKeySearch: case UIReturnKeyYahoo: return @"search";
        case UIReturnKeyJoin: return @"join";
        case UIReturnKeyNext: return @"next";
        case UIReturnKeyRoute: return @"route";
        case UIReturnKeySend: return @"send";
        case UIReturnKeyDone: return @"done";
        case UIReturnKeyEmergencyCall: return @"emergency";
        case UIReturnKeyContinue: return @"continue";
        default: return @"return";
    }
}

// Every key of this page, drawn as the OLED Keyboard tweak draws its keys: rims of 1 point at 45% gold with a
// glow (blur 3, 90%), letters with a glow (blur 4, 95%).
- (UIImage *)_renderBoard {
    CGSize size = _builtFor;
    if (size.width < 100 || size.height < 100) return nil;
    UIGraphicsImageRendererFormat *f = WAFormat(YES);
    CGFloat scale = f.scale;
    UIColor *gold = WA_GOLD;
    NSArray<WACap *> *caps = _caps;
    BOOL upper = (_page == WAPageLetters && _shift > 0);
    NSInteger shift = _shift;
    NSString *ret = [self _returnLabel];
    CGFloat letterSize = size.width > 500 ? 21 : 25;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        [UIColor.blackColor setFill];
        [ctx fillRect:CGRectMake(0, 0, size.width, size.height)];
        CGContextSaveGState(c);
        CGContextSetShadowWithColor(c, CGSizeZero, 3.0 * scale, [gold colorWithAlphaComponent:0.9].CGColor);
        [[gold colorWithAlphaComponent:0.45] setStroke];
        for (WACap *k in caps) {
            UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(k.frame, 0.5, 0.5) cornerRadius:kRadius];
            p.lineWidth = 1;
            [p stroke];
        }
        CGContextRestoreGState(c);
        CGContextSaveGState(c);
        CGContextSetShadowWithColor(c, CGSizeZero, 4.0 * scale, [gold colorWithAlphaComponent:0.95].CGColor);
        UIFont *small = [UIFont systemFontOfSize:16.5];
        for (WACap *k in caps) {
            CGRect r = k.frame;
            switch (k.kind) {
                case WAKindChar: {
                    BOOL letter = [[NSCharacterSet lowercaseLetterCharacterSet] characterIsMember:[k.text characterAtIndex:0]];
                    NSString *t = upper ? k.text.uppercaseString : k.text;
                    WADrawText(t, [UIFont systemFontOfSize:(letter ? letterSize : letterSize - 3)], r, letter ? -1.5 : -1, gold);
                    break;
                }
                case WAKindShift:
                    WADrawSymbol(shift == 2 ? @"capslock.fill" : shift == 1 ? @"shift.fill" : @"shift", 19, r, gold);
                    break;
                case WAKindDelete: WADrawSymbol(@"delete.left", 19, r, gold); break;
                case WAKindGlobe: WADrawSymbol(@"globe", 18, r, gold); break;
                case WAKindPage: WADrawText(k.label, small, r, -0.5, gold); break;
                case WAKindSpace: WADrawText(@"space", small, r, -0.5, gold); break;
                case WAKindReturn: WADrawText(ret, small, r, -0.5, gold); break;
            }
        }
        CGContextRestoreGState(c);
    }];
}

// The picture for the page and case now; the last two are kept, so shift on and off swap at once.
- (void)_showBoard {
    if (_builtFor.width < 100) return;
    NSString *key = [NSString stringWithFormat:@"%ld/%ld/%ld/%ld/%d/%.0fx%.0f", (long)_page,
                     (long)(_page == WAPageLetters ? _shift : 0), (long)_ret, (long)_type, _globe ? 1 : 0,
                     _builtFor.width, _builtFor.height];
    UIImage *img = _boards[key];
    if (!img) {
        img = [self _renderBoard];
        if (!img) return;
        _boards[key] = img;
    }
    [_boardOrder removeObject:key];
    [_boardOrder addObject:key];
    while (_boardOrder.count > 2) {
        [_boards removeObjectForKey:_boardOrder.firstObject];
        [_boardOrder removeObjectAtIndex:0];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _board.contents = (__bridge id)img.CGImage;
    _board.contentsScale = img.scale;
    [CATransaction commit];
}

- (UIImage *)_balloon:(CGSize)size {
    UIGraphicsImageRendererFormat *f = WAFormat(NO);
    CGFloat scale = f.scale;
    UIColor *gold = WA_GOLD;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(0, 0, size.width, size.height), 4, 4)
                                                     cornerRadius:10];
        [UIColor.blackColor setFill];
        [p fill];
        CGContextSetShadowWithColor(ctx.CGContext, CGSizeZero, 3.0 * scale, [gold colorWithAlphaComponent:0.9].CGColor);
        [[gold colorWithAlphaComponent:0.6] setStroke];
        p.lineWidth = 1;
        [p stroke];
    }];
}

#pragma mark - layout

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    if (size.width < 100 || size.height < 100) return;
    if (!CGSizeEqualToSize(size, _builtFor)) {
        _builtFor = size;
        [_boards removeAllObjects];
        [_boardOrder removeAllObjects];
        [self _buildCaps];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _board.frame = self.bounds;
    _trail.frame = self.bounds;
    CGFloat W = size.width, barW = W - kIconW;
    for (int i = 0; i < 3; i++) {
        _slot[i].frame = CGRectMake(barW / 3 * i + 4, 0, barW / 3 - 8, _barH);
        _sep[i].frame = (i < 2) ? CGRectMake(barW / 3 * (i + 1), _barH * 0.28, 0.6, _barH * 0.44)
                                : CGRectMake(barW, _barH * 0.24, 0.6, _barH * 0.52);
    }
    _icon.frame = CGRectMake(W - kIconW, 0, kIconW, _barH);
    _dot.frame = CGRectMake(kIconW / 2 + 9.5, _barH / 2 + 9.5, 7, 7);
    [CATransaction commit];
    [self _showBoard];
}

#pragma mark - appearing

- (void)keysWillAppear {
    _swiped = nil; _alts = nil; _spaceFirst = NO; _autoSpace = NO;
    _fixFrom = nil; _fixTo = nil; _undoOffer = NO; _correction = nil;
    _shiftByHand = NO;
    if (_shift != 2) _shift = 0;
    _type = (UIKeyboardType)-1;                  // read the text box afresh: its kind decides the first page
    [self _readTraits];
    [self _updateShift];
    [self setNeedsLayout];
    [self layoutIfNeeded];
    [self _showBoard];
    [self _refreshBar];
    [self _askLexicon];
    _dot.hidden = !WACaptureRunning();
    [_live invalidate];
    __weak WAKeys *weak = self;
    _live = [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(NSTimer *t) { [weak _liveTick]; }];
}

- (void)keysDidDisappear {
    [_live invalidate];
    _live = nil;
    [self _stopRepeat];
    for (WAFinger *f in _fingers.objectEnumerator) [f.press removeFromSuperlayer];
    [_fingers removeAllObjects];
    [self _hidePopup];
    _trail.hidden = YES;
    [_boards removeAllObjects];                  // the memory goes to the vibes while they show
    [_boardOrder removeAllObjects];
}

- (void)_liveTick { _dot.hidden = !WACaptureRunning(); }

- (void)textDidChange {
    [self _readTraits];
    if (!_fingers.count) [self _updateShift];
    [self _refreshBarSoon];
}

- (void)_readTraits {
    id<UITextInputTraits> tr = [_host keyboardTraits];
    UIKeyboardType k = [tr respondsToSelector:@selector(keyboardType)] ? tr.keyboardType : UIKeyboardTypeDefault;
    UIReturnKeyType r = [tr respondsToSelector:@selector(returnKeyType)] ? tr.returnKeyType : UIReturnKeyDefault;
    BOOL g = [_host keyboardNeedsGlobe];
    BOOL rebuild = (k != _type || g != _globe), redraw = rebuild || r != _ret;
    _type = k;
    _ret = r;
    _globe = g;
    if (rebuild) {
        BOOL numeric = k == UIKeyboardTypeNumberPad || k == UIKeyboardTypeDecimalPad || k == UIKeyboardTypePhonePad
                    || k == UIKeyboardTypeNumbersAndPunctuation || k == UIKeyboardTypeASCIICapableNumberPad;
        _page = numeric ? WAPageNumbers : WAPageLetters;
        _typedOnPage = NO;
        if (_builtFor.width > 100) [self _buildCaps];
    }
    if (redraw) [self _showBoard];
}

- (void)_askLexicon {
    if (_lexiconAsked) return;
    _lexiconAsked = YES;
    __weak WAKeys *weak = self;
    [_host keyboardLexicon:^(NSDictionary<NSString *, NSString *> *replacements, NSArray<NSString *> *names) {
        WAKeys *me = weak;
        if (!me) return;
        me->_replacements = replacements ?: @{};
        if (names.count) [[WAWords shared] addNames:names];
    }];
}

- (void)setCapturing:(BOOL)capturing {
    _capturing = capturing;
    if (capturing) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @1;
        a.toValue = @0.3;
        a.duration = 0.45;
        a.autoreverses = YES;
        a.repeatCount = HUGE_VALF;
        [_icon.layer addAnimation:a forKey:@"pulse"];
    } else [_icon.layer removeAnimationForKey:@"pulse"];
}

- (void)_iconTapped {
    [self _feedback];
    [_kb captureThenShowVibes];
}

#pragma mark - capitals

- (BOOL)_wantsCapital {
    id<UITextInputTraits> tr = [_host keyboardTraits];
    UITextAutocapitalizationType ac = [tr respondsToSelector:@selector(autocapitalizationType)]
        ? tr.autocapitalizationType : UITextAutocapitalizationTypeSentences;
    if (ac == UITextAutocapitalizationTypeNone) return NO;
    if (ac == UITextAutocapitalizationTypeAllCharacters) return YES;
    NSString *b = [_host panelDraft];
    if (!b.length) return YES;
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    unichar last = [b characterAtIndex:b.length - 1];
    if (last == '\n') return YES;
    BOOL space = [ws characterIsMember:last];
    if (ac == UITextAutocapitalizationTypeWords) return space;
    if (!space) return NO;
    NSInteger i = (NSInteger)b.length - 1;
    while (i >= 0 && [ws characterIsMember:[b characterAtIndex:i]]) i--;
    while (i >= 0 && [@"\"')]\u201D\u2019" rangeOfString:[NSString stringWithFormat:@"%C", [b characterAtIndex:i]]].location != NSNotFound) i--;
    if (i < 0) return YES;
    unichar e = [b characterAtIndex:i];
    return e == '.' || e == '!' || e == '?' || e == '\n';
}

- (void)_updateShift {
    if (_shift == 2 || _shiftByHand) return;
    NSInteger want = [self _wantsCapital] ? 1 : 0;
    if (want != _shift) {
        _shift = want;
        [self _showBoard];
    }
}

- (void)_shiftTapped {
    NSTimeInterval now = CACurrentMediaTime();
    if (_shift == 2) _shift = 0;
    else if (now - _shiftTapAt < 0.35) _shift = 2;              // two quick taps: caps lock
    else _shift = (_shift == 1) ? 0 : 1;
    _shiftTapAt = now;
    _shiftByHand = YES;
    [self _showBoard];
}

- (void)_goToPage:(WAPage)p {
    if (p == _page) return;
    _page = p;
    _typedOnPage = NO;
    [self _buildCaps];
    [self _showBoard];
}

#pragma mark - typing

- (void)_feedback {
    [_host keyboardClick];
    if ([_host panelHasFullAccess]) [_haptic impactOccurredWithIntensity:0.55];
}

- (void)_deleteCount:(NSUInteger)n {
    for (NSUInteger i = 0; i < n; i++) [_host panelDeleteBackward];
}

- (void)_afterKey {
    _shiftByHand = NO;
    [self _updateShift];
    [self _refreshBarSoon];
}

- (void)_typeCap:(WACap *)cap {
    NSString *t = cap.text;
    if (!t.length) return;
    if (_page == WAPageLetters && _shift > 0) t = t.uppercaseString;
    [self _typeText:t];
}

- (void)_typeText:(NSString *)t {
    unichar c0 = [t characterAtIndex:0];
    BOOL wordChar = [[NSCharacterSet alphanumericCharacterSet] characterIsMember:c0];
    BOOL stop = [@".,?!;:" rangeOfString:t].location != NSNotFound && t.length == 1;
    if (stop) {
        [self _flushBar];
        [self _applyCorrection];                                  // "helo," -> "hello,"
        if (_autoSpace && [[_host panelDraft] hasSuffix:@" "]) [_host panelDeleteBackward];   // "hello ." -> "hello."
    }
    if (_spaceFirst && wordChar) [_host panelInsert:@" "];
    [_host panelInsert:t];
    _spaceFirst = NO; _autoSpace = NO; _undoOffer = NO; _swiped = nil;
    if (!wordChar) _fixTo = nil;
    if (_shift == 1) { _shift = 0; [self _showBoard]; }
    if (_page != WAPageLetters) {
        _typedOnPage = YES;
        if ([t isEqualToString:@"'"]) [self _goToPage:WAPageLetters];   // as on iOS: an apostrophe goes back to letters
    }
    [self _afterKey];
}

- (void)_applyCorrection {
    NSString *fix = _correction;
    _correction = nil;
    if (!fix.length) return;
    NSString *word = WAWordBefore([_host panelDraft] ?: @"");
    if (!word.length || [word isEqualToString:fix]) return;
    [self _deleteCount:WACount(word)];
    [_host panelInsert:fix];
    _fixFrom = word;
    _fixTo = fix;
}

- (void)_space {
    [self _flushBar];
    NSString *before = [_host panelDraft] ?: @"";
    NSTimeInterval now = CACurrentMediaTime();
    if (now - _spaceAt < 0.45 && before.length >= 2 && [before hasSuffix:@" "] && ![before hasSuffix:@"  "]) {
        unichar c = [before characterAtIndex:before.length - 2];          // two spaces after a word: ". "
        if ([[NSCharacterSet alphanumericCharacterSet] characterIsMember:c] || c == ')' || c == '"' || c == 0x2019 || c == 0x201D) {
            [_host panelDeleteBackward];
            [_host panelInsert:@". "];
            _spaceAt = 0;
            _fixTo = nil;
            [self _afterSpace];
            return;
        }
    }
    _spaceAt = now;
    [self _applyCorrection];
    [_host panelInsert:@" "];
    [self _afterSpace];
}

- (void)_afterSpace {
    _spaceFirst = NO; _autoSpace = NO; _swiped = nil; _undoOffer = NO;
    if (_page != WAPageLetters && _typedOnPage) [self _goToPage:WAPageLetters];
    [self _afterKey];
}

- (void)_return {
    [self _flushBar];
    [self _applyCorrection];
    [_host panelReturn];
    _spaceFirst = NO; _autoSpace = NO; _swiped = nil; _undoOffer = NO; _fixTo = nil;
    [self _afterKey];
}

- (void)_deleteOnce {
    NSString *before = [_host panelDraft] ?: @"";
    if (_swiped.length && [before hasSuffix:_swiped]) {          // a swiped word goes in one press, as on iOS
        [self _deleteCount:WACount(_swiped)];
        _swiped = nil;
        _spaceFirst = NO;
    } else if (_fixTo.length && !_undoOffer && [before hasSuffix:[_fixTo stringByAppendingString:@" "]]) {
        [_host panelDeleteBackward];                             // the space; the bar offers the word as it was typed
        _undoOffer = YES;
    } else {
        [_host panelDeleteBackward];
        _undoOffer = NO;
        _fixTo = nil;
    }
    _autoSpace = NO;
    _correction = nil;
    [self _afterKey];
}

- (void)_deleteWord {
    NSString *b = [_host panelDraft] ?: @"";
    if (!b.length) { [_host panelDeleteBackward]; return; }
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSInteger i = (NSInteger)b.length;
    while (i > 0 && [ws characterIsMember:[b characterAtIndex:i - 1]]) i--;
    while (i > 0 && ![ws characterIsMember:[b characterAtIndex:i - 1]]) i--;
    NSUInteger n = WACount([b substringFromIndex:i]);
    [self _deleteCount:MAX(1, n)];
    _swiped = nil; _fixTo = nil; _undoOffer = NO; _autoSpace = NO; _correction = nil;
    [self _afterKey];
}

- (void)_startRepeat {
    [_repeat invalidate];
    _repeats = 0;
    __weak WAKeys *weak = self;
    _repeat = [NSTimer scheduledTimerWithTimeInterval:0.45 repeats:NO block:^(NSTimer *t) { [weak _repeatTick]; }];
}

- (void)_repeatTick {
    _repeats++;
    if (_repeats > 14) [self _deleteWord];                       // held on: whole words
    else [self _deleteOnce];
    __weak WAKeys *weak = self;
    _repeat = [NSTimer scheduledTimerWithTimeInterval:(_repeats > 14 ? 0.2 : 0.085) repeats:NO
                                                block:^(NSTimer *t) { [weak _repeatTick]; }];
}

- (void)_stopRepeat {
    [_repeat invalidate];
    _repeat = nil;
}

#pragma mark - swiping

- (NSString *)_swipeCase:(NSString *)w {
    if (_shift == 2) return w.uppercaseString;
    if (_shift == 1) return WAMatchCase(@"A", w);
    return w;
}

- (void)_typeSwiped:(NSArray<NSString *> *)words {
    if (!words.count) return;
    [self _flushBar];
    NSString *before = [_host panelDraft] ?: @"";
    if (WAWordBefore(before).length) [self _applyCorrection];   // a word half typed by taps is finished first
    before = [_host panelDraft] ?: @"";
    if (before.length) {
        unichar c = [before characterAtIndex:before.length - 1];
        BOOL open = [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:c]
                 || [@"([{\"\u201C\u2018/@#" rangeOfString:[NSString stringWithFormat:@"%C", c]].location != NSNotFound;
        if (!open) [_host panelInsert:@" "];
    }
    NSString *w = [self _swipeCase:words.firstObject];
    [_host panelInsert:w];
    NSMutableArray<NSString *> *alts = [NSMutableArray array];
    for (NSUInteger i = 1; i < words.count && alts.count < 2; i++) [alts addObject:[self _swipeCase:words[i]]];
    _swiped = w;
    _alts = alts;
    _spaceFirst = YES; _autoSpace = NO; _undoOffer = NO; _fixTo = nil; _correction = nil;
    if (_shift == 1) { _shift = 0; [self _showBoard]; }
    [self _afterKey];
}

- (void)_makeTrail {
    _trail = [CALayer layer];
    _trail.zPosition = 5;
    _trail.hidden = YES;
    UIColor *gold = WA_GOLD;
    _glowLine = [self _line:7 color:[gold colorWithAlphaComponent:0.16]];
    _glowLine.shadowColor = gold.CGColor;
    _glowLine.shadowRadius = 3;
    _glowLine.shadowOpacity = 0.7;
    _glowLine.shadowOffset = CGSizeZero;
    [_trail addSublayer:_glowLine];
    NSMutableArray<CAShapeLayer *> *bands = [NSMutableArray array];
    for (int i = 0; i < 6; i++) {                     // thin and faint at the tail, thick and bright at the finger
        CGFloat t = (i + 1) / 6.0;
        CAShapeLayer *b = [self _line:(1.4 + 2.0 * pow(t, 1.4)) color:[gold colorWithAlphaComponent:(0.30 + 0.70 * pow(t, 1.2))]];
        [_trail addSublayer:b];
        [bands addObject:b];
    }
    _bands = bands;
    _head = [CAShapeLayer layer];
    _head.fillColor = [gold colorWithAlphaComponent:0.95].CGColor;
    _head.shadowColor = gold.CGColor;
    _head.shadowRadius = 4;
    _head.shadowOpacity = 0.9;
    _head.shadowOffset = CGSizeZero;
    [_trail addSublayer:_head];
    _headCore = [CAShapeLayer layer];
    _headCore.fillColor = [UIColor colorWithRed:1 green:244 / 255.0 blue:214 / 255.0 alpha:1].CGColor;
    [_trail addSublayer:_headCore];
    [self.layer addSublayer:_trail];
}

- (CAShapeLayer *)_line:(CGFloat)width color:(UIColor *)color {
    CAShapeLayer *l = [CAShapeLayer layer];
    l.fillColor = nil;
    l.strokeColor = color.CGColor;
    l.lineWidth = width;
    l.lineCap = kCALineCapRound;
    l.lineJoin = kCALineJoinRound;
    return l;
}

// The last 300 points of the path: the glow under all of it, six bands from faint to bright, the head.
- (void)_drawTrail:(NSData *)path {
    const float *p = path.bytes;
    NSInteger n = (NSInteger)(path.length / (2 * sizeof(float)));
    if (n < 2) return;
    NSInteger from = n - 1;
    CGFloat len = 0;
    while (from > 0 && len < 300) {
        len += hypot(p[2 * from] - p[2 * from - 2], p[2 * from + 1] - p[2 * from - 1]);
        from--;
    }
    NSInteger count = n - from;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_trail removeAllAnimations];
    _trail.opacity = 1;
    _trail.hidden = NO;
    _glowLine.path = WATrailPath(p, from, n - 1).CGPath;
    for (NSInteger i = 0; i < 6; i++) {
        NSInteger a = from + count * i / 6, b = MIN(n - 1, from + count * (i + 1) / 6);
        if (a > from) a--;                                          // bands overlap by a point, so they join
        _bands[i].path = WATrailPath(p, a, b).CGPath;
    }
    CGPoint h = CGPointMake(p[2 * (n - 1)], p[2 * (n - 1) + 1]);
    _head.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(h.x - 5.5, h.y - 5.5, 11, 11)].CGPath;
    _headCore.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(h.x - 3, h.y - 3, 6, 6)].CGPath;
    [CATransaction commit];
}

- (void)_fadeTrail {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
    a.fromValue = @1;
    a.toValue = @0;
    a.duration = 0.25;
    _trail.opacity = 0;
    [_trail addAnimation:a forKey:@"fade"];
}

- (void)_swipeEnded:(WAFinger *)f {
    [self _fadeTrail];
    int n = (int)(f.path.length / (2 * sizeof(float)));
    NSArray<NSString *> *words = [[WAWords shared] swipe:f.path.bytes count:n geometry:_geom];
    [self _typeSwiped:words];
}

#pragma mark - the bar

- (void)_refreshBarSoon {
    if (_refreshQueued) return;
    _refreshQueued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_refreshQueued) return;          // done already
        self->_refreshQueued = NO;
        [self _refreshBar];
    });
}

- (void)_flushBar {
    if (!_refreshQueued) return;
    _refreshQueued = NO;
    [self _refreshBar];
}

- (BOOL)_autocorrects {
    id<UITextInputTraits> tr = [_host keyboardTraits];
    if ([tr respondsToSelector:@selector(autocorrectionType)] && tr.autocorrectionType == UITextAutocorrectionTypeNo) return NO;
    return !(_type == UIKeyboardTypeEmailAddress || _type == UIKeyboardTypeURL || _type == UIKeyboardTypeWebSearch);
}

- (void)_refreshBar {
    NSString *before = [_host panelDraft] ?: @"";
    NSString *word = WAWordBefore(before), *rest = word.length ? WAWordAfter([_host keyboardContextAfter]) : @"";
    word = [word stringByAppendingString:rest];
    NSMutableArray<NSString *> *show = [@[ @"", @"", @"" ] mutableCopy], *put = [@[ @"", @"", @"" ] mutableCopy];
    WABarDo todo[3] = { WABarNothing, WABarNothing, WABarNothing };
    NSInteger main = -1;
    NSString *correction = nil;
    WAWords *words = [WAWords shared];
    if (_swiped.length && [before hasSuffix:_swiped]) {
        show[1] = put[1] = _swiped;
        main = 1;
        if (_alts.count > 0) { show[0] = put[0] = _alts[0]; todo[0] = WABarSwap; }
        if (_alts.count > 1) { show[2] = put[2] = _alts[1]; todo[2] = WABarSwap; }
    } else if (_undoOffer && _fixFrom.length && _fixTo.length && [before hasSuffix:_fixTo]) {
        show[0] = WAQuoted(_fixFrom); put[0] = _fixFrom; todo[0] = WABarUndo;
        show[1] = put[1] = _fixTo;
        main = 1;
    } else if (word.length) {
        BOOL fixing = [self _autocorrects] && !rest.length;               // never a word the cursor is inside
        BOOL known = [words isWord:word];
        NSString *sure = nil;
        NSArray<NSString *> *fixes = known ? @[] : [words fixesFor:word geometry:_geom sure:(fixing ? &sure : NULL)];
        NSString *replacement = _replacements[word.lowercaseString];
        if (fixing && replacement.length) sure = replacement;            // your own Text Replacements
        else if (fixing && known) sure = [words apostropheFormOf:word];   // cant -> can't
        if (fixing && [word isEqualToString:@"i"]) sure = @"I";
        NSMutableArray<NSString *> *more = [NSMutableArray array];
        for (NSString *s in fixes) if (![s isEqualToString:sure] && ![s isEqualToString:word]) [more addObject:s];
        for (NSString *s in [words completionsOf:word max:5]) {
            NSString *c = WAMatchCase(word, s);
            if ([c.lowercaseString isEqualToString:word.lowercaseString] || [c isEqualToString:sure] || [more containsObject:c]) continue;
            [more addObject:c];
        }
        if (sure.length && ![sure isEqualToString:word]) {
            correction = sure;
            show[0] = WAQuoted(word); put[0] = word; todo[0] = WABarKeep;
            show[1] = put[1] = sure; todo[1] = WABarUse;
            main = 1;
            if (more.count) { show[2] = put[2] = more[0]; todo[2] = WABarUse; }
        } else {
            show[0] = known ? word : WAQuoted(word); put[0] = word; todo[0] = WABarKeep;
            if (more.count > 0) { show[1] = put[1] = more[0]; todo[1] = WABarUse; }
            if (more.count > 1) { show[2] = put[2] = more[1]; todo[2] = WABarUse; }
        }
    }
    _correction = correction;
    _barWords = put;
    for (int i = 0; i < 3; i++) {
        _barDo[i] = todo[i];
        _slot[i].text = show[i];
        _slot[i].font = (i == main) ? [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold] : [UIFont systemFontOfSize:17];
        _slot[i].alpha = (i == main || main < 0) ? 1.0 : 0.82;
    }
    _sep[0].hidden = _sep[1].hidden = !(show[0].length || show[1].length || show[2].length);
}

// The cursor was inside this word and has been sent to the end of it, which iOS may do a moment later. Nothing is deleted
// before the whole word stands in front of the cursor: too early, that would eat into the word before it. If it never
// does, the text stays as it is.
- (void)_replace:(NSString *)whole with:(NSString *)w tries:(NSInteger)tries {
    BOOL there = [WAWordBefore([_host panelDraft] ?: @"") isEqualToString:whole];
    if (there && (tries > 0 || ![WAStore isExtension])) {             // (the keyboard itself always waits once)
        [self _deleteCount:WACount(whole)];
        [_host panelInsert:w];
        [self _refreshBarSoon];
    } else if (tries < 12) {                                          // half a second in all
        __weak WAKeys *weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weak _replace:whole with:w tries:tries + 1];
        });
    }
}

- (void)_barTapped:(NSInteger)i {
    if (i < 0 || i > 2) return;
    NSString *w = _barWords[i];
    if (!w.length || _barDo[i] == WABarNothing) return;
    NSString *before = [_host panelDraft] ?: @"";
    WAWords *words = [WAWords shared];
    switch (_barDo[i]) {
        case WABarSwap:                                           // another reading of the swipe
            if (_swiped.length && [before hasSuffix:_swiped]) {
                [self _deleteCount:WACount(_swiped)];
                [_host panelInsert:w];
                NSMutableArray *alts = [_alts mutableCopy];
                NSUInteger at = [alts indexOfObject:w];
                if (at != NSNotFound) alts[at] = _swiped;
                _alts = alts;
                _swiped = w;
            }
            break;
        case WABarUndo:                                           // the word as you typed it, and keep it
            if (_fixTo.length && [before hasSuffix:_fixTo]) {
                [self _deleteCount:WACount(_fixTo)];
                [_host panelInsert:w];
                [_host panelInsert:@" "];
                [words learn:w];
                _fixTo = nil; _fixFrom = nil; _undoOffer = NO; _autoSpace = YES;
            }
            break;
        case WABarKeep:
        case WABarUse: {
            NSString *word = WAWordBefore(before), *rest = word.length ? WAWordAfter([_host keyboardContextAfter]) : @"";
            if (rest.length) {                                        // inside the word: all of it goes
                [_host keyboardMoveCursor:(NSInteger)WACount(rest)];
                [self _replace:[word stringByAppendingString:rest] with:w tries:0];
            } else {
                if (word.length) [self _deleteCount:WACount(word)];
                [_host panelInsert:w];
                [_host panelInsert:@" "];
            }
            if (_barDo[i] == WABarKeep && ![words isWord:w]) [words learn:w];
            _autoSpace = !rest.length; _correction = nil; _fixTo = nil; _undoOffer = NO; _swiped = nil;
            break;
        }
        default: break;
    }
    if (_shift == 1) { _shift = 0; [self _showBoard]; }
    [self _afterKey];
}

#pragma mark - touches

- (WACap *)_capAt:(CGPoint)pt {
    WACap *best = nil;
    CGFloat bestD = CGFLOAT_MAX;
    for (WACap *c in _caps) {                                     // the key under it, or the nearest one
        CGRect r = c.frame;
        CGFloat dx = MAX(0, MAX(CGRectGetMinX(r) - pt.x, pt.x - CGRectGetMaxX(r)));
        CGFloat dy = MAX(0, MAX(CGRectGetMinY(r) - pt.y, pt.y - CGRectGetMaxY(r)));
        CGFloat d = dx * dx + dy * dy;
        if (d < bestD) { bestD = d; best = c; }
    }
    return best;
}

- (void)_addPoint:(CGPoint)pt to:(WAFinger *)f {
    float xy[2] = { (float)pt.x, (float)pt.y };
    [f.path appendBytes:xy length:sizeof(xy)];
}

- (void)_press:(WAFinger *)f {
    WACap *c = f.cap;
    if (!c) return;
    UIColor *gold = WA_GOLD;
    CALayer *l = [CALayer layer];
    l.frame = c.frame;
    l.cornerRadius = kRadius;
    l.backgroundColor = [gold colorWithAlphaComponent:0.14].CGColor;
    l.borderColor = [gold colorWithAlphaComponent:0.85].CGColor;
    l.borderWidth = 1;
    l.shadowColor = gold.CGColor;
    l.shadowRadius = 4;
    l.shadowOpacity = 0.7;
    l.shadowOffset = CGSizeZero;
    l.shadowPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, c.frame.size.width, c.frame.size.height)
                                              cornerRadius:kRadius].CGPath;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self.layer insertSublayer:l above:_board];
    [CATransaction commit];
    f.press = l;
    if (c.kind == WAKindChar) [self _showPopupFor:f];
}

- (void)_unpress:(WAFinger *)f {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [f.press removeFromSuperlayer];
    [CATransaction commit];
    f.press = nil;
    if (_popOwner == f) [self _hidePopup];
}

- (void)_showPopupFor:(WAFinger *)f {
    CGRect r = f.cap.frame;
    CGFloat w = r.size.width + 18, h = r.size.height + 12;
    if (!_popImage.image || fabs(_popImage.image.size.width - w) > 0.5) _popImage.image = [self _balloon:CGSizeMake(w, h)];
    CGFloat x = MIN(MAX(2, CGRectGetMidX(r) - w / 2), self.bounds.size.width - w - 2);
    CGFloat y = MAX(0, CGRectGetMinY(r) + 4 - h);
    _pop.frame = CGRectMake(x, y, w, h);
    _popImage.frame = _pop.bounds;
    _popLabel.frame = CGRectMake(0, 0, w, h - 3);
    _popLabel.text = (_page == WAPageLetters && _shift > 0) ? f.cap.text.uppercaseString : f.cap.text;
    _pop.hidden = NO;
    _popOwner = f;
    [self bringSubviewToFront:_pop];
}

- (void)_hidePopup {
    _pop.hidden = YES;
    _popOwner = nil;
}

- (BOOL)_anotherSwipe:(WAFinger *)f {
    for (WAFinger *o in _fingers.objectEnumerator) if (o != f && o.swiping) return YES;
    return NO;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        CGPoint pt = [t locationInView:self];
        WAFinger *f = [WAFinger new];
        f.start = pt;
        f.slot = -1;
        f.path = [NSMutableData data];
        [_fingers setObject:f forKey:t];
        if (pt.y < _barH) {                                   // the bar (the capture button is a button of its own)
            CGFloat slotW = (self.bounds.size.width - kIconW) / 3;
            f.slot = MIN(2, MAX(0, (NSInteger)(pt.x / slotW)));
            if (_barWords[f.slot].length) _slot[f.slot].alpha = 0.45;
            continue;
        }
        WAFinger *w = _waiting;                               // fast thumbs: the letter waiting types now
        if (w && !w.typed && !w.swiping) {
            w.typed = YES;
            [self _typeCap:w.cap];
            [self _unpress:w];
        }
        _waiting = nil;
        WACap *cap = [self _capAt:pt];
        if (!cap) continue;
        f.cap = cap;
        [self _feedback];
        [self _press:f];
        switch (cap.kind) {
            case WAKindChar:
                _waiting = f;
                [self _addPoint:pt to:f];
                break;
            case WAKindShift: [self _shiftTapped]; break;
            case WAKindDelete:
                [self _deleteOnce];
                [self _startRepeat];
                break;
            case WAKindSpace: f.cursorFrom = pt.x; break;
            default: break;
        }
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        WAFinger *f = [_fingers objectForKey:t];
        if (!f || f.slot >= 0 || !f.cap || f.typed) continue;
        CGPoint pt = [t locationInView:self];
        if (f.cap.kind == WAKindSpace) {                       // the space bar as a trackpad
            if (!f.moving && fabs(pt.x - f.start.x) > 12) {
                f.moving = YES;
                f.cursorFrom = pt.x;
                [self _unpress:f];
            }
            if (f.moving) {
                NSInteger steps = (NSInteger)((pt.x - f.cursorFrom) / 9);
                if (steps) {
                    [_host keyboardMoveCursor:steps];
                    f.cursorFrom += steps * 9;
                    [_haptic impactOccurredWithIntensity:0.3];
                }
            }
            continue;
        }
        if (f.cap.kind != WAKindChar || _page != WAPageLetters) continue;
        NSArray<UITouch *> *all = [event coalescedTouchesForTouch:t] ?: @[ t ];
        for (UITouch *c in all) [self _addPoint:[c locationInView:self] to:f];
        if (!f.swiping && hypot(pt.x - f.start.x, pt.y - f.start.y) > 0.6 * _geom.pitchX && ![self _anotherSwipe:f]) {
            f.swiping = YES;
            if (_waiting == f) _waiting = nil;
            [self _unpress:f];
        }
        if (f.swiping) [self _drawTrail:f.path];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        WAFinger *f = [_fingers objectForKey:t];
        [_fingers removeObjectForKey:t];
        if (!f) continue;
        if (f.slot >= 0) {
            _slot[f.slot].alpha = 1;
            [self _refreshBar];                              // restores the dimmed slots
            if ([t locationInView:self].y < _barH + 24) [self _barTapped:f.slot];
            continue;
        }
        [self _unpress:f];
        if (_waiting == f) _waiting = nil;
        if (f.swiping) { [self _swipeEnded:f]; continue; }
        if (f.typed || !f.cap) continue;
        switch (f.cap.kind) {
            case WAKindChar: [self _typeCap:f.cap]; break;
            case WAKindDelete: [self _stopRepeat]; break;
            case WAKindSpace: if (!f.moving) [self _space]; break;
            case WAKindReturn: [self _return]; break;
            case WAKindPage: [self _goToPage:f.cap.target]; break;
            case WAKindGlobe: [_host keyboardGlobe]; break;
            case WAKindShift: break;                         // done when it came down
        }
    }
    if (!_fingers.count) [self _hidePopup];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        WAFinger *f = [_fingers objectForKey:t];
        [_fingers removeObjectForKey:t];
        if (!f) continue;
        if (f.slot >= 0) _slot[f.slot].alpha = 1;
        [self _unpress:f];
        if (_waiting == f) _waiting = nil;
        if (f.cap.kind == WAKindDelete) [self _stopRepeat];
        if (f.swiping) [self _fadeTrail];
    }
    if (!_fingers.count) {
        [self _hidePopup];
        [self _refreshBar];
    }
}

#pragma mark - self-test (the Simulator only)

- (WACap *)_capTyping:(NSString *)ch {
    for (WACap *c in _caps)
        if (c.kind == WAKindChar && [c.text isEqualToString:ch.lowercaseString]) return c;
    return nil;
}

// Types the text as taps would: letters and symbols, ' ' (space), '\n' (return), '\b' (delete).
- (void)selfTestType:(NSString *)text {
    [self layoutIfNeeded];
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *ch, NSRange r, NSRange er, BOOL *stop) {
        if ([ch isEqualToString:@" "]) [self _space];
        else if ([ch isEqualToString:@"\n"]) [self _return];
        else if ([ch isEqualToString:@"\b"]) [self _deleteOnce];
        else {
            WACap *c = [self _capTyping:ch];
            for (WAPage p = WAPageLetters; !c && p <= WAPageSymbols; p++) {
                [self _goToPage:p];
                c = [self _capTyping:ch];
            }
            if (!c) return;
            // as a finger would: a capital letter is typed with shift on; a small one takes the case the
            // keyboard shows (so the capitals at the start of a sentence are tested too)
            BOOL up = ![ch isEqualToString:ch.lowercaseString];
            if (self->_page == WAPageLetters && up && self->_shift == 0) self->_shift = 1;
            [self _typeCap:c];
        }
        [self _flushBar];
        [self _refreshBar];
    }];
}

- (void)selfTestTapBar:(NSInteger)i {
    [self _refreshBar];
    [self _barTapped:i];
    [self _flushBar];
}

- (NSString *)selfTestSwipe:(NSString *)word seed:(uint32_t)seed {
    [self layoutIfNeeded];
    if (_page != WAPageLetters) [self _goToPage:WAPageLetters];
    NSMutableData *path = WAMadeUpSwipe(word, _geom, seed, 0.15);
    int n = (int)(path.length / (2 * sizeof(float)));
    NSArray<NSString *> *words = [[WAWords shared] swipe:path.bytes count:n geometry:_geom];
    [self _typeSwiped:words];
    [self _refreshBar];
    return words.firstObject ?: @"";
}

- (void)selfTestShowTrail:(NSString *)word {
    [self layoutIfNeeded];
    if (_page != WAPageLetters) [self _goToPage:WAPageLetters];
    NSMutableData *path = WAMadeUpSwipe(word, _geom, 7, 0.12);
    int n = (int)(path.length / (2 * sizeof(float)));
    NSArray<NSString *> *words = [[WAWords shared] swipe:path.bytes count:n geometry:_geom];
    [self _typeSwiped:words];
    [self _refreshBar];
    [self _drawTrail:path];                                   // left on screen for the picture
}

@end

// For the self-test's measure of the decoder: made-up swipes of a word on this keyboard, read back.
NSArray<NSString *> *WASelfTestDecode(WAKeys *keys, NSString *word, uint32_t seed, double noise) {
    WAKeyGeom g = keys.geometry;
    NSMutableData *path = WAMadeUpSwipe(word, g, seed, noise);
    return [[WAWords shared] swipe:path.bytes count:(int)(path.length / (2 * sizeof(float))) geometry:g];
}
