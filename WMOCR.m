/*  WMOCR.m — reads Wingman's captures on the phone (Apple Vision) and turns
    them into a short "THEM: / ME:" transcript. Sending text instead of the
    image is far cheaper and makes who-said-what exact.

    RULESET (applied to every line, always):
      - right-side bubbles = ME, left-side bubbles = THEM
      - WhatsApp/Signal/Instagram encryption + system notices are dropped
      - timestamps, ticks, date separators, header and input bar dropped
      - the keyboard, the words suggested above it and the box I type in dropped (1.0.66)
      - a bubble with no words (a photo, a sticker, emoji) still counts as a message (1.0.66) */

#import "Wingman.h"
#import <Vision/Vision.h>
#import <objc/runtime.h>

// QuoteName: the contact's name (or 'You') that WhatsApp-style apps print above a quoted message.
// Bar: the message I swiped to answer, shown in a bar over the box I type in (never a message of its own).
// Quote: the quoted words under such a name, inside the bubble that answers them (the words of the side the name
// names, never the bubble's own).
typedef NS_ENUM(NSInteger, WMSpeaker) { WMSpeakerThem, WMSpeakerMe, WMSpeakerNotice, WMSpeakerQuoteName, WMSpeakerBar, WMSpeakerQuote };

static NSMutableString *gWMDebug;     // see setDebugSink:

@implementation WMOCR

+ (void)setDebugSink:(NSMutableString *)sink { gWMDebug = sink; }

#pragma mark - ignore ruleset

+ (BOOL)isSystemNotice:(NSString *)line {
    NSString *l = [[line lowercaseString] stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (l.length == 0) return YES;

    static NSArray *phrases;
    static NSRegularExpression *dateRx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        phrases = @[
            // end-to-end encryption banners / placeholders
            @"end-to-end encrypted", @"end to end encrypted", @"end-to-end encryption",
            @"end-to-end-encrypted", @"messages and calls are", @"no one outside of this chat",
            @"not even whatsapp", @"can read or listen to them", @"tap to learn more",
            @"waiting for this message", @"this may take a while", @"check your phone",
            @"secured with end", @"encrypted messages",
            @"are now end-to-end", @"only people in this chat", @"listen to, or share",
            @"or share them", @"can read, listen", @"learn more.",
            // security / key changes
            @"security code", @"your security code with", @"tap to verify",
            // deleted / disappearing / timer
            @"this message was deleted", @"you deleted this message", @"message was deleted",
            @"disappearing messages", @"turned on disappearing", @"turned off disappearing",
            @"message timer", @"view once",
            // business / meta notices
            @"uses a secure service from meta", @"this chat is with a business",
            @"this business uses", @"official business account",
            // misc system rows
            @"unread message", @"pinned a message", @"you blocked this contact",
            @"you unblocked this contact", @"changed their phone number",
            @"joined using this group", @"created group", @"tap to view",
        ];
        NSString *mon = @"(jan|january|feb|february|mar|march|apr|april|may|jun|june|jul|july|aug|august|sep|sept|september|oct|october|nov|november|dec|december)";
        NSString *pat = [NSString stringWithFormat:
            @"^(today|yesterday|monday|tuesday|wednesday|thursday|friday|saturday|sunday"
             "|(mon|tue|wed|thu|fri|sat|sun)[a-z]*,? \\d{1,2} %1$@( \\d{4})?"
             "|\\d{1,2} %1$@( \\d{4})?|%1$@ \\d{1,2},?( \\d{4})?"
             "|\\d{1,2}/\\d{1,2}/\\d{2,4}"
             "|\\d{1,2}:\\d{2}( ?(am|pm))?)$", mon];
        dateRx = [NSRegularExpression regularExpressionWithPattern:pat options:0 error:nil];
    });
    for (NSString *p in phrases) if ([l containsString:p]) return YES;
    if ([dateRx firstMatchInString:l options:0 range:NSMakeRange(0, l.length)]) return YES;
    // lone lock / tick / dot glyphs
    if (l.length <= 2 && ![l rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].length) return YES;
    return NO;
}

// The notices an app prints INSIDE a bubble, where a message would be: never somebody's words, on either side of
// the screen. Everything else isSystemNotice: knows (a day, a date, the banners) is printed in the MIDDLE.
+ (BOOL)_isBubbleNotice:(NSString *)line {
    NSString *l = [[line lowercaseString] stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    for (NSString *p in @[@"waiting for this message", @"this may take a while", @"check your phone", @"learn more.",
                          @"this message was deleted", @"you deleted this message", @"message was deleted",
                          @"view once", @"tap to view"])
        if ([l containsString:p]) return YES;
    return NO;
}

// A piece of a line of words: letters in it, and no time, notice or banner (those stand apart from the words).
+ (BOOL)_isPieceOfWords:(NSString *)s {
    return [s rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]].length && ![self _isTimeOnly:s]
        && ![self isSystemNotice:s] && ![self _isBubbleNotice:s];
}

+ (NSString *)_clean:(NSString *)s {
    static NSRegularExpression *trailTime, *media;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        trailTime = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*(edited\\s*)?(\\d{1,2}:\\d{2}\\s*(am|pm)?|\\d{1,2}[:'.]{1,2}\\d{2}\\s*(am|pm))\\s*[\\u2713\\u2714vVJ/]*\\s*$"
                                                              options:NSRegularExpressionCaseInsensitive error:nil];
        media = [NSRegularExpression regularExpressionWithPattern:
            @"\\(\\s*\\d+(\\.\\d+)?\\s*(kb|mb|gb)\\s*\\)"
                                                          options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSString *t = [trailTime stringByReplacingMatchesInString:s options:0
                                                        range:NSMakeRange(0, s.length) withTemplate:@""];
    if ([media firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]) return @"[photo/video]";
    return [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

#pragma mark - per frame

typedef struct { CGFloat minX, maxX, top, bottom; } WMBox;

// A line that is nothing but a time stamp (WhatsApp prints one inside each bubble; ticks may be read as letters,
// and the colon as two marks: "9.'41PM" came out as a message of mine between two of hers, 1.0.97).
+ (BOOL)_isTimeOnly:(NSString *)s {
    static NSRegularExpression *rx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rx = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\d{1,2}[:'.]{1,2}\\d{2}\\s*(am|pm)?.{0,3}$"
                                                       options:NSRegularExpressionCaseInsensitive error:nil];
    });
    return s.length && [rx firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
}

// The same word but for one letter changed, added or dropped ("seni" for sent, "ch8t" for chat).
static BOOL WMOneOff(NSString *a, NSString *b) {
    NSUInteger la = a.length, lb = b.length, i = 0, j = 0, diff = 0;
    if (la > lb + 1 || lb > la + 1) return NO;
    while (i < la && j < lb) {
        if ([a characterAtIndex:i] == [b characterAtIndex:j]) { i++; j++; continue; }
        if (++diff > 1) return NO;
        if (la > lb) i++;
        else if (lb > la) j++;
        else { i++; j++; }
    }
    return diff + (la - i) + (lb - j) <= 1;
}

// How many letters and digits a line has.
static NSUInteger WMLetters(NSString *s) {
    NSCharacterSet *keep = [NSCharacterSet alphanumericCharacterSet];
    NSUInteger k = 0;
    for (NSUInteger i = 0; i < s.length; i++) if ([keep characterIsMember:[s characterAtIndex:i]]) k++;
    return k;
}

// One bubble, one speaker: its widest line shows which side the bubble hugs. `lead` keeps, for each of its lines,
// which line that was.
static void WMSettleBubble(NSMutableArray<NSNumber *> *bubble, NSMutableArray<NSNumber *> *who, NSArray *lines,
                           NSInteger *lead) {
    if (bubble.count > 1) {
        NSInteger widest = [bubble[0] integerValue];
        CGFloat best = -1;
        for (NSNumber *k in bubble) {
            NSDictionary *ln = lines[(NSUInteger)k.integerValue];
            CGFloat width = [ln[@"maxX"] doubleValue] - [ln[@"minX"] doubleValue];
            if (width > best) { best = width; widest = k.integerValue; }
        }
        NSNumber *speaker = who[(NSUInteger)widest];
        for (NSNumber *k in bubble) {
            who[(NSUInteger)k.integerValue] = speaker;
            lead[k.integerValue] = widest;
        }
    }
    [bubble removeAllObjects];
}

#pragma mark - the keyboard and the box I type in

/*  A capture is the whole screen. With the keyboard up it also holds the keyboard, the row of suggested words above
    it and the box I type in, and up to 1.0.65 all of that was read as chat: "return" came out as my latest message
    and "123" as theirs, so the prompt was told that I had spoken last and her real last messages were passed over.
    (Every one of 36 made-up test chats with the keyboard up was misread; the same chats with it down were not.)

    The keyboard is found in the picture itself, not by its words: its long key says "space" up to iOS 18 and
    nothing at all from iOS 26. What every iOS keyboard has is a top row of ten keys of equal width, with the
    keyboard's backdrop between them and at both ends. The picture is brought to 430 pixels wide (about a pixel a
    point) and searched for such a row: one row that shows ten equal runs, and under it at least twenty rows that
    keep ten separate things in those places. (The second test is the looser one on purpose: a themed keyboard
    draws its keys as outlines, and then only the top line of a key is a run.) From there the backdrop is
    followed upwards, past the suggested words, to the edge where the keyboard begins. Everything from one text
    box above that edge down is not chat. Checked on real keyboards of iOS 18.6, 26.5 and 27.2, light and dark,
    with and without suggested words: the edge is found to within 3 points on all of them.

    The tweak knows more than the picture: SpringBoard is told where every app's keyboard is, so each captured
    frame carries the keyboard's top as SpringBoard gave it (+noteKeyboardTop:forFrame:), and that is used first.
    An app may make the box I type in part of its keyboard, and then it is inside what SpringBoard reports; so
    the box above the edge is only cut away when the keys sit right under the edge, where they are if it is not.

    When in doubt it keeps too much, never too little: a word typed in the box may slip through as a message, but
    a real message just above the box is never thrown away.                                                      */

typedef struct {
    BOOL found;
    CGFloat top;          // where the keyboard begins, as a fraction of the picture's height
    CGFloat unit;         // one row of the small picture (about a point), as a fraction of the height
    int votes;            // how many columns saw the top edge (0: it was assumed, or SpringBoard gave it)
    int box;              // rows above the top that are the box I type in (0: the box is inside the keyboard)
    BOOL boxUnplaced;     // the box may sit above the top, but the keys were not seen: only its hint text goes
    const char *how;      // "ten keys", "space and return", "emoji search", "SpringBoard"
} WMKeyboard;

enum { kWMSmallW = 430 };
// The box I type in, measured up from the keyboard: a line of text whose middle is nearer than this is in the box.
// The last line of the last bubble is at least 60 points up (the thinnest box is 44 high), so it is never caught.
static const int kWMBoxRows = 46;

static inline int WMLum(const uint8_t *p) { return (p[0] * 77 + p[1] * 150 + p[2] * 29) >> 8; }
static inline int WMDiff(const uint8_t *a, const uint8_t *b) {
    int d0 = abs((int)a[0] - (int)b[0]), d1 = abs((int)a[1] - (int)b[1]), d2 = abs((int)a[2] - (int)b[2]);
    return MAX(d0, MAX(d1, d2));
}

// The picture at 430 pixels wide, RGBA, top row first. The caller frees it. Upright phone screens only.
static uint8_t *WMSmallBitmap(CGImageRef cg, int *outW, int *outH) {
    size_t w0 = CGImageGetWidth(cg), h0 = CGImageGetHeight(cg);
    if (w0 < 200 || h0 < w0 * 3 / 2) return NULL;
    size_t w = kWMSmallW, h = (size_t)llround((double)h0 * (double)kWMSmallW / (double)w0);
    uint8_t *buf = calloc(w * h, 4);
    if (!buf) return NULL;
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, rgb,
                                             (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(rgb);
    if (!ctx) { free(buf); return NULL; }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), cg);
    CGContextRelease(ctx);
    *outW = (int)w; *outH = (int)h;
    return buf;
}

// How much of a line's box shows the page itself (0 to 1), where `page` is the page's colour: words in a bubble have
// the bubble's colour all round them, words on the page the page's. The small picture (WMSmallBitmap) is read.
static CGFloat WMOnPage(const uint8_t *px, int w, int h, NSDictionary *ln, const uint8_t *page) {
    int x0 = MAX(0, (int)([ln[@"minX"] doubleValue] * w)), x1 = MIN(w - 1, (int)([ln[@"maxX"] doubleValue] * w));
    int y0 = MAX(0, (int)([ln[@"top"] doubleValue] * h)), y1 = MIN(h - 1, (int)([ln[@"bottom"] doubleValue] * h));
    int all = 0, same = 0;
    for (int y = y0; y <= y1; y++)
        for (int x = x0; x <= x1; x += 2) {
            all++;
            if (WMDiff(px + 4 * ((size_t)w * y + x), page) <= 10) same++;
        }
    return all ? (CGFloat)same / all : 0;
}

// The page's colour: what the screen shows at its two edges, down the middle of the chat (no bubble reaches them).
// NO when the two edges do not agree, as on a picture or a pattern behind the chat.
static BOOL WMPageColour(const uint8_t *px, int w, int h, uint8_t *page) {
    int n = 0, ch[3][2][400];
    for (int y = (int)(h * 0.18); y < (int)(h * 0.85) && n < 400; y += 2, n++)
        for (int c = 0; c < 3; c++) {
            ch[c][0][n] = px[4 * ((size_t)w * y + 1) + c];
            ch[c][1][n] = px[4 * ((size_t)w * y + w - 2) + c];
        }
    if (n < 20) return NO;
    int mid[2][3];
    for (int side = 0; side < 2; side++)
        for (int c = 0; c < 3; c++) {                               // the middle value: a stray mark does not move it
            int *v = ch[c][side];
            for (int i = 1; i < n; i++) for (int j = i; j > 0 && v[j - 1] > v[j]; j--) { int t = v[j]; v[j] = v[j - 1]; v[j - 1] = t; }
            mid[side][c] = v[n / 2];
        }
    for (int c = 0; c < 3; c++) {
        if (abs(mid[0][c] - mid[1][c]) > 10) return NO;
        page[c] = (uint8_t)((mid[0][c] + mid[1][c]) / 2);
    }
    page[3] = 255;
    return YES;
}

// One row of the small picture as on and off: on is what differs from the backdrop, and the backdrop is what
// the row shows at its two ends. NO when the two ends do not show one colour.
static BOOL WMRowMask(const uint8_t *row, int w, uint8_t *mask) {
    int l0 = WMLum(row), l1 = WMLum(row + 4), r0 = WMLum(row + 4 * (w - 1)), r1 = WMLum(row + 4 * (w - 2));
    int lo = MIN(MIN(l0, l1), MIN(r0, r1)), hi = MAX(MAX(l0, l1), MAX(r0, r1));
    if (hi - lo > 10) return NO;
    int ref = (l0 + l1 + r0 + r1) / 4;
    for (int x = 0; x < w; x++) mask[x] = abs(WMLum(row + 4 * x) - ref) > 12;
    return YES;
}

// Ten keys: ten runs, each 6 to 11% of the width, starting a tenth of the width apart, from one end to the other.
static BOOL WMTenRuns(const uint8_t *mask, int w, int *starts, int *ends) {
    int n = 0, start = -1, gap = 0;
    for (int x = 0; x < w; x++) {
        if (mask[x]) {
            if (start < 0) start = x;
            gap = 0;
        } else if (start >= 0 && ++gap > 2) {              // a letter's edge can leave a hole of a pixel or two
            if (n >= 10) return NO;
            starts[n] = start; ends[n] = x - gap + 1; n++;
            start = -1; gap = 0;
        }
    }
    if (start >= 0) {
        if (n >= 10) return NO;
        starts[n] = start; ends[n] = w - gap; n++;
    }
    if (n != 10) return NO;
    if (starts[0] > 0.03 * w || ends[9] < 0.97 * w) return NO;
    for (int i = 0; i < 10; i++) {
        int width = ends[i] - starts[i];
        if (width < 0.062 * w || width > 0.108 * w) return NO;
        if (i > 0) {
            int step = starts[i] - starts[i - 1];
            if (step < 0.085 * w || step > 0.115 * w) return NO;
        }
    }
    return YES;
}

// Ten separate things where the ten keys were: nothing in the nine gaps, something close by on both sides of
// each, and something at both ends. True of a filled key on every one of its rows, and of an outlined key too.
static BOOL WMTenThings(const uint8_t *mask, const int *gaps, int w) {
    for (int i = 0; i < 9; i++) {
        int g = gaps[i];
        if (g < 13 || g + 13 > w) return NO;
        if (mask[g - 1] || mask[g] || mask[g + 1]) return NO;
        BOOL left = NO, right = NO;
        for (int x = g - 12; x < g - 1 && !left; x++) left = mask[x];
        for (int x = g + 2; x < g + 13 && !right; x++) right = mask[x];
        if (!left || !right) return NO;
    }
    BOOL first = NO, last = NO;
    for (int x = 0; x < 13 && !first; x++) first = mask[x];
    for (int x = w - 13; x < w && !last; x++) last = mask[x];
    return first && last;
}

// The first row of the keyboard's top row of keys, or -1. A key is some 42 rows high; 20 rows within 60 are
// asked for, so a single odd row of the screen is never taken for a keyboard.
static int WMTopKeyRow(const uint8_t *px, int w, int h) {
    uint8_t mask[kWMSmallW];
    int starts[10], ends[10], gaps[9];
    if (w != kWMSmallW) return -1;
    int y1 = (int)(h * 0.88);
    for (int y = (int)(h * 0.45); y < y1; y++) {
        if (!WMRowMask(px + (size_t)4 * w * y, w, mask) || !WMTenRuns(mask, w, starts, ends)) continue;
        for (int i = 0; i < 9; i++) gaps[i] = (ends[i] + starts[i + 1]) / 2;
        int count = 0;
        for (int yy = y; yy < MIN(y + 60, h); yy++)
            if (WMRowMask(px + (size_t)4 * w * yy, w, mask) && WMTenThings(mask, gaps, w)) count++;
        if (count < 20) continue;
        // The first rows of the keys can be missed: where the keyboard's top corners are round (iOS 26 on), the
        // picture's two ends still show the page there. Go up while the keys stand out from the gaps.
        int top = y;
        while (top > 0) {
            const uint8_t *row = px + (size_t)4 * w * (top - 1);
            int n = 0;
            for (int i = 0; i < 10; i++) {
                int mid = (starts[i] + ends[i]) / 2, g = gaps[MIN(i, 8)];
                if (abs(WMLum(row + 4 * mid) - WMLum(row + 4 * g)) > 12) n++;
            }
            if (n < 8) break;
            top--;
        }
        return top;
    }
    return -1;
}

// Going up column x from row `from`: how many rows up the colour first jumps (against the pixel two rows below),
// looking between minUp and maxUp rows. -1 when it never does.
static int WMEdgeAbove(const uint8_t *px, int w, int h, int x, int from, int minUp, int maxUp) {
    for (int d = minUp; d <= maxUp; d++) {
        int y = from - d;
        if (y < 0 || y + 2 >= h) break;
        if (WMDiff(px + (size_t)4 * (w * y + x), px + (size_t)4 * (w * (y + 2) + x)) > 5) return d;
    }
    return -1;
}

// The edge most columns agree on, give or take two rows; between equals, the one nearer the keys (it keeps more).
static int WMAgreedEdge(const int *found, int n, int *votes) {
    int best = -1, most = 0;
    for (int i = 0; i < n; i++) {
        int v = 0;
        for (int j = 0; j < n; j++) if (abs(found[j] - found[i]) <= 2) v++;
        if (v > most || (v == most && found[i] < best)) { most = v; best = found[i]; }
    }
    *votes = most;
    return best;
}

static char kWMKeyboardKey;

+ (void)noteKeyboardTop:(CGFloat)top forFrame:(UIImage *)frame {
    if (frame && top >= 0) objc_setAssociatedObject(frame, &kWMKeyboardKey, @(top), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#if WM_IN_APP
static char kWMPartKey;

+ (void)notePart:(UIImage *)part of:(UIImage *)page frame:(CGRect)frame {
    if (!part || !page || CGRectIsEmpty(frame)) return;
    objc_setAssociatedObject(part, &kWMPartKey, @{ @"page": page, @"frame": [NSValue valueWithCGRect:frame] }, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static NSDictionary *WMPartNote(UIImage *part) { return part ? objc_getAssociatedObject(part, &kWMPartKey) : nil; }
+ (UIImage *)pageOf:(UIImage *)part { return WMPartNote(part)[@"page"]; }
+ (CGRect)frameOf:(UIImage *)part {
    NSValue *f = WMPartNote(part)[@"frame"];
    return f ? f.CGRectValue : CGRectZero;
}
#endif

// Whether a line lies in the frame I drew: its middle between the frame's top and bottom, and at least half of it (or half
// of the frame, where the frame is the narrower one) from side to side. So a frame need not be exact, and what stands on
// the other side of the same row stays out.
static BOOL WMInside(NSDictionary *line, CGRect only) {
    if (CGRectIsInfinite(only)) return YES;                                      // no frame: all of the screen
    CGFloat mid = ([line[@"top"] doubleValue] + [line[@"bottom"] doubleValue]) / 2;
    if (mid < CGRectGetMinY(only) || mid > CGRectGetMaxY(only)) return NO;
    CGFloat a = [line[@"minX"] doubleValue], b = [line[@"maxX"] doubleValue];
    CGFloat shared = MIN(b, CGRectGetMaxX(only)) - MAX(a, CGRectGetMinX(only));
    return shared >= 0.5 * MIN(b - a, only.size.width);
}

// `known`: the keyboard's top as SpringBoard gave it when the frame was captured (1: no keyboard), or nil.
+ (WMKeyboard)_keyboardIn:(CGImageRef)cg lines:(NSArray<NSDictionary *> *)read known:(NSNumber *)known {
    WMKeyboard kb = { NO, 1.0, 1.0 / 932.0, 0, kWMBoxRows, NO, "" };
    int w = 0, h = 0;
    uint8_t *px = WMSmallBitmap(cg, &w, &h);
    if (!px) return kb;
    kb.unit = 1.0 / (CGFloat)h;
    CGFloat said = known ? known.doubleValue : -1;

    int r0 = WMTopKeyRow(px, w, h);
    if (r0 >= 0) {
        // Ten columns: the two margins, and eight that miss the suggested words (those sit in the middle of each
        // third of the bar). A column that does run into a word sees an edge too early and is outvoted.
        static const double kCols[8] = { 0.045, 0.06, 0.94, 0.955, 0.30, 0.36, 0.64, 0.70 };
        int xs[10], found[10], n = 0;
        xs[0] = 1; xs[1] = w - 2;
        for (int i = 0; i < 8; i++) xs[2 + i] = (int)(kCols[i] * w);
        for (int i = 0; i < 10; i++) {
            int d = WMEdgeAbove(px, w, h, xs[i], r0, 4, 75);
            if (d > 0) found[n++] = d;
        }
        int votes = 0, d = WMAgreedEdge(found, n, &votes);
        kb.found = YES; kb.how = "ten keys";
        if (votes >= 3) { kb.top = (CGFloat)(r0 - d + 1) / h; kb.votes = votes; }
        else kb.top = (CGFloat)(r0 - 8) / h;        // no edge to be seen: taken to begin just above its keys
    } else if (said < 0) {
        // No ten-key row (the picture was scaled oddly, or it is another keyboard). Two things can still be read:
        // the iOS 16 to 18 bottom row ("123" or "ABC", "space", "return" or its like), and the emoji keyboard's
        // search box.
        NSDictionary *space = nil, *emoji = nil;
        for (NSDictionary *ln in read) {
            NSString *t = [[ln[@"t"] lowercaseString] stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            CGFloat top = [ln[@"top"] doubleValue], c = ([ln[@"minX"] doubleValue] + [ln[@"maxX"] doubleValue]) / 2;
            if (top > 0.55 && [t isEqualToString:@"space"] && fabs(c - 0.5) < 0.2) space = ln;
            if (top > 0.5 && [t isEqualToString:@"search emoji"]) emoji = ln;
        }
        BOOL partner = NO;
        if (space) {
            NSArray<NSString *> *left = @[ @"123", @"abc" ];
            NSArray<NSString *> *right = @[ @"return", @"send", @"go", @"search", @"done", @"next", @"join", @"enter" ];
            for (NSDictionary *ln in read) {
                if (fabs([ln[@"top"] doubleValue] - [space[@"top"] doubleValue]) > 0.02) continue;
                NSString *t = [[ln[@"t"] lowercaseString] stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceAndNewlineCharacterSet]];
                if (([left containsObject:t] && [ln[@"maxX"] doubleValue] < 0.3)
                    || ([right containsObject:t] && [ln[@"minX"] doubleValue] > 0.7)) partner = YES;
            }
        }
        if (space && partner) {
            // Up the two margins from the bottom row: on these keyboards the backdrop runs unbroken to the top.
            int from = (int)((([space[@"top"] doubleValue] + [space[@"bottom"] doubleValue]) / 2) * h);
            int a = WMEdgeAbove(px, w, h, 1, from, 150, 300), b = WMEdgeAbove(px, w, h, w - 2, from, 150, 300);
            kb.found = YES; kb.how = "space and return";
            if (a > 0 && b > 0 && abs(a - b) <= 2) { kb.top = (CGFloat)(from - MIN(a, b) + 1) / h; kb.votes = 2; }
            else kb.top = (CGFloat)(from - 200) / h;                // three rows of keys above it, no more assumed
        } else if (emoji) {
            kb.found = YES; kb.how = "emoji search";
            kb.top = [emoji[@"top"] doubleValue] - 17 * kb.unit;
        }
    }
    free(px);

    // SpringBoard's word comes first: it is exact, and it covers keyboards the picture gives no hold on (emoji,
    // numbers, another maker's). Not when the picture shows keys above the place it names: then it is out of date.
    if (said >= 0.35 && said < 0.97 && !(r0 >= 0 && r0 < said * h - 4)) {
        kb.found = YES; kb.top = said; kb.votes = 0; kb.how = "SpringBoard";
        // Keys right under the edge (8 rows, or 53 with suggested words): the box I type in is above the edge.
        // Keys further down: the app made the box part of its keyboard, so it is inside what SpringBoard reported.
        // No keys to be seen (emoji, numbers): it could be either, and only the box's own hint text is dropped.
        kb.box = (r0 >= 0 && r0 - said * h < 60) ? kWMBoxRows : 0;
        kb.boxUnplaced = r0 < 0;
    }
    return kb;
}

// What an empty box to type in says. Only ever tested on a line just above a keyboard (a message can say
// "Say something" too).
+ (BOOL)_isTypingHint:(NSString *)s {
    static NSSet<NSString *> *hints;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        hints = [NSSet setWithArray:@[
            @"message", @"imessage", @"text message", @"rcs message", @"text message sms", @"text message rcs",
            @"send a message", @"send message", @"type a message", @"write a message", @"write a reply",
            @"start a message", @"start a new message", @"new message", @"signal message", @"add a comment",
            @"aa", @"start typing", @"say something", @"send a chat", @"type something", @"your message",
            @"enter message", @"type here", @"message yourself" ]];
    });
    NSMutableString *t = [NSMutableString string];              // letters and single spaces only, lower case
    NSString *l = s.lowercaseString;
    for (NSUInteger i = 0; i < l.length; i++) {
        unichar ch = [l characterAtIndex:i];
        if ([[NSCharacterSet letterCharacterSet] characterIsMember:ch]) [t appendFormat:@"%C", ch];
        else if (t.length && ![t hasSuffix:@" "]) [t appendString:@" "];
    }
    NSString *clean = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return clean.length > 0 && [hints containsObject:clean];
}

// Stands in for a bubble my phone can see but not read (see pass 2b).
static NSString *const kWMNoWords = @"[a bubble my phone could not read: a photo, a sticker, a voice note or emoji]";

// The quote a bubble carries: whose words, the words, and "guess" when the screen did not say whose they are.
static NSDictionary *WMQuoteBox(NSDictionary *quote) {
    if ([quote[@"guess"] boolValue]) return @{ @"who": quote[@"who"], @"t": quote[@"t"], @"guess": @YES };
    return @{ @"who": quote[@"who"], @"t": quote[@"t"] };
}

+ (NSArray<NSDictionary *> *)_messagesInImage:(UIImage *)img fast:(BOOL)fast {
    UIImage *asked = img;
    CGRect only = CGRectInfinite;               // what of it counts
#if WM_IN_APP
    if ([self pageOf:asked]) { img = [self pageOf:asked]; only = [self frameOf:asked]; }
#endif
    CGImageRef cg = img.CGImage;
    if (!cg) return @[];

    VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
    req.recognitionLevel = fast ? VNRequestTextRecognitionLevelFast : VNRequestTextRecognitionLevelAccurate;
    req.usesLanguageCorrection = NO;            // keep Hinglish as typed
    req.recognitionLanguages = @[@"en-US"];
    VNImageRequestHandler *h = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
    BOOL ok = [h performRequests:@[req] error:nil];
    // The accurate reader can fail inside SpringBoard where the fast one works. A text-only model (DeepSeek)
    // then got an empty transcript and said it couldn't read the screen, so fall back to the fast one.
    if (!fast && (!ok || req.results.count == 0)) return [self _messagesInImage:asked fast:YES];
    if (!ok) return @[];

    // every line Vision read (its boxes are normalized, origin bottom-left: turned top-down here)
    NSMutableArray<NSDictionary *> *read = [NSMutableArray array];
    for (VNRecognizedTextObservation *o in req.results) {
        NSString *txt = [o topCandidates:1].firstObject.string;
        if (txt.length == 0) continue;
        CGRect b = o.boundingBox;
        [read addObject:@{ @"t": txt, @"minX": @(CGRectGetMinX(b)), @"maxX": @(CGRectGetMaxX(b)),
                           @"top": @(1.0 - CGRectGetMaxY(b)), @"bottom": @(1.0 - CGRectGetMinY(b)) }];
    }
    [read sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"top"] compare:b[@"top"]];
    }];

    // The keyboard, when one is up, and with it the box I type in: none of that is chat.
    WMKeyboard kb = [self _keyboardIn:cg lines:read known:objc_getAssociatedObject(img, &kWMKeyboardKey)];
    NSMutableIndexSet *typing = [NSMutableIndexSet indexSet];
    if (kb.found) {
        CGFloat boxTop = kb.top - kb.box * kb.unit;
        for (NSUInteger i = 0; i < read.count; i++)
            if (([read[i][@"top"] doubleValue] + [read[i][@"bottom"] doubleValue]) / 2 > boxTop) [typing addIndex:i];
        // Something typed that runs over several lines: the lines stacked on the box's lowest one, a line step
        // apart and starting at the same x. (The last bubble's lines are at least two steps further up.)
        for (BOOL grew = YES; grew; ) {
            grew = NO;
            for (NSUInteger i = 0; i < read.count; i++) {
                if ([typing containsIndex:i]) continue;
                CGFloat top = [read[i][@"top"] doubleValue], x = [read[i][@"minX"] doubleValue];
                for (NSUInteger j = 0; j < read.count; j++) {
                    if (![typing containsIndex:j]) continue;
                    CGFloat below = [read[j][@"top"] doubleValue];
                    if (below >= kb.top) continue;                               // a key or a suggestion
                    if (below - top > 0 && below - top < 30 * kb.unit
                        && fabs([read[j][@"minX"] doubleValue] - x) < 0.03) { [typing addIndex:i]; grew = YES; break; }
                }
            }
        }
        if (gWMDebug) [gWMDebug appendFormat:@"  keyboard (%s): begins at y%.3f, %d columns saw that edge, the box I type "
                       "in is %s; nothing from y%.3f down is chat\n", kb.how, (double)kb.top, kb.votes,
                       kb.box ? "above it" : (kb.boxUnplaced ? "not placed" : "inside it"), (double)boxTop];
    }

    NSMutableArray *lines = [NSMutableArray array];
    NSMutableSet<NSString *> *titles = [NSMutableSet setWithObject:@"you"];   // what a quote is headed with
    for (NSUInteger i = 0; i < read.count; i++) {
        NSDictionary *ln = read[i];
        NSString *txt = ln[@"t"];
        CGFloat top = [ln[@"top"] doubleValue], bottom = [ln[@"bottom"] doubleValue];
        if (top >= 0.05 && top < 0.115 && txt.length <= 40) {    // the app bar: the contact's name lives here
            [titles addObject:[txt.lowercaseString stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceAndNewlineCharacterSet]]];
            // ...often read with bits of the back arrow or photo around it (". I Pooja"), so each word counts too
            for (NSString *part in [txt.lowercaseString componentsSeparatedByCharactersInSet:
                                    [[NSCharacterSet letterCharacterSet] invertedSet]])
                if (part.length >= 3) [titles addObject:part];
        }
        BOOL typed = [typing containsIndex:i];
        if (typed || top < 0.115 || bottom > 0.915) {            // keyboard and box / header, pinned bar, input bar
            if (gWMDebug) [gWMDebug appendFormat:@"  y%.3f-%.3f x%.3f-%.3f %-6s | %@\n", top, bottom,
                           [ln[@"minX"] doubleValue], [ln[@"maxX"] doubleValue], typed ? "TYPING" : "EDGE", txt];
            continue;
        }
        [lines addObject:ln];
    }
    // A keyboard whose keys could not be seen (emoji, numbers): the box may be right above it. What an empty box
    // says ("Message", "Send a message") is dropped there; anything else stays, it may be the last message.
    if (kb.found && kb.boxUnplaced) {
        for (NSInteger i = (NSInteger)lines.count - 1; i >= 0; i--) {
            NSDictionary *ln = lines[(NSUInteger)i];
            CGFloat mid = ([ln[@"top"] doubleValue] + [ln[@"bottom"] doubleValue]) / 2;
            if (mid <= kb.top - kWMBoxRows * kb.unit) break;
            if (![self _isTypingHint:ln[@"t"]]) continue;
            if (gWMDebug) [gWMDebug appendFormat:@"  y%.3f-%.3f x%.3f-%.3f TYPING | %@\n", [ln[@"top"] doubleValue],
                           [ln[@"bottom"] doubleValue], [ln[@"minX"] doubleValue], [ln[@"maxX"] doubleValue], ln[@"t"]];
            [lines removeObjectAtIndex:(NSUInteger)i];
        }
    }
    [lines sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"top"] compare:b[@"top"]];
    }];

    // ── pass 1: classify every line ───────────────────────
    // A system banner is centred with equal margins both sides; chat bubbles
    // are anchored to one side, so even long messages are lopsided.
    NSInteger n = lines.count;
    // The screen's typical line height: lines of one bubble are about 1.5 of these apart (top to top), separate
    // bubbles 2.7 or more. Box heights vary with the letters in a line, so a gap test is unreliable.
    CGFloat lineH = 0.016;
    if (n > 0) {
        NSMutableArray<NSNumber *> *hs = [NSMutableArray arrayWithCapacity:(NSUInteger)n];
        for (NSDictionary *ln in lines) [hs addObject:@([ln[@"bottom"] doubleValue] - [ln[@"top"] doubleValue])];
        [hs sortUsingSelector:@selector(compare:)];
        lineH = MAX(0.008, [hs[(NSUInteger)n / 2] doubleValue]);
    }
    // One line read in pieces. Vision can cut a line where emoji stand, into pieces that overlap or stand an emoji or
    // three apart on one row. Apart, the left piece of a long line of mine was taken for hers and the right piece of
    // hers for mine, and a reply answered my own words as hers (1.0.103, a real Hinge screen). Pieces of words on one
    // row, that close, are one line again. A time or a notice beside the words stays apart.
    for (NSUInteger i = 0; i < lines.count; i++)
        for (NSUInteger j = i + 1; j < lines.count; j++) {
            NSDictionary *a = lines[i], *b = lines[j];
            CGFloat at = [a[@"top"] doubleValue], bt = [b[@"top"] doubleValue];
            if (bt - at >= 0.6 * lineH) break;
            if (fabs((at + [a[@"bottom"] doubleValue]) - (bt + [b[@"bottom"] doubleValue])) / 2 >= 0.35 * lineH) continue;
            BOOL aLeft = [a[@"minX"] doubleValue] <= [b[@"minX"] doubleValue];
            NSDictionary *l = aLeft ? a : b, *r = aLeft ? b : a;
            if ([r[@"minX"] doubleValue] - [l[@"maxX"] doubleValue] > 0.10
                || [r[@"maxX"] doubleValue] <= [l[@"maxX"] doubleValue]
                || ![self _isPieceOfWords:a[@"t"]] || ![self _isPieceOfWords:b[@"t"]]) continue;
            if (gWMDebug) [gWMDebug appendFormat:@"  one line read in two pieces at y%.3f (x%.3f-%.3f and x%.3f-%.3f): "
                           "one line again\n", MIN(at, bt), [l[@"minX"] doubleValue], [l[@"maxX"] doubleValue],
                           [r[@"minX"] doubleValue], [r[@"maxX"] doubleValue]];
            lines[i] = @{ @"t": [NSString stringWithFormat:@"%@ %@", l[@"t"], r[@"t"]], @"minX": l[@"minX"],
                          @"maxX": r[@"maxX"], @"top": @(MIN(at, bt)),
                          @"bottom": @(MAX([a[@"bottom"] doubleValue], [b[@"bottom"] doubleValue])) };
            [lines removeObjectAtIndex:j];
            j = i;                                                 // look again from the joined line
        }
    n = (NSInteger)lines.count;
    NSMutableArray<NSDictionary *> *timeRows = [NSMutableArray array];   // time stamps: the rows they sit on are bubbles
    for (NSDictionary *ln in lines) if ([self _isTimeOnly:ln[@"t"]]) [timeRows addObject:ln];
    NSMutableArray<NSNumber *> *who = [NSMutableArray arrayWithCapacity:n];
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:n];
    BOOL symmetric[n > 0 ? n : 1];
    CGFloat reachOf[n > 0 ? n : 1];                                // how far right a line's bubble reaches (pass 1c)
    NSInteger lead[n > 0 ? n : 1];                                 // its bubble's widest line (pass 1b)
    for (NSInteger i = 0; i < n; i++) {
        NSDictionary *ln = lines[i];
        NSString *raw = ln[@"t"];
        NSString *t = [self _clean:raw];
        [texts addObject:t];
        lead[i] = i;
        CGFloat minX = [ln[@"minX"] doubleValue], maxX = [ln[@"maxX"] doubleValue];
        CGFloat c = (minX + maxX) / 2;
        symmetric[i] = fabs(minX - (1.0 - maxX)) < 0.07 && minX > 0.06;
        NSString *lc = raw.lowercaseString;
        NSString *word = [lc stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        BOOL timeOnRow = NO;                                       // a time stamp beside this line: it is in a bubble
        CGFloat reach = maxX;                                      // ...and the bubble reaches as far as the stamp
        if (![self _isTimeOnly:raw])
            for (NSDictionary *row in timeRows)
                if (fabs([row[@"top"] doubleValue] - [ln[@"top"] doubleValue]) < 0.015) {
                    timeOnRow = YES;
                    reach = MAX(reach, [row[@"maxX"] doubleValue]);
                }
        reachOf[i] = reach;

        // Under a bubble line that starts at the same x, one line step down: the bubble's own last line. A short
        // one can land at dead centre ("...My legs / filed a complaint.") and used to be dropped as a date.
        BOOL continues = NO;
        for (NSInteger j = i - 1; j >= 0 && !continues; j--) {
            CGFloat dy = [ln[@"top"] doubleValue] - [lines[(NSUInteger)j][@"top"] doubleValue];
            if (dy >= 1.9 * lineH) break;
            WMSpeaker above = (WMSpeaker)[who[(NSUInteger)j] integerValue];
            continues = (above == WMSpeakerMe || above == WMSpeakerThem) && dy > 0.3 * lineH
                     && fabs([lines[(NSUInteger)j][@"minX"] doubleValue] - minX) < 0.025;
        }

        // The name above a quote ("You", or the contact's name) is the first line of its bubble and has the quoted
        // words right under it. The same word anywhere else is part of a message: a bubble's last word that
        // wrapped onto a line of its own ("...all the way down for / you" lost its "you"), or a message that is
        // nothing but "You" (lost altogether, and with it who spoke last when it was the newest one).
        BOOL heads = NO;
        if ([titles containsObject:word] && !continues)
            for (NSInteger j = i + 1; j < n && !heads; j++) {
                CGFloat dy = [lines[(NSUInteger)j][@"top"] doubleValue] - [ln[@"top"] doubleValue];
                if (dy >= 1.9 * lineH) break;
                heads = dy > 0.3 * lineH && fabs([lines[(NSUInteger)j][@"minX"] doubleValue] - minX) < 0.06
                     && ![self _isTimeOnly:lines[(NSUInteger)j][@"t"]];
            }

        // What an app prints in the MIDDLE of the screen (a day, a date, the encryption banner, "3 unread
        // messages") is a notice only there. The same words in a bubble are somebody's message: "Saturday", her
        // answer to "which day?", and the last word of "So what are you doing this / Saturday" on a line of its
        // own were being dropped, and with them who spoke last. A bubble's next line is that bubble's, whatever it
        // says. Only a time, a stray mark or what an app prints INSIDE a bubble ("This message was deleted") is
        // a notice wherever it stands.
        BOOL notice = [self isSystemNotice:raw] || t.length == 0 || [self isSystemNotice:t];
        BOOL fixed = t.length == 0 || [self _isTimeOnly:raw] || [self _isTimeOnly:t]
                  || (t.length <= 2 && ![t rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].length);
        if (notice && !fixed && (continues || (fabs(c - 0.5) >= 0.08 && ![self _isBubbleNotice:t]))) notice = NO;

        WMSpeaker w;
        if (notice)
            w = WMSpeakerNotice;
        else if (minX > 0.6 && ([@[@"sent", @"delivered", @"read", @"seen"] containsObject:word]
                                || ([ln[@"bottom"] doubleValue] - [ln[@"top"] doubleValue] < 0.8 * lineH
                                    && (WMOneOff(word, @"sent") || WMOneOff(word, @"seen") || WMOneOff(word, @"read")
                                        || WMOneOff(word, @"delivered")))))
            w = WMSpeakerNotice;                                   // the delivery label under my last bubble, in small
                                                                   // print, maybe read with a letter wrong ("Seni")
        else if ([ln[@"top"] doubleValue] < 0.18 && ([word isEqualToString:@"chat"] || [word isEqualToString:@"profile"]
                                                    || ([word rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]].length
                                                        && (WMOneOff(word, @"chat") || WMOneOff(word, @"profile")))))
            w = WMSpeakerNotice;                                   // Hinge's Chat / Profile tabs (a letter read as a
                                                                   // digit, "Ch8t", was a message of mine)
        else if (heads)
            w = WMSpeakerQuoteName;                                // the name above a quote: not a message
        else if (symmetric[i] && !continues && ([lc containsString:@"encrypt"] || [lc containsString:@"learn more"]))
            w = WMSpeakerNotice;                                   // banner, any wording
        else if (fabs(c - 0.5) < 0.02 && maxX - minX < 0.45 && !timeOnRow && !continues)
            w = WMSpeakerNotice;                                   // a short row at dead centre (dates). 7% off
                                                                   // centre at any width used to count, which
                                                                   // swallowed ordinary bubble lines
        else
            // The side whose edge the line is nearer to. ("Starts in the first 15%" called every message of hers
            // MINE on Hinge, where her bubbles are indented to make room for her photo.)
            w = ((1.0 - reach) < minX) ? WMSpeakerMe : WMSpeakerThem;
        [who addObject:@(w)];
    }

    // ── pass 1b: one bubble, one speaker ──────────────────
    // A bubble's lines start at the same x, one under the other. A short last line of MY bubble sits nearer the
    // left edge than the right and would read as theirs, so the bubble's widest line decides for all of them.
    NSMutableArray<NSNumber *> *bubble = [NSMutableArray array];
    for (NSInteger i = 0; i < n; i++) {
        WMSpeaker w = (WMSpeaker)[who[i] integerValue];
        if (w != WMSpeakerMe && w != WMSpeakerThem) continue;
        if (bubble.count) {
            NSDictionary *p = lines[(NSUInteger)[bubble.lastObject integerValue]];
            BOOL same = fabs([lines[i][@"minX"] doubleValue] - [p[@"minX"] doubleValue]) < 0.025
                     && [lines[i][@"top"] doubleValue] - [p[@"top"] doubleValue] < 1.9 * lineH;
            if (!same) WMSettleBubble(bubble, who, lines, lead);
        }
        [bubble addObject:@(i)];
    }
    WMSettleBubble(bubble, who, lines, lead);

    // ── pass 1c: their bubbles all start at the same x ────
    // Left bubbles are anchored to the left, so every line of theirs starts in one column (my bubbles are anchored
    // to the right and start further in, at varying x). Once that column is found, it decides: a one-line message of
    // mine can be nearer the left edge than the right and still isn't theirs.
    // Close to the column it does not decide alone. Hinge indents her bubbles to make room for her photo and lets mine
    // run nearly the width of the screen, so a long message of mine starts only some 15 points right of her column:
    // everything within 0.04 of it was taken for hers, and the replies answered my own long message as if she had
    // sent it (1.0.101, a made-up copy of a real Hinge chat). A line a little right of her column (more than a
    // reading's wobble) goes by its bubble's widest line: mine when that ends clearly nearer the right edge than it
    // starts from the left. None of hers reaches that far right: her bubbles are no wider than the screen allows.
    NSMutableArray<NSNumber *> *lefts = [NSMutableArray array];
    for (NSInteger i = 0; i < n; i++) {
        if ([who[i] integerValue] != WMSpeakerThem) continue;
        CGFloat x0 = [lines[i][@"minX"] doubleValue], x1 = [lines[i][@"maxX"] doubleValue];
        if ((1.0 - x1) - x0 > 0.05) [lefts addObject:@(x0)];        // plainly nearer the left edge
    }
    if (lefts.count >= 2) {
        [lefts sortUsingSelector:@selector(compare:)];
        CGFloat column = [lefts[lefts.count / 2] doubleValue];
        NSUInteger near = 0;
        for (NSNumber *x in lefts) if (fabs(x.doubleValue - column) < 0.02) near++;
        if (near >= 2 && near * 2 > lefts.count) {
            for (NSInteger i = 0; i < n; i++) {
                WMSpeaker w = (WMSpeaker)[who[i] integerValue];
                if (w != WMSpeakerMe && w != WMSpeakerThem) continue;
                CGFloat x = [lines[i][@"minX"] doubleValue];
                WMSpeaker side = x <= column + 0.04 ? WMSpeakerThem : WMSpeakerMe;
                if (x > column + 0.012 && side == WMSpeakerThem) {
                    NSInteger k = lead[i];
                    if ((1.0 - reachOf[k]) + 0.03 < [lines[(NSUInteger)k][@"minX"] doubleValue]) side = WMSpeakerMe;
                }
                who[i] = @(side);
            }
        }
    }

    // ── pass 2: a banner is one block, drop all of it ─────
    // Any centred line touching a notice line (above or below) is part of the
    // same banner, e.g. "encrypted. Only people in this chat can read, listen"
    // Only a centred notice counts as a banner line. A bubble's time stamp or the "Sent" label under it is a notice
    // too, but sits off to one side; it used to take a centred last line of my own bubble with it.
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSInteger i = 0; i < n; i++) {
            if ([who[i] integerValue] == WMSpeakerNotice || !symmetric[i]) continue;
            CGFloat top = [lines[i][@"top"] doubleValue], bot = [lines[i][@"bottom"] doubleValue];
            for (NSInteger j = MAX(0, i - 1); j <= MIN(n - 1, i + 1); j++) {
                if (j == i || [who[j] integerValue] != WMSpeakerNotice || !symmetric[j]) continue;
                CGFloat jt = [lines[j][@"top"] doubleValue], jb = [lines[j][@"bottom"] doubleValue];
                CGFloat gap = (j < i) ? top - jb : jt - bot;
                if (gap < 0.012) { who[i] = @(WMSpeakerNotice); changed = YES; break; }
            }
        }
    }

    // ── pass 2b: a bubble with no words ───────────────────
    // WhatsApp prints a time in every bubble. A time with no words beside it or just above it is a bubble my
    // phone cannot read: a photo, a sticker, a voice note (its length reads as a time as well) or a message that
    // is only emoji. Up to 1.0.65 such a bubble did not exist for the prompt, so when it was her newest message
    // the prompt was told I had spoken last. It becomes a message of its own, on the side its time sits on.
    NSMutableDictionary<NSNumber *, NSNumber *> *noWords = [NSMutableDictionary dictionary];     // line -> whose
    for (NSInteger i = 0; i < n; i++) {
        NSDictionary *ln = lines[i];
        if (![self _isTimeOnly:ln[@"t"]]) continue;
        CGFloat top = [ln[@"top"] doubleValue], x0 = [ln[@"minX"] doubleValue], x1 = [ln[@"maxX"] doubleValue];
        if (fabs((x0 + x1) / 2 - 0.5) < 0.06) continue;                 // a time at dead centre is a separator row
        BOOL owned = NO;                                                // words on its row, or in the lines above it
        for (NSInteger j = 0; j < n && !owned; j++) {
            WMSpeaker w = (WMSpeaker)[who[j] integerValue];
            if (j == i || (w != WMSpeakerMe && w != WMSpeakerThem)) continue;
            CGFloat dy = top - [lines[j][@"top"] doubleValue];
            owned = dy > -0.015 && dy < 2.4 * lineH;
        }
        if (!owned) noWords[@(i)] = @(x1 > 0.86 ? WMSpeakerMe : WMSpeakerThem);
    }

    // ── pass 2c: the message I swiped to answer ──────────
    // Swiping a message to answer it (WhatsApp) shows the start of it in a bar over the box I type in: the name
    // ('You' for my own words) over the quoted words (Instagram: 'Replying to ...'). Read as chat, the bar became a
    // new message of theirs at the very end: an older message of hers came out as her newest, and every reply
    // answered it as if she had just sent it (1.0.95, made-up WhatsApp chats). A quote INSIDE a bubble has that
    // bubble's own words under it, starting further out to the side, with the bubble's time; the bar has nothing
    // under it but its quoted words, right under the name, and no time.
    NSDictionary *bar = nil;
    NSInteger barAt = -1;
    for (NSInteger i = n - 1; i >= 0 && i >= n - 6; i--) {
        NSString *lc = [[lines[(NSUInteger)i][@"t"] lowercaseString]
                        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([who[(NSUInteger)i] integerValue] == WMSpeakerQuoteName || [lc hasPrefix:@"replying to "]) { barAt = i; break; }
    }
    if (barAt >= 0) {
        NSDictionary *head = lines[(NSUInteger)barAt];
        CGFloat x = [head[@"minX"] doubleValue], prev = [head[@"top"] doubleValue];
        NSMutableArray<NSNumber *> *quoted = [NSMutableArray array];
        BOOL isBar = YES;
        for (NSInteger j = barAt + 1; j < n && isBar; j++) {
            NSDictionary *ln = lines[(NSUInteger)j];
            WMSpeaker w = (WMSpeaker)[who[(NSUInteger)j] integerValue];
            CGFloat top = [ln[@"top"] doubleValue];
            if ([self _isTimeOnly:ln[@"t"]] || noWords[@(j)] != nil) { isBar = NO; break; }   // a time: a bubble
            if (w == WMSpeakerNotice) continue;                                         // the bar's X, a stray mark
            if ((w != WMSpeakerMe && w != WMSpeakerThem) || quoted.count >= 3 || top - prev >= 1.9 * lineH
                || fabs([ln[@"minX"] doubleValue] - x) > 0.008) { isBar = NO; break; }
            for (NSDictionary *row in timeRows)
                if (fabs([row[@"top"] doubleValue] - top) < 0.015) isBar = NO;          // a time on its row
            if (!isBar) break;
            [quoted addObject:@(j)];
            prev = top;
        }
        BOOL counts = WMInside(head, only);
        if (isBar && quoted.count) {
            NSMutableArray<NSString *> *said = [NSMutableArray array];
            for (NSNumber *j in quoted) {
                [said addObject:texts[j.unsignedIntegerValue]];
                who[j.unsignedIntegerValue] = @(WMSpeakerBar);
            }
            who[(NSUInteger)barAt] = @(WMSpeakerBar);
            NSString *lc = [[head[@"t"] lowercaseString]
                            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            BOOL mine = [lc isEqualToString:@"you"] || [lc isEqualToString:@"replying to you"]
                     || [lc isEqualToString:@"replying to yourself"];
            // Which side: the bubble on the screen it quotes decides (WMOCR readFrames); this is the fallback.
            if (counts) bar = @{ @"bar": @YES, @"who": @(mine ? WMSpeakerMe : WMSpeakerThem),
                                 @"t": [said componentsJoinedByString:@" "] };
        }
    }

    // ── pass 2d: a quote inside a bubble ──────────────────
    // A reply that quotes an earlier message (WhatsApp, Telegram) has a box at the top of its bubble: the name ('You'
    // for my words, otherwise the contact's) over the quoted words, and under the box the bubble's own words, which
    // start further out to the side. The quoted words were read as a message of the bubble's side, and folded only
    // when the message they quote was on the screen as well: in her reply to a message of mine that had scrolled
    // away, my words came out as hers, and the replies handed her what I had done all morning (1.0.97, a real
    // WhatsApp chat). They are the words of the side the name names, and go with the bubble under them.
    NSMutableDictionary<NSNumber *, NSNumber *> *quoteOf = [NSMutableDictionary dictionary];   // quoted line -> whose
    for (NSInteger i = 0; i < n; i++) {
        if ([who[(NSUInteger)i] integerValue] != WMSpeakerQuoteName) continue;
        NSDictionary *head = lines[(NSUInteger)i];
        CGFloat x = [head[@"minX"] doubleValue], prev = [head[@"top"] doubleValue];
        NSMutableArray<NSNumber *> *quoted = [NSMutableArray array];
        NSInteger j = i + 1;
        for (; j < n && quoted.count < 4; j++) {               // the quoted words: right under the name, at its x
            NSDictionary *ln = lines[(NSUInteger)j];
            WMSpeaker w = (WMSpeaker)[who[(NSUInteger)j] integerValue];
            CGFloat top = [ln[@"top"] doubleValue];
            if ((w != WMSpeakerMe && w != WMSpeakerThem) || [self _isTimeOnly:ln[@"t"]] || top - prev >= 1.9 * lineH
                || fabs([ln[@"minX"] doubleValue] - x) > 0.007) break;
            BOOL timed = NO;                                     // the bubble's time sits by its own words, not these
            for (NSDictionary *row in timeRows)
                if (fabs([row[@"top"] doubleValue] - top) < 0.015) timed = YES;
            if (timed) break;
            [quoted addObject:@(j)];
            prev = top;
        }
        if (!quoted.count || j >= n) continue;
        // Under the box: the bubble's own words, starting further out (on WhatsApp by 0.016 of the width), or only
        // its time, well apart from the box (the bubble holds emoji, a sticker or a voice note). A message whose
        // first line is a bare 'You' or the name has the rest at one x, and its time close under its last line.
        NSDictionary *own = lines[(NSUInteger)j];
        WMSpeaker ow = (WMSpeaker)[who[(NSUInteger)j] integerValue];
        CGFloat ox = [own[@"minX"] doubleValue], dy = [own[@"top"] doubleValue] - prev;
        BOOL stamp = [self _isTimeOnly:own[@"t"]];
        BOOL words = !stamp && (ow == WMSpeakerMe || ow == WMSpeakerThem)
                  && dy > 1.2 * lineH && dy < 4 * lineH && ox < x - 0.006 && ox > x - 0.045;
        BOOL wordless = stamp && dy > 2.2 * lineH && dy < 4 * lineH;
        if (!words && !wordless) continue;
        if (wordless) noWords[@(j)] = who[quoted[0].unsignedIntegerValue];
        NSString *name = [[head[@"t"] lowercaseString] stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSNumber *whose = @([name isEqualToString:@"you"] ? WMSpeakerMe : WMSpeakerThem);
        for (NSNumber *k in quoted) { quoteOf[k] = whose; who[k.unsignedIntegerValue] = @(WMSpeakerQuote); }
    }

    // ── pass 2e: what a reply answers, above the reply (Hinge) ──
    // Hinge shows the message a reply answers above the reply's bubble: a small photo of whoever wrote it, a line down
    // its side, and its words on the page itself, in no bubble. Those words stand at my side, so they were read as a
    // message of mine, and when the message they quote had scrolled away her words were handed to me (1.0.101, a
    // made-up copy of a real Hinge chat). Words on the page at my side, in normal print, right above a bubble of mine,
    // are taken for such a quote: her words, unless the message they quote is on the screen and is mine (see
    // _quoted:among:). The colour behind the words tells the page from a bubble. An app that puts no bubble round its
    // messages has no bubble under them, and is left alone.
    // The quote is gathered upwards from the bubble, line by line, as long as the lines stand on the page: its lines
    // need not start at one x (the bar beside them, read as a letter or lost with one, moves a line's start), a line
    // of nothing but emoji may not be read at all (a bigger step), and a short last line can sit near the middle and
    // be read as a notice, like a date (1.0.103, a real Hinge screen).
    NSMutableSet<NSNumber *> *guessed = [NSMutableSet set];            // quoted lines whose side was not shown
    {
        BOOL (^stray)(NSInteger) = ^BOOL(NSInteger k) {                // an emoji on a line of its own, read as ".."
            return [who[(NSUInteger)k] integerValue] == WMSpeakerNotice
                && ![texts[(NSUInteger)k] rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].length;
        };
        // where to look: the first line of a bubble of mine, with a line of mine or a notice right above it
        NSMutableArray<NSNumber *> *starts = [NSMutableArray array];
        for (NSInteger i = 1; i < n; i++) {
            if ([who[(NSUInteger)i] integerValue] != WMSpeakerMe || noWords[@(i)]) continue;
            NSInteger j = i - 1;
            while (j >= 0 && stray(j)) j--;
            if (j < 0) continue;
            WMSpeaker up = (WMSpeaker)[who[(NSUInteger)j] integerValue];
            CGFloat step = [lines[(NSUInteger)i][@"top"] doubleValue] - [lines[(NSUInteger)j][@"top"] doubleValue];
            if ((up != WMSpeakerMe && up != WMSpeakerNotice) || noWords[@(j)] || step > 4.0 * lineH) continue;
            if (up == WMSpeakerMe && step < 1.9 * lineH                   // the bubble's own line above
                && fabs([lines[(NSUInteger)i][@"minX"] doubleValue] - [lines[(NSUInteger)j][@"minX"] doubleValue]) < 0.025)
                continue;
            [starts addObject:@(i)];
        }
        int pw = 0, ph = 0;
        uint8_t page[4];
        uint8_t *px = starts.count ? WMSmallBitmap(cg, &pw, &ph) : NULL;
        if (px && WMPageColour(px, pw, ph, page)) {
            for (NSNumber *start in starts) {
                NSInteger i = start.integerValue;
                CGFloat under = WMOnPage(px, pw, ph, lines[(NSUInteger)i], page);
                // Letters cover much of a tight box, so words on the page show it round a third to two thirds of
                // theirs; words in a bubble next to none (on a real Hinge screen 44 to 61%, and 0 to 2%).
                if (under > 0.1) continue;
                NSMutableArray<NSNumber *> *q = [NSMutableArray array];
                CGFloat below = [lines[(NSUInteger)i][@"top"] doubleValue], least = 1, tall = 0;
                NSUInteger mine = 0, letters = 0;
                BOOL gap = NO;
                for (NSInteger k = i - 1; k >= 0 && q.count < 4; k--) {
                    if (stray(k)) { gap = YES; continue; }
                    WMSpeaker w = (WMSpeaker)[who[(NSUInteger)k] integerValue];
                    if ((w != WMSpeakerMe && w != WMSpeakerNotice) || noWords[@(k)]) break;
                    CGFloat top = [lines[(NSUInteger)k][@"top"] doubleValue];
                    if (below - top >= (q.count == 0 ? 4.0 : gap ? 3.6 : 2.8) * lineH) break;
                    CGFloat on = WMOnPage(px, pw, ph, lines[(NSUInteger)k], page);
                    if (on < 0.25) break;
                    [q insertObject:@(k) atIndex:0];
                    least = MIN(least, on);
                    if (w == WMSpeakerMe) {
                        mine++;
                        tall += [lines[(NSUInteger)k][@"bottom"] doubleValue] - top;
                        letters += WMLetters(texts[(NSUInteger)k]);
                    }
                    below = top;
                    gap = NO;
                }
                // a notice on top (a date over the quote) is not part of it
                while (q.count && [who[q[0].unsignedIntegerValue] integerValue] == WMSpeakerNotice) [q removeObjectAtIndex:0];
                if (!q.count) continue;
                if (gWMDebug) [gWMDebug appendFormat:@"  words on the page right above my bubble at y%.3f: %lu lines, "
                               "%.0f%% page round them at least, %.0f%% round the bubble's words (a quote: 25%% and "
                               "more, and 10%% or less; in normal print, 5 letters or more)\n",
                               [lines[q[0].unsignedIntegerValue][@"top"] doubleValue], (unsigned long)q.count,
                               least * 100, under * 100];
                if (!mine || tall / mine < 0.75 * lineH || letters < 5) continue;   // a label in small print, a tab
                for (NSNumber *k in q) {
                    who[k.unsignedIntegerValue] = @(WMSpeakerQuote);
                    quoteOf[k] = @(WMSpeakerThem);
                    [guessed addObject:k];
                }
            }
        }
        free(px);
    }

    if (gWMDebug) {
        NSArray *names = @[@"THEM", @"ME", @"NOTICE", @"QNAME", @"BAR", @"QUOTE"];
        for (NSInteger i = 0; i < n; i++) {
            NSNumber *blank = noWords[@(i)];
            [gWMDebug appendFormat:@"  y%.3f-%.3f x%.3f-%.3f %-6s | %@\n", [lines[i][@"top"] doubleValue],
             [lines[i][@"bottom"] doubleValue], [lines[i][@"minX"] doubleValue], [lines[i][@"maxX"] doubleValue],
             blank ? (blank.integerValue == WMSpeakerMe ? "ME*" : "THEM*")
                   : [names[MIN((NSUInteger)[who[i] integerValue], (NSUInteger)5)] UTF8String], lines[i][@"t"]];
        }
    }

    // ── pass 3: merge wrapped lines into bubbles ──────────
    // Lines of one bubble are about 1.5 line heights apart, top to top (a fixed gap of 1.1% of the screen split
    // Hinge's larger text into two messages).
    NSMutableArray *msgs = [NSMutableArray array];
    NSMutableDictionary *cur = nil;
    NSMutableDictionary *quote = nil;                      // quoted words (pass 2d): the next bubble carries them
    NSDictionary *framed = nil;                            // ...or, in a frame round nothing but them, no bubble does
    for (NSInteger i = 0; i < n; i++) {
        WMSpeaker w = (WMSpeaker)[who[i] integerValue];
        NSNumber *blank = noWords[@(i)];
        if (!WMInside(lines[(NSUInteger)i], only)) {       // outside the frame: as if it were not on the screen
            if (blank || w == WMSpeakerMe || w == WMSpeakerThem) quote = nil;        // the quote's own bubble is
            cur = nil;
            continue;
        }
        if (w == WMSpeakerQuote) {
            BOOL runsOn = quote != nil;                    // the line right after the last one, or after a stray mark
            for (NSInteger k = [quote[@"end"] integerValue] + 1; runsOn && k < i; k++)
                runsOn = [who[(NSUInteger)k] integerValue] == WMSpeakerNotice
                      && ![texts[(NSUInteger)k] rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].length;
            if (runsOn)
                quote[@"t"] = [quote[@"t"] stringByAppendingFormat:@" %@", texts[i]];
            else
                quote = [@{ @"who": quoteOf[@(i)] ?: @(WMSpeakerThem), @"t": texts[i] } mutableCopy];
            if ([guessed containsObject:@(i)]) quote[@"guess"] = @YES;
            quote[@"end"] = @(i);
            framed = quote;
            cur = nil;
            continue;
        }
        if (blank) {                                       // a bubble with no words: a message of its own
            NSDictionary *prev = msgs.lastObject;          // ...once: a voice note shows two times
            CGFloat at = [lines[i][@"top"] doubleValue];
            if (!([prev[@"blank"] boolValue] && [prev[@"who"] isEqual:blank] && at - [prev[@"top"] doubleValue] < 4 * lineH)) {
                NSMutableDictionary *m = [@{ @"who": blank, @"t": kWMNoWords, @"blank": @YES, @"top": lines[i][@"top"],
                                             @"bottom": lines[i][@"bottom"] } mutableCopy];
                if (quote) m[@"quote"] = WMQuoteBox(quote);
                [msgs addObject:m];
            }
            quote = nil;
            cur = nil;
            continue;
        }
        if (w != WMSpeakerMe && w != WMSpeakerThem) { cur = nil; continue; }
        NSDictionary *ln = lines[i];
        CGFloat top = [ln[@"top"] doubleValue];
        BOOL sameBubble = cur && [cur[@"who"] integerValue] == w &&
                          (top - [cur[@"bottom"] doubleValue] < 0.011 || top - [cur[@"top"] doubleValue] < 1.9 * lineH);
        if (sameBubble) {
            cur[@"t"] = [cur[@"t"] stringByAppendingFormat:@" %@", texts[i]];
            cur[@"bottom"] = ln[@"bottom"];
        } else {
            cur = [@{ @"who": @(w), @"t": texts[i], @"bottom": ln[@"bottom"] } mutableCopy];
            if (quote) cur[@"quote"] = WMQuoteBox(quote);
            quote = nil;
            [msgs addObject:cur];
        }
        cur[@"top"] = ln[@"top"];                          // of its last line so far
    }
    if (!CGRectIsInfinite(only) && framed && !msgs.count)  // I framed the quoted words alone: they are what I picked
        [msgs addObject:[@{ @"who": framed[@"who"], @"t": framed[@"t"], @"top": @0, @"bottom": @0 } mutableCopy]];
    if (bar) [msgs addObject:bar];                         // last, and taken off again before screens are joined
    return msgs;
}

#pragma mark - quoted replies

// The transcript is labelled by position, and a quoted reply breaks that: on Hinge THEIR quoted words sit as plain
// text above MY bubble, on WhatsApp inside it, so both read as ME:. A quote repeats an earlier message, though. So a
// line that repeats (the start of) an earlier line from the OTHER side is taken out and handed to the bubble that
// answers it:   ME (replying to THEM's "Would love to have a dolphin, though. :)"): I will look into that.

// Letters and digits only, lower case: what two readings of the same sentence have in common.
+ (NSString *)_norm:(NSString *)s {
    NSCharacterSet *keep = [NSCharacterSet alphanumericCharacterSet];
    NSString *l = s.lowercaseString;
    NSMutableString *o = [NSMutableString stringWithCapacity:l.length];
    for (NSUInteger i = 0; i < l.length; i++) {
        unichar ch = [l characterAtIndex:i];
        if ([keep characterIsMember:ch]) [o appendFormat:@"%C", ch];
    }
    return o;
}

static NSUInteger WMCommonPrefix(NSString *a, NSString *b) {
    NSUInteger n = MIN(a.length, b.length), i = 0;
    while (i < n && [a characterAtIndex:i] == [b characterAtIndex:i]) i++;
    return i;
}

// `s` without its first `words` words (a name read together with the quote under it), or nil if that isn't plausible.
static NSString *WMDropWords(NSString *s, NSUInteger words) {
    NSArray<NSString *> *parts = [s componentsSeparatedByString:@" "];
    if (parts.count <= words) return nil;
    NSString *head = [[parts subarrayWithRange:NSMakeRange(0, words)] componentsJoinedByString:@" "];
    if (head.length > 24) return nil;
    return [[parts subarrayWithRange:NSMakeRange(words, parts.count - words)] componentsJoinedByString:@" "];
}

// What is left of `s` after its first `count` letters and digits.
static NSString *WMAfterAlnum(NSString *s, NSUInteger count) {
    NSCharacterSet *keep = [NSCharacterSet alphanumericCharacterSet];
    NSUInteger seen = 0, i = 0;
    for (; i < s.length && seen < count; i++) if ([keep characterIsMember:[s characterAtIndex:i]]) seen++;
    NSMutableCharacterSet *junk = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
    [junk addCharactersInString:@".,:;…"];
    return [[s substringFromIndex:i] stringByTrimmingCharactersInSet:junk];
}

// Normalized words without the letters the reader takes the bar beside a quote for, or reads for one another
// (l, i, 1): a quote and its message compared this way still match when the bar came out as a letter in the quote.
static NSString *WMSkeleton(NSString *n) {
    NSMutableString *o = [NSMutableString stringWithCapacity:n.length];
    for (NSUInteger i = 0; i < n.length; i++) {
        unichar ch = [n characterAtIndex:i];
        if (ch != 'l' && ch != 'i' && ch != '1') [o appendFormat:@"%C", ch];
    }
    return o;
}

// The message a quote inside a bubble shows the start of, in full, when it is on the screen too: the latest one of
// that side that begins with the quoted words. Otherwise the quoted words as they are. A quote whose side was only
// guessed (Hinge names nobody, pass 2e) takes the side of the message it matches, either side, and is matched
// loosely: without the letters the bar beside it is read as, and with its first letter maybe lost.
+ (NSDictionary *)_quoted:(NSDictionary *)box among:(NSArray<NSDictionary *> *)kept {
    NSString *qn = [self _norm:box[@"t"]];
    BOOL guess = [box[@"guess"] boolValue];
    NSString *qs = guess ? WMSkeleton(qn) : nil;
    if (qn.length >= 6)
        for (NSInteger k = (NSInteger)kept.count - 1; k >= 0; k--) {
            NSDictionary *e = kept[(NSUInteger)k];
            NSString *en = e[@"n"];
            if ((!guess && ![e[@"who"] isEqual:box[@"who"]]) || en.length < 6) continue;
            if (WMCommonPrefix(qn, en) * 100 >= MIN(qn.length, en.length) * 85) return @{ @"who": e[@"who"], @"t": e[@"t"] };
            if (!guess || qs.length < 6) continue;
            NSString *es = WMSkeleton(en);
            for (NSUInteger lost = 0; lost <= 1 && es.length > lost + 6; lost++) {
                NSString *ev = [es substringFromIndex:lost];
                if (WMCommonPrefix(qs, ev) * 100 >= MIN(qs.length, ev.length) * 85) return @{ @"who": e[@"who"], @"t": e[@"t"] };
            }
        }
    return @{ @"who": box[@"who"], @"t": box[@"t"] };
}

+ (NSArray<NSString *> *)_linesFoldingQuotes:(NSArray<NSDictionary *> *)msgs {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *kept = [NSMutableArray array];   // who, t, n (normalized): messages in their own right
    NSDictionary *pending = nil;                                      // the message a quote pointed at, for the next bubble
    for (NSDictionary *m in msgs) {
        NSNumber *who = m[@"who"];
        NSString *t = m[@"t"];
        NSDictionary *quoted = nil;
        NSString *reply = nil;
        BOOL whole = NO;
        BOOL blank = [m[@"blank"] boolValue];               // a bubble with no words quotes nothing
        NSDictionary *box = m[@"quote"];                    // ...but may carry a quote the reader saw (pass 2d)
        if (box) pending = [self _quoted:box among:kept];
        for (NSUInteger drop = 0; drop <= 2 && !quoted && !blank && !box; drop++) {
            NSString *v = drop ? WMDropWords(t, drop) : t;
            if (!v) break;
            NSString *vn = [self _norm:v];
            if (vn.length < 14) continue;
            for (NSInteger k = (NSInteger)kept.count - 1; k >= 0 && !quoted; k--) {
                NSDictionary *e = kept[(NSUInteger)k];
                if ([e[@"who"] isEqual:who]) continue;               // a quote shows the OTHER side's words here
                // One long message can be read as two or three pieces: try it joined with what follows it.
                NSMutableString *en = [e[@"n"] mutableCopy], *et = [e[@"t"] mutableCopy];
                for (NSInteger more = 0; more <= 2 && !quoted; more++) {
                    if (more > 0) {
                        NSInteger kk = k + more;
                        if (kk >= (NSInteger)kept.count || ![kept[(NSUInteger)kk][@"who"] isEqual:e[@"who"]]) break;
                        [en appendString:kept[(NSUInteger)kk][@"n"]];
                        [et appendFormat:@" %@", kept[(NSUInteger)kk][@"t"]];
                    }
                    NSUInteger cp = WMCommonPrefix(vn, en);
                    if (en.length >= 10 && cp >= 14 && cp * 100 >= vn.length * 85) {          // nothing but the quote
                        quoted = @{ @"who": e[@"who"], @"t": [et copy] }; whole = YES;
                    }
                }
                if (quoted) break;
                NSString *one = e[@"n"];
                NSUInteger cp = WMCommonPrefix(vn, one);
                if (one.length >= 10 && cp >= 14 && (cp * 100 >= one.length * 90 || cp >= 40) && vn.length - cp >= 3) {
                    NSString *rest = WMAfterAlnum(v, cp);                                     // the quote, then the reply
                    // ...unless the "reply" is just more of their message (the next piece of it): then it's all quote
                    NSString *rn = [self _norm:rest];
                    BOOL more = NO;
                    if (k + 1 < (NSInteger)kept.count && [kept[(NSUInteger)(k + 1)][@"who"] isEqual:e[@"who"]] && rn.length >= 6)
                        more = WMCommonPrefix(rn, kept[(NSUInteger)(k + 1)][@"n"]) * 100 >= rn.length * 85;
                    if (more) { quoted = e; whole = YES; }
                    else { quoted = e; reply = rest; }
                }
            }
        }
        if (quoted && whole) { pending = quoted; continue; }
        if (quoted && reply.length) { pending = quoted; t = reply; }
        NSString *name = who.integerValue == WMSpeakerMe ? @"ME" : @"THEM";
        if (pending) {
            NSString *q = pending[@"t"];
            if (q.length > 80)
                q = [[q substringWithRange:[q rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 80)]]
                     stringByAppendingString:@"…"];
            [out addObject:[NSString stringWithFormat:@"%@ (replying to %@'s \"%@\"): %@", name,
                            [pending[@"who"] integerValue] == WMSpeakerMe ? @"ME" : @"THEM", q, t]];
            pending = nil;
        } else {
            [out addObject:[NSString stringWithFormat:@"%@: %@", name, t]];
        }
        [kept addObject:@{ @"who": who, @"t": t, @"n": blank ? @"" : [self _norm:t] }];
    }
    return out;
}

#pragma mark - public

// How many frames Vision reads at once. Two inside SpringBoard; the stock keyboard, which has far less
// memory to spend, sets one.
static NSInteger gWMOCRPasses = 2;
+ (void)setMaxParallelPasses:(NSInteger)n { gWMOCRPasses = n < 1 ? 1 : (n > 4 ? 4 : n); }

// Two readings of one bubble: the same letters and digits, give or take a letter the fast reader got wrong.
static BOOL WMSameText(NSString *a, NSString *b) {
    if ([a isEqualToString:b]) return a.length > 0;
    NSUInteger la = a.length, lb = b.length, lo = MIN(la, lb), hi = MAX(la, lb);
    if (lo < 8 || hi - lo > 3) return NO;
    NSUInteger p = WMCommonPrefix(a, b), q = 0;
    while (q < lo - p && [a characterAtIndex:la - 1 - q] == [b characterAtIndex:lb - 1 - q]) q++;
    return (p + q) * 100 >= hi * 88;
}

// What each message of a screen says, boiled down to its letters and digits ("" for a bubble without words).
static NSMutableArray<NSString *> *WMBoiled(NSArray<NSDictionary *> *msgs) {
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:msgs.count];
    for (NSDictionary *m in msgs) [out addObject:[m[@"blank"] boolValue] ? @"" : [WMOCR _norm:m[@"t"]]];
    return out;
}

// How many messages at the START of the screen `below` are the ones at the END of `above`: the bubbles both show
// when one was taken a little further down the chat than the other. 0 when they share nothing. Bubbles are
// compared place by place: the same side, and the same words. A screen's edge often cuts into a bubble, so the
// first one of `below` may be just the last lines of its twin, and the last one of `above` just the first lines.
// From four shared bubbles on, one of them may read differently (from eight on, two) if the rest say enough.
// `letters` gets how much the shared bubbles have in common: a shared "Ok" proves little, a sentence a lot.
static NSUInteger WMOverlap(NSArray<NSDictionary *> *above, NSArray<NSString *> *aboveN,
                            NSArray<NSDictionary *> *below, NSArray<NSString *> *belowN, NSUInteger *letters) {
    NSUInteger best = 0, bestLetters = 0, na = above.count;
    NSUInteger most = MIN(na, below.count);
    if (most > 16) most = 16;
    for (NSUInteger k = 1; k <= most; k++) {
        NSUInteger same = 0, chars = 0;
        BOOL sides = YES;
        for (NSUInteger j = 0; j < k && sides; j++) {
            NSDictionary *x = above[na - k + j], *y = below[j];
            if (![x[@"who"] isEqual:y[@"who"]]) { sides = NO; break; }        // a bubble never changes sides
            BOOL xb = [x[@"blank"] boolValue], yb = [y[@"blank"] boolValue];
            if (xb || yb) { if (xb && yb) same++; continue; }
            NSString *xn = aboveN[na - k + j], *yn = belowN[j];
            if (WMSameText(xn, yn)
                || (j == 0 && yn.length >= 4 && xn.length > yn.length && [xn hasSuffix:yn])          // cut by the top
                || (j == k - 1 && xn.length >= 4 && yn.length > xn.length && [yn hasPrefix:xn])) {   // cut by the bottom
                same++;
                chars += MIN(xn.length, yn.length);
            }
        }
        if (!sides || same == 0) continue;
        NSUInteger off = k - same;
        if (off > (NSUInteger)(k >= 8 ? 2 : k >= 4 ? 1 : 0) || (off > 0 && chars < 12)) continue;
        if (best == 0 || chars >= bestLetters) { best = k; bestLetters = chars; }
    }
    if (letters) *letters = bestLetters;
    return best;
}

+ (void)transcriptFromFrames:(NSArray<UIImage *> *)frames
                  completion:(void(^)(NSString *, NSInteger))done {
    [self transcriptFromFrames:frames fast:NO completion:done];
}

+ (void)transcriptFromFrames:(NSArray<UIImage *> *)frames
                        fast:(BOOL)fast
                  completion:(void(^)(NSString *, NSInteger))done {
    [self readFrames:frames fast:fast completion:^(NSString *t, NSInteger count, __unused NSArray<UIImage *> *ordered) {
        done(t, count);
    }];
}

// fast = the model will SEE these frames itself (Claude / Kimi vision), so the OCR text is only a
// ME/THEM hint and Vision's fast recognizer is plenty; accurate stays for text-only models.
// Frames are recognised in parallel and merged back in chat order; `ordered` is the frames in that order.
+ (void)readFrames:(NSArray<UIImage *> *)frames
              fast:(BOOL)fast
        completion:(void(^)(NSString *, NSInteger, NSArray<UIImage *> *))done {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSUInteger n = frames.count;
        NSMutableArray<NSArray *> *perFrame = [NSMutableArray arrayWithCapacity:n];
        for (NSUInteger i = 0; i < n; i++) [perFrame addObject:@[]];
        // At most two Vision passes at once: each allocates tens of MB inside SpringBoard, and
        // one per CPU core (the old dispatch_apply) multiplied that on a 10-screen capture.
        dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
        dispatch_semaphore_t gate = dispatch_semaphore_create(gWMOCRPasses);
        dispatch_group_t group = dispatch_group_create();
        for (NSUInteger i = 0; i < n; i++) {
            dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER);
            dispatch_group_async(group, q, ^{
                @autoreleasepool {
                    NSArray *msgs = [self _messagesInImage:frames[i] fast:fast];
                    @synchronized (perFrame) { perFrame[i] = msgs ?: @[]; }
                }
                dispatch_semaphore_signal(gate);
            });
        }
        dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
        // The bar over the box (what I swiped to answer) is no message: it comes off each screen before the screens
        // are compared and joined. Every screen of a capture shows it, so any one of them will do.
        NSDictionary *bar = nil;
        for (NSUInteger i = 0; i < n; i++) {
            NSArray *msgs = perFrame[i];
            if (![msgs.lastObject[@"bar"] boolValue]) continue;
            bar = msgs.lastObject;
            perFrame[i] = [msgs subarrayWithRange:NSMakeRange(0, msgs.count - 1)];
        }
        NSMutableArray<NSArray<NSString *> *> *boiled = [NSMutableArray arrayWithCapacity:n];
        for (NSArray *msgs in perFrame) [boiled addObject:WMBoiled(msgs)];

        // Which screen is the older one. Screens were always read in the order they were taken, as if that were
        // oldest first. But a chat opens at its newest message, so going back for more of it means scrolling UP:
        // the second screen is then the OLDER one, the transcript ended on old messages, and who spoke last came
        // out wrong. Where two screens show some of the same bubbles the direction is plain: if the end of the
        // later one is the start of the earlier one, it was taken above it. When every such pair says so, the
        // screens are turned round. Screens that share nothing stay as they were taken.
        NSArray<UIImage *> *ordered = frames;
        if (n >= 2) {
            NSUInteger down = 0, up = 0;
            for (NSUInteger i = 0; i + 1 < n; i++) {
                NSUInteger fl = 0, bl = 0;
                BOOL f = WMOverlap(perFrame[i], boiled[i], perFrame[i + 1], boiled[i + 1], &fl) > 0 && fl >= 12;
                BOOL b = WMOverlap(perFrame[i + 1], boiled[i + 1], perFrame[i], boiled[i], &bl) > 0 && bl >= 12;
                if (f && !b) down++;
                else if (b && !f) up++;
            }
            if (up > 0 && down == 0) {
                perFrame = [[[perFrame reverseObjectEnumerator] allObjects] mutableCopy];
                boiled = [[[boiled reverseObjectEnumerator] allObjects] mutableCopy];
                ordered = [[frames reverseObjectEnumerator] allObjects];
            }
            if (gWMDebug) [gWMDebug appendFormat:@"  screens: %lu pairs carry on downwards, %lu upwards: %s\n",
                           (unsigned long)down, (unsigned long)up, ordered == frames ? "read as taken"
                           : "taken newest first, read the other way round"];
        }

        // Oldest first. Screens overlap when scrolling, so a screen can START with the bubbles the one before it
        // ENDED on: those are left out, and nothing else is. (Every message used to be dropped if any of the eight
        // before it, its own screen's included, said the same: a second "Haha" or "Hello?" was lost as a repeat,
        // even on a single screen, even when it was the newest message of all.)
        NSMutableArray<NSDictionary *> *all = [NSMutableArray array];
        NSMutableArray<NSString *> *allN = [NSMutableArray array];
        for (NSUInteger i = 0; i < n; i++) {
            NSArray<NSDictionary *> *msgs = perFrame[i];
            NSArray<NSString *> *msgsN = boiled[i];
            NSUInteger shared = all.count ? WMOverlap(all, allN, msgs, msgsN, NULL) : 0;
            if (shared > 0 && ![msgs[shared - 1][@"blank"] boolValue] && ![all.lastObject[@"blank"] boolValue]
                && msgsN[shared - 1].length > allN.lastObject.length) {
                // the bubble the earlier screen's bottom edge cut into: here it is whole
                all[all.count - 1] = msgs[shared - 1];
                allN[allN.count - 1] = msgsN[shared - 1];
            }
            for (NSUInteger j = shared; j < msgs.count; j++) { [all addObject:msgs[j]]; [allN addObject:msgsN[j]]; }
        }
        NSArray<NSString *> *out = [self _linesFoldingQuotes:all];      // all of them: WMAPIClient cuts a long chat
        NSString *t = out.count ? [out componentsJoinedByString:@"\n"] : nil;
        if (bar && t.length) {
            // The bubble it quotes, when it is on the screen, says whose it is and what it says in full (the bar
            // shows only the start of it): the latest one that begins with the bar's words.
            NSString *said = bar[@"t"], *saidN = [self _norm:said];
            NSNumber *side = bar[@"who"];
            if (saidN.length >= 6)
                for (NSInteger k = (NSInteger)all.count - 1; k >= 0; k--) {
                    NSDictionary *m = all[(NSUInteger)k];
                    if ([m[@"blank"] boolValue] || ![allN[(NSUInteger)k] hasPrefix:saidN]) continue;
                    said = m[@"t"];
                    side = m[@"who"];
                    break;
                }
            if (said.length > 160)
                said = [[said substringWithRange:[said rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, 160)]]
                        stringByAppendingString:@"…"];
            t = [t stringByAppendingFormat:@"\nPICKED (shown over the box I type in, not a new message): %@: %@",
                 side.integerValue == WMSpeakerMe ? @"ME" : @"THEM", said];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(t, out.count, ordered); });
    });
}

@end
