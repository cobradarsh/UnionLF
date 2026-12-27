/*  MudraFind.m — is there a one-time code in this text, and which of the numbers is it?

    A number only counts if the text speaks of a code (OTP, verification code, "log in"…). Then every group of 4 to 8
    digits, or a short mix of capitals and digits, is weighed: near the word that announces a code is good; money, card
    and account endings, dates, times, phone and order numbers are not codes. Nothing is sent anywhere.              */

#import "Mudra.h"

@implementation MudraCode
@end

static NSRegularExpression *Rx(NSString *pattern) {
    NSError *error = nil;
    NSRegularExpression *rx = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:&error];
    if (!rx) KitLog(@"pattern: %@", error.localizedDescription);
    return rx;
}

// Words that announce a code. The strong ones are enough for themselves; the weak ones ("code") need a plain look around.
static NSString *const kStrong =
    @"\\botps?\\b|\\bo\\.t\\.p|ओटीपी|one[ -]?time[ -]?(?:pass(?:word|code)?|code|pin)|verification[ -]?(?:code|pin|number)|"
    @"(?:security|login|log[ -]?in|sign[ -]?in|access|auth(?:entication|orization|orisation)?|confirmation|activation|2fa|two[ -]factor|passkey) ?(?:code|pin|passcode)|"
    @"\\bpass ?code\\b|\\bverify(?:ing)? (?:your|the|this|that|it)\\b|\\bto (?:verify|log ?in|sign ?in|authenticate)\\b|\\bcode (?:to|for) (?:verify|log|sign|reset|confirm)";
static NSString *const kWeak = @"\\bcode\\b|\\bpin\\b|\\bcodigo\\b|\\bkode\\b|कोड";
// A shop's code is not a one-time code.
static NSString *const kShop = @"\\b(?:coupon|promo(?:code)?|voucher|discount|cash ?back|flat (?:rs|₹|inr|\\d)|% off|referral|gift card|sale|offer(?:s)?)\\b|\\d ?% ?(?:off|cash)";

static BOOL Has(NSRegularExpression *rx, NSString *s) { return [rx firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil; }

static NSString *Around(NSString *s, NSRange r, NSInteger before, NSInteger after) {
    NSInteger from = MAX(0, (NSInteger)r.location - before), to = MIN((NSInteger)s.length, (NSInteger)NSMaxRange(r) + after);
    return [s substringWithRange:NSMakeRange((NSUInteger)from, (NSUInteger)(to - from))];
}

MudraCode *MudraFindCode(NSString *text) {
    static NSRegularExpression *strong, *weak, *shop, *groups, *mixed, *notBefore, *notAfter, *introduces, *follows, *bound, *mostlyDate;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        strong = Rx(kStrong);
        weak = Rx(kWeak);
        shop = Rx(kShop);
        // 4 to 8 digits in a row, or two groups of three or four ("482 913", "1234-5678"), not inside a longer number or word
        groups = Rx(@"(?<![\\p{L}\\p{Nd}.,/+*#₹$€£-])(?<!\\p{Nd}:)(?:[gG]-)?(\\p{Nd}{3}[ -]\\p{Nd}{3}|\\p{Nd}{4}[ -]\\p{Nd}{4}|\\p{Nd}{4,8})(?![\\p{L}\\p{Nd}]|[.,:/]\\p{Nd}|-\\p{Nd}|[ ]?%)");
        mixed = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9.,/:#@-])((?=[A-Z0-9-]*[0-9])(?=[A-Z0-9-]*[A-Z])[A-Z0-9]{3,8}(?:-[A-Z0-9]{3,6})?)(?![A-Za-z0-9/@]|\\.[a-z0-9])" options:0 error:nil];
        notBefore = Rx(@"(?:[₹$€£©*]|(?<![\\p{L}\\p{Nd}])(?:rs\\.?|inr|usd|amount(?: of)?|txn(?: of)?|a/c(?: no\\.?)?|acct?(?:ount)?(?: no\\.?| number)?|card(?: no\\.?| number)?|ending(?: with| in)?|ends? (?:with|in)|x{2,}|"
                       @"order(?: id| no\\.?| number)?|ref(?:erence)?(?: id| no\\.?| number)?|invoice(?: no\\.?)?|pnr|ticket(?: no\\.?)?|id|call|dial|tel|phone|sms|to|toll[ -]?free|flight|train|vehicle(?: no\\.?)?|flat|house|room|pin ?code|postal code|zip(?: code)?|since|year|in))[ :#.-]*$");
        notAfter = Rx(@"^ ?(?:/-|rs\\b|inr\\b|points?\\b|km\\b|kms\\b|kg\\b|mins?\\b|minutes?\\b|hours?\\b|hrs?\\b|days?\\b|people\\b|new\\b|unread\\b|messages?\\b|photos?\\b|likes?\\b|views?\\b|steps\\b|am\\b|pm\\b|calories|kcal)");
        introduces = Rx(@"(?:(?:otp|code|pin|passcode|password|ओटीपी|कोड)(?: (?:is|are|no\\.?|number|for [^.:\\n]{1,60}? is))?|\\bis|\\buse|\\benter|\\bshare|\\bsubmit|\\btype)[ :=\\-–—\"'(\\[<*]*$");
        follows = Rx(@"^[ .,\"')\\]>*]*(?:is (?:your|the|an?)\\b|to (?:verify|log|sign|confirm|complete|reset|auth|continue|access)|as (?:your|the|an?)\\b|\\bfor (?:login|verification|your))");
        bound = Rx(@"@([a-z0-9.-]+\\.[a-z]{2,}) #([a-z0-9-]{4,10})\\b");                 // Apple's form for a code that belongs to a site
        mostlyDate = Rx(@"^(?:19|20)\\d\\d$");
    });
    if (text.length < 4) return nil;
    if (text.length > 1800) text = [text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:1800].location];
    NSRange all = NSMakeRange(0, text.length);

    NSTextCheckingResult *site = [bound firstMatchInString:text options:0 range:all];
    NSArray<NSTextCheckingResult *> *words = [strong matchesInString:text options:0 range:all];
    BOOL sure = words.count > 0 || site;
    if (!sure) {
        words = [weak matchesInString:text options:0 range:all];
        if (words.count == 0 || Has(shop, text)) return nil;
    }

    MudraCode *best = nil;
    double bestScore = 0;
    for (int kind = 0; kind < 2; kind++) {
        for (NSTextCheckingResult *m in [kind ? mixed : groups matchesInString:text options:0 range:all]) {
            NSRange r = [m rangeAtIndex:1];
            NSString *shown = [text substringWithRange:r], *before = Around(text, NSMakeRange(r.location, 0), 28, 0), *after = Around(text, NSMakeRange(NSMaxRange(r), 0), 0, 26);
            if (Has(notBefore, before) || Has(notAfter, after)) continue;
            BOOL said = Has(introduces, before), told = Has(follows, after);
            NSUInteger away = NSUIntegerMax;
            for (NSTextCheckingResult *w in words) {
                NSUInteger d = w.range.location > r.location ? w.range.location - NSMaxRange(r) : r.location - MIN(r.location, NSMaxRange(w.range));
                away = MIN(away, d);
            }
            if (site && NSEqualRanges(r, [site rangeAtIndex:2])) said = YES;
            double score = (said ? 6 : 0) + (told ? 5 : 0) + (away == NSUIntegerMax ? 0 : MAX(0, 4 - away / 25.0));
            NSMutableString *code = [NSMutableString string];
            NSUInteger digits = 0;
            for (NSUInteger i = 0; i < shown.length; i++) {
                unichar c = [shown characterAtIndex:i];
                if (c == ' ' || c == '-') continue;
                if ([NSCharacterSet.decimalDigitCharacterSet characterIsMember:c]) {       // १२३४ is typed as 1234
                    digits++;
                    NSString *plain = [[NSString stringWithCharacters:&c length:1] stringByApplyingTransform:NSStringTransformToLatin reverse:NO];
                    [code appendString:plain.length == 1 ? plain : [NSString stringWithCharacters:&c length:1]];
                } else {
                    [code appendFormat:@"%C", c];
                }
            }
            if (kind == 0) {
                if (code.length == 6) score += 2;
                else if (code.length == 4) score += 1;
                if ([shown containsString:@"-"] && code.length == 8) score -= 2;
                if (Has(mostlyDate, code)) score -= 4;
                if (!sure && !said && !told) continue;
            } else {
                // capitals and digits: only when it is plainly introduced, or it would be a flight, a plate or a product
                if (!(said || told) || digits < 2 || code.length < 5 || code.length > 9 || Has(shop, text)) continue;
                score -= 1;
            }
            if (score < 3 || score <= bestScore) continue;
            best = [MudraCode new];
            best.code = code;
            best.shown = shown;
            best.range = r;
            bestScore = score;
        }
    }
    if (best && site && [[text substringWithRange:[site rangeAtIndex:2]] isEqualToString:best.shown]) best.domain = [text substringWithRange:[site rangeAtIndex:1]].lowercaseString;
    return best;
}

NSString *MudraHide(NSString *text, MudraCode *c) {
    if (!c || text.length == 0) return text;
    NSString *dots = [@"" stringByPaddingToLength:c.code.length withString:@"•" startingAtIndex:0];
    // the code itself, however it is grouped: 482913, 482 913, 482-913
    NSMutableArray *signs = [NSMutableArray array];
    for (NSUInteger i = 0; i < c.code.length; i++) [signs addObject:[NSRegularExpression escapedPatternForString:[c.code substringWithRange:NSMakeRange(i, 1)]]];
    NSString *out = [text stringByReplacingOccurrencesOfString:c.shown withString:dots];
    return [Rx([signs componentsJoinedByString:@"[ -]?"]) stringByReplacingMatchesInString:out options:0 range:NSMakeRange(0, out.length) withTemplate:dots];
}

NSString *MudraMask(NSString *text) { return MudraHide(text, MudraFindCode(text)); }
