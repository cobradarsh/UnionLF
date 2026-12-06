/*  WMOCR.m — reads Wingman's captures on the phone (Apple Vision) and turns
    them into a short "THEM: / ME:" transcript. Sending text instead of the
    image is far cheaper and makes who-said-what exact.

    RULESET (applied to every line, always):
      - right-side bubbles = ME, left-side bubbles = THEM
      - WhatsApp/Signal/Instagram encryption + system notices are dropped
      - timestamps, ticks, date separators, header and input bar dropped */

#import "Wingman.h"
#import <Vision/Vision.h>

// QuoteName: the contact's name (or 'You') that WhatsApp-style apps print above a quoted message.
typedef NS_ENUM(NSInteger, WMSpeaker) { WMSpeakerThem, WMSpeakerMe, WMSpeakerNotice, WMSpeakerQuoteName };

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

+ (NSString *)_clean:(NSString *)s {
    static NSRegularExpression *trailTime, *media;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        trailTime = [NSRegularExpression regularExpressionWithPattern:
            @"\\s*(edited\\s*)?(\\d{1,2}:\\d{2}\\s*(am|pm)?|\\d{1,2}['.]\\d{2}\\s*(am|pm))\\s*[\\u2713\\u2714vVJ/]*\\s*$"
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

// A line that is nothing but a time stamp (WhatsApp prints one inside each bubble; ticks may be read as letters).
+ (BOOL)_isTimeOnly:(NSString *)s {
    static NSRegularExpression *rx;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rx = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\d{1,2}[:'.]\\d{2}\\s*(am|pm)?.{0,3}$"
                                                       options:NSRegularExpressionCaseInsensitive error:nil];
    });
    return s.length && [rx firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
}

// One bubble, one speaker: its widest line shows which side the bubble hugs.
static void WMSettleBubble(NSMutableArray<NSNumber *> *bubble, NSMutableArray<NSNumber *> *who, NSArray *lines) {
    if (bubble.count > 1) {
        NSInteger widest = [bubble[0] integerValue];
        CGFloat best = -1;
        for (NSNumber *k in bubble) {
            NSDictionary *ln = lines[(NSUInteger)k.integerValue];
            CGFloat width = [ln[@"maxX"] doubleValue] - [ln[@"minX"] doubleValue];
            if (width > best) { best = width; widest = k.integerValue; }
        }
        NSNumber *speaker = who[(NSUInteger)widest];
        for (NSNumber *k in bubble) who[(NSUInteger)k.integerValue] = speaker;
    }
    [bubble removeAllObjects];
}

+ (NSArray<NSDictionary *> *)_messagesInImage:(UIImage *)img fast:(BOOL)fast {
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
    if (!fast && (!ok || req.results.count == 0)) return [self _messagesInImage:img fast:YES];
    if (!ok) return @[];

    // collect lines (Vision boxes are normalized, origin bottom-left)
    NSMutableArray *lines = [NSMutableArray array];
    NSMutableSet<NSString *> *titles = [NSMutableSet setWithObject:@"you"];   // what a quote is headed with
    for (VNRecognizedTextObservation *o in req.results) {
        NSString *txt = [o topCandidates:1].firstObject.string;
        if (txt.length == 0) continue;
        CGRect b = o.boundingBox;
        CGFloat top = 1.0 - CGRectGetMaxY(b), bottom = 1.0 - CGRectGetMinY(b);
        if (top >= 0.05 && top < 0.115 && txt.length <= 40) {    // the app bar: the contact's name lives here
            [titles addObject:[txt.lowercaseString stringByTrimmingCharactersInSet:
                               [NSCharacterSet whitespaceAndNewlineCharacterSet]]];
            // ...often read with bits of the back arrow or photo around it (". I Pooja"), so each word counts too
            for (NSString *part in [txt.lowercaseString componentsSeparatedByCharactersInSet:
                                    [[NSCharacterSet letterCharacterSet] invertedSet]])
                if (part.length >= 3) [titles addObject:part];
        }
        if (top < 0.115 || bottom > 0.915) {           // header / pinned bar / input bar
            if (gWMDebug) [gWMDebug appendFormat:@"  y%.3f-%.3f x%.3f-%.3f EDGE   | %@\n", top, bottom,
                           CGRectGetMinX(b), CGRectGetMaxX(b), txt];
            continue;
        }
        [lines addObject:@{ @"t": txt,
                            @"minX": @(CGRectGetMinX(b)), @"maxX": @(CGRectGetMaxX(b)),
                            @"top": @(top), @"bottom": @(bottom) }];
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
    NSMutableArray<NSDictionary *> *timeRows = [NSMutableArray array];   // time stamps: the rows they sit on are bubbles
    for (NSDictionary *ln in lines) if ([self _isTimeOnly:ln[@"t"]]) [timeRows addObject:ln];
    NSMutableArray<NSNumber *> *who = [NSMutableArray arrayWithCapacity:n];
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:n];
    BOOL symmetric[n > 0 ? n : 1];
    for (NSInteger i = 0; i < n; i++) {
        NSDictionary *ln = lines[i];
        NSString *raw = ln[@"t"];
        NSString *t = [self _clean:raw];
        [texts addObject:t];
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

        WMSpeaker w;
        if ([self isSystemNotice:raw] || t.length == 0 || [self isSystemNotice:t])
            w = WMSpeakerNotice;
        else if (minX > 0.6 && [@[@"sent", @"delivered", @"read", @"seen"] containsObject:word])
            w = WMSpeakerNotice;                                   // the delivery label under my last bubble
        else if ([ln[@"top"] doubleValue] < 0.18 && ([word isEqualToString:@"chat"] || [word isEqualToString:@"profile"]))
            w = WMSpeakerNotice;                                   // Hinge's Chat / Profile tabs
        else if ([titles containsObject:word])
            w = WMSpeakerQuoteName;                                // the name above a quote: not a message
        else if (symmetric[i] && ([lc containsString:@"encrypt"] || [lc containsString:@"learn more"]))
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
            if (!same) WMSettleBubble(bubble, who, lines);
        }
        [bubble addObject:@(i)];
    }
    WMSettleBubble(bubble, who, lines);

    // ── pass 1c: their bubbles all start at the same x ────
    // Left bubbles are anchored to the left, so every line of theirs starts in one column (my bubbles are anchored
    // to the right and start further in, at varying x). Once that column is found, it decides: a one-line message of
    // mine can be nearer the left edge than the right and still isn't theirs.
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
                who[i] = @([lines[i][@"minX"] doubleValue] <= column + 0.04 ? WMSpeakerThem : WMSpeakerMe);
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

    if (gWMDebug) {
        NSArray *names = @[@"THEM", @"ME", @"NOTICE", @"QNAME"];
        for (NSInteger i = 0; i < n; i++)
            [gWMDebug appendFormat:@"  y%.3f-%.3f x%.3f-%.3f %-6s | %@\n", [lines[i][@"top"] doubleValue],
             [lines[i][@"bottom"] doubleValue], [lines[i][@"minX"] doubleValue], [lines[i][@"maxX"] doubleValue],
             [names[MIN((NSUInteger)[who[i] integerValue], (NSUInteger)3)] UTF8String], lines[i][@"t"]];
    }

    // ── pass 3: merge wrapped lines into bubbles ──────────
    // Lines of one bubble are about 1.5 line heights apart, top to top (a fixed gap of 1.1% of the screen split
    // Hinge's larger text into two messages).
    NSMutableArray *msgs = [NSMutableArray array];
    NSMutableDictionary *cur = nil;
    for (NSInteger i = 0; i < n; i++) {
        WMSpeaker w = (WMSpeaker)[who[i] integerValue];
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
            [msgs addObject:cur];
        }
        cur[@"top"] = ln[@"top"];                          // of its last line so far
    }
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
        for (NSUInteger drop = 0; drop <= 2 && !quoted; drop++) {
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
            if (q.length > 80) q = [[q substringToIndex:80] stringByAppendingString:@"…"];
            [out addObject:[NSString stringWithFormat:@"%@ (replying to %@'s \"%@\"): %@", name,
                            [pending[@"who"] integerValue] == WMSpeakerMe ? @"ME" : @"THEM", q, t]];
            pending = nil;
        } else {
            [out addObject:[NSString stringWithFormat:@"%@: %@", name, t]];
        }
        [kept addObject:@{ @"who": who, @"t": t, @"n": [self _norm:t] }];
    }
    return out;
}

#pragma mark - public

// How many frames Vision reads at once. Two inside SpringBoard; the stock keyboard, which has far less
// memory to spend, sets one.
static NSInteger gWMOCRPasses = 2;
+ (void)setMaxParallelPasses:(NSInteger)n { gWMOCRPasses = n < 1 ? 1 : (n > 4 ? 4 : n); }

+ (void)transcriptFromFrames:(NSArray<UIImage *> *)frames
                  completion:(void(^)(NSString *, NSInteger))done {
    [self transcriptFromFrames:frames fast:NO completion:done];
}

// fast = the model will SEE these frames itself (Claude / Kimi vision), so the OCR text is only a
// ME/THEM hint and Vision's fast recognizer is plenty; accurate stays for text-only models.
// Frames are recognised in parallel and merged back in their original order.
+ (void)transcriptFromFrames:(NSArray<UIImage *> *)frames
                        fast:(BOOL)fast
                  completion:(void(^)(NSString *, NSInteger))done {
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
        NSMutableArray<NSDictionary *> *all = [NSMutableArray array];
        for (NSArray *msgs in perFrame) {                   // oldest first
            for (NSDictionary *m in msgs) {
                // frames overlap a little when scrolling: skip recent duplicates
                BOOL dup = NO;
                for (NSUInteger k = all.count > 8 ? all.count - 8 : 0; k < all.count && !dup; k++)
                    dup = [all[k][@"who"] isEqual:m[@"who"]] && [all[k][@"t"] isEqualToString:m[@"t"]];
                if (!dup) [all addObject:m];
            }
        }
        NSArray<NSString *> *out = [self _linesFoldingQuotes:all];
        // keep the latest 40 messages to bound cost
        NSArray *tail = out.count > 40 ? [out subarrayWithRange:NSMakeRange(out.count - 40, 40)] : out;
        NSString *t = tail.count ? [tail componentsJoinedByString:@"\n"] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{ done(t, tail.count); });
    });
}

@end
