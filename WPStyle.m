/*  WPStyle.m — how the reply sheet looks, and the order its vibes are shown in.

    Colours: Classic (the purple Wingman look, light or dark with the phone) or one of eight dark palettes the
    owner picked. Every palette is six colours, dark to accent; the sheet takes its background, chips, borders,
    second-line text, text and accent from them.
    Glass: the sheet's background can be a pane of glass over the app, the way iOS 26 and 27 draw their sheets:
    what is behind is blurred and tinted with the palette's own dark colour, with a bright rim along the top.
    How strong the blur is and how see-through the pane is are settings. The blur is a backdrop layer with our
    own blur radius; where that cannot be had, the system's thinnest material stands in.
    Vibes: shown in the built-in order, most used first, most recently used first, A to Z, or an order of the
    owner's own. A use is counted each time replies are written in a vibe.
    All of it is stored with Wingman's other settings (the keys start with "plus"). Main thread only.        */

#import "WPlus.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>

typedef struct {
    const char *name;
    uint32_t given[6];                         // the six colours as the palette lists them: [0] background, [1] chips
                                               // and cards, [2] borders, [4] text; [3] and [5] are in the roles below
    uint32_t sub, accent, onAccent, link;      // second-line text, the picked chip, text on it, accent used as text
} WPPalette;

// Classic first (its dark values; the light ones are in the colour methods). Text on the accent is white or the
// palette's own dark, whichever reads better; where the sixth colour is too dull to mark a pick (Forest, Mocha)
// the fourth is the accent, and the sixth still shows in the picker.
static const WPPalette kWPPalettes[] = {
    { "Classic",      { 0x17171F, 0x242432, 0x3A3A4C, 0xA3A3B5, 0xF2F2F7, 0x7C5CFF }, 0xA3A3B5, 0x7C5CFF, 0xFFFFFF, 0x7C5CFF },
    { "Royal Gold",   { 0x1A1A1F, 0x2D2B55, 0x6A5ACD, 0xA678B9, 0xF0D9B5, 0xF4A62A }, 0xA678B9, 0xF4A62A, 0x1A1A1F, 0xF4A62A },
    { "Neon Rose",    { 0x121212, 0x1F2937, 0x334155, 0x64748B, 0xF1F5F9, 0xEC4899 }, 0x94A3B8, 0xEC4899, 0x121212, 0xEC4899 },
    { "Ocean Ember",  { 0x0B132B, 0x1C2541, 0x3A506B, 0x5BC0DE, 0xF4D6B0, 0xD97706 }, 0x5BC0DE, 0xD97706, 0x0B132B, 0xD97706 },
    { "Forest",       { 0x0F1F17, 0x1E3A2E, 0x3E5A3F, 0x6B7F67, 0xC7CBB8, 0x3D4337 }, 0x94A18B, 0x6B7F67, 0xFFFFFF, 0xC7CBB8 },
    { "Plum Coral",   { 0x1A0F2E, 0x3B1B4F, 0x7A2E6F, 0xD6598F, 0xF4D7D4, 0xFF6B6B }, 0xD6598F, 0xFF6B6B, 0x1A0F2E, 0xFF6B6B },
    { "Mocha",        { 0x1A120E, 0x3A2418, 0x6B4A2E, 0xA88462, 0xD5C4AE, 0x4A4A46 }, 0xB89A7D, 0xA88462, 0x1A120E, 0xA88462 },
    { "Teal Rust",    { 0x0A0F14, 0x0F3D3E, 0x2E6F73, 0x7FB3B8, 0xEADCC8, 0xC6601F }, 0x7FB3B8, 0xC6601F, 0xFFFFFF, 0x7FB3B8 },
    { "Emerald Gold", { 0x0B0F0D, 0x1F2A1F, 0x3E5A3F, 0x8CA98C, 0xD9C7A3, 0xB08D57 }, 0x8CA98C, 0xB08D57, 0x0B0F0D, 0xB08D57 },
};
static NSInteger const kWPPaletteCount = sizeof(kWPPalettes) / sizeof(kWPPalettes[0]);

// How solid chips, cards and the typing box are on a pane of glass (on a plain sheet they are solid).
static CGFloat const kWPGlassCard  = 0.46;
static CGFloat const kWPGlassField = 0.40;

static BOOL gLoaded, gGlass, gSystemBlur, gTapWrites;
static NSInteger gPalette, gReplies, gOrder;
static CGFloat gBlur, gClear;

static UIColor *WPColour(uint32_t rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0 alpha:alpha];
}
static UIColor *WPDynamic(uint32_t dark, uint32_t light, CGFloat alpha) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return WPColour(tc.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light, alpha);
    }];
}
static uint32_t WPBlend(uint32_t a, uint32_t b, CGFloat t) {
    uint32_t out = 0;
    for (int shift = 16; shift >= 0; shift -= 8) {
        CGFloat x = (a >> shift) & 0xFF, y = (b >> shift) & 0xFF;
        out |= ((uint32_t)lround(x + (y - x) * t) & 0xFF) << shift;
    }
    return out;
}

static NSNumber *WPNumber(NSString *key) {
    id v = [[WMSettings shared] plusValueForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? v : nil;
}
static void WPSave(NSString *key, id value) {
    if (key.length && value) [[WMSettings shared] setValue:value forSettingKey:key];
}

@implementation WPStyle

+ (void)reload {
    gLoaded = YES;
    NSNumber *v;
    v = WPNumber(@"plusPalette");      gPalette = v ? MAX(0, MIN(kWPPaletteCount - 1, v.integerValue)) : 0;
    v = WPNumber(@"plusGlass");        gGlass = v ? v.boolValue : YES;
    v = WPNumber(@"plusGlassBlur");    gBlur = v ? MAX(0.0, MIN(1.0, v.doubleValue)) : 0.6;
    v = WPNumber(@"plusGlassClear");   gClear = v ? MAX(0.0, MIN(1.0, v.doubleValue)) : 0.35;
    v = WPNumber(@"plusGlassSystem");  gSystemBlur = v ? v.boolValue : NO;
    v = WPNumber(@"plusTapWrites");    gTapWrites = v ? v.boolValue : YES;
    v = WPNumber(@"plusReplyCount");   gReplies = (v && v.integerValue == 3) ? 3 : 5;
    v = WPNumber(@"plusVibeOrder");    gOrder = (v && v.integerValue > 0 && v.integerValue < WPVibeOrderCount) ? v.integerValue : 0;
}

static const WPPalette *WPNow(void) {
    if (!gLoaded) [WPStyle reload];
    return &kWPPalettes[gPalette];
}

#pragma mark - colours

+ (NSInteger)paletteCount { return kWPPaletteCount; }
+ (NSInteger)palette { WPNow(); return gPalette; }
+ (void)setPalette:(NSInteger)index {
    if (index < 0 || index >= kWPPaletteCount) return;
    WPSave(@"plusPalette", @(index));
    [self reload];
}
+ (NSString *)paletteName:(NSInteger)index {
    if (index < 0 || index >= kWPPaletteCount) return @"";
    return [NSString stringWithUTF8String:kWPPalettes[index].name] ?: @"";
}
+ (NSArray<UIColor *> *)paletteColours:(NSInteger)index {
    NSMutableArray<UIColor *> *out = [NSMutableArray array];
    if (index < 0 || index >= kWPPaletteCount) return out;
    for (int i = 0; i < 6; i++) [out addObject:WPColour(kWPPalettes[index].given[i], 1)];
    return out;
}
// Every palette but Classic is a dark one, whatever the phone is set to.
+ (BOOL)forcesDark { return WPNow() != &kWPPalettes[0]; }

+ (UIColor *)accent   { return WPColour(WPNow()->accent, 1); }
+ (UIColor *)onAccent { return WPColour(WPNow()->onAccent, 1); }
+ (UIColor *)link     { return WPColour(WPNow()->link, 1); }
+ (UIColor *)sheet {
    const WPPalette *p = WPNow();
    return gPalette == 0 ? WPDynamic(0x17171F, 0xFFFFFF, 1) : WPColour(p->given[0], 1);
}
+ (UIColor *)card {
    const WPPalette *p = WPNow();
    CGFloat a = gGlass ? kWPGlassCard : 1;
    return gPalette == 0 ? WPDynamic(0x242432, 0xF3F1FA, a) : WPColour(p->given[1], a);
}
+ (UIColor *)field {
    const WPPalette *p = WPNow();
    CGFloat a = gGlass ? kWPGlassField : 1;
    return gPalette == 0 ? WPDynamic(0x1F1F2A, 0xF4F4F8, a) : WPColour(WPBlend(p->given[0], p->given[1], 0.5), a);
}
+ (UIColor *)text {
    const WPPalette *p = WPNow();
    return gPalette == 0 ? WPDynamic(0xF2F2F7, 0x15151C, 1) : WPColour(p->given[4], 1);
}
// Second-line text lies straight on the pane, whatever shows through it: on glass it is drawn nearer to the text
// colour, so it still reads over a bright screen.
+ (UIColor *)subtext {
    const WPPalette *p = WPNow();
    CGFloat lift = gGlass ? 0.4 : 0;
    if (gPalette == 0) return WPDynamic(WPBlend(0xA3A3B5, 0xF2F2F7, lift), WPBlend(0x6A6A7A, 0x15151C, lift), 1);
    return WPColour(WPBlend(p->sub, p->given[4], lift), 1);
}
+ (UIColor *)stroke {
    const WPPalette *p = WPNow();
    return gPalette == 0 ? WPColour(0x808098, 0x33 / 255.0) : WPColour(p->given[2], 0.6);
}
+ (UIColor *)error { WPNow(); return gPalette == 0 ? WPDynamic(0xFF8A80, 0xC62828, 1) : WPColour(0xFF8A80, 1); }
+ (UIColor *)ok    { WPNow(); return gPalette == 0 ? WPDynamic(0x7BE495, 0x2E7D32, 1) : WPColour(0x7BE495, 1); }

#pragma mark - glass

+ (BOOL)glass          { WPNow(); return gGlass; }
+ (CGFloat)glassBlur   { WPNow(); return gBlur; }
+ (CGFloat)glassClear  { WPNow(); return gClear; }
+ (BOOL)glassSystem    { WPNow(); return gSystemBlur; }
+ (void)setGlass:(BOOL)on            { WPSave(@"plusGlass", @(on)); [self reload]; }
+ (void)setGlassBlur:(CGFloat)blur   { WPSave(@"plusGlassBlur", @(MAX(0.0, MIN(1.0, blur)))); [self reload]; }
+ (void)setGlassClear:(CGFloat)clear { WPSave(@"plusGlassClear", @(MAX(0.0, MIN(1.0, clear)))); [self reload]; }

#pragma mark - writing

+ (BOOL)tapWrites { WPNow(); return gTapWrites; }
+ (void)setTapWrites:(BOOL)on { WPSave(@"plusTapWrites", @(on)); [self reload]; }
+ (NSInteger)replyCount { WPNow(); return gReplies; }
+ (void)setReplyCount:(NSInteger)count { WPSave(@"plusReplyCount", @(count == 3 ? 3 : 5)); [self reload]; }

#pragma mark - the order of the vibes

+ (WPVibeOrder)vibeOrder { WPNow(); return (WPVibeOrder)gOrder; }
+ (void)setVibeOrder:(WPVibeOrder)order {
    if (order < 0 || order >= WPVibeOrderCount) return;
    WPSave(@"plusVibeOrder", @((NSInteger)order));
    [self reload];
}
+ (NSString *)orderName:(WPVibeOrder)order {
    switch (order) {
        case WPVibeOrderMostUsed: return @"Most used";
        case WPVibeOrderRecent:   return @"Recently used";
        case WPVibeOrderAZ:       return @"A to Z";
        case WPVibeOrderCustom:   return @"My order";
        default:                  return @"Default";
    }
}

// { "<vibe number>": [ times used, when last used (seconds since 1970) ] }
+ (NSDictionary *)_stats {
    id v = [[WMSettings shared] plusValueForKey:@"plusVibeStats"];
    return [v isKindOfClass:[NSDictionary class]] ? v : @{};
}
+ (double)_stat:(NSUInteger)which of:(WMReplyMode)mode from:(NSDictionary *)stats {
    id row = stats[[NSString stringWithFormat:@"%ld", (long)mode]];
    if (![row isKindOfClass:[NSArray class]] || [(NSArray *)row count] <= which) return 0;
    id n = ((NSArray *)row)[which];
    return [n isKindOfClass:[NSNumber class]] ? [(NSNumber *)n doubleValue] : 0;
}
+ (NSInteger)usesOf:(WMReplyMode)mode { return (NSInteger)[self _stat:0 of:mode from:[self _stats]]; }
+ (void)noteUsed:(WMReplyMode)mode {
    if (mode < 0 || mode >= WMReplyModeCount) return;
    NSMutableDictionary *stats = [[self _stats] mutableCopy];
    NSInteger uses = (NSInteger)[self _stat:0 of:mode from:stats];
    stats[[NSString stringWithFormat:@"%ld", (long)mode]] = @[ @(uses + 1), @((long long)[NSDate date].timeIntervalSince1970) ];
    WPSave(@"plusVibeStats", stats);
}

+ (void)setCustomOrder:(NSArray<NSNumber *> *)modes {
    if (modes) WPSave(@"plusVibeCustom", [modes copy]);
}

// The given vibes in the order asked for. Ties (never used, used equally) keep the order they were given in, and
// in "My order" a vibe added after the order was saved comes at the end.
+ (NSArray<NSNumber *> *)arrange:(NSArray<NSNumber *> *)modes order:(WPVibeOrder)order {
    if (modes.count == 0) return @[];
    if (order == WPVibeOrderCustom) {
        NSMutableArray<NSNumber *> *out = [NSMutableArray array];
        id saved = [[WMSettings shared] plusValueForKey:@"plusVibeCustom"];
        if ([saved isKindOfClass:[NSArray class]])
            for (id x in (NSArray *)saved)
                if ([x isKindOfClass:[NSNumber class]] && [modes containsObject:x] && ![out containsObject:x])
                    [out addObject:x];
        for (NSNumber *m in modes) if (![out containsObject:m]) [out addObject:m];
        return out;
    }
    if (order == WPVibeOrderAZ)
        return [modes sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            return [[WMPrompts labelForMode:(WMReplyMode)a.integerValue]
                    caseInsensitiveCompare:[WMPrompts labelForMode:(WMReplyMode)b.integerValue]];
        }];
    if (order == WPVibeOrderMostUsed || order == WPVibeOrderRecent) {
        NSDictionary *stats = [self _stats];
        NSUInteger which = (order == WPVibeOrderMostUsed) ? 0 : 1;
        return [modes sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
            double x = [WPStyle _stat:which of:(WMReplyMode)a.integerValue from:stats];
            double y = [WPStyle _stat:which of:(WMReplyMode)b.integerValue from:stats];
            return x > y ? NSOrderedAscending : (x < y ? NSOrderedDescending : NSOrderedSame);
        }];
    }
    return modes;
}

+ (NSString *)diagnostics {
    WPNow();
    return [NSString stringWithFormat:@"palette %@; glass %@, blur %d%%, see-through %d%%; a tap on a vibe %@; %ld replies; "
            @"vibes in order: %@", [self paletteName:gPalette], gGlass ? (gSystemBlur ? @"on (system material)" : @"on") : @"off",
            (int)lround(gBlur * 100), (int)lround(gClear * 100), gTapWrites ? @"writes" : @"only picks it", (long)gReplies,
            [self orderName:(WPVibeOrder)gOrder]];
}

@end

#pragma mark - the pane of glass

// A view whose layer is a backdrop layer: it shows what lies behind it on the screen, through the filters it is given.
@interface WPBackdropView : UIView
@end
@implementation WPBackdropView
+ (Class)layerClass { return NSClassFromString(@"CABackdropLayer") ?: [CALayer class]; }
@end

static id WPFilter(NSString *type) {
    Class cls = NSClassFromString(@"CAFilter");
    SEL make = NSSelectorFromString(@"filterWithType:");
    if (!cls || ![cls respondsToSelector:make]) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)(cls, make, type);
}

@implementation WPGlassView {
    WPBackdropView *_backdrop;          // our own blur of what is behind
    UIVisualEffectView *_system;        // the system's thinnest material, when our own blur cannot be had
    UIView *_tint;                      // the palette's dark colour over the blur
    CAGradientLayer *_sheen, *_rim;     // light falling on the top of the pane, and its bright edge
    CAShapeLayer *_rimMask;
    NSString *_engine;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        UIViewAutoresizing fill = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _backdrop = [[WPBackdropView alloc] initWithFrame:self.bounds];
        _backdrop.autoresizingMask = fill;
        [self addSubview:_backdrop];
        _system = [[UIVisualEffectView alloc] initWithEffect:nil];
        _system.frame = self.bounds;
        _system.autoresizingMask = fill;
        _system.hidden = YES;
        [self addSubview:_system];
        _tint = [[UIView alloc] initWithFrame:self.bounds];
        _tint.autoresizingMask = fill;
        [self addSubview:_tint];

        _sheen = [CAGradientLayer layer];
        _sheen.colors = @[ (id)[UIColor colorWithWhite:1 alpha:0.10].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor ];
        _sheen.startPoint = CGPointMake(0.5, 0);
        _sheen.endPoint = CGPointMake(0.5, 1);
        [self.layer addSublayer:_sheen];
        _rim = [CAGradientLayer layer];
        _rim.colors = @[ (id)[UIColor colorWithWhite:1 alpha:0.45].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.12].CGColor,
                         (id)[UIColor colorWithWhite:1 alpha:0.04].CGColor ];
        _rim.locations = @[ @0, @0.22, @1 ];
        _rim.startPoint = CGPointMake(0.5, 0);
        _rim.endPoint = CGPointMake(0.5, 1);
        _rimMask = [CAShapeLayer layer];
        _rimMask.fillColor = nil;
        _rimMask.strokeColor = UIColor.whiteColor.CGColor;
        _rimMask.lineWidth = 1;
        _rim.mask = _rimMask;
        [self.layer addSublayer:_rim];
        _topRadius = 26;
        _engine = @"not set";
        [self refresh];
    }
    return self;
}

- (void)setTopRadius:(CGFloat)topRadius { _topRadius = topRadius; [self setNeedsLayout]; }
- (void)setRimless:(BOOL)rimless { _rimless = rimless; [self setNeedsLayout]; }
- (NSString *)engine { return _engine; }

- (void)refresh { [self applyGlass:[WPStyle glass] blur:[WPStyle glassBlur] clear:[WPStyle glassClear]]; }

// Our own blur: a backdrop layer with a Gaussian blur of the radius asked for and a little more colour, as the
// system's materials have. NO when this iOS has no such layer or filter (then the system's material is used).
- (BOOL)_ownBlur:(CGFloat)radius {
    Class backdrop = NSClassFromString(@"CABackdropLayer");
    if (!backdrop || ![_backdrop.layer isKindOfClass:backdrop]) return NO;
    id blur = WPFilter(@"gaussianBlur");
    if (!blur) return NO;
    @try {
        [blur setValue:@(radius) forKey:@"inputRadius"];
        [blur setValue:@YES forKey:@"inputNormalizeEdges"];
        NSMutableArray *filters = [NSMutableArray arrayWithObject:blur];
        id rich = WPFilter(@"colorSaturate");
        if (rich) {
            [rich setValue:@1.5 forKey:@"inputAmount"];
            [filters addObject:rich];
        }
        _backdrop.layer.filters = filters;
        [_backdrop.layer setValue:@(radius >= 12 ? 0.5 : 1.0) forKey:@"scale"];     // a strong blur needs no full-size copy
    } @catch (NSException *e) {
        _backdrop.layer.filters = nil;
        return NO;
    }
    return YES;
}

- (void)applyGlass:(BOOL)on blur:(CGFloat)blur clear:(CGFloat)clear {
    UIColor *base = [WPStyle sheet];
    _sheen.hidden = !on;
    _rim.hidden = !on || _rimless;
    _tint.hidden = !on;
    if (!on) {
        _backdrop.hidden = YES;
        _system.hidden = YES;
        _system.effect = nil;
        self.backgroundColor = base;
        _engine = @"solid";
        return;
    }
    self.backgroundColor = UIColor.clearColor;
    CGFloat radius = 2 + 38 * MAX(0.0, MIN(1.0, blur));
    BOOL own = ![WPStyle glassSystem] && [self _ownBlur:radius];
    _backdrop.hidden = !own;
    _system.hidden = own;
    _system.effect = own ? nil : [UIBlurEffect effectWithStyle:[WPStyle forcesDark] ? UIBlurEffectStyleSystemUltraThinMaterialDark
                                                                                      : UIBlurEffectStyleSystemUltraThinMaterial];
    CGFloat tint = MAX(0.06, MIN(0.96, 1 - clear));
    _tint.backgroundColor = [base colorWithAlphaComponent:tint];
    _engine = own ? [NSString stringWithFormat:@"own blur, radius %.0f, tint %.2f", (double)radius, (double)tint]
                  : [NSString stringWithFormat:@"system material, tint %.2f", (double)tint];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _sheen.frame = CGRectMake(0, 0, b.size.width, MIN(b.size.height, 140));
    _rim.frame = b;
    _rimMask.frame = b;
    _rim.hidden = _tint.hidden || _rimless;
    if (b.size.width > 1 && b.size.height > 1)
        _rimMask.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(b, 0.5, 0.5)
                                              byRoundingCorners:(UIRectCornerTopLeft | UIRectCornerTopRight)
                                                    cornerRadii:CGSizeMake(_topRadius, _topRadius)].CGPath;
    [CATransaction commit];
}

@end
