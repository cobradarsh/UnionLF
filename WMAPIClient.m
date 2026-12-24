/*  WMAPIClient.m — ONE request per generation, returns 3 replies.
    You choose Claude or DeepSeek per reply in the sheet.
    Both get the on-device transcript (cheap, exact ME/THEM labels).
    Claude additionally gets the screenshot only if you enable it in
    Settings, or if the phone couldn't read the chat.                 */

#import "Wingman.h"
#if WM_IN_APP
#import "WPlus.h"      // WPSelfTest: the in-app version's log
#endif

// Claude reads best at <=1568 px on the long edge / ~1.15 MP and shrinks anything bigger
// server-side anyway, so a 3x Retina screenshot (~3 MP) only costs upload time on mobile data.
// Shrink first: roughly a third of the bytes per frame, same quality to the model.
static NSData *WPFrameJPEG(UIImage *img) {
    if (!img) return nil;
    CGFloat w = img.size.width * img.scale, h = img.size.height * img.scale;   // pixels
    if (w < 1 || h < 1) return UIImageJPEGRepresentation(img, 0.82);
    CGFloat s = MIN(1.0, MIN(1568.0 / MAX(w, h), sqrt(1150000.0 / (w * h))));
    NSData *jpeg = nil;
    @autoreleasepool {                        // free each resized copy now, not after the whole request
        UIImage *out = img;
        if (s < 1.0) {
            CGSize sz = CGSizeMake(floor(w * s), floor(h * s));
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
            fmt.scale = 1; fmt.opaque = YES;
            fmt.preferredRange = UIGraphicsImageRendererFormatRangeStandard;   // 8-bit: half the memory; JPEG is 8-bit anyway
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt];
            out = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
                [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
            }];
        }
        jpeg = UIImageJPEGRepresentation(out, 0.82);
    }
    return jpeg;
}

// Private session, created once, fully isolated from the host app (WhatsApp).
//
// An EPHEMERAL configuration is the key: it gives us our own in-memory cookie
// store, credential store and URL cache instead of the process-wide shared
// ones. Touching the *shared* stores posts notifications (cookies-changed,
// credentials-changed, cache) that WhatsApp observes -- and its observer is
// what hit the recursive os_unfair_lock abort (SIGTRAP). With ephemeral
// storage our requests post none of those, so WhatsApp's observers never fire.
// We also clear protocolClasses so any URL-protocol the host injected into the
// default config (its "XPlugins" interception layer) can't wrap our requests.
// Our own serial delegate queue keeps every callback off the host's queues.
NSURLSession *WMPrivateSession(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.waitsForConnectivity   = NO;
        cfg.HTTPCookieStorage      = nil;   // no shared-cookie notifications
        cfg.URLCredentialStorage   = nil;   // no shared-credential notifications
        cfg.URLCache               = nil;
        cfg.HTTPShouldSetCookies   = NO;
        cfg.protocolClasses        = @[];   // bypass any host-injected NSURLProtocol
        NSOperationQueue *q = [[NSOperationQueue alloc] init];
        q.name = @"com.adarsh.wingman.net";
        q.maxConcurrentOperationCount = 1;   // serial: our callbacks never overlap
        session = [NSURLSession sessionWithConfiguration:cfg delegate:nil delegateQueue:q];
    });
    return session;
}

// No reply ever contains a dash (the user's rule, 1.0.37): not an em or en dash, not ' - ', not a hyphen inside a
// word. The same rules run on Android (Replies.clean); they were tested together on sample replies. Dashes used as
// punctuation become commas, ranges become 'to' (5 to 10), compounds become two words (low key). A rule ICU
// refuses is skipped, and the character pass at the end still turns any dash left into a space.
static NSString *WMNoDashes(NSString *s) {
    static NSArray<NSArray *> *rules;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *raw = @[
        @[@"([:;=])[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]([)(DPpO\\]\\[/|*])", @"$1$2"],
        @[@"(?m)^[ \\t]*[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]+[ \\t]*", @""],
        @[@"(?m)[ \\t]*[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]+[ \\t]*$", @""],
        @[@"(?<![\\d\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D])(\\d{1,4})[ \\t]*[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D][ \\t]*(\\d{1,4})(?![\\d\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D])", @"$1 to $2"],
        @[@"(?<=\\d)[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D](?=\\d)", @" "],
        @[@"(?<![^\\s])[\\-\\u2212](?=\\d)", @"minus "],
        @[@"([.,!?;:\\u2026])[ \\t]*[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]+[ \\t]*", @"$1 "],
        @[@"(?:[ \\t]+[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]+[ \\t]*|[ \\t]*[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]+[ \\t]+|[ \\t]*[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]{2,}[ \\t]*|[ \\t]*[\\u2012\\u2013\\u2014\\u2015\\u2E3A\\u2E3B\\uFE58][ \\t]*)(?=[\\p{L}\\p{M}\\p{N}])", @", "],
        @[@"[ \\t]*(?:[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D]{2,}|[\\u2012\\u2013\\u2014\\u2015\\u2E3A\\u2E3B\\uFE58])[ \\t]*|[ \\t]+[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D][ \\t]*|[ \\t]*[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D][ \\t]+", @" "],
        @[@"(?<=[\\p{L}\\p{M}\\p{N}])[\\-\\u2010\\u2011\\u2012\\u2013\\u2014\\u2015\\u2043\\u2212\\u2E3A\\u2E3B\\uFE58\\uFE63\\uFF0D](?=[\\p{L}\\p{M}\\p{N}])", @" "],
        @[@"[ \\t]{2,}", @" "],
        @[@"[ \\t]+,", @","],
        @[@",{2,}", @","],
        @[@",(?=[.!?])", @""],
        @[@"(?<=[.!?]),", @""],
        @[@"(?m)^[ \\t]*,[ \\t]*", @""],
        @[@"(?m)[ \\t]*,[ \\t]*$", @""],
        @[@"(?m)^[ \\t]+|[ \\t]+$", @""]
        ];
        NSMutableArray *built = [NSMutableArray array];
        for (NSArray *r in raw) {
            NSError *err = nil;
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:r[0] options:0 error:&err];
            if (re) [built addObject:@[re, r[1]]];
            else NSLog(@"[Wingman] dash rule skipped: %@", err);
        }
        rules = [built copy];
    });
    NSString *t = s ?: @"";
    for (NSArray *r in rules) {
        NSRegularExpression *re = r[0];
        t = [re stringByReplacingMatchesInString:t options:0 range:NSMakeRange(0, t.length) withTemplate:r[1]];
    }
    static const unichar kDashes[] = { 0x002D, 0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2015, 0x2043, 0x2212, 0x2E3A, 0x2E3B, 0xFE58, 0xFE63, 0xFF0D };
    NSMutableString *m = [t mutableCopy];
    for (size_t k = 0; k < sizeof(kDashes) / sizeof(kDashes[0]); k++)
        [m replaceOccurrencesOfString:[NSString stringWithCharacters:&kDashes[k] length:1] withString:@" "
                              options:0 range:NSMakeRange(0, m.length)];
    while ([m rangeOfString:@"  "].location != NSNotFound)
        [m replaceOccurrencesOfString:@"  " withString:@" " options:0 range:NSMakeRange(0, m.length)];
    return [m stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// A chat goes with its newest 40 messages, which bounds the cost. A profile is read top to bottom and has her name and
// first prompts at the top: for the vibes that write from one, all of it goes. (Up to 1.0.104 a profile lost its top
// too, and a model that only reads text never saw it.)
static NSString *WMBounded(NSString *transcript, WMReplyMode mode) {
    BOOL profile = (mode == WMReplyModeIcebreaker || mode == WMReplyModePhotoOpener || mode == WMReplyModeMatchMe
                    || mode == WMReplyModeCatch) && ![WMApps currentIsMessaging];
    NSArray<NSString *> *lines = [transcript componentsSeparatedByString:@"\n"];
    NSUInteger most = [lines.lastObject hasPrefix:@"PICKED ("] ? 41 : 40;       // (that line is no message)
    if (profile || lines.count <= most) return transcript;
    return [[lines subarrayWithRange:NSMakeRange(lines.count - most, most)] componentsJoinedByString:@"\n"];
}

@implementation WMAPIClient

+ (instancetype)shared {
    static WMAPIClient *c;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ c = [WMAPIClient new]; });
    return c;
}

- (void)generateRepliesWithProvider:(WMAPIProvider)provider
                             frames:(NSArray<UIImage *> *)frames
                         transcript:(NSString *)transcript
                            context:(NSString *)context
                               mode:(WMReplyMode)mode
                             length:(WMReplyLength)length
                         completion:(void(^)(NSArray<NSString *> *, NSError *))done {
    WMSettings *s = [WMSettings shared];
    [s reload];
    // How many were asked for is read now, with the prompt: the answer comes back later, when another call (or a
    // self-test) may have set another number.
    NSInteger want = [WMPrompts replyCountForMode:mode];
    transcript = WMBounded(transcript, mode);
    void (^cut)(NSArray<NSString *> *, NSError *) = ^(NSArray<NSString *> *replies, NSError *err) {
        if ((NSInteger)replies.count > want) replies = [replies subarrayWithRange:NSMakeRange(0, (NSUInteger)want)];
        if (done) done(replies, err);
    };
    if (provider == WMAPIProviderDeepSeek)
        [self _deepseekTranscript:transcript context:context mode:mode length:length settings:s completion:cut];
    else if (provider == WMAPIProviderKimi)
        [self _kimiFrames:frames transcript:transcript context:context mode:mode length:length settings:s completion:cut];
    else
        [self _claudeFrames:frames transcript:transcript context:context mode:mode length:length settings:s completion:cut];
}

// More than three replies asked for (Wingman Plus writes five): room in proportion, never past what every model
// takes.
static NSInteger WMRoomFor(NSInteger tokens, WMReplyMode mode) {
    NSInteger n = [WMPrompts replyCountForMode:mode];
    return n > kWMRepliesPerCall ? MIN(16000, MAX(tokens, tokens * n / kWMRepliesPerCall)) : tokens;
}

- (NSInteger)_maxTokensForMode:(WMReplyMode)mode length:(WMReplyLength)length {
    // Headroom so the JSON array of 3 replies is never cut off mid-stream (which
    // left the parser with an unterminated array). The parser also salvages partial
    // JSON, but giving room avoids losing the 3rd reply in the first place.
    NSInteger n = (length == WMReplyLengthShort) ? 1200 : 2000;
    if (mode == WMReplyModeInMyFavor || mode == WMReplyModeFacts || mode == WMReplyModeFactCheck || mode == WMReplyModeFactsOnly || mode == WMReplyModeHilarify)
        n += 800;                                                              // room for what it searched
    if ([WMPrompts isTalkingPointsMode:mode]) n = (length == WMReplyLengthShort) ? 2400 : 3200;  // 3 call cards
    return WMRoomFor(n, mode);
}

// Claude's ceiling. It's a ceiling, not a target: the model doesn't see it and writes the same either way. It has
// to cover thinking too, which current models do by default (Haiku 5.5 included) and which counts against
// max_tokens; with web search the model thinks again after every result. 1.0.25's 2000-2400 ran out before a
// single reply was written ("Claude returned no replies" on Phone Convo and Hilarify). DeepSeek and Kimi keep
// _maxTokensForMode, since their own output limits are lower.
- (NSInteger)_claudeMaxTokensForMode:(WMReplyMode)mode length:(WMReplyLength)length {
    if ([WMPrompts isTalkingPointsMode:mode]) return 16000;
    if (mode == WMReplyModeInMyFavor || mode == WMReplyModeFacts || mode == WMReplyModeFactCheck || mode == WMReplyModeFactsOnly || mode == WMReplyModeHilarify) return WMRoomFor(12000, mode);
    // MatchME is asked to study a whole profile before it writes: room to think, so the replies are never cut.
    if (mode == WMReplyModeMatchMe) return WMRoomFor((length == WMReplyLengthShort) ? 6000 : 8000, mode);
    return WMRoomFor((length == WMReplyLengthShort) ? 3000 : 4000, mode);
}

// A content-free record of the recent Claude calls, readable over SSH when something fails on the phone:
// /var/mobile/wingman_api.txt. HTTP status, stop reason, token counts and block types only; never any chat
// text, screenshot or key.
static void WMLogClaudeCall(NSDictionary *body, NSDictionary *res, NSInteger code, NSInteger attempt) {
    static NSMutableArray<NSString *> *lines;
    NSMutableArray<NSString *> *types = [NSMutableArray array];
    NSUInteger textChars = 0;
    NSArray *content = [res[@"content"] isKindOfClass:[NSArray class]] ? res[@"content"] : @[];
    for (NSDictionary *b in content) {
        if (![b isKindOfClass:[NSDictionary class]]) continue;
        NSString *t = [b[@"type"] isKindOfClass:[NSString class]] ? b[@"type"] : @"?";
        [types addObject:t];
        if ([t isEqualToString:@"text"] && [b[@"text"] isKindOfClass:[NSString class]])
            textChars += ((NSString *)b[@"text"]).length;
    }
    NSDictionary *u = [res[@"usage"] isKindOfClass:[NSDictionary class]] ? res[@"usage"] : @{};
    NSDictionary *tools = [u[@"server_tool_use"] isKindOfClass:[NSDictionary class]] ? u[@"server_tool_use"] : @{};
    NSString *error = @"";
    if ([res[@"error"] isKindOfClass:[NSDictionary class]]) {
        id msg = res[@"error"][@"message"];
        NSString *m = [msg isKindOfClass:[NSString class]] ? msg : @"";
        error = [NSString stringWithFormat:@" error=%@", m.length > 160 ? [m substringToIndex:160] : m];
    }
    NSString *line = [NSString stringWithFormat:
        @"%@  model=%@ http=%ld attempt=%ld max=%@ stop=%@ in=%@ cached=%@ out=%@ searches=%@ textChars=%lu blocks=%@%@",
        [NSDate date], body[@"model"], (long)code, (long)attempt, body[@"max_tokens"],
        res[@"stop_reason"] ?: @"-", u[@"input_tokens"] ?: @"-", u[@"cache_read_input_tokens"] ?: @"-",
        u[@"output_tokens"] ?: @"-", tools[@"web_search_requests"] ?: @"0", (unsigned long)textChars,
        [types componentsJoinedByString:@","], error];
#if WM_IN_APP
    (void)lines;
    [WPSelfTest note:[@"claude: " stringByAppendingString:line]];      // an app cannot write there: its own log has it
#else
    @synchronized ([WMAPIClient class]) {
        if (!lines) lines = [NSMutableArray array];
        [lines addObject:line];
        while (lines.count > 40) [lines removeObjectAtIndex:0];
        @try {
            [[lines componentsJoinedByString:@"\n"] writeToFile:@"/var/mobile/wingman_api.txt" atomically:YES
                                                       encoding:NSUTF8StringEncoding error:nil];
        } @catch (__unused id e) {}
    }
#endif
}

// Where Phone Convo's searches should look: my city from Settings, plus the phone's region and time zone.
static NSDictionary *WMSearchLocation(NSString *city) {
    NSMutableDictionary *loc = [@{ @"type": @"approximate" } mutableCopy];
    if (city.length) loc[@"city"] = city.length > 60 ? [city substringToIndex:60] : city;
    NSString *cc = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode];
    if ([cc isKindOfClass:[NSString class]] && cc.length == 2) loc[@"country"] = cc.uppercaseString;
    NSString *tz = [NSTimeZone localTimeZone].name;
    if (tz.length) loc[@"timezone"] = tz;
    return loc.count > 1 ? loc : nil;
}

// Claude's answer once any searching is done: the text after the last search block. Text before a search is
// Claude saying what it's about to look up, and must never end up in a reply card.
static NSString *WMClaudeAnswerText(NSArray *blocks) {
    if (![blocks isKindOfClass:[NSArray class]]) return @"";
    NSInteger lastTool = -1;
    for (NSInteger i = 0; i < (NSInteger)blocks.count; i++) {
        NSDictionary *b = blocks[i];
        if (![b isKindOfClass:[NSDictionary class]]) continue;
        if ([b[@"type"] isEqual:@"server_tool_use"] || [b[@"type"] isEqual:@"web_search_tool_result"]) lastTool = i;
    }
    NSMutableString *after = [NSMutableString string], *all = [NSMutableString string];
    for (NSInteger i = 0; i < (NSInteger)blocks.count; i++) {
        NSDictionary *b = blocks[i];
        if (![b isKindOfClass:[NSDictionary class]] || ![b[@"type"] isEqual:@"text"] ||
            ![b[@"text"] isKindOfClass:[NSString class]]) continue;
        [all appendString:b[@"text"]];
        if (i > lastTool) [after appendString:b[@"text"]];
    }
    return after.length ? after : all;
}

// An answer that stopped at its length limit: only the replies it finished. The one it was writing ends in the middle
// of a sentence, and up to 1.0.104 that became a card like the others.
static NSString *WMFinished(NSString *raw) {
    NSRange last = [raw rangeOfString:@"~~~" options:NSBackwardsSearch];
    if (last.location != NSNotFound) return [raw substringToIndex:NSMaxRange(last)];
    NSString *t = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    BOOL json = [t hasPrefix:@"{"] || [t hasPrefix:@"["] || [raw rangeOfString:@"\"replies\""].location != NSNotFound;
    return json ? raw : @"";                          // the parser takes only whole strings from JSON that was cut
}

// readable errors for the common failures
- (NSError *)_httpError:(NSURLResponse *)resp json:(id)json provider:(NSString *)name {
    NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
    NSString *apiMsg = nil;
    if ([json isKindOfClass:[NSDictionary class]] && [json[@"error"] isKindOfClass:[NSDictionary class]])
        apiMsg = json[@"error"][@"message"];
    if (![apiMsg isKindOfClass:[NSString class]]) apiMsg = nil;
    NSString *msg;
    switch (code) {
        case 401: msg = [NSString stringWithFormat:@"%@ rejected the API key. Check it %@.", name, [WMSettings keyPlace]]; break;
        case 402: msg = [NSString stringWithFormat:@"%@ account has no balance left. Top up, or switch provider.", name]; break;
        case 403: msg = [NSString stringWithFormat:@"%@ refused the request (permission).", name]; break;
        case 404: msg = [NSString stringWithFormat:@"%@: model or URL not found. Choose another model %@.", name, [WMSettings keyPlace]]; break;
        case 429: msg = [NSString stringWithFormat:@"%@ rate limit hit. Wait a few seconds and try again.", name]; break;
        case 500: case 502: case 503: case 529:
                  msg = [NSString stringWithFormat:@"%@ is overloaded right now. Try again, or switch provider.", name]; break;
        default:  msg = apiMsg ?: [NSString stringWithFormat:@"%@ returned no replies. Try again.", name];
    }
    if (apiMsg && code >= 400 && code != 401) msg = [msg stringByAppendingFormat:@"\n(%@)", apiMsg];
    return [self _err:msg];
}

- (NSError *)_noKey:(NSString *)name {
    return [self _err:[NSString stringWithFormat:@"No %@ API key yet. Add it %@.", name, [WMSettings keyPlace]]];
}

// The answer of an OpenAI-style server (DeepSeek, Kimi). Any address can be set as the base URL, so each step is
// checked for its type first: indexing into a null here would respring the phone.
- (NSArray<NSString *> *)_chatReplies:(id)json response:(NSURLResponse *)resp provider:(NSString *)name error:(NSError **)e {
    NSArray *choices = [json isKindOfClass:[NSDictionary class]] ? json[@"choices"] : nil;
    NSDictionary *first = [choices isKindOfClass:[NSArray class]] ? choices.firstObject : nil;
    if (![first isKindOfClass:[NSDictionary class]]) first = nil;
    NSDictionary *message = [first[@"message"] isKindOfClass:[NSDictionary class]] ? first[@"message"] : nil;
    NSString *text = [message[@"content"] isKindOfClass:[NSString class]] ? message[@"content"] : @"";
    BOOL cut = [first[@"finish_reason"] isEqual:@"length"];
    NSArray<NSString *> *replies = [self _parseReplies:(cut ? WMFinished(text) : text)];
    if (replies.count == 0)
        *e = cut ? [self _err:[NSString stringWithFormat:@"%@'s answer was cut off before one reply was finished. "
                                                          "Try again, or pick Short.", name]]
                 : [self _httpError:resp json:json provider:name];
    return replies;
}

// ── Claude ────────────────────────────────────────────────
- (void)_claudeFrames:(NSArray<UIImage *> *)frames
           transcript:(NSString *)transcript
              context:(NSString *)context
                 mode:(WMReplyMode)mode
               length:(WMReplyLength)length
             settings:(WMSettings *)s
           completion:(void(^)(NSArray<NSString *> *, NSError *))done {

    if (s.claudeKey.length == 0) {
        done(nil, [self _noKey:@"Claude"]);
        return;
    }

    // Claude is vision-capable and this is a dating tool where the photos ARE the
    // context, so always send the screenshot when we have one (OCR text is still
    // added below). This also means a reply is produced even if OCR comes back empty.
    BOOL sendImages = frames.count > 0 || s.claudeSendsScreenshot || transcript.length == 0;
    NSMutableArray *content = [NSMutableArray array];
    if (sendImages) {
        for (UIImage *img in frames) {
            NSData *jpeg = WPFrameJPEG(img);
            if (!jpeg) continue;
            NSMutableDictionary *block = [@{ @"type": @"image",
                                  @"source": @{ @"type": @"base64", @"media_type": @"image/jpeg",
                                                @"data": [jpeg base64EncodedStringWithOptions:0] } } mutableCopy];
            // Cache the screenshots too: "3 more" or another vibe on the same capture re-reads them at ~10%.
            if (img == frames.lastObject) block[@"cache_control"] = @{ @"type": @"ephemeral" };
            [content addObject:block];
        }
    }
    BOOL hasImages = content.count > 0;
    if (!hasImages && transcript.length == 0 && context.length == 0) {
        done(nil, [self _err:@"Couldn't read the chat. Type the context and try again."]);
        return;
    }
    [content addObject:@{ @"type": @"text",
                          @"text": [WMPrompts userPromptForMode:mode length:length context:context
                                                     transcript:transcript hasImages:hasImages canSearch:YES] }];

    NSMutableDictionary *body = [@{
        @"model":      s.claudeModel,
        @"max_tokens": @([self _claudeMaxTokensForMode:mode length:length]),
        // Sent as a cached content block: identical on every call, so it's a stable prefix that hits
        // across every chat and profile (not just re-gens of one capture) at ~10% of the input price.
        @"system":     @[ @{ @"type": @"text",
                             @"text": [WMPrompts systemPromptWithSoundLikeMe:s.soundLikeMe],
                             @"cache_control": @{ @"type": @"ephemeral" } } ],
        @"messages":   @[ @{ @"role": @"user", @"content": content } ]
    } mutableCopy];
    if (mode == WMReplyModeInMyFavor || mode == WMReplyModeFacts || mode == WMReplyModeFactCheck || mode == WMReplyModeFactsOnly) {
        body[@"tools"] = @[ @{ @"type": @"web_search_20250305", @"name": @"web_search", @"max_uses": @2 } ];
    } else if (mode == WMReplyModePhoneConvo || mode == WMReplyModeHilarify) {
        BOOL jokes = (mode == WMReplyModeHilarify);
        NSString *city = s.myCity;
        if (city.length == 0 && jokes) city = @"Bengaluru";   // Hilarify's bits are set in Bangalore
        NSMutableDictionary *search = [@{ @"type": @"web_search_20250305", @"name": @"web_search",
                                          @"max_uses": jokes ? @2 : @3 } mutableCopy];
        NSDictionary *where = WMSearchLocation(city);
        if (where) search[@"user_location"] = where;
        body[@"tools"] = @[ search ];
    }
    [self _claudeSend:body key:s.claudeKey attempt:0 completion:done];
}

// One Messages call. A web-search turn can come back paused (stop_reason "pause_turn"): hand the partial turn
// straight back so Claude carries on, a few times at most. Android does the same.
- (void)_claudeSend:(NSMutableDictionary *)body
                key:(NSString *)key
            attempt:(NSInteger)attempt
         completion:(void(^)(NSArray<NSString *> *, NSError *))done {
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://api.anthropic.com/v1/messages"]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:key                 forHTTPHeaderField:@"x-api-key"];
    [req setValue:@"2023-06-01"       forHTTPHeaderField:@"anthropic-version"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    req.timeoutInterval = body[@"tools"] ? 180 : 90;   // searching (and thinking about the results) takes longer

    [[WMPrivateSession() dataTaskWithRequest:req
      completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err) { dispatch_async(dispatch_get_main_queue(), ^{ done(nil, err); }); return; }
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *res = [json isKindOfClass:[NSDictionary class]] ? json : nil;
        WMLogClaudeCall(body, res, code, attempt);
        NSArray *blocks = [res[@"content"] isKindOfClass:[NSArray class]] ? res[@"content"] : nil;
        NSString *stop = [res[@"stop_reason"] isKindOfClass:[NSString class]] ? res[@"stop_reason"] : @"";
        if ([stop isEqualToString:@"pause_turn"] && blocks.count > 0 && attempt < 3) {
            NSMutableArray *msgs = [body[@"messages"] mutableCopy];
            [msgs addObject:@{ @"role": @"assistant", @"content": blocks }];
            body[@"messages"] = msgs;
            [self _claudeSend:body key:key attempt:attempt + 1 completion:done];
            return;
        }
        BOOL cut = [stop isEqualToString:@"max_tokens"];
        NSString *answer = WMClaudeAnswerText(blocks);
        NSArray *replies = [self _parseReplies:(cut ? WMFinished(answer) : answer)];
        // Thinking (and searching) used the whole ceiling before a reply was finished: once more, with room.
        NSInteger cap = [body[@"max_tokens"] integerValue];
        if (replies.count == 0 && cut && cap < 16000 && attempt < 3) {
            body[@"max_tokens"] = @(MIN(cap * 2, 16000));
            [self _claudeSend:body key:key attempt:attempt + 1 completion:done];
            return;
        }
        NSError *e = nil;
        if (replies.count == 0) {
            if ([stop isEqualToString:@"refusal"])
                e = [self _err:@"Claude declined this one. Try another vibe or add context."];
            else if (code == 200)
                e = [self _err:[NSString stringWithFormat:@"Claude returned no replies (stopped: %@). Try again.",
                                                          stop.length ? stop : @"unknown"]];
            else
                e = [self _httpError:resp json:json provider:@"Claude"];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(e ? nil : replies, e); });
    }] resume];
}

// ── DeepSeek (OpenAI-compatible, text only) ───────────────
- (void)_deepseekTranscript:(NSString *)transcript
                    context:(NSString *)context
                       mode:(WMReplyMode)mode
                     length:(WMReplyLength)length
                   settings:(WMSettings *)s
                 completion:(void(^)(NSArray<NSString *> *, NSError *))done {

    if (s.deepseekKey.length == 0) {
        done(nil, [self _noKey:@"DeepSeek"]);
        return;
    }
    if (transcript.length == 0 && context.length == 0) {
        done(nil, [self _err:@"Couldn't read any text on this screen, and DeepSeek can only read text. Type what's going on in the box, "
                              "or switch to Claude or Kimi, which see the screenshot."]);
        return;
    }

    NSMutableDictionary *body = [@{
        @"model":      s.deepseekModel,
        @"max_tokens": @([self _maxTokensForMode:mode length:length]),
        @"messages": @[
            @{ @"role": @"system", @"content": [WMPrompts systemPromptWithSoundLikeMe:s.soundLikeMe] },
            @{ @"role": @"user",   @"content": [WMPrompts userPromptForMode:mode length:length context:context
                                                                transcript:transcript hasImages:NO canSearch:NO] }
        ]
    } mutableCopy];
    NSURL *url = [NSURL URLWithString:s.deepseekEndpoint];
    if (!url) { done(nil, [self _err:@"DeepSeek URL in Settings looks invalid."]); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:[@"Bearer " stringByAppendingString:s.deepseekKey] forHTTPHeaderField:@"Authorization"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    req.timeoutInterval = 90;

    [[WMPrivateSession() dataTaskWithRequest:req
      completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSArray *replies = nil; NSError *e = err;
        if (!e) {
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            replies = [self _chatReplies:json response:resp provider:@"DeepSeek" error:&e];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(e ? nil : replies, e); });
    }] resume];
}

// ── parsing ───────────────────────────────────────────────
// ── Kimi / Moonshot (OpenAI-compatible, HAS vision) ───────
- (void)_kimiFrames:(NSArray<UIImage *> *)frames
         transcript:(NSString *)transcript
            context:(NSString *)context
               mode:(WMReplyMode)mode
             length:(WMReplyLength)length
           settings:(WMSettings *)s
         completion:(void(^)(NSArray<NSString *> *, NSError *))done {

    if (s.kimiKey.length == 0) {
        done(nil, [self _noKey:@"Kimi"]);
        return;
    }

    // Kimi has vision, and for a dating tool the photos ARE the context, so always send
    // the screenshot(s) when we have them. OpenAI multimodal content array.
    NSMutableArray *content = [NSMutableArray array];
    [content addObject:@{ @"type": @"text",
                          @"text": [WMPrompts userPromptForMode:mode length:length context:context
                                                     transcript:transcript hasImages:(frames.count > 0) canSearch:NO] }];
    for (UIImage *img in frames) {
        NSData *jpeg = WPFrameJPEG(img);
        if (!jpeg) continue;
        NSString *dataURL = [@"data:image/jpeg;base64,"
            stringByAppendingString:[jpeg base64EncodedStringWithOptions:0]];
        [content addObject:@{ @"type": @"image_url", @"image_url": @{ @"url": dataURL } }];
    }
    BOOL hasImages = content.count > 1;
    if (!hasImages && transcript.length == 0 && context.length == 0) {
        done(nil, [self _err:@"Couldn't read the chat. Type the context and try again."]);
        return;
    }

    NSMutableDictionary *body = [@{
        @"model":      s.kimiModel,
        @"max_tokens": @([self _maxTokensForMode:mode length:length]),
        @"messages": @[
            @{ @"role": @"system", @"content": [WMPrompts systemPromptWithSoundLikeMe:s.soundLikeMe] },
            @{ @"role": @"user",   @"content": content }
        ]
    } mutableCopy];
    NSURL *url = [NSURL URLWithString:s.kimiEndpoint];
    if (!url) { done(nil, [self _err:@"Kimi URL in Settings looks invalid."]); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:[@"Bearer " stringByAppendingString:s.kimiKey] forHTTPHeaderField:@"Authorization"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    req.timeoutInterval = 90;

    [[WMPrivateSession() dataTaskWithRequest:req
      completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSArray *replies = nil; NSError *e = err;
        if (!e) {
            id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            replies = [self _chatReplies:json response:resp provider:@"Kimi" error:&e];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(e ? nil : replies, e); });
    }] resume];
}

// Pull every COMPLETE double-quoted JSON string out of s (handles \" escapes). An
// unterminated final string (truncated output) simply doesn't match, so we keep the
// replies that did finish instead of dumping raw JSON into one card.
static NSArray<NSString *> *WPExtractQuotedStrings(NSString *s) {
    NSMutableArray *out = [NSMutableArray array];
    static NSRegularExpression *re; static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"\"((?:[^\"\\\\]|\\\\.)*)\"" options:0 error:nil];
    });
    [re enumerateMatchesInString:s options:0 range:NSMakeRange(0, s.length)
                      usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
        NSString *v = [s substringWithRange:[m rangeAtIndex:1]];
        v = [v stringByReplacingOccurrencesOfString:@"\\\"" withString:@"\""];
        v = [v stringByReplacingOccurrencesOfString:@"\\n"  withString:@"\n"];
        v = [v stringByReplacingOccurrencesOfString:@"\\/"  withString:@"/"];
        v = [v stringByReplacingOccurrencesOfString:@"\\\\" withString:@"\\"];
        if (v.length) [out addObject:v];
    }];
    return out;
}

// Prefers the robust ~~~-separated format, falls back to JSON (whole, bare array, or
// truncated), then to plain lines. NEVER surfaces raw JSON scaffolding as a reply.
- (NSArray<NSString *> *)_parseReplies:(NSString *)raw {
    if (raw.length == 0) return @[];
    NSMutableArray *out = [NSMutableArray array];

    // 1) Preferred: three replies separated by lines of ~~~. Degrades gracefully on a
    //    cut-off response — you still get the complete replies before the break.
    if ([raw rangeOfString:@"~~~"].location != NSNotFound) {
        for (NSString *part in [raw componentsSeparatedByString:@"~~~"]) {
            NSString *t = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (t.length > 1) [out addObject:t];
        }
    }

    // 2) Fallback: a model that still answered in JSON.
    if (out.count == 0) {
        id obj = nil;
        NSRange a = [raw rangeOfString:@"{"], b = [raw rangeOfString:@"}" options:NSBackwardsSearch];
        if (a.location != NSNotFound && b.location != NSNotFound && b.location > a.location) {
            NSString *js = [raw substringWithRange:NSMakeRange(a.location, b.location - a.location + 1)];
            obj = [NSJSONSerialization JSONObjectWithData:[js dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) obj = obj[@"replies"];
        }
        if (![obj isKindOfClass:[NSArray class]]) {
            a = [raw rangeOfString:@"["]; b = [raw rangeOfString:@"]" options:NSBackwardsSearch];
            if (a.location != NSNotFound && b.location != NSNotFound && b.location > a.location) {
                NSString *js = [raw substringWithRange:NSMakeRange(a.location, b.location - a.location + 1)];
                obj = [NSJSONSerialization JSONObjectWithData:[js dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            }
        }
        if (![obj isKindOfClass:[NSArray class]]) {   // salvage COMPLETE strings from a truncated array
            NSRange lb = [raw rangeOfString:@"["];
            if (lb.location != NSNotFound) {
                NSArray *q = WPExtractQuotedStrings([raw substringFromIndex:lb.location]);
                if (q.count) obj = q;
            }
        }
        if ([obj isKindOfClass:[NSArray class]])
            for (id r in obj) if ([r isKindOfClass:[NSString class]]) [out addObject:r];
    }

    // 3) Last resort: plain lines — but ONLY if the text isn't JSON scaffolding, so a
    //    truncated {"replies":[...] can never become a reply card.
    if (out.count == 0) {
        NSString *trim = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        BOOL jsonish = [trim hasPrefix:@"{"] || [trim hasPrefix:@"["] ||
                       [raw rangeOfString:@"\"replies\""].location != NSNotFound;
        if (!jsonish) {
            NSCharacterSet *junk = [NSCharacterSet characterSetWithCharactersInString:@"0123456789.)-*\"' \t"];
            for (NSString *line in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
                NSString *t = [line stringByTrimmingCharactersInSet:junk];
                if (t.length > 1) [out addObject:t];
            }
        }
    }

    NSMutableArray *clean = [NSMutableArray array];
    for (NSString *r in out) {
        NSString *t = [self _humanize:r];
        if (t.length) [clean addObject:t];
        if ((NSInteger)clean.count == kWMRepliesMost) break;       // the count asked for cuts it, where the call was made
    }
    return clean;
}

// hard guarantee: no wrapping quotes and no dash of any kind (WMNoDashes)
- (NSString *)_humanize:(NSString *)s {
    NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length >= 2 && [t hasPrefix:@"\""] && [t hasSuffix:@"\""])
        t = [t substringWithRange:NSMakeRange(1, t.length - 2)];
    return WMNoDashes(t);
}

- (NSError *)_err:(NSString *)msg {
    return [NSError errorWithDomain:@"Wingman" code:1
                           userInfo:@{NSLocalizedDescriptionKey: msg}];
}

@end
