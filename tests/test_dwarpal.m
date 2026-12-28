/*  Who may ring, on made-up calls and notifications.                                                                 */
#import "../dwarpal/DwarpalGate.h"

static int failed, passed;
static void check(NSString *what, BOOL ok) { if (ok) passed++; else { failed++; printf("FAIL  %s\n", what.UTF8String); } }
static void kind(int want, NSString *app, NSString *text) {
    int got = DwarpalKind(app, text);
    if (got == want) passed++;
    else { failed++; printf("FAIL  wanted %d, got %d: %s: %s\n", want, got, app.UTF8String, text.UTF8String); }
}
static DwarpalCall *call(NSString *number, BOOL known, double when) {
    DwarpalCall *c = [DwarpalCall new];
    c.cellular = YES; c.number = number; c.known = known; c.when = when;
    return c;
}

int main(void) {
    @autoreleasepool {
        NSString *zomato = @"com.zomato.zomato", *swiggy = @"bundl.swiggy", *uber = @"com.ubercab.UberClient", *amazon = @"com.amazon.AmazonIN", *sms = @"com.apple.MobileSMS", *wa = @"net.whatsapp.WhatsApp";
        kind(1, zomato, @"Order accepted\nBiryani House is preparing your order");
        kind(1, swiggy, @"Your order is on the way\nRavi will reach you in 12 mins");
        kind(1, swiggy, @"Instamart\nYour delivery partner has arrived at your gate");
        kind(1, uber, @"Your driver is arriving\nKA 01 AB 1234, white Swift. PIN 4821");
        kind(1, @"bike.rapido.customer", @"Captain assigned\nSuresh is 4 mins away. OTP 4821");
        kind(1, @"olacabs.OlaCabs", @"Your cab has arrived. Share OTP 4821 to start the ride");
        kind(1, amazon, @"Shipped: your package with 1 item");
        kind(2, amazon, @"Out for delivery\nYour package is out for delivery and will arrive by 9 PM");
        kind(2, @"com.appflipkart.flipkart", @"Arriving today: your order of 1 item");
        kind(2, sms, @"Your Blue Dart shipment AWB 1234567890 is out for delivery. Call 9812345678");
        kind(2, sms, @"Dear customer, your parcel will be delivered today by our courier.");
        kind(1, wa, @"Your order from Croma is on the way with our delivery partner Kumar");
        kind(1, sms, @"Your cab is arriving in 5 mins. Driver Ravi, KA01AB1234");
        kind(0, zomato, @"Craving biryani? Get 50% OFF on your order");
        kind(0, swiggy, @"Free delivery on your order above Rs 199! Order now");
        kind(0, uber, @"20% off on your next 3 rides. Book now");
        kind(0, amazon, @"Great Indian Sale: deals on phones");
        kind(0, wa, @"Mom\nI am on the way, reach in 10 mins");
        kind(0, wa, @"Rahul\nbro where are you, the ride was fun");
        kind(0, sms, @"Rs.450 debited from a/c XX1234");
        kind(0, sms, @"Get 10% off on delivery today, use code SAVE");
        kind(0, @"com.google.Gmail", @"Weekly report\nThe order of the agenda has changed");

        DwarpalGate *g = [DwarpalGate new];
        NSString *why = nil;
        double t = 1798370000;                                 // 28 Dec 2026, about 11:13 UTC
        check(@"a contact rings", [g mayRing:call(@"+919812345678", YES, t) why:&why]);
        check(@"an unknown number does not", ![g mayRing:call(@"+918012345678", NO, t) why:&why]);
        check(@"its second call within three minutes does", [g mayRing:call(@"08012345678", NO, t + 100) why:&why] && [why containsString:@"second"]);
        check(@"another number does not", ![g mayRing:call(@"+918012345679", NO, t + 110) why:&why]);
        check(@"a second call after ten minutes does not", ![g mayRing:call(@"+918012345679", NO, t + 710) why:&why]);
        check(@"a hidden number does not", ![g mayRing:call(nil, NO, t) why:&why] && [why containsString:@"hidden"]);
        check(@"twice hidden neither", ![g mayRing:call(nil, NO, t + 20) why:&why]);
        g.twice = NO;
        check(@"second call switched off", ![g mayRing:call(@"+918012345679", NO, t + 720) why:&why]);
        g.twice = YES;
        DwarpalCall *whatsapp = call(@"+918012345678", NO, t); whatsapp.cellular = NO;
        check(@"WhatsApp and FaceTime calls are left alone", [g mayRing:whatsapp why:&why]);
        DwarpalCall *help = call(@"112", NO, t); help.emergency = YES;
        check(@"an emergency service that calls back rings", [g mayRing:help why:&why]);

        check(@"an advert does not open it", ![g notification:zomato text:@"Get 50% OFF" name:@"Zomato" when:t] && g.openUntil == 0);
        check(@"an order opens it", [g notification:zomato text:@"Your order is on the way" name:@"Zomato" when:t] && fabs(g.openUntil - t - 3600) < 1);
        check(@"unknown numbers ring then", [g mayRing:call(@"+917012345678", NO, t + 3000) why:&why] && [why containsString:@"Zomato"]);
        check(@"and an hour later they do not", ![g mayRing:call(@"+917012345678", NO, t + 3700) why:&why]);
        check(@"a later notification keeps it open longer", [g notification:zomato text:@"Your delivery partner has arrived" name:@"Zomato" when:t + 1800] && fabs(g.openUntil - t - 5400) < 1);
        NSDate *noon = [NSCalendar.currentCalendar dateBySettingHour:12 minute:0 second:0 ofDate:[NSDate dateWithTimeIntervalSince1970:t] options:0];
        DwarpalGate *day = [DwarpalGate new];
        [day notification:amazon text:@"Out for delivery" name:@"Amazon" when:noon.timeIntervalSince1970];
        check(@"out for delivery: until nine in the evening", fabs(day.openUntil - noon.timeIntervalSince1970 - 9 * 3600) < 1);
        [day notification:zomato text:@"Your order is on the way" name:@"Zomato" when:noon.timeIntervalSince1970 + 60];
        check(@"a shorter reason does not shorten it", [day.openFor isEqualToString:@"Amazon"]);
        double late = noon.timeIntervalSince1970 + 10 * 3600;
        DwarpalGate *night = [DwarpalGate new];
        [night notification:amazon text:@"Out for delivery" name:@"Amazon" when:late];
        check(@"out for delivery at ten at night: an hour", fabs(night.openUntil - late - 3600) < 1);
        [day close];
        check(@"closed by hand", ![day mayRing:call(@"+917012345678", NO, noon.timeIntervalSince1970 + 60) why:&why]);
        // callers the user talked to
        DwarpalGate *h = [DwarpalGate new];
        [h talkedTo:@"+91 90123 45678" when:t];
        check(@"talked to before: rings, however the number is written", [h mayRing:call(@"09012345678", NO, t + 86400) why:&why] && [why containsString:@"talked"]);
        check(@"another one does not", ![h mayRing:call(@"+919012345679", NO, t + 86400) why:&why]);
        check(@"after 90 days no more", ![h mayRing:call(@"+919012345678", NO, t + 91 * 86400.0) why:&why]);
        [h talkedTo:nil when:t]; [h talkedTo:@"" when:t]; [h talkedTo:@"1909" when:t];
        check(@"hidden and short numbers are not remembered", h.talked.count == 1);
        for (int i = 0; i < 400; i++) [h talkedTo:[NSString stringWithFormat:@"+9180000%05d", i] when:t + 1 + i];
        check(@"300 at most, the oldest go", h.talked.count == 300 && ![h mayRing:call(@"+919012345678", NO, t + 500) why:&why] && [h mayRing:call(@"+918000000399", NO, t + 500) why:&why]);
        [h talkedTo:@"+918111111111" when:t + 100 * 86400.0];
        check(@"and the ones of more than 90 days ago", h.talked.count == 1);
        DwarpalGate *again = [DwarpalGate new];
        again.talked = h.talked;
        check(@"they outlast a respring", [again mayRing:call(@"+918111111111", NO, t + 101 * 86400.0) why:&why]);
        again.talked = (id)@{ @5: @6, @"x": @"y", @"8111111111": @(t) };
        check(@"a damaged file does no harm", again.talked.count == 1);
        again.talked = (id)@"what";
        check(@"nor does one with something else in it", again.talked.count == 0);
        check(@"numbers for help", DwarpalIsHelp(@"112") && DwarpalIsHelp(@"108") && DwarpalIsHelp(@"100") && !DwarpalIsHelp(@"1002") && !DwarpalIsHelp(@"+919812345100") && !DwarpalIsHelp(nil) && !DwarpalIsHelp(@""));
        [again openFor:@"an emergency call" until:t + 86400];
        check(@"after a call for help even a hidden number rings", [again mayRing:call(nil, NO, t + 80000) why:&why] && ![again mayRing:call(nil, NO, t + 90000) why:&why]);
        DwarpalGate *late = [DwarpalGate new];
        [late notification:zomato text:@"Your order is on the way" name:@"Zomato" when:t - 2400];
        check(@"a notification that is 40 minutes late opens it for the other 20", [late mayRing:call(@"+917012345678", NO, t + 1100) why:&why] && ![late mayRing:call(@"+917012345679", NO, t + 1300) why:&why]);

        g.enabled = NO;
        check(@"switched off: everything rings", [g mayRing:call(@"+916012345678", NO, t + 99999) why:&why]);
        printf(failed ? "%d of %d checks failed\n" : "all %2$d checks passed\n", failed, passed + failed);
    }
    return failed != 0;
}
