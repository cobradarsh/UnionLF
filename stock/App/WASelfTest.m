/*  WASelfTest.m — checks the build runs on the iOS Simulator before anything goes to a phone.

    Started by the launch switch "-wa-selftest 1" (stock/selftest.sh). It writes Documents/selftest.txt, which
    the build prints. The picture it reads is a made-up chat drawn by stock/tools/make_assets.py, so nothing
    private is ever in the build log. What it cannot cover is said in stock/README.md: the keyboard extension
    itself (memory, Photos from an extension, typing into another app) only shows on a real iPhone.        */

#import "WAApp.h"
#import <objc/message.h>

// The name iOS files a keyboard under: a language for its own keyboards, the extension's bundle id for an app's.
static NSString *WAInputModeID(UITextInputMode *m) {
    @try {
        id v = [m valueForKey:@"identifier"];
        return [v isKindOfClass:[NSString class]] ? v : (m.primaryLanguage ?: @"?");
    } @catch (__unused id e) { return m.primaryLanguage ?: @"?"; }
}

// Is the Wingman keyboard switched on (the list Settings keeps), and does iOS have it among the keyboards it
// will actually show? The second is only true when iOS registered the extension of this copy of the app.
static NSString *WAKeyboardReport(BOOL *switchedOn, BOOL *known) {
    NSString *want = [WAStore keyboardBundle].bundleIdentifier;
    BOOL on = NO, has = NO;
    id list = [[NSUserDefaults standardUserDefaults] objectForKey:@"AppleKeyboards"];
    if ([list isKindOfClass:[NSArray class]])
        for (id k in (NSArray *)list) if ([k isKindOfClass:[NSString class]] && want.length && [k hasPrefix:want]) on = YES;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (UITextInputMode *m in [UITextInputMode activeInputModes]) {
        NSString *ident = WAInputModeID(m);
        [ids addObject:ident];
        if (want.length && [ident isEqualToString:want]) has = YES;
    }
    if (switchedOn) *switchedOn = on;
    if (known) *known = has;
    return [NSString stringWithFormat:@"switched on in Settings: %@; keyboards iOS will show: %@", on ? @"yes" : @"no",
            ids.count ? [ids componentsJoinedByString:@", "] : @"none"];
}

// The keyboards of apps as the keyboard system itself holds them. Not a public call: every step is checked,
// and it is only ever used by the keyboard check of the self-test.
static NSString *WAKeyboardsFromApps(void) {
    @try {
        Class imc = NSClassFromString(@"UIKeyboardInputModeController");
        SEL shared = NSSelectorFromString(@"sharedInputModeController");
        if (![imc respondsToSelector:shared]) return @"(could not ask)";
        id ctl = ((id (*)(id, SEL))objc_msgSend)(imc, shared);
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSString *name in @[ @"allowedExtensions", @"enabledInputModeIdentifiers" ]) {
            SEL s = NSSelectorFromString(name);
            if (![ctl respondsToSelector:s]) { [parts addObject:[name stringByAppendingString:@" n/a"]]; continue; }
            id v = ((id (*)(id, SEL))objc_msgSend)(ctl, s);
            NSMutableArray<NSString *> *ids = [NSMutableArray array];
            if ([v isKindOfClass:[NSArray class]])
                for (id e in (NSArray *)v) {
                    id ident = [e isKindOfClass:[NSString class]] ? e
                             : [e respondsToSelector:NSSelectorFromString(@"identifier")] ? [e valueForKey:@"identifier"] : nil;
                    [ids addObject:[ident isKindOfClass:[NSString class]] ? ident : NSStringFromClass([e class])];
                }
            [parts addObject:[NSString stringWithFormat:@"%@ = %@", name, ids.count ? [ids componentsJoinedByString:@", "] : @"none"]];
        }
        return [parts componentsJoinedByString:@"; "];
    } @catch (__unused id e) { return @"(asking failed)"; }
}

// A text box that asks for the Wingman keyboard (the public way: a responder may name its own input mode).
@interface WAProbeField : UITextField
@end

@implementation WAProbeField
- (UITextInputMode *)textInputMode {
    NSString *want = [WAStore keyboardBundle].bundleIdentifier;
    for (UITextInputMode *m in [UITextInputMode activeInputModes])
        if (want.length && [WAInputModeID(m) isEqualToString:want]) return m;
    return [super textInputMode];
}
@end

@implementation WAKeyboardProbeVC {
    WAProbeField *_field;
    UILabel *_note;
    NSInteger _seconds;
    BOOL _asked;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Keyboard check";
    self.view.backgroundColor = WA_BG;
    _field = [WAProbeField new];
    _field.borderStyle = UITextBorderStyleRoundedRect;
    _field.placeholder = @"A text box that asks for the Wingman keyboard";
    _note = [UILabel new];
    _note.numberOfLines = 0;
    _note.font = [UIFont systemFontOfSize:13];
    _note.textColor = WA_SUBTEXT;
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[ _field, _note ]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 12;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:st];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [st.topAnchor constraintEqualToAnchor:g.topAnchor constant:16],
        [st.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [st.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
    ]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_field becomeFirstResponder];      // iOS looks for the keyboards of apps once a keyboard is on screen
    [self _look];
}

// Once a second: what iOS has by now. When the Wingman keyboard turns up, the text box asks for it.
- (void)_look {
    BOOL on = NO, known = NO;
    NSString *report = WAKeyboardReport(&on, &known);
    if (known && !_asked) {
        _asked = YES;
        [_field resignFirstResponder];
        [_field becomeFirstResponder];
    }
    NSUserDefaults *ud = [WAStore defaults];
    NSString *text = [NSString stringWithFormat:@"after %ld s\n%@\nthe keyboard system: %@\n"
        "iOS has the Wingman keyboard: %@\nthe text box asked for it: %@\nthe keyboard has run: %@\n",
        (long)_seconds, report, WAKeyboardsFromApps(), known ? @"yes" : @"no", _asked ? @"yes" : @"no",
        [ud doubleForKey:@"wa.kbSeen"] > 0 ? @"yes" : @"not yet (or it has no Full Access to say so)"];
    _note.text = text;
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    [text writeToFile:[doc stringByAppendingPathComponent:@"keyboard-check.txt"] atomically:YES
             encoding:NSUTF8StringEncoding error:NULL];
    if (++_seconds > 60) return;
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weak _look]; });
}

@end

// ── 10. the typing keyboard (1.0.15), typing into a made-up text box ──
NSArray<NSString *> *WASelfTestDecode(WAKeys *keys, NSString *word, uint32_t seed, double noise);   // WAKeys.m

@interface WAFakeBox : NSObject <WAKeyboardHost>
@property (nonatomic, strong) NSMutableString *text;      // up to the cursor
@property (nonatomic, copy) NSString *after;              // from the cursor on
@property (nonatomic, strong) UITextField *traits;
@property (nonatomic) CGFloat height;
@end

@implementation WAFakeBox
- (instancetype)init {
    if ((self = [super init])) {
        _text = [NSMutableString string];
        _traits = [UITextField new];
        _traits.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }
    return self;
}
- (void)panelInsert:(NSString *)t { if (t.length) [_text appendString:t]; }
- (void)panelDeleteBackward {
    if (_text.length) [_text deleteCharactersInRange:[_text rangeOfComposedCharacterSequenceAtIndex:_text.length - 1]];
}
- (void)panelReturn { [_text appendString:@"\n"]; }
- (NSString *)panelDraft { return [_text copy]; }
- (void)panelNextKeyboard {}
- (BOOL)panelHasFullAccess { return NO; }
- (NSString *)keyboardContextAfter { return _after ?: @""; }
- (void)keyboardMoveCursor:(NSInteger)offset {            // to the right is all these checks need
    if (offset <= 0 || offset > (NSInteger)_after.length) return;
    [_text appendString:[_after substringToIndex:(NSUInteger)offset]];
    _after = [_after substringFromIndex:(NSUInteger)offset];
}
- (id<UITextInputTraits>)keyboardTraits { return _traits; }
- (void)keyboardWantsHeight:(CGFloat)h { _height = h; }
- (BOOL)keyboardNeedsGlobe { return NO; }
- (void)keyboardGlobe {}
- (void)keyboardClick {}
// a made-up Text Replacement and a made-up contact name, as iOS would hand them over
- (void)keyboardLexicon:(void (^)(NSDictionary<NSString *, NSString *> *, NSArray<NSString *> *))done {
    done(@{ @"omw": @"On my way!" }, @[ @"Zarvika" ]);
}
@end

@implementation WASelfTest

+ (void)run {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @try { [self _run]; }
        @catch (NSException *e) { [self _finish:[NSString stringWithFormat:@"EXCEPTION %@: %@\n", e.name, e.reason]]; }
    });
}

+ (void)_finish:(NSString *)text {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *out = [text stringByAppendingString:@"SELFTEST DONE\n"];
    [out writeToFile:[doc stringByAppendingPathComponent:@"selftest.txt"] atomically:YES
            encoding:NSUTF8StringEncoding error:NULL];
}

// 10. The keyboard's letters: the word list, corrections, swipes read back, and typing through a made-up box.
+ (void)_typing:(NSMutableString *)o check:(void (^)(NSString *, BOOL))check {
    WAWords *words = [WAWords shared];
    BOOL loaded = [words waitUntilLoaded];
    [o appendFormat:@"10. the typing keyboard: %@\n", [words note]];
    check(@"the word list is inside the keyboard and loads", loaded);
    if (!loaded) return;
    check(@"it holds tens of thousands of words", [words count] >= 50000);
    check(@"chat words and Hinglish are words", [words isWord:@"lol"] && [words isWord:@"yaar"] && [words isWord:@"nahi"]);

    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGFloat W = MIN(screen.width, screen.height);
    WAFakeBox *box = [WAFakeBox new];
    WAKeyboard *kb = [[WAKeyboard alloc] initWithHost:box];
    kb.frame = CGRectMake(0, 0, W, [WAKeys heightForWidth:W]);
    [kb keyboardWillAppear];
    [kb layoutIfNeeded];
    WAKeys *keys = kb.keys;
    [keys layoutIfNeeded];
    WAKeyGeom g = keys.geometry;
    [o appendFormat:@"   the letters: %.0f x %.0f points, keys %.0f apart\n", W, box.height, g.pitchX];
    check(@"the letters open first, at their own height", !kb.showingVibes && box.height == [WAKeys heightForWidth:W]);
    check(@"q to p spans the width", g.x['p' - 'a'] - g.x['q' - 'a'] > W * 0.8);
    check(@"a name iOS hands the keyboard becomes a word", [words isWord:@"Zarvika"]);

    NSDictionary<NSString *, NSString *> *typos = @{ @"helo": @"hello", @"dont": @"don't", @"tomorow": @"tomorrow",
        @"becuase": @"because", @"recieve": @"receive", @"teh": @"the", @"wierd": @"weird", @"im": @"I'm",
        @"thnks": @"thanks", @"beautful": @"beautiful", @"freind": @"friend", @"realy": @"really" };
    NSInteger right = 0;
    NSMutableArray<NSString *> *wrong = [NSMutableArray array];
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    for (NSString *typo in typos) {
        NSString *sure = nil;
        [words fixesFor:typo geometry:g sure:&sure];
        if ([sure isEqualToString:typos[typo]]) right++;
        else [wrong addObject:[NSString stringWithFormat:@"%@ -> %@", typo, sure ?: @"(left)"]];
    }
    double fixMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000 / typos.count;
    [o appendFormat:@"   space fixes %ld of %lu typos, %.2f ms each%@%@\n", (long)right, (unsigned long)typos.count, fixMs,
        wrong.count ? @"; not: " : @"", [wrong componentsJoinedByString:@", "]];
    check(@"at least 11 of 12 typos are fixed by space", right >= 11);
    NSString *keep = nil;
    [words fixesFor:@"lol" geometry:g sure:&keep];
    NSString *keep2 = nil;
    [words fixesFor:@"biryani" geometry:g sure:&keep2];
    check(@"chat words are left alone", keep == nil && keep2 == nil);
    check(@"cant becomes can't, its stays its", [[words apostropheFormOf:@"cant"] isEqualToString:@"can't"]
          && [words apostropheFormOf:@"its"] == nil);

    // made-up swipes of common words, on these keys: a little off each letter, corners cut, uneven, shaky
    NSArray<NSString *> *swipeWords = [@"hello there thanks tonight tomorrow weekend coffee dinner really maybe actually "
        "honestly beautiful amazing awesome perfect sounds great love like what when where about with your that this have "
        "just know think want going doing good nice cute funny sorry please okay sure yeah right time today later morning "
        "night work home movie music travel food pizza drink plan free busy friday saturday sunday call text meet date "
        "smile laugh pretty gorgeous lovely sweet hope miss told said would could should still always never again every "
        "other place first last long little people thing before after because something anything nothing everything "
        "someone together already almost enough probably definitely interesting favorite tell talk walk take make come "
        "back over down only even much many more most some them they their these those than then into also from were "
        "been being here which while water dance party holiday dream happy crazy honest kind smart drive train plane "
        "beach city cake chocolate weather family friends visit picture photo week month year birthday excited tired "
        "early hungry chill vibe fun yaar kya nahi acha" componentsSeparatedByString:@" "];
    double noises[4] = { 0.18, 0.22, 0.26, 0.30 };
    NSInteger first = 0, top3 = 0, n = 0;
    NSMutableArray<NSString *> *missed = [NSMutableArray array];
    t0 = CFAbsoluteTimeGetCurrent();
    for (NSString *w in swipeWords) {
        NSArray<NSString *> *got = WASelfTestDecode(keys, w, (uint32_t)(n + 1), noises[n % 4]);
        n++;
        NSUInteger at = NSNotFound;
        for (NSUInteger i = 0; i < got.count; i++) if ([got[i] caseInsensitiveCompare:w] == NSOrderedSame) { at = i; break; }
        if (at == 0) first++;
        if (at != NSNotFound && at < 3) top3++;
        if (at != 0 && missed.count < 12) [missed addObject:[NSString stringWithFormat:@"%@ (%@)", w, got.firstObject ?: @"-"]];
    }
    double swipeMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000 / MAX(1, n);
    [o appendFormat:@"   %ld swipes read back: right first time %.1f%%, among the three on the bar %.1f%%, %.1f ms each\n"
                     "   first misses: %@\n", (long)n, 100.0 * first / n, 100.0 * top3 / n, swipeMs,
        [missed componentsJoinedByString:@", "]];
    check(@"at least 85% of swipes come out right first time", first * 100 >= 85 * n);
    check(@"at least 95% are on the bar", top3 * 100 >= 95 * n);
    check(@"a swipe is read in under 20 ms", swipeMs < 20);

    // typing as taps would, into the made-up box
    NSArray<NSArray<NSString *> *> *typed = @[
        @[ @"helo ", @"Hello " ], @[ @"i think so ", @"I think so " ], @[ @"dont ", @"Don't " ],
        @[ @"ok  see you ", @"Ok. See you " ], @[ @"omw ", @"On my way! " ], @[ @"cant wait ", @"Can't wait " ],
        @[ @"at 5 pm ", @"At 5 pm " ], @[ @"yaar kya scene ", @"Yaar kya scene " ] ];
    for (NSArray<NSString *> *pair in typed) {
        [box.text setString:@""];
        [kb keyboardWillAppear];
        [keys selfTestType:pair[0]];
        BOOL ok = [box.text isEqualToString:pair[1]];
        check([NSString stringWithFormat:@"typing \"%@\" gives \"%@\"%@", pair[0], pair[1],
               ok ? @"" : [NSString stringWithFormat:@" (got \"%@\")", box.text]], ok);
    }
    [box.text setString:@""];
    [kb keyboardWillAppear];
    [keys selfTestType:@"helo \b"];
    check([NSString stringWithFormat:@"delete straight after a fix offers the word as typed (bar: %@)",
           [keys.barWords componentsJoinedByString:@" | "]], [box.text isEqualToString:@"Hello"] && [keys.barWords containsObject:@"Helo"]);

    [box.text setString:@""];
    [kb keyboardWillAppear];
    [keys selfTestType:@"hey "];
    NSString *got = [keys selfTestSwipe:@"there" seed:3];
    BOOL swiped = [box.text isEqualToString:@"Hey there"];
    [keys selfTestType:@"\b"];
    check([NSString stringWithFormat:@"a swipe types its word (%@), delete takes the whole word back (\"%@\")", got, box.text],
          swiped && [box.text isEqualToString:@"Hey "]);
    [box.text setString:@""];
    [kb keyboardWillAppear];
    [keys selfTestSwipe:@"how" seed:4];
    [keys selfTestSwipe:@"are" seed:5];
    [keys selfTestSwipe:@"you" seed:6];
    [keys selfTestType:@"?"];
    check([NSString stringWithFormat:@"swipes in a row get spaces and a capital (\"%@\")", box.text],
          [box.text isEqualToString:@"How are you?"]);

    // the cursor inside a word: its suggestion takes the place of all of it, and space corrects nothing
    [box.text setString:@"Hel"];
    box.after = @"lo there";
    [kb keyboardWillAppear];
    NSArray<NSString *> *bar = keys.barWords;
    NSUInteger at = [bar indexOfObject:@"Hello"];
    if (at != NSNotFound) [keys selfTestTapBar:(NSInteger)at];
    check([NSString stringWithFormat:@"with the cursor inside a word, its suggestion replaces all of it (bar: %@; \"%@|%@\")",
           [bar componentsJoinedByString:@" | "], box.text, box.after],
          at != NSNotFound && [box.text isEqualToString:@"Hello"] && [box.after isEqualToString:@" there"]);
    [box.text setString:@"Helo"];
    box.after = @"xyz";
    [kb keyboardWillAppear];
    [keys selfTestType:@" "];
    check([NSString stringWithFormat:@"and space there corrects nothing (\"%@|%@\")", box.text, box.after],
          [box.text isEqualToString:@"Helo "] && [box.after isEqualToString:@"xyz"]);
    box.after = nil;
    [kb keyboardDidDisappear];
}

// 11. Which screenshots are read together, and the last replies: still there after the keyboard closed and after
// iOS ended its process, offered above the vibes, gone after ten minutes.
+ (void)_lastReplies:(NSMutableString *)o check:(void (^)(NSString *, BOOL))check {
    [o appendString:@"11. screenshots that go together, and the last replies\n"];
    NSDate *now = [NSDate date];
    NSInteger (^together)(NSArray<NSNumber *> *, NSInteger) = ^NSInteger(NSArray<NSNumber *> *secondsAgo, NSInteger wanted) {
        NSMutableArray<NSDate *> *dates = [NSMutableArray array];
        for (NSNumber *n in secondsAgo) [dates addObject:[now dateByAddingTimeInterval:-n.doubleValue]];
        return [WAShots countTogether:dates wanted:wanted];
    };
    check(@"screenshots taken within three minutes of the newest are read with it",
          together(@[ @5, @40, @180 ], 3) == 3 && together(@[ @5, @40, @60 ], 2) == 2);
    check(@"an older one is left out", together(@[ @5, @40, @400 ], 3) == 2 && together(@[ @5, @90000, @90010 ], 3) == 1);
    check(@"with none there is nothing to read", together(@[], 3) == 0);

    WALast *mine = [WALast current];                      // whatever was there is put back at the end
    NSArray<NSString *> *made = @[ @"A made-up reply 😄", @"Another made-up reply", @"A third one" ];
    WALast *l = [WALast new];
    l.replies = made;
    l.mode = WMReplyModeRizz;
    l.longer = YES;
    l.photoStyle = 2;
    l.at = now;
    [l keep];
    [WALast selfTestStartAnew];                           // as if iOS had ended the keyboard's process meanwhile
    WALast *back = [WALast current];
    check(@"the last replies are still there after iOS ended the keyboard's process",
          back && back != l && [back.replies isEqualToArray:made] && back.mode == WMReplyModeRizz && back.longer
          && back.photoStyle == 2 && fabs([back.at timeIntervalSinceDate:now]) < 1);

    WAFakeBox *box = [WAFakeBox new];
    WAKeyboard *(^opened)(void) = ^WAKeyboard *{          // a keyboard in a new process, with the vibes open
        [WALast selfTestStartAnew];
        WAKeyboard *kb = [[WAKeyboard alloc] initWithHost:box];
        kb.frame = CGRectMake(0, 0, 440, [WAPanel preferredHeight]);
        [kb keyboardWillAppear];
        [kb showVibes];
        [kb layoutIfNeeded];
        return kb;
    };
    WAKeyboard *kb = opened();
    NSString *state = [kb.panel selfTestState];
    check([NSString stringWithFormat:@"they are offered above the vibes (%@)", state],
          [state hasPrefix:@"vibes, "] && [state containsString:[WMPrompts labelForMode:WMReplyModeRizz]]);
    [kb.panel selfTestCallBack];
    check(@"a tap brings them back", [[kb.panel selfTestState] isEqualToString:@"3 replies"]);
    [kb.panel selfTestTapCard:0];
    check(@"a tap on one types it", [box.text isEqualToString:made[0]]);
    [kb keyboardDidDisappear];
    [kb keyboardWillAppear];
    [kb showVibes];
    check(@"after the keyboard closed, the vibes are back in place of the replies", [[kb.panel selfTestState] hasPrefix:@"vibes, "]);
    [kb keyboardDidDisappear];
    kb = opened();
    [kb.panel selfTestCallBack];
    [kb.panel selfTestTapCard:1];
    check([NSString stringWithFormat:@"in a new process another one still swaps the one in the box (\"%@\")", box.text],
          [box.text isEqualToString:made[1]]);
    [kb keyboardDidDisappear];

    l.at = [now dateByAddingTimeInterval:-601];
    [l keep];
    [WALast selfTestStartAnew];
    check(@"after ten minutes they are gone, and their file too",
          ![WALast current] && ![[NSFileManager defaultManager] fileExistsAtPath:[WALast path]]);
    if (mine) [mine keep];
}

// Two or three screenshots are opened in the keyboard only as large as the model is sent them (WAShots.m), and the reader
// gets them at that size too: it has to find the same messages in them. (The made-up sample only.)
+ (void)_smallReading:(UIImage *)sample full:(NSString *)full out:(NSMutableString *)o
                check:(void (^)(NSString *, BOOL))check then:(void (^)(void))then {
    CGFloat w = sample.size.width * sample.scale, h = sample.size.height * sample.scale, k = MIN(1, 1568 / MAX(w, h));
    CGSize size = CGSizeMake(round(w * k), round(h * k));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.scale = 1; f.opaque = YES;
    UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [sample drawInRect:CGRectMake(0, 0, size.width, size.height)];
    }];
    [WMOCR transcriptFromFrames:@[ small ] fast:NO completion:^(NSString *t, NSInteger count) {
        check([NSString stringWithFormat:@"the chat is also read at the size of two or three screenshots (%.0f x %.0f, %ld messages)",
               size.width, size.height, (long)count], count == 6 && [t containsString:@"complaint"]);
        if (![t isEqualToString:full]) [o appendFormat:@"   not word for word the same there:\n%@\n", t];
        [WMOCR transcriptFromFrames:@[ small ] fast:YES completion:^(NSString *quick, NSInteger n) {
            [o appendFormat:@"   the quick reader finds %ld messages at that size (only told)\n", (long)n];
            then();
        }];
    }];
}

+ (void)_run {
    NSMutableString *o = [NSMutableString string];
    __block NSInteger fails = 0;
    void (^check)(NSString *, BOOL) = ^(NSString *name, BOOL ok) {
        [o appendFormat:@"  %@  %@\n", ok ? @"ok  " : @"FAIL", name];
        if (!ok) fails++;
    };

    [o appendFormat:@"WINGMAN SELF-TEST %@ (%@), iOS %@\n", WA_VERSION, [NSBundle mainBundle].bundleIdentifier,
        [UIDevice currentDevice].systemVersion];
    // the keyboard's letters are checked first (all on this thread) and reported last, as section 10
    NSMutableString *typingOut = [NSMutableString string];
    [self _typing:typingOut check:^(NSString *name, BOOL ok) {
        [typingOut appendFormat:@"  %@  %@\n", ok ? @"ok  " : @"FAIL", name];
        if (!ok) fails++;
    }];
    [self _lastReplies:typingOut check:^(NSString *name, BOOL ok) {
        [typingOut appendFormat:@"  %@  %@\n", ok ? @"ok  " : @"FAIL", name];
        if (!ok) fails++;
    }];

    // 1. the store
    [o appendFormat:@"1. store: %@, group %@, free memory %lu MB\n", [WAStore sharingNote], [WAStore groupID] ?: @"none",
        (unsigned long)[WAStore freeMemoryMB]];
    NSBundle *kb = [WAStore keyboardBundle];
    [o appendFormat:@"   signed, app: %@\n   signed, keyboard: %@\n", [WAStore signingNoteForBundle:[NSBundle mainBundle]],
        [WAStore signingNoteForBundle:kb]];
    check([NSString stringWithFormat:@"keyboard extension is inside the app (%@)", kb.bundleIdentifier ?: @"missing"], kb != nil);
    check(@"keyboard asks for Full Access",
          [[kb.infoDictionary valueForKeyPath:@"NSExtension.NSExtensionAttributes.RequestsOpenAccess"] boolValue]);
    check(@"keyboard and app name the same App Group",
          [kb.infoDictionary[@"WAAppGroup"] isEqual:[NSBundle mainBundle].infoDictionary[@"WAAppGroup"]]);

    // 2. settings
    [o appendString:@"2. settings\n"];
    WMSettings *s = [WMSettings shared];
    NSString *oldCity = s.myCity;
    [s setValue:@"Testville" forSettingKey:@"myCity"];
    check(@"a setting is stored and read back", [s.myCity isEqualToString:@"Testville"]);
    [WAStore copySettingsForKeyboard];
    [s setValue:@"Elsewhere" forSettingKey:@"myCity"];
    BOOL imported = [WAStore importSettingsFromClipboard];
    check(@"settings travel over the clipboard", imported && [s.myCity isEqualToString:@"Testville"]);
    [s setValue:oldCity forSettingKey:@"myCity"];
    // the API keys: in the settings until the keyboard says that it can open the Keychain item, then only there
    NSUserDefaults *ud = [WAStore defaults];
    BOOL noted = [ud boolForKey:@"wa.keysInKeychain"];
    NSString *oldKey = [s keyForProvider:WMAPIProviderKimi];
    BOOL (^plain)(void) = ^BOOL { return [[ud dictionaryForKey:@"wa.settings"][@"kimiAPIKey"] length] > 0; };
    [ud removeObjectForKey:@"wa.keysInKeychain"];
    [s reload];
    [s saveKey:@"made-up-1" forProvider:WMAPIProviderKimi];
    check(@"an API key is stored and read back", [[s keyForProvider:WMAPIProviderKimi] isEqualToString:@"made-up-1"]);
    check(@"it stays in the settings while the keyboard has not opened the Keychain", ![s wa_keysInKeychain] && plain());
    [ud setBool:YES forKey:@"wa.keysInKeychain"];                       // as the keyboard notes it
    [s reload];
    BOOL inside = !plain();                                             // a Simulator may keep its Keychain closed
    [o appendFormat:@"   API keys: %@\n", inside ? @"the Keychain is open to this copy" : @"the Keychain is closed to this copy"];
    check(@"the key is still there after the move", [[s keyForProvider:WMAPIProviderKimi] isEqualToString:@"made-up-1"]);
    [s saveKey:@"made-up-2" forProvider:WMAPIProviderKimi];
    [s setValue:oldCity forSettingKey:@"myCity"];
    [s reload];
    check(@"a new key replaces it, and with the Keychain open nothing of it is in the settings",
          [[s keyForProvider:WMAPIProviderKimi] isEqualToString:@"made-up-2"] && plain() == !inside);
    [s saveKey:@"" forProvider:WMAPIProviderKimi];
    [s reload];
    check(@"a key that is taken away is gone", [s keyForProvider:WMAPIProviderKimi].length == 0);
    if (!noted) [ud removeObjectForKey:@"wa.keysInKeychain"];
    [s reload];
    [s saveKey:oldKey forProvider:WMAPIProviderKimi];
    check(@"default model for Claude is set", [s modelForProvider:WMAPIProviderClaude].length > 0);
    NSString *oldModel = [s hasChosenModelForProvider:WMAPIProviderClaude] ? [s modelForProvider:WMAPIProviderClaude] : nil;
    [s setValue:@"claude-sonnet-4-5-20250929" forSettingKey:@"claudeModel"];
    check(@"a saved model that Anthropic has retired is not asked",
          [[s modelForProvider:WMAPIProviderClaude] isEqualToString:@"claude-haiku-5-5"]
          && ![s hasChosenModelForProvider:WMAPIProviderClaude]);
    [s setValue:oldModel forSettingKey:@"claudeModel"];
    check(@"DeepSeek address is complete", [s.deepseekEndpoint hasSuffix:@"/chat/completions"]);

    // 3. vibes
    NSArray *dating = [WAVibes datingModes], *general = [WAVibes generalModes];
    NSMutableSet *seen = [NSMutableSet set];
    BOOL labels = YES;
    for (NSNumber *n in [dating arrayByAddingObjectsFromArray:general]) {
        [seen addObject:n];
        WMReplyMode md = (WMReplyMode)n.integerValue;
        if (![WMPrompts labelForMode:md].length || ![WMPrompts emojiForMode:md].length) labels = NO;
    }
    [o appendFormat:@"3. vibes: %lu dating + %lu general, %lu different, %ld modes in all\n", (unsigned long)dating.count,
        (unsigned long)general.count, (unsigned long)seen.count, (long)WMReplyModeCount];
    check(@"every vibe is on the keyboard exactly once",
          seen.count == dating.count + general.count && (NSInteger)seen.count == WMReplyModeCount);
    check(@"every vibe has a name and an emoji", labels);
    check(@"Photo Opener has its styles", [WAVibes photoStyleLabels].count == 7 && [WAVibes photoStyleBrief:2].length > 20);

    // 4. prompts
    NSString *chat = @"THEM: so what do you do when you are not working\nME: mostly chase good coffee";
    [WMApps wa_setDating:YES];
    NSString *pd = [WMPrompts userPromptForMode:WMReplyModeRizz length:WMReplyLengthShort context:@"" transcript:chat
                                      hasImages:NO canSearch:NO];
    [WMApps wa_setDating:NO];
    NSString *pc = [WMPrompts userPromptForMode:WMReplyModeRizz length:WMReplyLengthShort context:@"" transcript:chat
                                      hasImages:NO canSearch:NO];
    [WMApps wa_setDating:YES];
    NSString *typed = [WMPrompts userPromptForMode:WMReplyModePhotoOpener length:WMReplyLengthShort
                                           context:@"red saree, beach at sunset, laughing" transcript:@""
                                         hasImages:NO canSearch:NO];
    [o appendFormat:@"4. prompts: dating %lu chars, chat %lu chars, typed-only opener %lu chars, system %lu chars\n",
        (unsigned long)pd.length, (unsigned long)pc.length, (unsigned long)typed.length,
        (unsigned long)[WMPrompts systemPromptWithSoundLikeMe:@""].length];
    check(@"the dating switch reaches the prompt", [pd containsString:@"APP: Dating app"] && [pc containsString:@"APP: Messaging app"]);
    check(@"a dating prompt carries the 170 character limit", [pd containsString:@"170"]);
    check(@"typed words reach the prompt", [typed containsString:@"red saree"]);
    NSString *vibeCheck = [WMPrompts selfCheck];      // which message a reply answers: the same checks the tweak runs
    for (NSString *line in [vibeCheck componentsSeparatedByString:@"\n"]) if (line.length) [o appendFormat:@"   %@\n", line];
    check(@"every vibe is told which message to answer, and the reading of who spoke last is right",
          [vibeCheck containsString:@" 0 checks failed"] && ![vibeCheck containsString:@"FAIL"]);

    // 5. Photos
    NSArray<WAShot *> *shots = [WAShots latest:3];
    WAShot *any = shots.count ? nil : [WAShots latestPicture];     // the picture the build adds is no screenshot
    if (any) shots = @[ any ];
    [o appendFormat:@"5. photos: %@, %lu recent picture%@", [WAShots statusText], (unsigned long)shots.count,
        shots.count == 1 ? @"" : @"s"];
    for (WAShot *sh in shots) [o appendFormat:@" [%@ %@x%@]", sh.isScreenshot ? @"screenshot" : @"picture",
        @(sh.asset.pixelWidth), @(sh.asset.pixelHeight)];
    [o appendString:@"\n"];

    // 6. reading a chat (Vision), then asking with no key, then loading from Photos
    UIImage *sample = [UIImage imageNamed:@"sample-chat.png"];
    check(@"the sample chat picture is in the app", sample != nil);
    if (!sample) { [self _finish:o]; return; }
    UIImage *cut = [WAShots image:sample withoutBottom:0.4];
    check(@"cutting the keyboard off keeps the top 60%",
          fabs((double)CGImageGetHeight(cut.CGImage) - 0.6 * (double)CGImageGetHeight(sample.CGImage)) < 2);
    // the screen broadcast: its extension is inside, and one of its frames (the 4:2:0 kind iOS hands over)
    // becomes a picture the reader can open
    NSBundle *bc = [WAStore broadcastBundle];
    check([NSString stringWithFormat:@"screen broadcast extension is inside the app (%@)", bc.bundleIdentifier ?: @"missing"], bc != nil);
    check(@"it is a sample-buffer broadcast run by WABroadcastHandler",
          [[bc.infoDictionary valueForKeyPath:@"NSExtension.RPBroadcastProcessMode"] isEqual:@"RPBroadcastProcessModeSampleBuffer"]
          && [[bc.infoDictionary valueForKeyPath:@"NSExtension.NSExtensionPrincipalClass"] isEqual:@"WABroadcastHandler"]);
    check(@"broadcast and app name the same App Group",
          [bc.infoDictionary[@"WAAppGroup"] isEqual:[NSBundle mainBundle].infoDictionary[@"WAAppGroup"]]);
    {
        CVPixelBufferRef px = NULL;
        size_t fw = 886, fh = 1920;
        CVPixelBufferCreate(NULL, fw, fh, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                            (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} }, &px);
        BOOL framed = NO, upright = NO;
        if (px) {
            CVPixelBufferLockBaseAddress(px, 0);
            uint8_t *yp = CVPixelBufferGetBaseAddressOfPlane(px, 0), *cp = CVPixelBufferGetBaseAddressOfPlane(px, 1);
            size_t ys = CVPixelBufferGetBytesPerRowOfPlane(px, 0), cs = CVPixelBufferGetBytesPerRowOfPlane(px, 1);
            for (size_t y = 0; y < fh; y++) memset(yp + y * ys, y < fh / 2 ? 235 : 40, fw);     // light top, dark bottom
            for (size_t y = 0; y < fh / 2; y++) memset(cp + y * cs, 128, fw);
            CVPixelBufferUnlockBaseAddress(px, 0);
            UIImage *got = [UIImage imageWithData:WACaptureJPEG(px, 0) ?: [NSData data]];
            framed = got && (size_t)got.size.width == fw && (size_t)got.size.height == fh
                  && [WAShots validationProblemForImage:got] == nil;
            UIImage *turned = [UIImage imageWithData:WACaptureJPEG(px, 6) ?: [NSData data]];
            upright = turned && turned.imageOrientation == UIImageOrientationUp && (size_t)turned.size.width == fh;
            CVPixelBufferRelease(px);
        }
        check(@"a broadcast frame becomes a full-size picture that passes the blank check", framed);
        check(@"a frame from a turned phone comes out upright", upright);
    }
    [o appendFormat:@"   screen capture: group folder %@, %@\n", WACaptureDir() ? @"found" : @"not found",
        WACaptureRunning() ? @"running" : @"not running"];
    UIGraphicsImageRenderer *solidRenderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(96, 96)];
    UIImage *solidWhite = [solidRenderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.whiteColor setFill]; [ctx fillRect:CGRectMake(0, 0, 96, 96)];
    }];
    UIImage *solidBlack = [solidRenderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.blackColor setFill]; [ctx fillRect:CGRectMake(0, 0, 96, 96)];
    }];
    check(@"a solid white screenshot is rejected", [[WAShots validationProblemForImage:solidWhite] containsString:@"blank"]);
    check(@"a solid black screenshot is rejected", [[WAShots validationProblemForImage:solidBlack] containsString:@"blank"]);
    check(@"the real sample chat passes blank-frame validation", [WAShots validationProblemForImage:sample] == nil);

    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    NSMutableString *readerView = [NSMutableString string];        // every line the reader found and what it took it for
    [WMOCR setDebugSink:readerView];                               // (the made-up sample only, never a real chat)
    [WMOCR transcriptFromFrames:@[sample] fast:NO completion:^(NSString *transcript, NSInteger count) {
        [WMOCR setDebugSink:nil];
        [o appendFormat:@"6. reading the sample chat: %ld lines in %.1f s\n", (long)count, CFAbsoluteTimeGetCurrent() - t0];
        for (NSString *l in [transcript componentsSeparatedByString:@"\n"]) if (l.length) [o appendFormat:@"     %@\n", l];
        if (![transcript containsString:@"complaint"] || count != 6) [o appendFormat:@"   line by line:\n%@", readerView];
        check(@"the chat was read", count >= 4);
        check(@"both sides were told apart", [transcript containsString:@"THEM:"] && [transcript containsString:@"ME:"]);
        check(@"a short last line of my own bubble is kept", [transcript containsString:@"complaint"]);
        check(@"six messages, none split or joined", count == 6);
        NSInteger once = [WAEngine selfTestCutShortAt:2 daysAgo:0], twice = [WAEngine selfTestCutShortAt:2 daysAgo:0],
                  later = [WAEngine selfTestCutShortAt:0 daysAgo:1.1];
        check([NSString stringWithFormat:@"one read cut short changes nothing, two in a row lower the reader for a day "
               "(level %ld, %ld, %ld)", (long)once, (long)twice, (long)later], once == 2 && twice == 1 && later == 2);

        NSDictionary *saved = [[WAStore defaults] dictionaryForKey:@"wa.settings"];
        [[WAStore defaults] removeObjectForKey:@"wa.settings"];
        [WAEngine repliesForFrames:@[sample] mode:WMReplyModeRizz length:WMReplyLengthShort context:nil photoStyle:0
                             shown:nil progress:nil completion:^(NSArray<NSString *> *replies, NSString *error) {
            if (saved) [[WAStore defaults] setObject:saved forKey:@"wa.settings"];
            [[WMSettings shared] reload];
            [o appendFormat:@"7. asking with no key: %@\n", error ?: @"(no error)"];
            check(@"no key is answered with a plain message, not a crash", replies == nil && error.length > 0);
            [o appendFormat:@"   %@\n", [WAEngine readerNote]];

            [WAShots loadImagesFor:shots completion:^(NSArray<WAShot *> *loaded) {
                [o appendFormat:@"8. opened %lu of %lu pictures from Photos", (unsigned long)loaded.count, (unsigned long)shots.count];
                for (WAShot *sh in loaded) [o appendFormat:@" [%.0fx%.0f]", sh.image.size.width * sh.image.scale,
                    sh.image.size.height * sh.image.scale];
                [o appendString:@"\n"];
                if (shots.count) check(@"the newest picture opens at full size", loaded.count == shots.count);
                [self _smallReading:sample full:transcript out:o check:check then:^{
                    // Only told, not judged: iOS looks for the keyboards of apps once a keyboard is on screen, and
                    // none has been here. The keyboard check (-wa-screen keyboard) is where that is settled.
                    [o appendFormat:@"9. the keyboard, before any keyboard was on screen: %@\n", WAKeyboardReport(NULL, NULL)];
                    [o appendString:typingOut];
                    [o appendFormat:@"%@\n", fails ? [NSString stringWithFormat:@"%ld FAILED", (long)fails] : @"ALL PASSED"];
                    [self _finish:o];
                }];
            }];
        }];
    }];
}

@end
