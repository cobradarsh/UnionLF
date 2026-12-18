/*  WPStyle.m — how the reply sheet looks, and the order its vibes are shown in.

    Colours: Classic (the purple Wingman look, light or dark with the phone), one of eight dark palettes the
    owner picked, or one worked out from the SnowBoard icon theme in use. Every palette is six colours, dark to
    accent; the sheet takes its background, chips, borders, second-line text, text and accent from them.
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
// One more after the fixed ones: the icon theme's own colours (worked out in +reload; Classic stands in when
// SnowBoard has no icon theme switched on).
enum {
    kWPFixedCount = sizeof(kWPPalettes) / sizeof(kWPPalettes[0]),
    kWPThemeIndex = kWPFixedCount,
    kWPPaletteCount = kWPFixedCount + 1
};
static WPPalette gThemePalette;
static BOOL gThemeOK;
static NSString *gThemeTitle;

// How solid chips, cards and the typing box are on a pane of glass (on a plain sheet they are solid).
static CGFloat const kWPGlassCard  = 0.46;
static CGFloat const kWPGlassField = 0.40;

static BOOL gLoaded, gGlass, gSystemBlur, gTapWrites, gGlassAuto, gStayOpen, gFavourites;
static NSInteger gPalette, gReplies, gOrder;      // gPalette: the one in use (Classic when the theme one cannot be had)
static CGFloat gBlur, gClear;
static CGFloat gBehind = -1;                      // how bright the screen behind the sheet is; below 0 = not known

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

static CGFloat WPLuminance(uint32_t rgb) {
    CGFloat c[3] = { ((rgb >> 16) & 0xFF) / 255.0, ((rgb >> 8) & 0xFF) / 255.0, (rgb & 0xFF) / 255.0 };
    for (int i = 0; i < 3; i++) c[i] = c[i] <= 0.04045 ? c[i] / 12.92 : pow((c[i] + 0.055) / 1.055, 2.4);
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
}
static CGFloat WPContrast(uint32_t a, uint32_t b) {
    CGFloat x = WPLuminance(a), y = WPLuminance(b);
    return (MAX(x, y) + 0.05) / (MIN(x, y) + 0.05);
}

// A dark palette from the one colour that makes an icon theme what it is (Miso Noir's gold, say): a near-black
// with a breath of that colour for the sheet, deeper shades of it for chips and borders, a warm white for text,
// the colour itself for the picked chip. A dull key colour is lifted until it reads on the dark sheet.
static void WPThemePaletteFrom(uint32_t key) {
    for (int i = 0; i < 12 && WPLuminance(key) < 0.22; i++) key = WPBlend(key, 0xFFFFFF, 0.12);
    uint32_t bg = WPBlend(0x000000, key, 0.055), card = WPBlend(0x000000, key, 0.15), stroke = WPBlend(0x000000, key, 0.42);
    uint32_t sub = WPBlend(key, 0xD8D8D8, 0.45), text = WPBlend(0xFFFFFF, key, 0.10);
    uint32_t link = key;
    for (int i = 0; i < 12 && WPContrast(link, bg) < 5.0; i++) link = WPBlend(link, 0xFFFFFF, 0.12);
    gThemePalette = (WPPalette){ "Icon theme", { bg, card, stroke, sub, text, key }, sub, key,
                                 WPContrast(0x000000, key) >= WPContrast(0xFFFFFF, key) ? bg : 0xFFFFFF, link };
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
    uint32_t key = 0;
    NSString *themeName = nil;
    gThemeOK = [WPLook iconThemeKey:&key name:&themeName];
    gThemeTitle = themeName.length ? [themeName copy] : nil;
    if (gThemeOK) WPThemePaletteFrom(key);
    v = WPNumber(@"plusPalette");      gPalette = v ? MAX((NSInteger)0, MIN((NSInteger)kWPPaletteCount - 1, v.integerValue)) : 0;
    if (gPalette == kWPThemeIndex && !gThemeOK) gPalette = 0;       // the theme was switched off: Classic until it is back
    v = WPNumber(@"plusGlass");        gGlass = v ? v.boolValue : YES;
    v = WPNumber(@"plusGlassBlur");    gBlur = v ? MAX(0.0, MIN(1.0, v.doubleValue)) : 0.6;
    v = WPNumber(@"plusGlassClear");   gClear = v ? MAX(0.0, MIN(1.0, v.doubleValue)) : 0.35;
    v = WPNumber(@"plusGlassSystem");  gSystemBlur = v ? v.boolValue : NO;
    v = WPNumber(@"plusGlassAuto");    gGlassAuto = v ? v.boolValue : YES;
    v = WPNumber(@"plusStayOpen");     gStayOpen = v ? v.boolValue : NO;
    v = WPNumber(@"plusFavourites");   gFavourites = v ? v.boolValue : YES;
    v = WPNumber(@"plusTapWrites");    gTapWrites = v ? v.boolValue : YES;
    v = WPNumber(@"plusReplyCount");   gReplies = (v && v.integerValue == 3) ? 3 : 5;
    v = WPNumber(@"plusVibeOrder");    gOrder = (v && v.integerValue > 0 && v.integerValue < WPVibeOrderCount) ? v.integerValue : 0;
}

static const WPPalette *WPNow(void) {
    if (!gLoaded) [WPStyle reload];
    return gPalette == kWPThemeIndex ? &gThemePalette : &kWPPalettes[gPalette];
}
static const WPPalette *WPPaletteAt(NSInteger index) {     // nil: no such palette (or no icon theme to make one from)
    WPNow();
    if (index == kWPThemeIndex) return gThemeOK ? &gThemePalette : NULL;
    return (index >= 0 && index < kWPFixedCount) ? &kWPPalettes[index] : NULL;
}

#pragma mark - colours

+ (NSInteger)paletteCount { return kWPPaletteCount; }
+ (NSInteger)palette { WPNow(); return gPalette; }
+ (void)setPalette:(NSInteger)index {
    if (!WPPaletteAt(index)) return;
    WPSave(@"plusPalette", @(index));
    [self reload];
}
// The icon-theme palette goes by the theme's own name; "" = there is no such palette to offer right now.
+ (NSString *)paletteName:(NSInteger)index {
    const WPPalette *p = WPPaletteAt(index);
    if (!p) return @"";
    if (index == kWPThemeIndex && gThemeTitle.length) return gThemeTitle;
    return [NSString stringWithUTF8String:p->name] ?: @"";
}
+ (NSArray<UIColor *> *)paletteColours:(NSInteger)index {
    NSMutableArray<UIColor *> *out = [NSMutableArray array];
    const WPPalette *p = WPPaletteAt(index);
    if (!p) return out;
    for (int i = 0; i < 6; i++) [out addObject:WPColour(p->given[i], 1)];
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
+ (BOOL)glassAuto      { WPNow(); return gGlassAuto; }
+ (void)setGlassAuto:(BOOL)on        { WPSave(@"plusGlassAuto", @(on)); [self reload]; }
+ (void)setBehind:(CGFloat)brightness { gBehind = brightness < 0 ? -1 : MIN(1.0, brightness); }
+ (CGFloat)behind { return gBehind; }

// How solid the tint over the blur is. By hand: what the see-through slider says. By itself: as clear as the screen
// behind allows. The sheet dims that screen to 72 % of itself; light text wants what is under it no brighter than
// about 30 % grey, dark text (Classic on a light phone) no darker than about 74 %. So a dark chat gets a clear
// pane, a white profile page a more solid one, and the words read either way.
+ (CGFloat)tintOnLight:(BOOL)light clear:(CGFloat)clear {
    WPNow();
    if (!gGlassAuto) return MAX(0.06, MIN(0.96, 1 - clear));
    CGFloat seen = 0.72 * (gBehind < 0 ? 0.6 : gBehind), need = 0;
    if (light) { if (seen < 0.74) need = (0.74 - seen) / (1 - seen); }
    else       { if (seen > 0.30) need = (seen - 0.30) / (seen - 0.08); }
    return MAX(0.34, MIN(0.90, need + 0.04));
}

#pragma mark - writing

+ (BOOL)tapWrites { WPNow(); return gTapWrites; }
+ (void)setTapWrites:(BOOL)on { WPSave(@"plusTapWrites", @(on)); [self reload]; }
+ (NSInteger)replyCount { WPNow(); return gReplies; }
+ (void)setReplyCount:(NSInteger)count { WPSave(@"plusReplyCount", @(count == 3 ? 3 : 5)); [self reload]; }
+ (BOOL)stayOpen { WPNow(); return gStayOpen; }
+ (void)setStayOpen:(BOOL)on { WPSave(@"plusStayOpen", @(on)); [self reload]; }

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

+ (BOOL)favourites { WPNow(); return gFavourites; }
+ (void)setFavourites:(BOOL)on { WPSave(@"plusFavourites", @(on)); [self reload]; }

// Which vibes go on top when the rest is folded away: the first of my own order or of the last used when one of
// those is the order picked, otherwise the most used (the built-in order breaks ties, so a new install shows
// the first vibes of the list).
+ (NSArray<NSNumber *> *)favouritesFrom:(NSArray<NSNumber *> *)modes {
    WPVibeOrder order = [self vibeOrder];
    if (order != WPVibeOrderCustom && order != WPVibeOrderRecent) order = WPVibeOrderMostUsed;
    return [self arrange:modes order:order];
}

+ (NSString *)diagnostics {
    WPNow();
    return [NSString stringWithFormat:@"palette %@%@; glass %@, blur %d%%, see-through %@; a tap on a vibe %@; %ld replies; "
            @"vibes in order: %@; favourites on top: %@; after a copy the sheet %@",
            [self paletteName:gPalette], gThemeOK ? @"" : @" (no icon theme found)",
            gGlass ? (gSystemBlur ? @"on (system material)" : @"on") : @"off", (int)lround(gBlur * 100),
            gGlassAuto ? [NSString stringWithFormat:@"by itself (behind: %@)",
                          gBehind < 0 ? @"not known" : [NSString stringWithFormat:@"%d%% bright", (int)lround(gBehind * 100)]]
                       : [NSString stringWithFormat:@"%d%%", (int)lround(gClear * 100)],
            gTapWrites ? @"writes" : @"only picks it", (long)gReplies, [self orderName:(WPVibeOrder)gOrder],
            gFavourites ? @"yes" : @"no", gStayOpen ? @"stays open" : @"closes"];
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
    BOOL light = ![WPStyle forcesDark] && self.traitCollection.userInterfaceStyle != UIUserInterfaceStyleDark;
    CGFloat tint = [WPStyle tintOnLight:light clear:clear];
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
