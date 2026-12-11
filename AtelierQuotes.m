/*  AtelierQuotes.m — the live numbers above the clock: NIFTY and SENSEX, and whatever else
    Settings asks for (Bank Nifty, India VIX, USD/INR, crude, gold, symbols typed in).

    Where they come from: Yahoo Finance's public feed, the one its own web pages read:

        https://query1.finance.yahoo.com/v7/finance/spark?symbols=%5ENSEI,%5EBSESN&range=1d&interval=1d

    One request for all of them: about 1.4 KB on the wire for seven symbols (measured on
    11 Dec 2026). Up to 1.2.4 it was one "chart" request a symbol with the day's minute bars in
    it, 5.7 KB each. spark.result[i].response[0].meta has regularMarketPrice,
    chartPreviousClose, regularMarketTime and exchangeTimezoneName. No key, no account, no
    cookie. If that request stops answering, the per-symbol one is used for a while
    (/v8/finance/chart/SYMBOL, same meta); query2 is asked when query1 fails. The feed can lag
    the exchange, and futures (crude, gold) are ten minutes or more behind by the exchange's
    rule; the band says how old a number is when that is over a minute. Crude and gold are the
    international contracts in dollars, not MCX. The source sits behind a small protocol
    (AtelierQuoteSource) so that another one, a broker's for instance, can take its place later.

    What goes out: GET requests with a generic User-Agent. An ephemeral session: no cookies kept
    or sent, no cache, no credentials, a four-second timeout. Nothing about the user or the
    phone is in the request.

    When: only between -start and -stop, that is while the bench is on screen.
      - India's session is open (weekdays, 09:15 to 15:30, holidays excluded) and an Indian
        number is wanted: every 5 seconds.
      - Otherwise, while a number from abroad is trading (its last trade is under half an hour
        old): every 15 seconds.
      - Nothing is trading: one fetch when the bench comes up, for the last close; then a look
        at the clock every 30 seconds to see whether India has opened, and, only if a number
        from abroad is wanted, one fetch every five minutes to see whether its market has. (If
        the bench was up through India's close, one more fetch ten minutes later: the closing
        figure takes a few minutes to settle.)
      - A failure or an HTTP 429: the old numbers stay, dimmed, and the next tries come after
        10, 20, 40 and then 60 seconds.
    -stop cancels whatever is in flight and throws the session away.                           */

#import "Atelier.h"

@implementation AtelierQuote
@end

#pragma mark - Yahoo

@protocol AtelierQuoteSource <NSObject>
- (NSString *)name;
// `wanted`: @[ @[ symbol, label ] ]. `done` may be called on any thread: the quotes that came (in
// any order; nil when none did), what went wrong if anything did (status is the HTTP status
// when there was one), and by which road they came.
- (void)fetch:(NSArray<NSArray<NSString *> *> *)wanted
         done:(void (^)(NSArray<AtelierQuote *> *quotes, NSString *problem, NSInteger status, NSString *how))done;
- (void)shutDown;
@end

@interface AtelierYahooSource : NSObject <AtelierQuoteSource>
@end

@implementation AtelierYahooSource {
    NSURLSession *_session;
    NSInteger _sparkMisses;          // answers in a row that the all-in-one request did not give
    NSInteger _chartRounds;          // fetches still to make one symbol at a time before it is tried again
}

- (NSString *)name { return @"Yahoo Finance"; }

- (NSURLSession *)_openSession {
    if (_session) return _session;
    NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    c.HTTPCookieStorage = nil;
    c.HTTPShouldSetCookies = NO;
    c.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    c.URLCache = nil;
    c.URLCredentialStorage = nil;
    c.requestCachePolicy = NSURLRequestReloadIgnoringLocalAndRemoteCacheData;
    c.timeoutIntervalForRequest = 4;
    c.timeoutIntervalForResource = 6;
    c.waitsForConnectivity = NO;
    c.HTTPMaximumConnectionsPerHost = 2;
    c.HTTPAdditionalHeaders = @{ @"User-Agent": @"Mozilla/5.0", @"Accept": @"application/json", @"Accept-Language": @"en" };
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 1;
    queue.qualityOfService = NSQualityOfServiceUtility;
    _session = [NSURLSession sessionWithConfiguration:c delegate:nil delegateQueue:queue];
    return _session;
}

- (void)shutDown {
    [_session invalidateAndCancel];
    _session = nil;
}

static NSString *AtelierEscaped(NSString *symbol) {
    static NSCharacterSet *plain;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [NSMutableCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"];
        [set addCharactersInString:@".-"];
        plain = [set copy];
    });
    return [symbol stringByAddingPercentEncodingWithAllowedCharacters:plain] ?: @"";
}

// One symbol's "meta", the same in both kinds of answer.
+ (AtelierQuote *)quoteFromMeta:(id)meta symbol:(NSString *)symbol label:(NSString *)label problem:(NSString **)problem {
    if (![meta isKindOfClass:NSDictionary.class]) {
        if (problem) *problem = @"the answer has no meta";
        return nil;
    }
    id price = meta[@"regularMarketPrice"], time = meta[@"regularMarketTime"], zone = meta[@"exchangeTimezoneName"];
    id previous = meta[@"previousClose"];
    if (![previous isKindOfClass:NSNumber.class]) previous = meta[@"chartPreviousClose"];
    if (![price isKindOfClass:NSNumber.class] || [price doubleValue] <= 0) {
        if (problem) *problem = @"the answer has no regularMarketPrice";
        return nil;
    }
    AtelierQuote *q = [AtelierQuote new];
    q.symbol = symbol;
    q.label = label;
    q.price = [price doubleValue];
    q.previousClose = [previous isKindOfClass:NSNumber.class] ? [previous doubleValue] : 0;
    q.marketTime = [time isKindOfClass:NSNumber.class] ? [NSDate dateWithTimeIntervalSince1970:[time doubleValue]] : nil;
    q.zone = [zone isKindOfClass:NSString.class] ? zone : nil;
    return q;
}

// /v8/finance/chart/SYMBOL: chart.result[0].meta
+ (AtelierQuote *)quoteFromData:(NSData *)data symbol:(NSString *)symbol label:(NSString *)label problem:(NSString **)problem {
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id chart = [json isKindOfClass:NSDictionary.class] ? json[@"chart"] : nil;
    id results = [chart isKindOfClass:NSDictionary.class] ? chart[@"result"] : nil;
    id first = ([results isKindOfClass:NSArray.class] && [results count]) ? results[0] : nil;
    id meta = [first isKindOfClass:NSDictionary.class] ? first[@"meta"] : nil;
    if (![meta isKindOfClass:NSDictionary.class]) {
        if (problem) *problem = @"the answer has no chart.result[0].meta";
        return nil;
    }
    return [self quoteFromMeta:meta symbol:symbol label:label problem:problem];
}

// /v7/finance/spark?symbols=A,B: spark.result[i] = { symbol, response: [ { meta } ] }
+ (NSArray<AtelierQuote *> *)quotesFromSparkData:(NSData *)data wanted:(NSArray<NSArray<NSString *> *> *)wanted problem:(NSString **)problem {
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id spark = [json isKindOfClass:NSDictionary.class] ? json[@"spark"] : nil;
    id results = [spark isKindOfClass:NSDictionary.class] ? spark[@"result"] : nil;
    if (![results isKindOfClass:NSArray.class]) {
        if (problem) *problem = @"the answer has no spark.result";
        return nil;
    }
    NSMutableDictionary<NSString *, NSString *> *labels = [NSMutableDictionary dictionary];
    for (NSArray<NSString *> *pair in wanted) labels[pair[0].uppercaseString] = pair[1];
    NSMutableArray<AtelierQuote *> *out = [NSMutableArray array];
    NSString *first = nil;
    for (id one in (NSArray *)results) {
        if (![one isKindOfClass:NSDictionary.class]) continue;
        NSString *symbol = [one[@"symbol"] isKindOfClass:NSString.class] ? [one[@"symbol"] uppercaseString] : nil;
        NSString *label = symbol ? labels[symbol] : nil;
        if (!label) continue;
        id answers = one[@"response"];
        id answer = ([answers isKindOfClass:NSArray.class] && [answers count]) ? answers[0] : nil;
        NSString *why = nil;
        AtelierQuote *q = [self quoteFromMeta:([answer isKindOfClass:NSDictionary.class] ? answer[@"meta"] : nil) symbol:symbol label:label problem:&why];
        if (q) [out addObject:q];
        else if (!first) first = [NSString stringWithFormat:@"%@: %@", symbol, why ?: @"?"];
    }
    if (out.count == 0 && problem) *problem = first ?: @"the answer has none of the symbols";
    return out;
}

- (void)_getAll:(NSArray<NSArray<NSString *> *> *)wanted host:(int)host
           done:(void (^)(NSArray<AtelierQuote *> *quotes, NSString *problem, NSInteger status, NSString *how))done {
    NSString *name = [NSString stringWithFormat:@"query%d.finance.yahoo.com", host];
    NSMutableArray<NSString *> *symbols = [NSMutableArray array];
    for (NSArray<NSString *> *pair in wanted) [symbols addObject:AtelierEscaped(pair[0])];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/v7/finance/spark?symbols=%@&range=1d&interval=1d",
                                       name, [symbols componentsJoinedByString:@","]]];
    NSString *how = [NSString stringWithFormat:@"one request for all, %@", name];
    if (!url) { done(nil, @"no address could be made of the symbols", 0, how); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPShouldHandleCookies = NO;
    __weak typeof(self) weak = self;
    [[[self _openSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        NSString *problem = nil;
        NSArray<AtelierQuote *> *quotes = nil;
        if (error) problem = error.localizedDescription ?: @"no answer";
        else if (status != 200) problem = [NSString stringWithFormat:@"HTTP %ld", (long)status];
        else quotes = [AtelierYahooSource quotesFromSparkData:data wanted:wanted problem:&problem];
        if (quotes.count == 0 && host == 1 && error.code != NSURLErrorCancelled && weak) {     // the other host, once
            [weak _getAll:wanted host:2 done:done];
            return;
        }
        done(quotes.count ? quotes : nil, problem, status, how);
    }] resume];
}

- (void)_getOne:(NSString *)symbol label:(NSString *)label host:(int)host
           done:(void (^)(AtelierQuote *quote, NSString *problem, NSInteger status))done {
    NSString *name = [NSString stringWithFormat:@"query%d.finance.yahoo.com", host];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/v8/finance/chart/%@?interval=1d&range=1d", name, AtelierEscaped(symbol)]];
    if (!url) { done(nil, @"no address could be made of the symbol", 0); return; }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPShouldHandleCookies = NO;
    __weak typeof(self) weak = self;
    [[[self _openSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        NSString *problem = nil;
        AtelierQuote *quote = nil;
        if (error) problem = error.localizedDescription ?: @"no answer";
        else if (status != 200) problem = [NSString stringWithFormat:@"HTTP %ld", (long)status];
        else quote = [AtelierYahooSource quoteFromData:data symbol:symbol label:label problem:&problem];
        if (!quote && host == 1 && error.code != NSURLErrorCancelled && weak) {          // the other host, once
            [weak _getOne:symbol label:label host:2 done:done];
            return;
        }
        done(quote, problem, status);
    }] resume];
}

- (void)_getEach:(NSArray<NSArray<NSString *> *> *)wanted
            done:(void (^)(NSArray<AtelierQuote *> *quotes, NSString *problem, NSInteger status, NSString *how))done {
    NSMutableArray<AtelierQuote *> *got = [NSMutableArray array];
    __block NSString *firstProblem = nil;
    __block NSInteger worstStatus = 0;
    dispatch_group_t group = dispatch_group_create();
    NSObject *lock = [NSObject new];
    for (NSArray<NSString *> *pair in wanted) {
        dispatch_group_enter(group);
        [self _getOne:pair[0] label:pair[1] host:1 done:^(AtelierQuote *quote, NSString *problem, NSInteger status) {
            @synchronized (lock) {
                if (quote) [got addObject:quote];
                else { if (!firstProblem) firstProblem = problem ?: @"no quote"; if (status) worstStatus = status; }
            }
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        done(got.count ? [got copy] : nil, firstProblem, worstStatus, @"one request a symbol");
    });
}

- (void)fetch:(NSArray<NSArray<NSString *> *> *)wanted
         done:(void (^)(NSArray<AtelierQuote *> *, NSString *, NSInteger, NSString *))done {
    if (wanted.count == 0) { done(nil, @"no symbols are wanted", 0, @"nothing asked"); return; }
    BOOL each = NO;
    @synchronized (self) {
        if (_chartRounds > 0) { _chartRounds--; each = YES; }
    }
    if (each) { [self _getEach:wanted done:done]; return; }
    __weak typeof(self) weak = self;
    [self _getAll:wanted host:1 done:^(NSArray<AtelierQuote *> *quotes, NSString *problem, NSInteger status, NSString *how) {
        AtelierYahooSource *me = weak;
        if (!me) { done(quotes, problem, status, how); return; }
        BOOL turn = NO;
        @synchronized (me) {
            if (quotes.count) me->_sparkMisses = 0;
            // no answer at all is the network's doing and 429 means "slower": neither is helped by
            // more requests. An answer that is no use, twice running, is the feed's doing.
            else if (status != 0 && status != 429 && ++me->_sparkMisses >= 2) { me->_sparkMisses = 0; me->_chartRounds = 40; turn = YES; }
        }
        if (!turn) { done(quotes, problem, status, how); return; }
        AtelierLog(@"quotes: the request for all symbols at once is no use (%@): one request a symbol for a while", problem ?: @"?");
        [me _getEach:wanted done:done];
    }];
}

@end

#pragma mark - the poller

@implementation AtelierQuotes {
    id<AtelierQuoteSource> _source;
    NSArray<NSArray<NSString *> *> *_wanted;             // what Settings asks for
    NSMutableDictionary<NSString *, AtelierQuote *> *_bySymbol;
    NSTimer *_timer;
    BOOL _running, _inFlight, _failing, _fake;
    BOOL _fresh;                         // an answer has come since the bench last came up
    BOOL _sawOpen;                       // India's session was open at the last answer
    CFAbsoluteTime _settleAt;            // when to fetch the settled close (0 = not waiting for one)
    CFAbsoluteTime _lastAnswer;          // when the last good answer came
    NSInteger _failures;                 // in a row
    NSInteger _generation;               // answers to an older start are dropped
    NSUInteger _fetches, _good;
    NSString *_lastProblem, *_lastHow, *_lastMissing;
}

+ (instancetype)shared {
    static AtelierQuotes *q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = [AtelierQuotes new]; q->_bySymbol = [NSMutableDictionary dictionary]; });
    return q;
}

- (void)_readWanted {
    _wanted = [[AtelierSettings shared] tickers];
    NSMutableSet<NSString *> *keep = [NSMutableSet set];
    for (NSArray<NSString *> *pair in _wanted) [keep addObject:pair[0]];
    for (NSString *symbol in _bySymbol.allKeys) if (![keep containsObject:symbol]) [_bySymbol removeObjectForKey:symbol];
}

- (NSArray<AtelierQuote *> *)quotes {
    if (!_wanted) [self _readWanted];
    NSMutableArray<AtelierQuote *> *out = [NSMutableArray array];
    for (NSArray<NSString *> *pair in _wanted) { AtelierQuote *q = _bySymbol[pair[0]]; if (q) [out addObject:q]; }
    return out;
}

- (AtelierQuote *)quoteFor:(NSString *)symbol { return symbol.length ? _bySymbol[symbol] : nil; }
- (BOOL)failing { return _failing; }
- (BOOL)running { return _running; }

// Does it keep NSE's hours? The feed says where a symbol trades; before its first answer the
// symbol's own shape has to do.
+ (BOOL)isIndian:(NSString *)symbol quote:(AtelierQuote *)quote {
    if (quote.zone.length) return [quote.zone isEqualToString:@"Asia/Kolkata"] || [quote.zone isEqualToString:@"Asia/Calcutta"];
    NSString *s = symbol.uppercaseString;
    for (NSString *head in @[ @"^NSE", @"^BSE", @"^CNX", @"^INDIA", @"^NIFTY" ]) if ([s hasPrefix:head]) return YES;
    return [s hasSuffix:@".NS"] || [s hasSuffix:@".BO"];
}

- (BOOL)tradingNow:(NSString *)symbol {
    AtelierQuote *q = [self quoteFor:symbol];
    NSDate *now = AtelierNow();
    if ([AtelierQuotes isIndian:symbol quote:q]) return AtelierIndiaSessionOpen(now);
    return q.marketTime != nil && [now timeIntervalSinceDate:q.marketTime] < 1800;
}

- (BOOL)showsNow:(NSString *)symbol {
    if ([AtelierQuotes isIndian:symbol quote:[self quoteFor:symbol]]) return AtelierIndiaShowWindow(AtelierNow());
    return [self tradingNow:symbol];
}

- (void)_changed {
    if (self.onChange) self.onChange();
}

- (BOOL)_wantedNow {
    return [AtelierSettings shared].showIndices && !_fake && _wanted.count > 0;
}

- (void)start {
    if (_running) return;
    _running = YES;
    _generation++;
    _failures = 0;
    _fresh = NO;                         // what is left from the last time is shown, and fetched again
    _sawOpen = NO;
    _settleAt = 0;
    [self _readWanted];
    if (![self _wantedNow]) return;
    [self _after:0.05];
}

- (void)stop {
    if (!_running) return;
    _running = NO;
    _generation++;
    _inFlight = NO;
    [_timer invalidate];
    _timer = nil;
    [_source shutDown];
    _source = nil;
}

- (void)settingsChanged {
    NSArray *before = _wanted;
    [self _readWanted];
    if (!_running) return;
    BOOL want = [self _wantedNow];
    if (want && ![before isEqualToArray:_wanted]) {      // other symbols than before: ask at once
        _fresh = NO;
        if (!_inFlight) [self _after:0.05];
    } else if (want && !_timer && !_inFlight) {
        [self _after:0.05];
    }
    if (!want) { [_timer invalidate]; _timer = nil; [_source shutDown]; _source = nil; _inFlight = NO; _generation++; }
}

- (void)_after:(NSTimeInterval)seconds {
    [_timer invalidate];
    __weak typeof(self) weak = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:MAX(0.02, seconds) repeats:NO block:^(NSTimer *t) { [weak _due]; }];
    _timer.tolerance = seconds >= 5 ? 0.5 : 0;
}

// What is trading among the wanted numbers: India's (in NSE's session), something from abroad.
- (void)_look:(BOOL *)india abroad:(BOOL *)abroad wantsAbroad:(BOOL *)wantsAbroad wantsIndia:(BOOL *)wantsIndia {
    BOOL session = AtelierIndiaSessionOpen(AtelierNow());
    BOOL i = NO, a = NO, wa = NO, wi = NO;
    for (NSArray<NSString *> *pair in _wanted) {
        if ([AtelierQuotes isIndian:pair[0] quote:_bySymbol[pair[0]]]) { wi = YES; if (session) i = YES; }
        else { wa = YES; if ([self tradingNow:pair[0]]) a = YES; }
    }
    if (india) *india = i;
    if (abroad) *abroad = a;
    if (wantsAbroad) *wantsAbroad = wa;
    if (wantsIndia) *wantsIndia = wi;
}

- (void)_due {
    _timer = nil;
    if (!_running || ![self _wantedNow]) return;
    BOOL india = NO, abroad = NO, wantsAbroad = NO;
    [self _look:&india abroad:&abroad wantsAbroad:&wantsAbroad wantsIndia:NULL];
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    BOOL settle = _settleAt > 0 && now >= _settleAt;
    if (!india && !abroad && _fresh && !_failing && !settle && _bySymbol.count) {
        // nothing is trading and the last numbers are on the glass: nothing to fetch. India's
        // open is noticed by the clock; a market abroad only by asking, every five minutes
        if (!wantsAbroad || now - _lastAnswer < 300) {
            [self _changed];
            [self _after:30];
            return;
        }
    }
    if (settle) _settleAt = 0;
    [self _fetch:NO];
}

- (void)_fetch:(BOOL)once {
    if (_inFlight) return;
    if (!_wanted) [self _readWanted];
    _inFlight = YES;
    _fetches++;
    if (!_source) _source = [AtelierYahooSource new];
    NSInteger generation = _generation;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    __weak typeof(self) weak = self;
    [_source fetch:_wanted done:^(NSArray<AtelierQuote *> *quotes, NSString *problem, NSInteger status, NSString *how) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weak _got:quotes problem:problem status:status how:how generation:generation took:CFAbsoluteTimeGetCurrent() - began once:once];
        });
    }];
}

- (void)_got:(NSArray<AtelierQuote *> *)quotes problem:(NSString *)problem status:(NSInteger)status how:(NSString *)how
  generation:(NSInteger)generation took:(double)took once:(BOOL)once {
    if (generation != _generation) return;                // the bench has gone since
    _inFlight = NO;
    static const double waits[] = { 10, 20, 40, 60 };
    double next;
    if (quotes.count) {
        BOOL wasFailing = _failing || _good == 0;
        for (AtelierQuote *q in quotes) if (q.symbol.length) _bySymbol[q.symbol] = q;
        NSMutableArray<NSString *> *missing = [NSMutableArray array];
        for (NSArray<NSString *> *pair in _wanted) {
            BOOL came = NO;
            for (AtelierQuote *q in quotes) if ([q.symbol isEqualToString:pair[0]]) { came = YES; break; }
            if (!came) [missing addObject:pair[0]];
        }
        NSString *missed = missing.count ? [missing componentsJoinedByString:@" "] : nil;
        BOOL news = !(missed == _lastMissing || [missed isEqualToString:_lastMissing ?: @""]) || ![how isEqualToString:_lastHow ?: @""];
        _lastMissing = missed;
        _lastHow = how;
        _failing = NO;
        _failures = 0;
        _good++;
        _lastProblem = missed ? [NSString stringWithFormat:@"no numbers came for %@", missed] : nil;
        _lastAnswer = CFAbsoluteTimeGetCurrent();
        _fresh = YES;
        BOOL india = NO, abroad = NO, wantsIndia = NO;
        [self _look:&india abroad:&abroad wantsAbroad:NULL wantsIndia:&wantsIndia];
        BOOL session = AtelierIndiaSessionOpen(AtelierNow());
        if (_sawOpen && !session && wantsIndia) _settleAt = CFAbsoluteTimeGetCurrent() + 600;      // it closed while the bench was up
        _sawOpen = session;
        next = india ? 5 : (abroad ? 15 : 30);
        if (wasFailing || once || news)
            AtelierLog(@"quotes: %@ · %@ in %.2f s%@ (%@)", [self _numbers], how ?: @"?", took,
                       missed ? [NSString stringWithFormat:@" · NOTHING for %@", missed] : @"",
                       india ? @"NSE's session is open, every 5 s" : (abroad ? @"a market abroad is trading, every 15 s" : @"nothing is trading: these are the last numbers"));
    } else {
        _failing = YES;
        _lastProblem = problem ?: @"?";
        next = waits[MIN(_failures, (NSInteger)3)];
        _failures++;
        AtelierLog(@"quotes: no answer (%@%@), try %ld, next in %.0f s", _lastProblem,
                   status ? [NSString stringWithFormat:@", HTTP %ld", (long)status] : @"", (long)_failures, next);
    }
    [self _changed];
    if (once && !_running) { [_source shutDown]; _source = nil; return; }
    if (_running && !_fake) [self _after:next];
}

- (NSString *)_numbers {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"HH:mm:ss";
    f.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Kolkata"];
    for (AtelierQuote *q in [self quotes])
        [parts addObject:[NSString stringWithFormat:@"%@ %.2f (previous close %.2f, at %@ IST)", q.label, q.price, q.previousClose,
                          q.marketTime ? [f stringFromDate:q.marketTime] : @"?"]];
    return parts.count ? [parts componentsJoinedByString:@" · "] : @"nothing yet";
}

#pragma mark tests

- (void)fetchOnce {
    AtelierLog(@"quotes: one real fetch");
    _fake = NO;
    [self _readWanted];
    if (!_running) _generation++;
    [self _fetch:YES];
}

- (void)inject:(NSString *)kind {
    [self _readWanted];
    if ([kind isEqualToString:@"off"]) {
        _fake = NO;
        _failing = NO;
        [_bySymbol removeAllObjects];
        [self _changed];
        if (_running) [self _after:0.05];
        return;
    }
    NSArray<NSString *> *kinds = @[ @"rise", @"fall", @"mixed", @"stale", @"error", @"none" ];
    if (![kinds containsObject:kind]) {
        AtelierLog(@"quotes: no such test \"%@\" (rise fall mixed stale error none off)", kind);
        return;
    }
    _fake = YES;
    [_timer invalidate];
    _timer = nil;
    NSDate *now = AtelierNow();
    // the last close and three prices for each symbol the tests know: a rise, a fall, and the "mixed" one
    static NSDictionary<NSString *, NSArray<NSNumber *> *> *known;
    if (!known) known = @{ @"^NSEI":     @[ @25227.90, @25800.60, @24986.35, @25301.10 ],
                           @"^BSESN":    @[ @82031.80, @83919.71, @81204.15, @100412.05 ],
                           @"^NSEBANK":  @[ @58410.35, @59102.80, @57944.10, @58120.45 ],
                           @"^INDIAVIX": @[ @14.43,    @15.02,    @13.91,    @14.52 ],
                           @"INR=X":     @[ @92.66,    @92.81,    @92.48,    @92.70 ],
                           @"CL=F":      @[ @81.91,    @83.04,    @80.92,    @81.20 ],
                           @"GC=F":      @[ @3745.80,  @3792.40,  @3679.70,  @3751.10 ] };
    BOOL keep = [kind isEqualToString:@"error"] && _bySymbol.count > 0;       // an error leaves what was there, dimmed
    if (!keep) [_bySymbol removeAllObjects];
    if (!keep && ![kind isEqualToString:@"none"]) {
        NSUInteger i = 0;
        for (NSArray<NSString *> *pair in _wanted) {
            NSString *symbol = pair[0];
            NSArray<NSNumber *> *row = known[symbol] ?: @[ @1000.00, @1011.30, @991.10, @1003.20 ];
            AtelierQuote *q = [AtelierQuote new];
            q.symbol = symbol;
            q.label = pair[1];
            q.previousClose = row[0].doubleValue;
            double age = 2;
            if ([kind isEqualToString:@"fall"]) q.price = row[2].doubleValue;
            else if ([kind isEqualToString:@"mixed"]) q.price = row[3].doubleValue;
            else q.price = row[1].doubleValue;
            if ([kind isEqualToString:@"mixed"] && [symbol isEqualToString:@"^BSESN"]) q.previousClose = 100931.80;     // a lakh, falling
            if ([kind isEqualToString:@"stale"]) age = i == 0 ? 150 : 930;
            if ([kind isEqualToString:@"error"]) age = 40;
            q.marketTime = [now dateByAddingTimeInterval:-age];
            q.zone = [AtelierQuotes isIndian:symbol quote:nil] ? @"Asia/Kolkata" : ([symbol isEqualToString:@"INR=X"] ? @"Europe/London" : @"America/New_York");
            _bySymbol[symbol] = q;
            i++;
        }
    }
    _failing = [kind isEqualToString:@"error"];
    _lastProblem = _failing ? @"HTTP 429 (test)" : nil;
    AtelierLog(@"quotes: test numbers \"%@\"", kind);
    [self _changed];
}

- (NSString *)debugState {
    NSMutableArray<NSString *> *want = [NSMutableArray array];
    if (!_wanted) [self _readWanted];
    for (NSArray<NSString *> *pair in _wanted)
        [want addObject:[NSString stringWithFormat:@"%@%@", pair[1], [self tradingNow:pair[0]] ? @"*" : @""]];
    return [NSString stringWithFormat:@"quotes %@%@%@ · wanted [%@] (* trading now) · %@ · %lu fetches, %lu good%@%@", _running ? @"running" : @"stopped",
            _fake ? @" (test numbers)" : @"", _failing ? @" FAILING" : @"", [want componentsJoinedByString:@" "], [self _numbers],
            (unsigned long)_fetches, (unsigned long)_good, _lastHow ? [NSString stringWithFormat:@" · by %@", _lastHow] : @"",
            _lastProblem ? [NSString stringWithFormat:@" · last problem: %@", _lastProblem] : @""];
}

@end
