/*  DwarpalGate.m — see DwarpalGate.h.                                                                               */
#import "DwarpalGate.h"

@implementation DwarpalCall
@end

static NSRegularExpression *Rx(NSString *pattern) { return [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil]; }
static BOOL Has(NSRegularExpression *rx, NSString *s) { return [rx firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil; }

int DwarpalKind(NSString *app, NSString *text) {
    static NSSet<NSString *> *apps;
    static NSRegularExpression *running, *advert, *today, *plain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // checked against the App Store in India, December 2026
        apps = [NSSet setWithArray:@[
            @"bundl.swiggy", @"com.zomato.zomato", @"com.zeptonow.customer", @"com.grofers.consumer", @"com.bigbasket.mobileapp", @"com.jio.jiomart", @"com.dominosin.olo", @"com.Faasos",
            @"com.poncho.eatclub", @"com.presto.restaurant.licious", @"com.freshtohome.fresh", @"com.justswish.swish", @"bundl.toing", @"com.milkbasket.app", @"in.countrydelight.app",
            @"com.firstclub.app", @"com.ubercab.UberEats",
            @"com.ubercab.UberClient", @"olacabs.OlaCabs", @"bike.rapido.customer", @"in.juspay.nammayatri", @"net.openkochi.yatri", @"ru.inDriver-ru", @"com.gsm.customer",
            @"in.theporter.customerapp", @"global.dostavista.client",
            @"com.amazon.AmazonIN", @"com.appflipkart.flipkart", @"com.myntra.Myntra", @"com.ril.ajiofnl", @"com.meesho.Meesho", @"com.nykaa.ios", @"com.nds.ios", @"com.tatadigital.tcp",
            @"com.tata.tatacliq", @"com.ril.Reliance-Digital", @"com.delhiveryConsigneeApp", @"com.shadowfax.courier", @"com.dhl.exp.dhlmobile", @"app.shiprocket",
        ]];
        // an order or a ride that is running, in one of those apps
        running = Rx(@"\\b(?:order(?:ed)? (?:is |has been |was )?(?:placed|confirmed|accepted|received|packed|picked|dispatched|shipped|on (?:its|the) way|arriving|out|being|almost|near)|your order|"
                     @"picked up|on (?:its|the|their) way|out for delivery|deliver(?:y|ing) (?:partner|executive|agent|boy|hero|person|to you|today|in \\d+)|arriv(?:ing|ed|es)|reach(?:ing|ed)|(?:min(?:ute)?s?) away|"
                     @"(?:driver|captain|rider|valet|partner|cab|auto|bike|ride|trip|car)\\b.{0,40}\\b(?:assigned|found|accepted|confirmed|arriv\\w*|here|waiting|way|started|otp|pin|booked|minutes?|mins?)|"
                     @"otp|start pin|at your (?:door(?:step)?|gate|location)|shipped|shipment|package|parcel|courier)");
        // adverts of the same apps
        advert = Rx(@"\\d ?% ?(?:off|cash ?back)|\\boff on\\b|\\bflat (?:rs|₹|\\d)|\\bfree deliver(?:y|ies)\\b|\\bcoupon|\\bpromo\\b|\\buse code\\b|\\border now\\b|\\bbook now\\b|\\bshop now\\b|\\bcraving|\\bhungry\\b|\\bdeals?\\b|\\bsale\\b|\\boffers?\\b|\\bcashback\\b|\\bsave (?:rs|₹|up ?to|\\d)");
        // a parcel that comes some time today
        today = Rx(@"\\bout for deliver(?:y|ies)\\b|\\b(?:be delivered|arriving|arrive|delivery (?:is )?(?:expected|scheduled)|deliver(?:ed)? by) (?:by |before )?(?:today|\\d{1,2} ?(?:am|pm))|\\bdelivering today\\b");
        // the same in a message from anyone (couriers write SMS and WhatsApp): only plain cases
        plain = Rx(@"\\bdelivery (?:partner|executive|agent|associate|boy|person)\\b|\\b(?:driver|captain)\\b.{0,40}\\b(?:assigned|arriving|arrived|on the way|will reach)\\b|\\byour (?:cab|driver|ride|captain)\\b.{0,60}\\b(?:assigned|arriv\\w*|here|way|otp|confirmed)\\b|"
                   @"\\byour (?:order|parcel|package|shipment|courier)\\b.{0,80}\\b(?:out for|on (?:its|the) way|arriving|picked up|will reach|reach you)\\b");
    });
    if (text.length == 0) return 0;
    if ([apps containsObject:app]) {
        if (Has(today, text)) return 2;
        return Has(running, text) && !Has(advert, text) ? 1 : 0;
    }
    if (Has(advert, text)) return 0;
    if (Has(today, text) && Has(Rx(@"\\b(?:order|parcel|package|shipment|courier|consignment|awb|item|delivery)\\b"), text)) return 2;
    return Has(plain, text) ? 1 : 0;
}

static NSString *DwarpalNumber(NSString *number) {             // the last ten digits: +91 98… and 098… are the same caller
    NSString *digits = [[number componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
    return digits.length > 10 ? [digits substringFromIndex:digits.length - 10] : digits;
}

BOOL DwarpalIsHelp(NSString *number) {
    return [@[ @"112", @"100", @"101", @"102", @"108", @"181", @"1033", @"1073", @"1077", @"1078", @"1091", @"1098", @"1906", @"911", @"999" ] containsObject:DwarpalNumber(number ?: @"")];
}

@implementation DwarpalGate {
    NSMutableDictionary<NSString *, NSNumber *> *_calls;       // number -> when it was silenced; in memory only
    NSMutableDictionary<NSString *, NSNumber *> *_talked;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _calls = [NSMutableDictionary dictionary];
    _talked = [NSMutableDictionary dictionary];
    _enabled = _twice = YES;
    _minutes = 60;
    _openFor = @"";
    return self;
}

- (void)openFor:(NSString *)what until:(double)until {
    if (until <= _openUntil) return;
    _openUntil = until;
    _openFor = [what copy];
}

- (void)close { _openUntil = 0; _openFor = @""; }

- (NSDictionary<NSString *, NSNumber *> *)talked { return [_talked copy]; }

- (void)setTalked:(NSDictionary<NSString *, NSNumber *> *)talked {             // from a file: nothing in it is taken for granted
    [_talked removeAllObjects];
    if ([talked isKindOfClass:NSDictionary.class]) [talked enumerateKeysAndObjectsUsingBlock:^(id number, id when, __unused BOOL *stop) {
        if ([number isKindOfClass:NSString.class] && [when isKindOfClass:NSNumber.class]) self->_talked[number] = when;
    }];
}

- (void)talkedTo:(NSString *)number when:(double)when {
    NSString *digits = DwarpalNumber(number ?: @"");
    if (digits.length < 5) return;
    _talked[digits] = @(when);
    for (NSString *old in _talked.allKeys) if (when - _talked[old].doubleValue > 90 * 86400.0) [_talked removeObjectForKey:old];
    if (_talked.count <= 300) return;
    NSArray<NSString *> *oldest = [_talked keysSortedByValueUsingSelector:@selector(compare:)];
    [_talked removeObjectsForKeys:[oldest subarrayWithRange:NSMakeRange(0, _talked.count - 300)]];
}

- (BOOL)notification:(NSString *)app text:(NSString *)text name:(NSString *)name when:(double)when {
    int kind = DwarpalKind(app, text);
    if (!kind) return NO;
    double until = when + MAX(5, _minutes) * 60, was = _openUntil;
    if (kind == 2) {                                           // until nine in the evening
        NSDate *nine = [NSCalendar.currentCalendar dateBySettingHour:21 minute:0 second:0 ofDate:[NSDate dateWithTimeIntervalSince1970:when] options:0];
        until = MAX(until, nine.timeIntervalSince1970);
    }
    [self openFor:name until:until];
    return _openUntil > was;
}

- (BOOL)mayRing:(DwarpalCall *)call why:(NSString **)why {
    if (!_enabled) { *why = @"Dwarpal is off"; return YES; }
    if (!call.cellular) { *why = @"not a phone call"; return YES; }
    if (call.emergency) { *why = @"an emergency call"; return YES; }
    if (call.known) { *why = @"a known caller"; return YES; }
    if (call.when < _openUntil) { *why = [NSString stringWithFormat:@"the gate is open (%@)", _openFor]; return YES; }
    NSString *number = DwarpalNumber(call.number ?: @"");
    if (number.length == 0) {
        *why = @"a hidden number";
        return _hiddenRings;
    }
    NSNumber *spoke = _talked[number];
    if (spoke && call.when - spoke.doubleValue <= 90 * 86400.0) { *why = @"you talked to this number before"; return YES; }
    NSNumber *before = _calls[number];
    if (_twice && before && call.when - before.doubleValue <= 180 && call.when >= before.doubleValue) { *why = @"the second call in three minutes"; return YES; }
    for (NSString *old in _calls.allKeys) if (fabs(call.when - _calls[old].doubleValue) > 600) [_calls removeObjectForKey:old];
    _calls[number] = @(call.when);
    *why = @"an unknown number";
    return NO;
}
@end
