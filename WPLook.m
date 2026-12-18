/*  WPLook.m — how the floating bubble is drawn.

    Classic: the Wingman disc (deep night, purple ring, the wing emoji). Themed: the same bubble in the manner of
    the SnowBoard icon theme in use: the theme's line colour for the ring and a line-drawn wing, its fill colour
    for the disc, so the bubble sits on the screen like one of the theme's own icons. The colours are read off
    one of the theme's icons; a theme can also ship its own Wingman icon
    (IconBundles/com.adarsh.wingmanplus-large.png), which is then used as it is.
    Everything is drawn on a 100 x 100 grid and scaled to the bubble. Main thread only.                        */

#import "WPlus.h"

typedef struct { CGFloat r, g, b; } WPRGB;
typedef struct { double r, g, b; int n; } WPSum;

static const WPRGB kWPBlack  = { 0, 0, 0 }, kWPWhite = { 1, 1, 1 };
static const WPRGB kWPNight  = { 0x1B / 255.0, 0x1B / 255.0, 0x26 / 255.0 };    // the classic disc
static const WPRGB kWPPurple = { 0x7C / 255.0, 0x5C / 255.0, 0xFF / 255.0 };    // the classic ring

static WPRGB WPMix(WPRGB a, WPRGB b, CGFloat t) {
    return (WPRGB){ a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
}
static CGFloat WPLum(WPRGB c) { return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b; }
static void WPAdd(WPSum *s, WPRGB c) { s->r += c.r; s->g += c.g; s->b += c.b; s->n++; }
static WPRGB WPMean(WPSum s) {
    if (s.n == 0) return kWPBlack;
    return (WPRGB){ (CGFloat)(s.r / s.n), (CGFloat)(s.g / s.n), (CGFloat)(s.b / s.n) };
}
static NSString *WPHexText(WPRGB c) {
    return [NSString stringWithFormat:@"#%02X%02X%02X", (int)lround(c.r * 255), (int)lround(c.g * 255),
            (int)lround(c.b * 255)];
}
// One solid pixel of an RGBA8 premultiplied bitmap, as plain colour.
static WPRGB WPPixel(const uint8_t *p) {
    CGFloat a = p[3] / 255.0;
    if (a <= 0) return kWPBlack;
    return (WPRGB){ MIN(1, p[0] / 255.0 / a), MIN(1, p[1] / 255.0 / a), MIN(1, p[2] / 255.0 / a) };
}

static BOOL gLoaded, gThemed, gFound;    // gFound: an icon theme's colours were read; gThemed: the bubble wears them
static WPRGB gLine0, gLine1, gFill0, gFill1, gInner0, gInner1, gEdge;   // line: top left to bottom right
static UIImage *gOwnIcon;                // the theme's own Wingman icon, when it has one
static NSString *gThemeName, *gNote;

// The theme's line colour (its bright part; the two ends of its gradient are the means of the top left and the
// bottom right) and its fill colour (the dark inside of its shapes, without the black hairlines), read off one
// icon at 128 x 128. Tried on the Messages icon of ten installed themes before it shipped.
static BOOL WPReadColours(UIImage *img, NSString **kind) {
    enum { N = 128 };
    if (!img.CGImage) return NO;
    uint8_t *px = calloc(N * N * 4, 1);
    if (!px) return NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, N, N, 8, N * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(px); return NO; }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), img.CGImage);     // row 0 of px is the top of the icon
    CGContextRelease(ctx);

    CGFloat lo = 1, hi = 0;
    int solid = 0;
    for (int i = 0; i < N * N; i++) {
        const uint8_t *p = px + i * 4;
        if (p[3] < 230) continue;
        CGFloat l = WPLum(WPPixel(p));
        if (l < lo) lo = l;
        if (l > hi) hi = l;
        solid++;
    }
    if (solid < 200) { free(px); return NO; }                         // next to nothing drawn in it
    CGFloat rng = hi - lo, cut = lo + rng * 0.45;
    WPSum bright = {0, 0, 0, 0}, dark = {0, 0, 0, 0}, all = {0, 0, 0, 0};
    for (int i = 0; i < N * N; i++) {
        const uint8_t *p = px + i * 4;
        if (p[3] < 230) continue;
        WPRGB c = WPPixel(p);
        WPAdd(&all, c);
        if (WPLum(c) > cut) WPAdd(&bright, c); else WPAdd(&dark, c);
    }
    WPRGB mb = WPMean(bright), md = WPMean(dark);
    // two tones (a line and something dark behind it) or one (a glyph on nothing, or a flat tile)
    BOOL two = rng >= 0.16 && bright.n > 0 && dark.n > 0 && WPLum(md) < 0.55 * WPLum(mb);
    WPSum a = {0, 0, 0, 0}, b = {0, 0, 0, 0}, band = {0, 0, 0, 0};
    for (int y = 0; y < N; y++) {
        for (int x = 0; x < N; x++) {
            const uint8_t *p = px + (y * N + x) * 4;
            if (p[3] < 230) continue;
            WPRGB c = WPPixel(p);
            CGFloat l = WPLum(c);
            if (!two || l > cut) {
                CGFloat t = (CGFloat)(x + y) / (2.0 * (N - 1));
                if (t < 0.42) WPAdd(&a, c); else if (t > 0.58) WPAdd(&b, c);
            } else if (l >= lo + rng * 0.08 && l <= lo + rng * 0.30) {
                WPAdd(&band, c);
            }
        }
    }
    free(px);

    WPRGB line = two ? mb : WPMean(all), fill;
    gLine0 = a.n >= 30 ? WPMean(a) : WPMix(line, kWPWhite, 0.15);
    gLine1 = b.n >= 30 ? WPMean(b) : WPMix(line, kWPBlack, 0.15);
    NSString *what;
    if (two) {
        if (band.n * 5 >= dark.n && band.n >= 30) { fill = WPMean(band); what = @"line and fill"; }
        else { fill = md; what = @"line on a dark shape"; }
    } else if (WPLum(line) < 0.30) {                                  // a dark flat icon: that is the fill
        fill = line;
        gLine0 = WPMix(line, kWPWhite, 0.88); gLine1 = WPMix(line, kWPWhite, 0.62);
        what = @"flat dark icon";
    } else {                                                          // a glyph on nothing: its own colour, darkened
        fill = WPMix(line, kWPBlack, 0.80);
        what = @"line only";
    }
    gFill0 = WPMix(fill, kWPWhite, 0.05); gFill1 = WPMix(fill, kWPBlack, 0.22);
    gInner0 = WPMix(fill, line, 0.20);    gInner1 = WPMix(gInner0, kWPBlack, 0.18);
    gEdge = WPMix(fill, kWPBlack, 0.70);
    if (kind) *kind = what;
    return YES;
}

// Where the jailbreak's files are: RootHide's hidden root, /var/jb, or the plain file system.
static NSString *WPRoot(void) {
    NSString *jb = [WMSettings jailbreakRoot];
    if (jb.length) return jb;
    return [[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/Library/Themes"] ? @"/var/jb" : @"";
}

static void WPGradient(CGContextRef c, WPRGB a, WPRGB b, CGFloat alpha) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[8] = { a.r, a.g, a.b, alpha, b.r, b.g, b.b, alpha };
    CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    if (g) {
        CGContextDrawLinearGradient(c, g, CGPointMake(0, 0), CGPointMake(100, 100),
                                    kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(g);
    }
    CGColorSpaceRelease(cs);
}
static void WPFill(CGContextRef c, UIBezierPath *p, WPRGB a, WPRGB b, CGFloat alpha) {
    CGContextSaveGState(c);
    CGContextAddPath(c, p.CGPath);
    CGContextClip(c);
    WPGradient(c, a, b, alpha);
    CGContextRestoreGState(c);
}
static void WPStroke(CGContextRef c, UIBezierPath *p, CGFloat width, WPRGB a, WPRGB b) {
    CGContextSaveGState(c);
    CGContextAddPath(c, p.CGPath);
    CGContextSetLineWidth(c, width);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextReplacePathWithStrokedPath(c);
    CGContextClip(c);
    WPGradient(c, a, b, 1);
    CGContextRestoreGState(c);
}

// A wing as one closed line: the shoulder at the left, three feathers with their tips to the right.
static UIBezierPath *WPWing(void) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(23, 50)];
    [p addCurveToPoint:CGPointMake(81, 35) controlPoint1:CGPointMake(24, 28) controlPoint2:CGPointMake(60, 24)];
    [p addCurveToPoint:CGPointMake(57, 45) controlPoint1:CGPointMake(85, 44) controlPoint2:CGPointMake(70, 47)];
    [p addCurveToPoint:CGPointMake(49, 57) controlPoint1:CGPointMake(82, 50) controlPoint2:CGPointMake(73, 65)];
    [p addCurveToPoint:CGPointMake(38, 67) controlPoint1:CGPointMake(70, 62) controlPoint2:CGPointMake(60, 76)];
    [p addCurveToPoint:CGPointMake(23, 50) controlPoint1:CGPointMake(28, 68) controlPoint2:CGPointMake(22, 60)];
    [p closePath];
    return p;
}

@implementation WPLook

+ (void)reload {
    gLoaded = YES; gThemed = NO; gFound = NO; gOwnIcon = nil; gThemeName = nil;
    gNote = @"classic look (theme matching is off)";
    BOOL wanted = [WMSettings shared].plusBubbleThemed;     // the sheet's icon-theme palette reads the colours either way
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = WPRoot();
    NSDictionary *prefs = nil;
    for (NSString *base in @[ root, @"" ]) {
        prefs = [NSDictionary dictionaryWithContentsOfFile:
                 [base stringByAppendingString:@"/var/mobile/Library/Preferences/com.spark.snowboardprefs.plist"]];
        if (prefs) break;
    }
    id items = prefs[@"ActiveMenuItems"];
    NSArray *active = [items isKindOfClass:[NSArray class]] ? items : nil;
    if (active.count == 0) {
        gNote = prefs ? @"classic look (SnowBoard has no theme switched on)" : @"classic look (no SnowBoard settings found)";
        return;
    }
    NSArray<NSString *> *refs = @[ @"com.apple.MobileSMS", @"net.whatsapp.WhatsApp", @"com.apple.mobilephone",
                                   @"com.apple.mobilesafari", @"com.apple.Preferences", @"com.apple.mobilemail",
                                   @"com.apple.camera" ];
    for (id item in active) {                                         // SnowBoard's own order: the first wins
        if (![item isKindOfClass:[NSString class]]) continue;
        NSString *theme = item;
        NSString *dir = [[root stringByAppendingString:theme] stringByAppendingPathComponent:@"IconBundles"];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;    // badges, dock, wallpaper: no icons
        UIImage *own = nil;
        for (NSString *suffix in @[ @"-large.png", @"@3x.png", @"@2x.png", @".png" ]) {
            own = [UIImage imageWithContentsOfFile:[dir stringByAppendingFormat:@"/com.adarsh.wingmanplus%@", suffix]];
            if (own) break;
        }
        UIImage *ref = own;
        NSString *from = own ? @"its own Wingman icon" : nil;
        for (NSString *bid in refs) {
            if (ref) break;
            ref = [UIImage imageWithContentsOfFile:[dir stringByAppendingFormat:@"/%@-large.png", bid]];
            if (ref) from = [bid stringByAppendingString:@"-large.png"];
        }
        if (!ref) {
            NSArray<NSString *> *files = [[fm contentsOfDirectoryAtPath:dir error:nil]
                                          sortedArrayUsingSelector:@selector(compare:)];
            for (NSString *f in files) {
                if (![f.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
                ref = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:f]];
                if (ref) { from = f; break; }
            }
        }
        NSString *kind = nil;
        if (!ref || !WPReadColours(ref, &kind)) continue;
        gFound = YES; gThemed = wanted; gOwnIcon = wanted ? own : nil;
        gThemeName = [theme.lastPathComponent stringByDeletingPathExtension];
        gNote = [NSString stringWithFormat:@"%@theme '%@', colours from %@ (%@): line %@ to %@, fill %@",
                 wanted ? @"" : @"classic look (theme matching is off); ", gThemeName, from,
                 kind, WPHexText(gLine0), WPHexText(gLine1), WPHexText(gFill0)];
        return;
    }
    gNote = @"classic look (none of SnowBoard's active themes has icons)";
}

+ (UIImage *)bubbleImageOfSize:(CGFloat)side recording:(BOOL)recording {
    if (!gLoaded) [self reload];
    if (side < 1) return nil;
    BOOL themed = gThemed;
    UIImage *own = gOwnIcon;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGContextRef c = rc.CGContext;
        CGContextScaleCTM(c, side / 100.0, side / 100.0);
        if (!themed) {                                                // the Wingman disc as it always was
            UIBezierPath *disc = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 100, 100)];
            UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(1.9, 1.9, 96.2, 96.2)];
            if (recording) {                                          // purple and a white ring: capturing
                WPFill(c, disc, kWPPurple, kWPPurple, 1);
                WPStroke(c, ring, 3.8, kWPWhite, kWPWhite);
                return;
            }
            WPFill(c, disc, kWPNight, kWPNight, 0.93);
            WPStroke(c, ring, 3.8, kWPPurple, kWPPurple);
            NSDictionary *attrs = @{ NSFontAttributeName: [UIFont systemFontOfSize:46] };
            NSString *wing = @"🪽";
            CGSize sz = [wing sizeWithAttributes:attrs];
            [wing drawAtPoint:CGPointMake((100 - sz.width) / 2, (100 - sz.height) / 2) withAttributes:attrs];
            return;
        }
        if (own && !recording) { [own drawInRect:CGRectMake(0, 0, 100, 100)]; return; }
        // In the theme's manner: a line with a hairline either side, a dark inside. While capturing the disc
        // turns to the line colour and the frame count is written on it in the fill colour.
        UIBezierPath *disc = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(4, 4, 92, 92)];
        WPFill(c, disc, recording ? gLine0 : gFill0, recording ? gLine1 : gFill1, 1);
        WPStroke(c, disc, 5.6 + 1.6, gEdge, gEdge);
        WPStroke(c, disc, 5.6, gLine0, gLine1);
        if (recording) return;
        UIBezierPath *wing = WPWing();
        WPFill(c, wing, gInner0, gInner1, 1);
        WPStroke(c, wing, 4.4 + 1.6, gEdge, gEdge);
        WPStroke(c, wing, 4.4, gLine0, gLine1);
    }];
}

+ (UIColor *)countColor {
    if (!gLoaded) [self reload];
    return gThemed ? [UIColor colorWithRed:gFill1.r green:gFill1.g blue:gFill1.b alpha:1] : UIColor.whiteColor;
}

+ (CGFloat)bubbleAlpha { return [WMSettings shared].plusBubbleOpacity; }

+ (NSString *)themeName {
    if (!gLoaded) [self reload];
    return gThemed ? gThemeName : nil;
}

// The colour that makes the icon theme in use what it is: its line colour, or its fill where that is the brighter
// of the two. For the reply sheet's icon-theme palette. NO when SnowBoard has no icon theme switched on.
+ (BOOL)iconThemeKey:(uint32_t *)key name:(NSString **)name {
    if (!gLoaded) [self reload];
    if (!gFound) return NO;
    WPRGB line = WPMix(gLine0, gLine1, 0.5);
    WPRGB pick = WPLum(line) >= WPLum(gFill0) ? line : gFill0;
    if (key) *key = ((uint32_t)lround(MAX(0, MIN(1, pick.r)) * 255) << 16) | ((uint32_t)lround(MAX(0, MIN(1, pick.g)) * 255) << 8)
                  | (uint32_t)lround(MAX(0, MIN(1, pick.b)) * 255);
    if (name) *name = gThemeName;
    return YES;
}

+ (NSString *)diagnostics {
    if (!gLoaded) [self reload];
    NSString *root = WPRoot();
    return [NSString stringWithFormat:@"jailbreak root %@; %@; transparency %d%%", root.length ? root : @"(plain file system)",
            gNote, (int)lround((1 - [self bubbleAlpha]) * 100)];
}

@end
