/*  ChatLab.m — a made-up chat app for the iOS Simulator. The library that goes into an app is loaded into this first.

    It has what matters of a chat app: its own window and scene, a list with a search field that is a text view, a chat
    with bubbles on both sides, a box to type in that rides on the keyboard, a send button that shows once something is
    typed. Everything in it is invented. Nothing leaves it: every request Wingman makes is answered in here (LabServer),
    with a key that is no key.

    Wingman's classes are found by name, as nothing of the library is exported. The test runs on a thread of its own and
    works on the main one; its lines go to Documents/lab.txt. run.sh starts it and does what an app cannot: pictures of
    the screen, and another app in front for a while (Documents/ask-*).

      -lab all      everything below but the next two, in order
      -lab part     a part of the page, framed with a finger: one message, two, one beside whole screens, none after all
      -lab dating   a dating app's pages: a profile, a like with a line for a comment, a chat on a white page, a closed photo
      -lab models   the model list only, many times (the build that checks every memory access)
      -lab die      goes down two seconds after Wingman's start (the start guard)
      -lab guard    says whether Wingman started this time                                      Adarsh · 2026   */

#import <UIKit/UIKit.h>
#import <Security/Security.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import "../../Wingman.h"         // for the numbers of the vibes; its classes are found by name all the same

#pragma mark - calls by name

static id call(id o, NSString *sel) { return ((id (*)(id, SEL))objc_msgSend)(o, NSSelectorFromString(sel)); }
static id call1(id o, NSString *sel, id a) { return ((id (*)(id, SEL, id))objc_msgSend)(o, NSSelectorFromString(sel), a); }
static void run(id o, NSString *sel) { ((void (*)(id, SEL))objc_msgSend)(o, NSSelectorFromString(sel)); }
static void run1(id o, NSString *sel, id a) { ((void (*)(id, SEL, id))objc_msgSend)(o, NSSelectorFromString(sel), a); }
static BOOL yes(id o, NSString *sel) { return ((BOOL (*)(id, SEL))objc_msgSend)(o, NSSelectorFromString(sel)); }
static CGFloat number(id o, NSString *sel) { return ((CGFloat (*)(id, SEL))objc_msgSend)(o, NSSelectorFromString(sel)); }
static Class cls(NSString *name) { return NSClassFromString(name); }

static id bubble(void) { return call(cls(@"WPBubble"), @"shared"); }
static UIWindow *bubbleWindow(void) { return call(bubble(), @"window"); }
static id sheet(void) { return call(cls(@"WPSheet"), @"_current"); }
static NSString *sheetDo(NSString *what) { return call1(cls(@"WPSheet"), @"selfTestDo:", what); }

#pragma mark - the test's own log, and what run.sh is asked for

static NSString *docs(NSString *name) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:name];
}
static NSInteger gFails, gChecks;
static void say(NSString *line) {
    static NSMutableString *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ all = [NSMutableString string]; });
    @synchronized (all) {
        [all appendFormat:@"%@\n", line];
        [all writeToFile:docs(@"lab.txt") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
}
static void check(BOOL ok, NSString *what) {
    gChecks++;
    if (!ok) gFails++;
    say([(ok ? @"ok    " : @"FAIL  ") stringByAppendingString:what]);
}
static void on(void (^b)(void)) { dispatch_sync(dispatch_get_main_queue(), b); }
static void rest(NSTimeInterval s) { [NSThread sleepForTimeInterval:s]; }
static BOOL until(NSTimeInterval most, BOOL (^ok)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:most];
    for (;;) {
        __block BOOL there = NO;
        on(^{ there = ok(); });
        if (there) return YES;
        if (end.timeIntervalSinceNow < 0) return NO;
        rest(0.1);
    }
}
// run.sh does it and takes the file away.
static void ask(NSString *what) {
    NSString *p = docs([@"ask-" stringByAppendingString:what]);
    [@"" writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    int const most = [what isEqualToString:@"away"] ? 900 : 300;
    for (int i = 0; i < most && [[NSFileManager defaultManager] fileExistsAtPath:p]; i++) rest(0.1);
}
static void shot(NSString *name) { rest(0.4); ask([@"shot-" stringByAppendingString:name]); }

#pragma mark - the server

static NSTimeInterval gAnswerAfter = 0.3;
static NSInteger gListPages = 3, gListCalls, gWriteCalls, gOtherCalls, gBadHeaders;
static NSString *gLastAsked;                       // the text part of the last request for replies
static NSInteger gLastPictures;                    // and how many pictures it had
static BOOL gAnswerWhenAway, gAway;                // hold the answer back until the app is in the background; it has been there

@interface LabServer : NSURLProtocol
@end
@implementation LabServer
+ (BOOL)canInitWithRequest:(__unused NSURLRequest *)r { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)stopLoading {}
- (NSData *)_body {
    if (self.request.HTTPBody) return self.request.HTTPBody;
    NSInputStream *s = self.request.HTTPBodyStream;
    NSMutableData *d = [NSMutableData data];
    uint8_t buf[16384];
    [s open];
    for (NSInteger n; (n = [s read:buf maxLength:sizeof buf]) > 0;) [d appendBytes:buf length:(NSUInteger)n];
    [s close];
    return d;
}
- (void)startLoading {
    NSURL *u = self.request.URL;
    NSDictionary *answer = @{};
    if (![[self.request valueForHTTPHeaderField:@"x-api-key"] hasPrefix:@"lab-key"]) gBadHeaders++;
    if ([u.host isEqualToString:@"api.anthropic.com"] && [u.path isEqualToString:@"/v1/models"]) {
        gListCalls++;
        NSString *after = nil;
        for (NSURLQueryItem *q in [NSURLComponents componentsWithURL:u resolvingAgainstBaseURL:NO].queryItems)
            if ([q.name isEqualToString:@"after_id"]) after = q.value;
        NSArray<NSString *> *bits = [after componentsSeparatedByString:@"-"];      // lab-model-2-4: the last one of page 2
        NSInteger page = bits.count == 4 ? bits[2].integerValue + 1 : 1;
        NSMutableArray *some = [NSMutableArray array];
        for (NSInteger i = 1; i <= 4; i++)
            [some addObject:@{ @"id": [NSString stringWithFormat:@"lab-model-%ld-%ld", (long)page, (long)i],
                               @"display_name": [NSString stringWithFormat:@"Lab Model %ld.%ld", (long)page, (long)i],
                               @"lifecycle": i == 2 ? @"retired" : i == 3 ? @"deprecated" : @"active" }];
        answer = @{ @"data": some, @"has_more": @(page < gListPages), @"last_id": some.lastObject[@"id"] };
    } else if ([u.host isEqualToString:@"api.anthropic.com"] && [u.path isEqualToString:@"/v1/messages"]) {
        gWriteCalls++;
        NSDictionary *body = [NSJSONSerialization JSONObjectWithData:[self _body] options:0 error:NULL];
        NSMutableString *asked = [NSMutableString string];
        NSInteger pictures = 0;
        for (NSDictionary *part in body[@"messages"][0][@"content"]) {
            if (part[@"text"]) [asked appendString:part[@"text"]];
            if ([part[@"type"] isEqual:@"image"]) pictures++;
        }
        gLastAsked = asked;
        gLastPictures = pictures;
        NSMutableArray *five = [NSMutableArray array];
        for (int i = 1; i <= 5; i++) [five addObject:[NSString stringWithFormat:@"Made up answer %d of round %ld, see you at the lake", i, (long)gWriteCalls]];
        NSString *text = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:five options:0 error:NULL] encoding:NSUTF8StringEncoding];
        answer = @{ @"id": @"msg_lab", @"type": @"message", @"role": @"assistant", @"model": body[@"model"] ?: @"", @"stop_reason": @"end_turn",
                    @"content": @[ @{ @"type": @"text", @"text": text } ], @"usage": @{ @"input_tokens": @10, @"output_tokens": @20 } };
    } else gOtherCalls++;
    // (The other app can take its time to come to the front on a slow test machine.)
    for (int i = 0; i < 550 && gAnswerWhenAway && !gAway; i++) [NSThread sleepForTimeInterval:0.1];
    [NSThread sleepForTimeInterval:gAnswerAfter];
    NSHTTPURLResponse *r = [[NSHTTPURLResponse alloc] initWithURL:u statusCode:200 HTTPVersion:@"HTTP/1.1"
                                                     headerFields:@{ @"Content-Type": @"application/json" }];
    [self.client URLProtocol:self didReceiveResponse:r cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:[NSJSONSerialization dataWithJSONObject:answer options:0 error:NULL]];
    [self.client URLProtocolDidFinishLoading:self];
}
@end

// Every session made in this app talks to LabServer.
static void useLabServer(void) {
    Method m = class_getClassMethod([NSURLSession class], @selector(sessionWithConfiguration:delegate:delegateQueue:));
    NSURLSession *(*was)(id, SEL, NSURLSessionConfiguration *, id, NSOperationQueue *) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, NSURLSessionConfiguration *c, id d, NSOperationQueue *q) {
        c.protocolClasses = @[ [LabServer class] ];
        return was(me, @selector(sessionWithConfiguration:delegate:delegateQueue:), c, d, q);
    }));
}

#pragma mark - the made-up chat app

static NSString *const kGroup = @"group.lab.two";            // of the five in the made-up profile, the one with settings in it
static NSInteger gBoxChanges;
static BOOL gBoxRefuses;
static BOOL gWhite;                                          // the chat as a dating app draws it: see -viewDidLoad

@interface LabChatBarInputTextView : UITextView
@end
@implementation LabChatBarInputTextView
// (A box's delegate is not asked about text a program puts in, so one that takes nothing has to say so here.)
- (void)insertText:(NSString *)text { if (!gBoxRefuses) [super insertText:text]; }
@end
@interface LabPlainTextView : UITextView                     // a box whose name says nothing
@end
@implementation LabPlainTextView
@end
@interface LabSearchBarTextView : UITextView
@end
@implementation LabSearchBarTextView
@end

@interface LabChatVC : UIViewController <UITextViewDelegate>
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UITextView *box;
@property (nonatomic, strong) UIButton *send;
@property (nonatomic, strong) UIView *bar;
@end

static NSArray<NSArray *> *messages(void) {                  // 0: theirs, 1: mine
    return @[ @[ @0, @"Are you awake" ], @[ @1, @"Barely" ], @[ @0, @"The kettle broke again" ], @[ @1, @"That is the third one" ],
              @[ @0, @"I think it hates me" ], @[ @1, @"Everybody hates mornings" ], @[ @0, @"Not my neighbour" ],
              @[ @0, @"He sings at six" ], @[ @1, @"What does he sing" ], @[ @0, @"Opera, badly" ], @[ @1, @"Buy him a kettle" ],
              @[ @1, @"One that whistles" ], @[ @0, @"You are full of ideas" ], @[ @1, @"Only before coffee" ],
              @[ @0, @"How was the train" ], @[ @1, @"Late and loud" ], @[ @0, @"So the usual" ], @[ @1, @"A dog sat next to me" ],
              @[ @0, @"Lucky you" ], @[ @1, @"It ate my sandwich" ], @[ @0, @"Lucky dog" ], @[ @1, @"It had good taste" ],
              @[ @0, @"What was on it" ], @[ @1, @"Cheese and pickles" ], @[ @0, @"I would have bitten you too" ],
              @[ @1, @"Good to know" ], @[ @0, @"Are you free on Sunday" ], @[ @1, @"I could be" ],
              @[ @0, @"Did you try the new climbing hall yet" ], @[ @1, @"Not yet, my arms still hurt from last week" ],
              @[ @0, @"Haha that is a poor excuse" ], @[ @1, @"It is the best one I have" ],
              @[ @0, @"There is a lake market on Sunday" ], @[ @1, @"With the smoked cheese people?" ],
              @[ @0, @"Exactly those people" ], @[ @1, @"Then I am in" ],
              @[ @0, @"Good, wear something warm" ], @[ @1, @"Yes captain" ],
              @[ @0, @"I will bring the old camera" ], @[ @1, @"The one that eats film?" ],
              @[ @0, @"It only did that twice" ], @[ @1, @"Twice too often" ],
              @[ @0, @"You sound like my brother" ], @[ @1, @"He sounds like a wise man" ],
              @[ @0, @"He once glued a teapot to a table" ], @[ @1, @"Wise men make mistakes too" ],
              @[ @0, @"So Sunday at ten by the red bridge" ], @[ @1, @"Ten is early for a Sunday" ],
              @[ @0, @"The cheese will be gone by eleven" ], @[ @1, @"Fine, ten it is" ],
              @[ @0, @"What should we cook afterwards" ] ];
}

@implementation LabChatVC
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lab contact";
    self.view.backgroundColor = gWhite ? UIColor.whiteColor : [UIColor colorWithRed:0.93 green:0.90 blue:0.86 alpha:1];
    CGFloat W = self.view.bounds.size.width;
    _scroll = [[UIScrollView alloc] init];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_scroll];
    CGFloat y = 12;
    int minute = 5;
    NSArray<NSArray *> *all = messages();
    for (NSUInteger i = 0; i < all.count; i++) {
        NSArray *m = all[i];
        BOOL mine = [m[0] boolValue];
        UILabel *t = [UILabel new];
        t.text = m[1]; t.font = [UIFont systemFontOfSize:17]; t.numberOfLines = 0; t.textColor = UIColor.blackColor;
        CGSize s = [t sizeThatFits:CGSizeMake(W * 0.62, 400)];
        if (gWhite) {                                        // theirs indented for a small photo, no times, "Sent" under my last
            UIView *b = [[UIView alloc] initWithFrame:CGRectMake(mine ? W - s.width - 22 - 10 : 59, y, s.width + 22, s.height + 24)];
            b.backgroundColor = mine ? [UIColor colorWithRed:0.84 green:0.78 blue:0.85 alpha:1] : [UIColor colorWithWhite:0.94 alpha:1];
            b.layer.cornerRadius = 20;
            t.frame = CGRectMake(11, 12, s.width, s.height);
            [b addSubview:t];
            [_scroll addSubview:b];
            y += b.bounds.size.height;
            BOOL last = i + 1 == all.count || [all[i + 1][0] boolValue] != mine;
            if (last && !mine) {
                UIView *photo = [[UIView alloc] initWithFrame:CGRectMake(10, y - 40, 40, 40)];
                photo.backgroundColor = [UIColor colorWithRed:0.45 green:0.62 blue:0.60 alpha:1];
                photo.layer.cornerRadius = 20;
                [_scroll addSubview:photo];
            }
            if (last && mine && i + 2 >= all.count) {
                UILabel *sent = [[UILabel alloc] initWithFrame:CGRectMake(W - 60, y + 3, 48, 16)];
                sent.text = @"Sent"; sent.font = [UIFont systemFontOfSize:12]; sent.textColor = UIColor.grayColor; sent.textAlignment = NSTextAlignmentRight;
                [_scroll addSubview:sent];
                y += 18;
            }
            y += last ? 16 : 6;
            continue;
        }
        UIView *b = [[UIView alloc] initWithFrame:CGRectMake(mine ? W - s.width - 34 - 10 : 10, y, s.width + 34, s.height + 32)];
        b.backgroundColor = mine ? [UIColor colorWithRed:0.85 green:0.99 blue:0.83 alpha:1] : UIColor.whiteColor;
        b.layer.cornerRadius = 12;
        t.frame = CGRectMake(12, 8, s.width, s.height);
        [b addSubview:t];
        UILabel *at = [[UILabel alloc] initWithFrame:CGRectMake(b.bounds.size.width - 56, s.height + 11, 46, 14)];
        at.text = [NSString stringWithFormat:@"%d:%02d", 18 + minute / 60, minute % 60]; minute += 2;
        at.font = [UIFont systemFontOfSize:11]; at.textColor = UIColor.grayColor; at.textAlignment = NSTextAlignmentRight;
        [b addSubview:at];
        [_scroll addSubview:b];
        y += b.bounds.size.height + 8;
    }
    _scroll.contentSize = CGSizeMake(W, y + 8);

    _bar = [UIView new];
    _bar.translatesAutoresizingMaskIntoConstraints = NO;
    _bar.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1];
    [self.view addSubview:_bar];
    _box = gWhite ? [LabPlainTextView new] : [LabChatBarInputTextView new];
    _box.translatesAutoresizingMaskIntoConstraints = NO;
    _box.font = [UIFont systemFontOfSize:17];
    _box.layer.cornerRadius = 18;
    _box.backgroundColor = UIColor.whiteColor; _box.textColor = UIColor.blackColor;
    _box.delegate = self;
    [_bar addSubview:_box];
    _send = [UIButton buttonWithType:UIButtonTypeSystem];
    _send.translatesAutoresizingMaskIntoConstraints = NO;
    [_send setImage:[UIImage systemImageNamed:@"paperplane.fill"] forState:UIControlStateNormal];
    _send.hidden = YES;
    [_bar addSubview:_send];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:safe.topAnchor], [_scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor], [_scroll.bottomAnchor constraintEqualToAnchor:_bar.topAnchor],
        [_bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [_bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_bar.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor], [_bar.heightAnchor constraintEqualToConstant:52],
        [_box.leadingAnchor constraintEqualToAnchor:_bar.leadingAnchor constant:46], [_box.trailingAnchor constraintEqualToAnchor:_send.leadingAnchor constant:-8],
        [_box.topAnchor constraintEqualToAnchor:_bar.topAnchor constant:7], [_box.bottomAnchor constraintEqualToAnchor:_bar.bottomAnchor constant:-7],
        [_send.trailingAnchor constraintEqualToAnchor:_bar.trailingAnchor constant:-10], [_send.widthAnchor constraintEqualToConstant:36],
        [_send.centerYAnchor constraintEqualToAnchor:_bar.centerYAnchor],
    ]];
}
- (void)toEnd {
    [self.view layoutIfNeeded];
    [_scroll setContentOffset:CGPointMake(0, MAX(0, _scroll.contentSize.height - _scroll.bounds.size.height)) animated:NO];
}
- (void)textViewDidChange:(UITextView *)v { gBoxChanges++; _send.hidden = v.text.length == 0; }
@end

@interface LabListVC : UIViewController
@property (nonatomic, strong) LabSearchBarTextView *search;
@end
@implementation LabListVC
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleLightContent; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lab chats";
    self.view.backgroundColor = UIColor.whiteColor;
    _search = [[LabSearchBarTextView alloc] initWithFrame:CGRectMake(16, 130, self.view.bounds.size.width - 32, 40)];
    _search.backgroundColor = [UIColor colorWithWhite:0.92 alpha:1];
    _search.font = [UIFont systemFontOfSize:17];
    [self.view addSubview:_search];
}
@end

// A dating app's profile page: a name, photos (coloured shapes) and what the person wrote, each with a heart at its corner.
// The heart brings up a card with one line for a comment and a button that would send the like.
@interface LabLikeVC : UIViewController
@property (nonatomic, strong) UITextField *comment, *phone, *secret;
@property (nonatomic, strong) UIButton *send;
@property (nonatomic) NSInteger changes, sent;
@end
@implementation LabLikeVC
- (UITextField *)_field:(NSString *)hint at:(CGFloat)y {
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(20, y, UIScreen.mainScreen.bounds.size.width - 40, 44)];
    f.placeholder = hint;
    f.borderStyle = UITextBorderStyleRoundedRect;
    [self.view addSubview:f];
    return f;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.whiteColor;
    _comment = [self _field:@"Add a comment" at:60];
    [_comment addTarget:self action:@selector(typed) forControlEvents:UIControlEventEditingChanged];
    _phone = [self _field:@"Phone number" at:120];
    _phone.keyboardType = UIKeyboardTypePhonePad;
    _secret = [self _field:@"Password" at:180];
    _secret.secureTextEntry = YES;
    _send = [UIButton buttonWithType:UIButtonTypeSystem];
    _send.frame = CGRectMake(20, 240, UIScreen.mainScreen.bounds.size.width - 40, 48);
    [_send setTitle:@"Send like" forState:UIControlStateNormal];
    [_send addTarget:self action:@selector(sendLike) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_send];
}
- (void)typed { _changes++; }
- (void)sendLike { _sent++; }
@end

static NSArray<NSString *> *cards(void) {                    // "": a photo
    return @[ @"", @"My simple pleasures|Warm bread and a window seat", @"", @"I geek out on|Old maps and night trains", @"",
              @"The way to win me over is|Bring snacks to the airport", @"", @"Together we could|Learn to sail badly", @"" ];
}

@interface LabProfileVC : UIViewController
@property (nonatomic, strong) UIScrollView *scroll;
@end
@implementation LabProfileVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lab person";
    self.view.backgroundColor = [UIColor colorWithWhite:0.98 alpha:1];
    _scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_scroll];
    CGFloat W = self.view.bounds.size.width, y = 16;
    int n = 0;
    for (NSString *c in cards()) {
        BOOL photo = c.length == 0;
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, y, W - 32, photo ? 420 : 190)];
        card.layer.cornerRadius = 12;
        card.clipsToBounds = YES;
        card.backgroundColor = photo ? [UIColor colorWithHue:(CGFloat)(n * 0.17) saturation:0.45 brightness:0.8 alpha:1] : UIColor.whiteColor;
        if (photo) {
            for (int k = 0; k < 6; k++) {
                UIView *shape = [[UIView alloc] initWithFrame:CGRectMake(20 + 53 * ((k * 5 + n) % 6), 30 + 61 * ((k * 7 + n * 3) % 6), 60 + 9 * k, 60 + 9 * k)];
                shape.backgroundColor = [UIColor colorWithHue:(CGFloat)fmod(n * 0.17 + k * 0.13, 1) saturation:0.7 brightness:0.5 + 0.08 * k alpha:1];
                shape.layer.cornerRadius = k % 2 ? 30 : 6;
                [card addSubview:shape];
            }
        } else {
            NSArray<NSString *> *two = [c componentsSeparatedByString:@"|"];
            UILabel *ask = [[UILabel alloc] initWithFrame:CGRectMake(20, 26, W - 72, 22)];
            ask.text = two[0]; ask.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; ask.textColor = UIColor.blackColor;
            UILabel *said = [[UILabel alloc] initWithFrame:CGRectMake(20, 56, W - 72, 80)];
            said.text = two[1]; said.font = [UIFont systemFontOfSize:26]; said.numberOfLines = 0; said.textColor = UIColor.blackColor;
            [card addSubview:ask];
            [card addSubview:said];
        }
        UIImageView *heart = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"heart.circle.fill"]];
        heart.frame = CGRectMake(card.bounds.size.width - 60, card.bounds.size.height - 60, 48, 48);
        heart.tintColor = UIColor.grayColor;
        [card addSubview:heart];
        [_scroll addSubview:card];
        y += card.bounds.size.height + 16;
        n++;
    }
    _scroll.contentSize = CGSizeMake(W, y + 60);
}
@end

@interface LabNav : UINavigationController
@end
@implementation LabNav
- (UIViewController *)childViewControllerForStatusBarStyle { return self.topViewController; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskAllButUpsideDown; }
@end

static UIWindow *gWindow;
static LabChatVC *gChat;
static LabListVC *gList;
static LabNav *gNav;
static BOOL gSheetInSwitcher;                                // the sheet was still up when the app was in the background

static void labTest(NSString *which);

@interface LabScene : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation LabScene
- (void)scene:(UIScene *)scene willConnectToSession:(__unused UISceneSession *)s options:(__unused UISceneConnectionOptions *)o {
    _window = gWindow = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    gList = [LabListVC new];
    gChat = [LabChatVC new];
    gNav = [[LabNav alloc] initWithRootViewController:gList];
    [gNav pushViewController:gChat animated:NO];
    _window.rootViewController = gNav;
    [_window makeKeyAndVisible];
    [gChat toEnd];
    CGSize all = ((UIWindowScene *)scene).screen.bounds.size;                    // the bubble was left low, where a keyboard comes
    [[NSUserDefaults standardUserDefaults] setObject:NSStringFromCGPoint(CGPointMake(all.width - 60, all.height - 200)) forKey:@"com.adarsh.wingmanplus.bubblePos"];
    NSString *which = [[NSUserDefaults standardUserDefaults] stringForKey:@"lab"] ?: @"";
    if (which.length) [NSThread detachNewThreadWithBlock:^{ labTest(which); }];
}
- (void)sceneDidEnterBackground:(__unused UIScene *)scene {
    gAway = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gSheetInSwitcher = ![call(cls(@"WPSheet"), @"windowState") isEqualToString:@"none"];
    });
}
@end

@interface LabApp : UIResponder <UIApplicationDelegate>
@end
@implementation LabApp
@end

#pragma mark - the test

static NSString *boxText(void) { __block NSString *t; on(^{ t = [gChat.box.text copy]; }); return t; }
static NSString *boxState(void) {
    __block NSString *s;
    on(^{ s = [NSString stringWithFormat:@"\"%@\" cursor %lu+%lu%@", gChat.box.text, (unsigned long)gChat.box.selectedRange.location,
               (unsigned long)gChat.box.selectedRange.length, gChat.box.isFirstResponder ? @"" : @", not in use"]; });
    return s;
}
static void setBox(NSString *t) { on(^{ gChat.box.text = t; gChat.box.selectedRange = NSMakeRange(t.length, 0); }); }
static void savePicture(UIImage *img, NSString *name) { [UIImagePNGRepresentation(img) writeToFile:docs(name) atomically:YES]; }

// The whole way: the bubble is tapped, the screen read, LabServer asked, and number `n` of its answers tapped.
static void tapCard(NSInteger n) {
    for (UIView *v in [[sheet() valueForKey:@"results"] subviews])
        if ([v isKindOfClass:[UIButton class]] && v.tag == n - 1) { [(UIButton *)v sendActionsForControlEvents:UIControlEventTouchUpInside]; return; }
}
static NSString *tapReply(NSInteger n) {
    on(^{ run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    rest(0.4);
    on(^{ run(sheet(), @"_generate"); });
    until(40, ^BOOL{ return [[sheet() valueForKey:@"allReplies"] count] == 5; });
    rest(0.4);
    __block NSString *reply = nil;
    on(^{
        NSArray *shown = [sheet() valueForKey:@"shownReplies"];
        if ((NSInteger)shown.count >= n) reply = [shown[(NSUInteger)n - 1] copy];
        tapCard(n);
    });
    until(3, ^BOOL{ return sheet() == nil; });
    rest(0.6);
    return reply;
}
static UIImage *cut(UIImage *img, CGRect points) {           // a piece of a capture, in screen points
    CGFloat k = CGImageGetHeight(img.CGImage) / UIScreen.mainScreen.bounds.size.height;
    CGImageRef c = CGImageCreateWithImageInRect(img.CGImage, CGRectIntegral(CGRectMake(points.origin.x * k, points.origin.y * k, points.size.width * k, points.size.height * k)));
    UIImage *out = c ? [UIImage imageWithCGImage:c] : nil;
    if (c) CGImageRelease(c);
    return out;
}
static BOOL same(UIImage *a, UIImage *b) { return a && b && [UIImagePNGRepresentation(a) isEqualToData:UIImagePNGRepresentation(b)]; }

static void testStart(void) {
    say(@"-- the start");
    check(until(8, ^BOOL{ return bubbleWindow() && !bubbleWindow().hidden; }), @"the bubble is there");
    __block NSString *s;
    on(^{
        UIWindow *w = bubbleWindow();
        s = [NSString stringWithFormat:@"%@ %@ level %.0f", NSStringFromClass([w class]), NSStringFromCGRect(w.frame), (double)w.windowLevel];
        check([w isKindOfClass:cls(@"WIWindow")], @"in a window that says it is Wingman's");
        check(!w.isKeyWindow && gWindow.isKeyWindow, @"the app's window is still the key window");
        check(w.frame.size.width < 60 && w.frame.size.height < 60, @"it covers no more than the bubble");
        check(gWindow.windowScene.statusBarManager.statusBarStyle == UIStatusBarStyleLightContent, @"the app's page still sets the status bar");
        check([cls(@"WAStore") respondsToSelector:@selector(isShared)] && yes(cls(@"WAStore"), @"isShared"), @"the settings of the Wingman app are found");
    });
    say(s);
    on(^{ s = call(cls(@"WAStore"), @"sharingNote"); });
    say([@"store: " stringByAppendingString:s]);
    NSString *place = [[[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:kGroup]
                       URLByAppendingPathComponent:[NSString stringWithFormat:@"Library/Preferences/%@.plist", kGroup]].path;
    say([NSString stringWithFormat:@"note: the group's own folder %@", !place ? @"is not there in this Simulator" :
         [[NSFileManager defaultManager] fileExistsAtPath:place] ? @"holds them" : @"has no file with them yet"]);
    check([s containsString:@"by preferences"], @"by the plain calls, past whatever the app did to the others");
    on(^{
        id set = call(cls(@"WMSettings"), @"shared");
        check([call(set, @"claudeKey") isEqualToString:@"lab-key-in-settings"], @"with the key that is in them");
        check([call(set, @"claudeModel") isEqualToString:@"claude-sonnet-5-6"], @"and the model");
    });
}

static void testKeychain(void) {
    say(@"-- the key in the Keychain, as the Wingman keyboard leaves it");
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{ @"claudeAPIKey": @"lab-key-in-keychain" } options:0 error:NULL];
    NSDictionary *q = @{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword, (__bridge id)kSecAttrService: @"com.adarsh.wingmanapp",
                         (__bridge id)kSecAttrAccount: @"api-keys", (__bridge id)kSecAttrAccessGroup: kGroup };
    SecItemDelete((__bridge CFDictionaryRef)q);
    NSMutableDictionary *add = [q mutableCopy];
    add[(__bridge id)kSecValueData] = d;
    add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus st = SecItemAdd((__bridge CFDictionaryRef)add, NULL);
    if (st != errSecSuccess) { say([NSString stringWithFormat:@"note: this Simulator gives the app no shared Keychain (%d): not tried", (int)st]); return; }
    on(^{
        CFPreferencesSetAppValue(CFSTR("wa.settings"), (__bridge CFPropertyListRef)@{ @"claudeModel": @"claude-sonnet-5-6", @"plusGlass": @YES }, (__bridge CFStringRef)kGroup);
        CFPreferencesSetAppValue(CFSTR("wa.keysInKeychain"), kCFBooleanTrue, (__bridge CFStringRef)kGroup);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kGroup);
        id set = call(cls(@"WMSettings"), @"shared");
        run(set, @"reload");
        check([call(set, @"claudeKey") isEqualToString:@"lab-key-in-keychain"], @"it is read from there");
        ((BOOL (*)(id, SEL, id, id))objc_msgSend)(set, NSSelectorFromString(@"setValue:forSettingKey:"), @"lab-key-new", @"claudeAPIKey");
        check([call(set, @"claudeKey") isEqualToString:@"lab-key-new"], @"a new one typed in here is used");
        NSDictionary *plain = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("wa.settings"), (__bridge CFStringRef)kGroup));
        check(plain[@"claudeAPIKey"] == nil && [plain[@"claudeModel"] isEqualToString:@"claude-sonnet-5-6"], @"and is not left in the settings");
    });
}

static void testKeyboard(void) {
    say(@"-- the keyboard");
    __block CGRect before, with;
    __block CGFloat top = 0, bar = 0;
    on(^{ before = bubbleWindow().frame; [gChat.box becomeFirstResponder]; });
    BOOL up = until(8, ^BOOL{ return number(cls(@"WIApp"), @"keyboardTop") < UIScreen.mainScreen.bounds.size.height - 100; });
    check(up, @"the app's keyboard is up, and Wingman knows");
    rest(1.0);
    on(^{
        with = bubbleWindow().frame; top = number(cls(@"WIApp"), @"keyboardTop");
        bar = [gChat.bar convertRect:gChat.bar.bounds toView:nil].origin.y;
        [gChat toEnd];
    });
    say([NSString stringWithFormat:@"bubble %@ -> %@, keyboard from %.0f, the box's bar from %.0f", NSStringFromCGRect(before), NSStringFromCGRect(with), (double)top, (double)bar]);
    check(CGRectGetMaxY(with) <= bar && with.origin.y >= 60, @"the bubble went up, above the box");
    shot(@"1-keyboard");
}

static void testCapture(void) {
    say(@"-- a tap on the bubble, with a draft in the box and the keyboard up");
    setBox(@"zebra draft words");
    on(^{ [gChat toEnd]; });
    rest(0.4);
    // the same picture wherever the bubble is
    __block UIImage *a, *b;
    __block CGRect here, there;
    __block CGFloat end = 0;
    on(^{
        UIWindow *w = bubbleWindow();
        here = w.frame;
        there = CGRectMake(120, 300, here.size.width, here.size.height);
        a = call(cls(@"WPCapture"), @"captureNow");
        w.frame = there;
        [CATransaction flush];
    });
    rest(0.4);
    on(^{ b = call(cls(@"WPCapture"), @"captureNow"); end = number(cls(@"WPCapture"), @"keyboardTop"); run(bubble(), @"keyboardMoved"); });
    check(same(cut(a, here), cut(b, here)) && same(cut(a, there), cut(b, there)), @"the bubble is in no picture, wherever it is");
    __block NSArray<UIImage *> *frames;
    CFAbsoluteTime t = CFAbsoluteTimeGetCurrent();
    on(^{ run(bubble(), @"_tap"); });
    t = CFAbsoluteTimeGetCurrent() - t;
    check(until(3, ^BOOL{ return sheet() != nil; }), @"the sheet opens");
    rest(0.8);
    on(^{ frames = [sheet() valueForKey:@"frames"]; });
    UIImage *f = frames.firstObject;
    size_t h = f ? CGImageGetHeight(f.CGImage) : 0, wd = f ? CGImageGetWidth(f.CGImage) : 0;
    say([NSString stringWithFormat:@"picture %zu x %zu, the chat ends at %.3f of it, %.0f ms from tap to sheet", wd, h, (double)end, t * 1000]);
    check(h >= 1890 && h <= 1901, @"1900 pixels tall, as in the tweak");
    if (f) savePicture(f, @"capture.png");
    on(^{
        UIWindow *key = gWindow.windowScene.keyWindow;
        say([NSString stringWithFormat:@"key window %@; the box is %@the first responder; keyboard from %.0f", NSStringFromClass([key class]),
             gChat.box.isFirstResponder ? @"" : @"not ", (double)number(cls(@"WIApp"), @"keyboardTop")]);
        check([key isKindOfClass:cls(@"WPSheetWindow")], @"the sheet's window is the key window");
        check(gWindow.windowScene.statusBarManager.statusBarStyle == UIStatusBarStyleLightContent, @"the status bar is still the app's");
    });
    shot(@"2-sheet");

    __block NSString *said = nil;
    __block NSInteger count = 0;
    dispatch_semaphore_t read = dispatch_semaphore_create(0);
    on(^{
        void (^done)(NSString *, NSInteger) = ^(NSString *text, NSInteger n) { said = text; count = n; dispatch_semaphore_signal(read); };
        ((void (*)(id, SEL, id, id))objc_msgSend)(cls(@"WMOCR"), NSSelectorFromString(@"transcriptFromFrames:completion:"), frames, done);
    });
    // The first reading of all in a new Simulator can take minutes (GitHub's Intel machines), later ones a second or two.
    CFAbsoluteTime asked = CFAbsoluteTimeGetCurrent();
    dispatch_semaphore_wait(read, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_SEC)));
    say([NSString stringWithFormat:@"the first reading took %.1f s", CFAbsoluteTimeGetCurrent() - asked]);
    say([NSString stringWithFormat:@"read from it (%ld messages):\n%@", (long)count, said]);
    check([said containsString:@"THEM: What should we cook afterwards"], @"their last message is read as theirs");
    check([said containsString:@"ME: Fine, ten it is"], @"mine as mine");
    check(said.length && ![said.lowercaseString containsString:@"zebra"], @"the draft in the box is not taken for a message");
}

static void testReplies(void) {
    say(@"-- replies from the made-up server, on the sheet that is up");
    __block BOOL up = NO;
    on(^{ up = sheet() != nil; });
    if (!up) { on(^{ run(bubble(), @"_tap"); }); until(3, ^BOOL{ return sheet() != nil; }); }
    __block NSString *whose = nil;
    on(^{ whose = [(UILabel *)[sheet() valueForKey:@"status"] text]; });
    check([whose hasSuffix:@" in Chat Lab"], [@"it says which app it is in: " stringByAppendingString:whose ?: @"nothing"]);
    NSInteger calls = gWriteCalls;
    on(^{ run(sheet(), @"_generate"); });
    check(until(40, ^BOOL{ return [[sheet() valueForKey:@"allReplies"] count] == 5; }), @"five replies are on it");
    check(gWriteCalls == calls + 1, @"for one request");
    check([gLastAsked containsString:@"What should we cook afterwards"], @"with the chat as it was read");
    check(![gLastAsked.lowercaseString containsString:@"zebra"], @"and without the draft");
    rest(0.8);
    shot(@"3-replies");
    __block NSString *first = nil, *status = nil;
    __block NSInteger changes = 0;
    on(^{
        NSArray *shown = [sheet() valueForKey:@"shownReplies"];
        first = [shown.firstObject copy];
        status = [(UILabel *)[sheet() valueForKey:@"status"] text];
        changes = gBoxChanges;
        tapCard(1);
    });
    say([@"status line: " stringByAppendingString:status ?: @"none"]);
    check([status containsString:@"goes into the message box"], @"it says where a reply goes");
    check(until(3, ^BOOL{ return sheet() == nil; }), @"a tap on the first closes the sheet");
    rest(0.8);
    NSString *now = boxText();
    say([NSString stringWithFormat:@"box: \"%@\"", now]);
    check(first.length && [now isEqualToString:[@"zebra draft words " stringByAppendingString:first]], @"and puts it behind the draft, which is still there");
    on(^{
        check(gBoxChanges > changes && !gChat.send.hidden, @"the app saw it: its send button is there");
        check(gWindow.isKeyWindow && gChat.box.isFirstResponder, @"the app's window is key again, the cursor in its box");
        check([UIPasteboard generalPasteboard].hasStrings, @"it is on the clipboard too");
    });
    check(until(4, ^BOOL{ return number(cls(@"WIApp"), @"keyboardTop") < UIScreen.mainScreen.bounds.size.height - 100; }), @"with the keyboard");
    shot(@"4-in-the-box");
}

static void testBox(void) {
    say(@"-- replies into the box");
    setBox(@"");
    NSString *a = tapReply(1);
    check(a.length && [boxText() isEqualToString:a], @"into an empty box");
    NSString *b = tapReply(2);
    check(b.length && ![b isEqualToString:a] && [boxText() isEqualToString:b], @"another one takes the place of the last");
    on(^{ [gChat.box insertText:@" and more"]; });
    NSString *c = tapReply(1);
    check([boxText() isEqualToString:[NSString stringWithFormat:@"%@ and more %@", b, c]], @"one I have changed stays, the new one goes behind it");
    setBox(@"Hey ");
    c = tapReply(1);
    check([boxText() isEqualToString:[@"Hey " stringByAppendingString:c]], @"no second space");
    on(^{ gChat.box.text = @"start end"; gChat.box.selectedRange = NSMakeRange(6, 0); });
    say([@"set: " stringByAppendingString:boxState()]);
    rest(0.6);
    say([@"a moment later: " stringByAppendingString:boxState()]);
    on(^{ run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    rest(0.6);
    say([@"under the sheet: " stringByAppendingString:boxState()]);
    on(^{ run(sheet(), @"_close"); });
    rest(0.8);
    say([@"the sheet closed again: " stringByAppendingString:boxState()]);
    on(^{ gChat.box.text = @"start end"; gChat.box.selectedRange = NSMakeRange(6, 0); });
    c = tapReply(1);
    say([@"after a reply: " stringByAppendingString:boxState()]);
    check([boxText() isEqualToString:[NSString stringWithFormat:@"start %@ end", c]], @"where the cursor was, with a space on either side");
    setBox(@"");
    on(^{ [gChat.box resignFirstResponder]; });
    rest(0.8);
    c = tapReply(1);
    check([boxText() isEqualToString:c], @"with the keyboard down before");
    check(until(4, ^BOOL{ return gChat.box.isFirstResponder && number(cls(@"WIApp"), @"keyboardTop") < UIScreen.mainScreen.bounds.size.height - 100; }), @"which comes up then");
    setBox(@"mine");
    gBoxRefuses = YES;
    c = tapReply(1);
    gBoxRefuses = NO;
    say(boxState());
    check([boxText() isEqualToString:@"mine"], @"a box that takes nothing is left as it was");
    check([[UIPasteboard generalPasteboard].string isEqualToString:c], @"and the reply is on the clipboard");
    shot(@"5-toast");
    setBox(@"");

    on(^{ [gNav popToRootViewControllerAnimated:NO]; });
    rest(0.6);
    c = tapReply(1);
    __block NSString *search = nil;
    on(^{ search = [gList.search.text copy]; });
    check(search.length == 0 && !gList.search.isFirstResponder && [[UIPasteboard generalPasteboard].string isEqualToString:c],
          @"on the list of chats: not into the search field, only on the clipboard");
    on(^{ [gNav pushViewController:gChat animated:NO]; [gChat toEnd]; });
    rest(0.6);
    on(^{ ((void (*)(id, SEL, BOOL))objc_msgSend)(cls(@"WIApp"), NSSelectorFromString(@"setTypesReplies:"), NO); });
    c = tapReply(1);
    check(boxText().length == 0 && [[UIPasteboard generalPasteboard].string isEqualToString:c], @"switched off: only on the clipboard");
    on(^{ ((void (*)(id, SEL, BOOL))objc_msgSend)(cls(@"WIApp"), NSSelectorFromString(@"setTypesReplies:"), YES); });
}

static void testScroll(void) {
    say(@"-- hold the bubble, scroll, tap");
    on(^{ [gChat.box resignFirstResponder]; [gChat toEnd]; });
    rest(1.0);
    on(^{ check(((id (*)(id, SEL))objc_msgSend)(cls(@"WIApp"), NSSelectorFromString(@"mainScroll")) == gChat.scroll, @"the chat's list is found"); });
    // Beside the capture a second judge gets the same pictures and nothing else, as in the tweak. Everything it saw goes
    // to scroll.json, to be looked at on the PC.
    NSMutableArray *seen = [NSMutableArray array];
    __block id alone = nil;
    __block NSInteger aloneKept = 1;
    __block NSTimer *watch = nil;
    __block NSData *lastMask = nil;
    NSData *(^probe)(void) = ^{ return ((NSData *(*)(id, SEL))objc_msgSend)(cls(@"WPCapture"), NSSelectorFromString(@"probeSignature")); };
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    on(^{
        alone = ((id (*)(id, SEL, id, double))objc_msgSend)([cls(@"WPScrollJudge") alloc], NSSelectorFromString(@"initWithFirst:now:"), probe(), CFAbsoluteTimeGetCurrent());
        run(bubble(), @"_startScrollCapture");
        watch = [NSTimer scheduledTimerWithTimeInterval:0.35 repeats:YES block:^(__unused NSTimer *t) {
            CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
            NSData *sig = probe(), *mask = ((NSData *(*)(id, SEL))objc_msgSend)(bubble(), NSSelectorFromString(@"_probeMask"));
            BOOL want = ((BOOL (*)(id, SEL, id, id, double))objc_msgSend)(alone, NSSelectorFromString(@"wantsFrame:mask:now:"), sig, mask, now);
            if (want) {
                ((void (*)(id, SEL, BOOL, NSInteger, double))objc_msgSend)(alone, NSSelectorFromString(@"settleKept:replacing:now:"), YES, NSNotFound, now);
                aloneKept++;
            }
            [seen addObject:@[ @(now - t0), @(gChat.scroll.contentOffset.y), @([[bubble() valueForKey:@"scrollFrames"] count]), @(want),
                               [sig base64EncodedStringWithOptions:0] ?: @"", [mask isEqual:lastMask] ? @"" : [mask base64EncodedStringWithOptions:0] ?: @"" ]];
            lastMask = mask;
        }];
    });
    rest(2.6);
    int const moves[] = { 330, 330, 250, 420, 365, 500 };
    int const count = (int)(sizeof(moves) / sizeof(moves[0]));
    for (int i = 0; i < count; i++) {
        int by = moves[i];
        on(^{ CGPoint o = gChat.scroll.contentOffset; [gChat.scroll setContentOffset:CGPointMake(0, MAX(0, o.y - by)) animated:YES]; });
        rest(1.8);
        __block NSUInteger have = 0;
        __block CGFloat y = 0;
        on(^{ have = [[bubble() valueForKey:@"scrollFrames"] count]; y = gChat.scroll.contentOffset.y; });
        say([NSString stringWithFormat:@"up by %d, now at %.0f: %lu screens; the pictures alone: %ld", by, y, (unsigned long)have, (long)aloneKept]);
    }
    on(^{ [watch invalidate]; });
    [[NSJSONSerialization dataWithJSONObject:seen options:0 error:NULL] writeToFile:docs(@"scroll.json") atomically:YES];
    __block NSUInteger kept = 0;
    on(^{ kept = [[bubble() valueForKey:@"scrollFrames"] count]; run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    __block NSUInteger frames = 0;
    on(^{ frames = [[sheet() valueForKey:@"frames"] count]; });
    say([NSString stringWithFormat:@"%lu screens kept, %lu on the sheet", (unsigned long)kept, (unsigned long)frames]);
    check(frames == (NSUInteger)count + 1, @"a screen for every resting place, and none twice");
    on(^{ run(sheet(), @"_close"); });
    rest(0.5);
}

// Vision's reading of some pictures, as the sheet does it.
static NSString *readFrames(NSArray<UIImage *> *frames, NSInteger *count) {
    __block NSString *said = nil;
    __block NSInteger n = 0;
    dispatch_semaphore_t read = dispatch_semaphore_create(0);
    on(^{
        void (^done)(NSString *, NSInteger) = ^(NSString *text, NSInteger c) { said = text; n = c; dispatch_semaphore_signal(read); };
        ((void (*)(id, SEL, id, id))objc_msgSend)(cls(@"WMOCR"), NSSelectorFromString(@"transcriptFromFrames:completion:"), frames, done);
    });
    dispatch_semaphore_wait(read, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_SEC)));
    if (count) *count = n;
    return said ?: @"";
}
static id messageBox(void) { __block id b; on(^{ b = call(cls(@"WIApp"), @"messageBox"); }); return b; }
static BOOL leftOut(UIImage *p) { return p && ((BOOL (*)(id, SEL, id))objc_msgSend)(cls(@"WIApp"), NSSelectorFromString(@"leftOutOf:"), @[ p ]); }

// How much of a picture has (nearly) this colour, in parts of a thousand; -1: no picture.
static NSInteger coloured(UIImage *img, int r, int g, int b) {
    if (!img.CGImage) return -1;
    size_t const w = 220, h = 478;
    NSMutableData *d = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(d.mutableBytes, w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!c) return -1;
    CGContextSetInterpolationQuality(c, kCGInterpolationNone);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), img.CGImage);
    CGContextRelease(c);
    const uint8_t *p = d.bytes;
    NSInteger n = 0;
    for (size_t i = 0; i < w * h; i++, p += 4) if (abs(p[0] - r) < 48 && abs(p[1] - g) < 48 && abs(p[2] - b) < 48) n++;
    return n * 1000 / (NSInteger)(w * h);
}

static NSString *sheetWords(void) {                          // every label on the sheet's page
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    on(^{
        UINavigationController *nav = [sheet() navigationController];
        UIView *page = nav.topViewController.view ?: [(UIViewController *)sheet() view];
        NSMutableArray<UIView *> *todo = page ? [NSMutableArray arrayWithObject:page] : nil;
        while (todo.count) {
            UIView *v = todo.lastObject;
            [todo removeLastObject];
            [todo addObjectsFromArray:v.subviews];
            NSString *t = [v isKindOfClass:[UILabel class]] ? ((UILabel *)v).text : nil;
            if (t.length) [words addObject:t];
        }
    });
    return [words componentsJoinedByString:@" | "];
}

#pragma mark - a part of the page

// A finger, as far as a view asks: where it is.
@interface LabTouch : UITouch
@property (nonatomic) CGPoint at;                            // on the screen
@end
@implementation LabTouch
- (CGPoint)locationInView:(UIView *)v { return v.window ? [v convertPoint:_at fromView:nil] : _at; }
@end

static UIWindow *pickWindow(void) {                          // the page that stands still for a frame, or nil
    for (UIWindow *w in gWindow.windowScene.windows)
        if (!w.hidden && [NSStringFromClass([w.rootViewController class]) isEqualToString:@"WIPickVC"]) return w;
    return nil;
}
static UIView *pickView(void) { return pickWindow().rootViewController.view.subviews.lastObject; }
static UIButton *buttonIn(UIView *page, NSString *words) {   // by what is written on it, or what it is called
    NSMutableArray<UIView *> *todo = page ? [NSMutableArray arrayWithObject:page] : nil;
    while (todo.count) {
        UIView *v = todo.firstObject;
        [todo removeObjectAtIndex:0];
        UIButton *b = [v isKindOfClass:[UIButton class]] && !v.hidden ? (UIButton *)v : nil;
        if (b && ([b.currentTitle containsString:words] || [b.accessibilityLabel isEqualToString:words])) return b;
        [todo addObjectsFromArray:v.subviews];
    }
    return nil;
}
static BOOL press(NSString *words) {                         // a button of the sheet
    __block BOOL there = NO;
    on(^{
        UIButton *b = buttonIn([(UIViewController *)sheet() view], words);
        there = b != nil;
        [b sendActionsForControlEvents:UIControlEventTouchUpInside];
    });
    return there;
}
static void drag(CGPoint a, CGPoint b, NSString *picture) {
    __block LabTouch *t;
    __block NSSet *one;
    on(^{ t = [LabTouch new]; t.at = a; one = [NSSet setWithObject:t]; [pickView() touchesBegan:one withEvent:nil]; });
    for (int i = 1; i <= 8; i++) {
        on(^{ t.at = CGPointMake(a.x + (b.x - a.x) * i / 8, a.y + (b.y - a.y) * i / 8); [pickView() touchesMoved:one withEvent:nil]; });
        rest(0.03);
    }
    if (picture) shot(picture);
    on(^{ [pickView() touchesEnded:one withEvent:nil]; });
}
// The whole way: the button on the sheet, the page, the frame, and the sheet again.
static BOOL framed(CGRect r, NSString *picture) {
    if (!press(@"Select a part") || !until(8, ^BOOL{ return pickWindow() != nil; })) return NO;
    rest(0.4);
    drag(r.origin, CGPointMake(CGRectGetMaxX(r), CGRectGetMaxY(r)), picture);
    BOOL done = until(3, ^BOOL{ return pickWindow() == nil && sheet() != nil; });
    rest(0.4);
    return done;
}
static CGRect bubbleOf(UIView *list, NSString *words) {      // where a message, or an answer on a profile, stands on the screen
    __block CGRect r = CGRectNull;
    on(^{
        for (UIView *b in list.subviews) for (UIView *t in b.subviews)
            if ([t isKindOfClass:[UILabel class]] && [((UILabel *)t).text isEqualToString:words]) r = [b convertRect:b.bounds toView:nil];
    });
    return r;
}
static NSArray<UIImage *> *sheetFrames(void) { __block NSArray *f; on(^{ f = [[sheet() valueForKey:@"frames"] copy]; }); return f; }
static NSInteger partsOn(void) {
    __block NSInteger n = 0;
    on(^{ n = (NSInteger)((NSUInteger (*)(id, SEL, id))objc_msgSend)(cls(@"WIPick"), NSSelectorFromString(@"partsIn:"), [sheet() valueForKey:@"frames"]); });
    return n;
}
static NSString *askedFor(NSInteger mode) {                  // what the made-up server is asked in this vibe
    __block NSUInteger had = 0;
    NSInteger calls = gWriteCalls;
    on(^{ had = [[sheet() valueForKey:@"allReplies"] count]; [sheet() setValue:@(mode) forKey:@"mode"]; run(sheet(), @"_generate"); });
    BOOL came = until(240, ^BOOL{ return [[sheet() valueForKey:@"allReplies"] count] == had + 5; });     // (the first reading can take minutes)
    return came && gWriteCalls == calls + 1 ? gLastAsked : @"";
}
static NSString *between(NSString *all, NSString *a, NSString *b) {
    NSRange from = [all rangeOfString:a];
    if (from.location == NSNotFound) return @"";
    NSString *rest = [all substringFromIndex:NSMaxRange(from)];
    NSRange to = [rest rangeOfString:b];
    return to.location == NSNotFound ? rest : [rest substringToIndex:to.location];
}

// How far two pictures are apart, each drawn small: the mean difference of a colour, 0 to 255. 255: one is missing.
static CGFloat apart(UIImage *a, UIImage *b) {
    enum { w = 96, h = 24 };
    static uint8_t px[2][w * h * 4];
    UIImage *both[2] = { a, b };
    for (int i = 0; i < 2; i++) {
        if (!both[i].CGImage) return 255;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(px[i], w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
        CGColorSpaceRelease(space);
        if (!c) return 255;
        CGContextSetInterpolationQuality(c, kCGInterpolationMedium);
        CGContextDrawImage(c, CGRectMake(0, 0, w, h), both[i].CGImage);
        CGContextRelease(c);
    }
    double sum = 0;
    for (int i = 0; i < w * h * 4; i++) if (i % 4 != 3) sum += abs(px[0][i] - px[1][i]);
    return (CGFloat)(sum / (w * h * 3));
}

static void testPart(void) {
    say(@"-- a part of the page, framed with a finger");
    NSString *const hers = @"The cheese will be gone by eleven", *const mine = @"Ten is early for a Sunday", *const last = @"What should we cook afterwards";
    setBox(@"");
    on(^{ [gChat.box resignFirstResponder]; [gChat toEnd]; });
    rest(0.8);
    on(^{ run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    rest(0.6);
    CGSize const all = UIScreen.mainScreen.bounds.size;
    CGFloat const k = UIScreen.mainScreen.scale;

    check(press(@"Select a part"), @"the sheet has the button for it");
    check(until(8, ^BOOL{ return pickWindow() != nil; }), @"the page comes up over the sheet, standing still");
    rest(0.5);
    shot(@"p1-page");
    __block BOOL over = NO, key = YES, draws = NO, leaves = NO;
    on(^{
        UIWindow *w = pickWindow();
        over = [w isKindOfClass:cls(@"WIWindow")] && w.windowLevel > [(UIViewController *)sheet() view].window.windowLevel;
        key = w.isKeyWindow;
        draws = [w hitTest:CGPointMake(all.width / 2, all.height / 2) withEvent:nil] == pickView();
        UIButton *x = buttonIn(w, @"Cancel");
        CGRect r = [x convertRect:x.bounds toView:nil];
        leaves = x && [w hitTest:CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)) withEvent:nil] == x;
    });
    check(over && !key, @"over it, and the sheet's window stays the key one");
    check(draws && leaves, @"a finger draws on it anywhere but on Cancel");
    drag(CGPointMake(200, 400), CGPointMake(212, 406), nil);
    __block NSString *hint = nil;
    on(^{ for (UIView *v in pickView().subviews) if ([v isKindOfClass:[UILabel class]] && v.alpha > 0.5) hint = ((UILabel *)v).text; });
    check(until(1, ^BOOL{ return pickWindow() != nil; }) && [hint containsString:@"Too small"], @"a slip of the finger picks nothing, and it says so");
    on(^{ [buttonIn(pickWindow(), @"Cancel") sendActionsForControlEvents:UIControlEventTouchUpInside]; });
    check(until(2, ^BOOL{ return pickWindow() == nil; }) && sheetFrames().count == 1 && partsOn() == 0, @"Cancel leaves the sheet as it was");

    // The cursor in the sheet's own field: its keyboard pushes the page behind up. What stands still has to be the page at rest.
    __block CGFloat bar = 0, rests = 0;
    __block UIImage *still, *now;
    on(^{ [(UIView *)[sheet() valueForKey:@"contextBox"] becomeFirstResponder]; });
    BOOL typing = until(8, ^BOOL{ return number(cls(@"WIApp"), @"keyboardTop") < all.height - 100; });
    rest(0.8);
    on(^{ bar = CGRectGetMaxY([gChat.bar convertRect:gChat.bar.bounds toView:nil]); });
    check(typing && press(@"Select a part") && until(8, ^BOOL{ return pickWindow() != nil; }), @"it comes up from the sheet's keyboard as well");
    rest(0.8);
    on(^{
        for (UIView *v in pickView().subviews) if ([v isKindOfClass:[UIImageView class]]) still = ((UIImageView *)v).image;
        now = ((UIImage *(*)(id, SEL, CGFloat))objc_msgSend)(cls(@"WIApp"), NSSelectorFromString(@"pictureOfLongEdge:"), 100000);
        rests = CGRectGetMaxY([gChat.bar convertRect:gChat.bar.bounds toView:nil]);
    });
    say([NSString stringWithFormat:@"the chat's bar ended at %.0f while I typed and ends at %.0f now; the two pictures are apart by %.2f of 255", bar, rests, apart(still, now)]);
    check(apart(still, now) < 1, @"and shows the page at rest, not pushed up");
    on(^{ [buttonIn(pickWindow(), @"Cancel") sendActionsForControlEvents:UIControlEventTouchUpInside]; });
    check(until(2, ^BOOL{ return pickWindow() == nil; }) && sheet() != nil, @"and the sheet is there again");

    // one message of theirs that is not the last one
    CGRect f = CGRectInset(bubbleOf(gChat.scroll, hers), -6, -4);
    check(framed(f, @"p2-frame"), @"a frame round one message, and the sheet is back");
    UIImage *part = sheetFrames().firstObject;
    CGFloat w = CGImageGetWidth(part.CGImage), h = CGImageGetHeight(part.CGImage);
    say([NSString stringWithFormat:@"%.0f x %.0f points framed, a picture of %.0f x %.0f pixels", f.size.width, f.size.height, w, h]);
    check(sheetFrames().count == 1 && partsOn() == 1 && fabs(w - f.size.width * k) <= 2 && fabs(h - f.size.height * k) <= 2,
          @"it stands for the whole page now, as sharp as the screen");
    if (part) savePicture(part, @"part.png");
    __block UIImage *page;
    on(^{ page = ((UIImage *(*)(id, SEL, CGFloat))objc_msgSend)(cls(@"WIApp"), NSSelectorFromString(@"pictureOfLongEdge:"), 100000); });
    CGFloat off = apart(part, cut(page, f)), other = apart(part, cut(page, CGRectOffset(f, 0, 58)));
    say([NSString stringWithFormat:@"apart from that place on the page by %.2f of 255, from the place below it by %.2f", off, other]);
    check(off < 2 && other > 4, @"the piece is what stood in the frame");
    check([sheetWords() containsString:@"1 part picked. The replies are about it alone."], @"the sheet says so");
    shot(@"p3-sheet");
    NSString *asked = askedFor(WMReplyModeJustMe);
    say([@"read from it: " stringByAppendingString:[between(asked, @"these labels mean nothing):\n", @"\n\n") stringByReplacingOccurrencesOfString:@"\n" withString:@" / "]]);
    check(gLastPictures == 1 && [asked containsString:@"THE PART I PICKED: the picture is not a whole screen"], @"one picture goes to the model, and it is told what it is");
    check([between(asked, @"these labels mean nothing):\n", @"\n\n") isEqualToString:[@"THEM: " stringByAppendingString:hers]],
          @"with that message, as theirs, and with nothing else of the page");
    check(![asked containsString:last] && ![asked containsString:@"Fine, ten it is"], @"(nowhere in the request)");
    check([asked containsString:@"It was cut out of a chat"] && ![asked containsString:@"find the lowest bubble"], @"it hears that this is a chat, and is not sent looking for sides in the piece");
    shot(@"p4-replies");

    // the same vibe again while the last answer is still on its way, but of another part: not taken for a second tap
    gAnswerAfter = 6;
    __block NSUInteger had = 0;
    NSInteger calls = gWriteCalls;
    on(^{ had = [[sheet() valueForKey:@"allReplies"] count]; run(sheet(), @"_generate"); run(sheet(), @"_generate"); });
    until(60, ^BOOL{ return gWriteCalls == calls + 1; });
    BOOL other2 = framed(CGRectInset(bubbleOf(gChat.scroll, last), -6, -4), nil);
    on(^{ run(sheet(), @"_generate"); });
    until(60, ^BOOL{ return [[sheet() valueForKey:@"allReplies"] count] == had + 10; });
    gAnswerAfter = 0.3;
    check(other2 && gWriteCalls == calls + 2 && [gLastAsked containsString:last], @"asked twice at once it is written once; asked of one part more it is a new question");
    on(^{
        UIButton *second = [UIButton new];                                   // the ✕ of the lower one
        second.tag = 1;
        run1(sheet(), @"_dropPart:", second);
    });
    check(sheetFrames().count == 1 && sheetFrames().firstObject == part, @"the lower one is taken off, the upper one stays");

    // a second one, of mine, that stands above it
    check(framed(CGRectInset(bubbleOf(gChat.scroll, mine), -6, -4), nil) && sheetFrames().count == 2 && partsOn() == 2, @"a second part goes beside the first");
    asked = askedFor(WMReplyModeJustMe);
    say([@"read from both: " stringByAppendingString:[between(asked, @"these labels mean nothing):\n", @"\n\n") stringByReplacingOccurrencesOfString:@"\n" withString:@" / "]]);
    check(gLastPictures == 2 && [between(asked, @"these labels mean nothing):\n", @"\n\n") isEqualToString:[NSString stringWithFormat:@"ME: %@\nTHEM: %@", mine, hers]],
          @"both in the order they have on the page, mine as mine");
    shot(@"p5-two");
    check(press(@"Take this part off") && sheetFrames().count == 1 && partsOn() == 1, @"one is taken off again");
    check(press(@"Take this part off") && sheetFrames().count == 1 && partsOn() == 0 && [sheetWords() containsString:@"1 screen captured"], @"and with the last one the whole page is back");
    asked = askedFor(WMReplyModeJustMe);
    check(gLastPictures == 1 && ![asked containsString:@"THE PART I PICKED"] && [asked containsString:[@"THEM: " stringByAppendingString:last]], @"asked for as a whole page again");

    // beside whole screens
    on(^{ run1(sheet(), @"appendImage:", call(cls(@"WPCapture"), @"captureNow")); });
    check(framed(CGRectInset(bubbleOf(gChat.scroll, hers), -6, -4), nil) && sheetFrames().count == 3 && partsOn() == 1, @"with two screens on the sheet a part is added to them");
    check([sheetWords() containsString:@"with 2 screens as background"], @"the sheet says what they are for");
    asked = askedFor(WMReplyModeJustMe);
    check(gLastPictures == 3 && [asked containsString:@"the last picture is not a whole screen"]
          && [between(asked, @"these labels mean nothing):\n", @"\n\n") isEqualToString:[@"THEM: " stringByAppendingString:hers]], @"the part is what is answered");
    check([between(asked, @"WHAT ELSE IS ON MY SCREENS", @"\n\n") containsString:last], @"and the rest goes along as background");
    check([between(asked, @"WHERE THE CHAT STANDS", @"LENGTH:") containsString:hers] && ![between(asked, @"WHERE THE CHAT STANDS", @"LENGTH:") containsString:last], @"what stands open is told from the part");

    // the app goes while the page is up
    check(press(@"Select a part") && until(8, ^BOOL{ return pickWindow() != nil; }), @"the page is up once more");
    on(^{ run(cls(@"WPSheet"), @"leftTheApp"); });
    check(until(2, ^BOOL{ return pickWindow() == nil && sheet() == nil; }), @"the app goes to the background: the page and the sheet are gone at once");
    rest(0.4);
    check(until(3, ^BOOL{ return !bubbleWindow().hidden && gWindow.isKeyWindow; }), @"afterwards the app is as it was, with the bubble");
}

static void testDating(void) {
    until(8, ^BOOL{ return bubbleWindow() && !bubbleWindow().hidden; });
    say(@"-- a dating app: a profile, held and scrolled");
    __block LabProfileVC *page;
    on(^{
        run1(cls(@"WMApps"), @"setTestFrontApp:", @"com.adarsh.hinge.lab");       // the library asks the app's ID what kind it is
        page = [LabProfileVC new];
        [gNav popToRootViewControllerAnimated:NO];
        [gNav pushViewController:page animated:NO];
    });
    rest(1.0);
    on(^{ check(((id (*)(id, SEL))objc_msgSend)(cls(@"WIApp"), NSSelectorFromString(@"mainScroll")) == page.scroll, @"the page that scrolls is found"); });
    check(messageBox() == nil, @"and no message box");
    __block NSString *hint = nil;
    on(^{
        run(bubble(), @"_startScrollCapture");
        UIWindow *toast = [bubble() valueForKey:@"toastWindow"];
        for (UIView *v in toast.rootViewController.view.subviews) if ([v isKindOfClass:[UILabel class]]) hint = ((UILabel *)v).text;
    });
    check([hint containsString:@"profile"], [@"the hint: " stringByAppendingString:hint ?: @"none"]);
    rest(2.6);
    int const by[] = { 560, 610, 540, 300, 900, 900 };       // the last one goes nowhere: the page is at its end
    int const count = (int)(sizeof(by) / sizeof(by[0]));
    __block NSUInteger places = 1;
    __block CGFloat was = 0;
    for (int i = 0; i < count; i++) {
        int down = by[i];
        on(^{
            was = page.scroll.contentOffset.y;
            CGFloat most = page.scroll.contentSize.height + page.scroll.adjustedContentInset.bottom - page.scroll.bounds.size.height;
            [page.scroll setContentOffset:CGPointMake(0, MIN(most, page.scroll.contentOffset.y + down)) animated:YES];
        });
        rest(1.8);
        on(^{
            CGFloat y = page.scroll.contentOffset.y;
            if (fabs(y - was) > 100) places++;
            say([NSString stringWithFormat:@"down by %d: from %.0f to %.0f, %lu screens", down, was, y,
                 (unsigned long)[[bubble() valueForKey:@"scrollFrames"] count]]);
        });
    }
    on(^{ run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    __block NSUInteger frames = 0;
    on(^{ frames = [[sheet() valueForKey:@"frames"] count]; });
    check(places == (NSUInteger)count && frames == places,
          [NSString stringWithFormat:@"a screen for every resting place, and none twice: %lu for %lu", (unsigned long)frames, (unsigned long)places]);
    on(^{ [sheet() setValue:@(WMReplyModeMatchMe) forKey:@"mode"]; run(sheet(), @"_generate"); });
    check(until(300, ^BOOL{ return [[sheet() valueForKey:@"allReplies"] count] == 5; }), @"replies to the whole profile");   // (the first reading can take minutes)
    check(gLastPictures == (NSInteger)frames, [NSString stringWithFormat:@"asked for with all of them: %ld pictures", (long)gLastPictures]);
    check([gLastAsked containsString:@"dating app"] && [gLastAsked containsString:@"Warm bread and a window seat"]
          && [gLastAsked containsString:@"Learn to sail badly"], @"as a dating app, with her first answer and her last");
    shot(@"1-profile");
    __block NSString *reply = nil;
    on(^{ reply = [[[sheet() valueForKey:@"shownReplies"] firstObject] copy]; tapCard(1); });
    until(3, ^BOOL{ return sheet() == nil; });
    rest(0.8);
    check(reply.length && [[UIPasteboard generalPasteboard].string isEqualToString:reply], @"no box on this page: a tapped reply is on the clipboard");

    say(@"-- one answer of the profile, framed");
    on(^{ [page.scroll setContentOffset:CGPointMake(0, -page.scroll.adjustedContentInset.top) animated:NO]; });
    rest(0.8);
    on(^{ run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    rest(0.6);
    check(framed(bubbleOf(page.scroll, @"Warm bread and a window seat"), @"p6-answer") && partsOn() == 1, @"it is picked");
    NSString *one = askedFor(WMReplyModeIcebreaker);
    say([@"read from it: " stringByAppendingString:[between(one, @"top to bottom):\n", @"\n\n") stringByReplacingOccurrencesOfString:@"\n" withString:@" / "]]);
    check([one containsString:@"Warm bread and a window seat"] && [one containsString:@"My simple pleasures"] && ![one containsString:@"Old maps"], @"the question and her answer, and nothing else she wrote");
    check(gLastPictures == 1 && [one containsString:@"more likely from a profile"], @"taken for a piece of a profile");
    shot(@"p7-answer-sheet");
    on(^{ run(sheet(), @"_close"); });
    rest(0.4);

    say(@"-- a like with a line for a comment");
    __block LabLikeVC *like;
    on(^{ like = [LabLikeVC new]; [gNav presentViewController:like animated:NO completion:nil]; });
    rest(1.0);
    check(messageBox() == nil, @"a field nobody types in is not taken");
    on(^{ [like.comment becomeFirstResponder]; });
    until(8, ^BOOL{ return number(cls(@"WIApp"), @"keyboardTop") < UIScreen.mainScreen.bounds.size.height - 100; });
    rest(0.8);
    check(messageBox() == like.comment, @"the comment's line is the box while the cursor is in it");
    NSInteger changes = like.changes;
    NSString *a = tapReply(1);
    __block NSString *there = nil;
    on(^{ there = [like.comment.text copy]; });
    say([NSString stringWithFormat:@"line: \"%@\", %ld changes seen by the app", there, (long)(like.changes - changes)]);
    check(a.length && [there isEqualToString:a], @"a tapped reply goes into it");
    check(like.changes > changes, @"and the app is told that something was typed");
    check(like.sent == 0, @"nothing was sent");
    on(^{ check(like.comment.isFirstResponder, @"the cursor is still in it"); });
    shot(@"2-comment");
    NSString *b = tapReply(2);
    on(^{ there = [like.comment.text copy]; });
    check(b.length && [there isEqualToString:b], @"another one takes its place");
    on(^{ [like.phone becomeFirstResponder]; });
    rest(0.6);
    check(messageBox() == nil, @"never a phone number's field");
    on(^{ [like.secret becomeFirstResponder]; });
    rest(0.6);
    check(messageBox() == nil, @"never a password's");
    on(^{ [like.secret resignFirstResponder]; [like dismissViewControllerAnimated:NO completion:nil]; });
    rest(0.8);

    say(@"-- its chat: a white page, their bubbles indented, a box with a plain name");
    __block LabChatVC *white;
    on(^{
        gWhite = YES;
        white = [LabChatVC new];
        [gNav popToRootViewControllerAnimated:NO];
        [gNav pushViewController:white animated:NO];
    });
    rest(0.8);
    on(^{ [white toEnd]; white.box.text = @"zebra draft words"; [white.box becomeFirstResponder]; });
    until(8, ^BOOL{ return number(cls(@"WIApp"), @"keyboardTop") < UIScreen.mainScreen.bounds.size.height - 100; });
    rest(1.0);
    on(^{ [white toEnd]; });
    rest(0.4);
    check(messageBox() == white.box, @"its box is found");
    __block UIImage *pic;
    on(^{ pic = call(cls(@"WPCapture"), @"captureNow"); });
    if (pic) savePicture(pic, @"white.png");
    NSInteger n = 0;
    NSString *said = readFrames(pic ? @[ pic ] : @[], &n);
    say([NSString stringWithFormat:@"read from it (%ld messages):\n%@", (long)n, said]);
    check([said containsString:@"THEM: What should we cook afterwards"] && [said containsString:@"THEM: The cheese will be gone by eleven"], @"theirs as theirs");
    check([said containsString:@"ME: Fine, ten it is"], @"mine as mine");
    check(![said.lowercaseString containsString:@"zebra"] && ![said containsString:@"Sent"], @"no draft in it and no delivery label");
    a = tapReply(1);
    on(^{ there = [white.box.text copy]; });
    check([there isEqualToString:[@"zebra draft words " stringByAppendingString:a]], @"a reply goes behind the draft");
    shot(@"3-white-chat");

    check(pic && !leftOut(pic), @"nothing of an ordinary page is left out");

    say(@"-- a page with a photo that is closed to screenshots");
    __block UIImage *held, *raw;
    __block UIViewController *shut;
    __block UIView *canvas;
    __block uint32_t mask = 0;
    on(^{
        [white.box resignFirstResponder];
        shut = [UIViewController new];
        shut.view.backgroundColor = UIColor.whiteColor;
        CGFloat W = shut.view.bounds.size.width;
        // What lies on a password field's canvas is in no screenshot: apps put other people's photos there. This canvas is
        // taller than the list it scrolls in. A green square above the list and a blue one below it are open.
        UIScrollView *list = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 230, W, 320)];
        UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, W, 800)];
        f.secureTextEntry = YES;
        canvas = f.subviews.firstObject;
        if (canvas) {
            [canvas removeFromSuperview];
            canvas.frame = CGRectMake(0, -200, W, 800);
            [list addSubview:canvas];
        }
        UIView *photo = [[UIView alloc] initWithFrame:CGRectMake(20, 200, W - 40, 420)];
        photo.backgroundColor = [UIColor colorWithRed:1 green:0 blue:1 alpha:1];
        [canvas ?: list addSubview:photo];
        [shut.view addSubview:list];
        for (int i = 0; i < 2; i++) {
            UIView *open = [[UIView alloc] initWithFrame:CGRectMake(40, i ? 580 : 140, 70, 70)];
            open.backgroundColor = i ? [UIColor colorWithRed:0 green:0 blue:1 alpha:1] : [UIColor colorWithRed:0 green:0.8 blue:0 alpha:1];
            [shut.view addSubview:open];
        }
        objc_setAssociatedObject(shut, "field", f, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [gNav pushViewController:shut animated:NO];
    });
    rest(0.8);
    shot(@"4-closed");
    on(^{
        SEL s = NSSelectorFromString(@"disableUpdateMask");
        if ([canvas.layer respondsToSelector:s]) mask = ((uint32_t (*)(id, SEL))objc_msgSend)(canvas.layer, s);
        held = call(cls(@"WPCapture"), @"captureNow");
        UIWindow *w = shut.view.window;
        raw = [[[UIGraphicsImageRenderer alloc] initWithSize:w.bounds.size] imageWithActions:^(__unused UIGraphicsImageRendererContext *c) {
            [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:NO];
        }];
    });
    if (held) savePicture(held, @"forbids.png");
    NSInteger drawn = coloured(raw, 255, 0, 255), there2 = coloured(held, 255, 0, 255);
    say([NSString stringWithFormat:@"%@, closed to pictures of the kinds %#x; drawn for the app itself it is %@ (%ld in a thousand)",
         canvas ? NSStringFromClass([canvas class]) : @"no canvas", mask,
         drawn > 0 ? @"there" : @"blank", (long)drawn]);
    check(mask != 0, @"iOS keeps it out of screenshots");
    check(held && there2 == 0, @"nothing of it is in Wingman's picture");
    check(coloured(held, 0, 204, 0) > 4 && coloured(held, 0, 0, 255) > 4, @"what is above and below it is");
    check(leftOut(held), @"and the picture is marked");
    on(^{ run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    rest(0.6);
    NSString *words = sheetWords();
    check([words containsString:@"without what"] && [words containsString:@"keeps out of pictures"], @"the sheet says what is missing");
    shot(@"5-closed-sheet");
    check(![gLastAsked containsString:@"crossed-out eye"], @"no request so far spoke of closed places");
    __block NSInteger still = -1, eyes = -1;
    press(@"Select a part");
    until(8, ^BOOL{ return pickWindow() != nil; });
    rest(0.4);
    on(^{
        for (UIView *v in pickView().subviews)
            if ([v isKindOfClass:[UIImageView class]]) { still = coloured(((UIImageView *)v).image, 255, 0, 255); eyes = coloured(((UIImageView *)v).image, 115, 115, 115); }
    });
    check(still == 0 && eyes > 200, @"on the page to draw a frame on it is grey as well");
    drag(CGPointMake(30, 120), CGPointMake(300, 400), @"p8-closed");       // the green square and a good piece of the photo
    until(3, ^BOOL{ return pickWindow() == nil; });
    rest(0.4);
    UIImage *piece = sheetFrames().firstObject;
    if (piece) savePicture(piece, @"closedpart.png");
    check(partsOn() == 1 && leftOut(piece) && coloured(piece, 255, 0, 255) == 0 && coloured(piece, 115, 115, 115) > 200 && coloured(piece, 0, 204, 0) > 4,
          @"a frame drawn over it gets the grey, and the part is marked");
    check(framed(CGRectMake(30, 130, 100, 90), nil) && partsOn() == 2 && leftOut(sheetFrames().firstObject) && !leftOut(sheetFrames().lastObject),
          @"a part beside it is not");
    shot(@"p9-closed-parts");
    press(@"Take this part off");
    press(@"Take this part off");
    check(partsOn() == 0 && leftOut(sheetFrames().firstObject), @"the whole page is back, still marked");
    on(^{ run(sheet(), @"_generate"); });
    until(60, ^BOOL{ return [[sheet() valueForKey:@"allReplies"] count] == 5; });
    check([gLastAsked containsString:@"crossed-out eye"], @"this one tells the model what the grey is");
    check(![gLastAsked containsString:@"Not shown"], @"and nothing of it was read as a message");
    on(^{ run(sheet(), @"_close"); });
    rest(0.4);
    on(^{ run1(cls(@"WMApps"), @"setTestFrontApp:", nil); });
}

static void testModels(int rounds) {
    say(@"-- the model list, page by page (where WhatsApp went down in October)");
    __block NSInteger good = 0, bad = 0, back = 0;
    NSInteger calls = gListCalls;
    for (int i = 0; i < rounds; i++) {
        on(^{
            void (^done)(NSArray *, NSError *) = ^(NSArray *list, NSError *err) { back++; if (!err && list.count == 9) good++; else bad++; };
            ((void (*)(id, SEL, NSInteger, id, BOOL, id))objc_msgSend)(cls(@"WMModels"), NSSelectorFromString(@"fetchForProvider:key:force:completion:"),
                                                                       0, i % 2 ? @"lab-key-other" : nil, YES, done);
        });
        if (i % 3 == 0) rest(0.05);
    }
    BOOL all = until(60, ^BOOL{ return back == rounds; });
    say([NSString stringWithFormat:@"%d lists asked for, %ld came whole, %ld did not, %ld requests", rounds, (long)good, (long)bad, (long)(gListCalls - calls)]);
    check(all && good == rounds, @"every list came, with the nine models that can be called");
    check(gListCalls - calls == rounds * 3, @"three pages each");
    gListPages = 40;
    __block NSUInteger most = 0;
    __block BOOL came = NO;
    on(^{
        void (^done)(NSArray *, NSError *) = ^(NSArray *list, __unused NSError *err) { most = list.count; came = YES; };
        ((void (*)(id, SEL, NSInteger, id, BOOL, id))objc_msgSend)(cls(@"WMModels"), NSSelectorFromString(@"fetchForProvider:key:force:completion:"), 0, nil, YES, done);
    });
    until(20, ^BOOL{ return came; });
    check(most == 15, @"never more than five pages");
    gListPages = 3;
}

static void testPages(void) {
    say(@"-- Settings and the look");
    on(^{ run(cls(@"WPSheet"), @"selfTestOpen"); });
    rest(0.8);
    on(^{ run(sheet(), @"_settings"); });
    rest(1.2);
    NSString *all = sheetWords();
    check([all containsString:@"puts it into the message box"] && [all containsString:@"shared with the Wingman app"], @"the switch and where the settings are kept");
    check(![all containsString:@"icon theme"] && ![all containsString:@"Choose apps"] && ![all containsString:@"scroll it for me"], @"nothing that only a jailbreak has");
    shot(@"6-settings");
    on(^{
        UINavigationController *nav = [sheet() navigationController];
        for (UIView *v in nav.topViewController.view.subviews)
            if ([v isKindOfClass:[UIScrollView class]]) {
                UIScrollView *s = (UIScrollView *)v;
                [s setContentOffset:CGPointMake(0, MAX(0, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.size.height)) animated:NO];
            }
    });
    shot(@"7-settings-end");
    on(^{ sheetDo(@"back"); });
    rest(1.0);
    on(^{ sheetDo(@"look"); });
    rest(1.0);
    shot(@"8-look");
    on(^{ sheetDo(@"back"); });
    rest(1.0);
    on(^{ sheetDo(@"close"); });
    rest(0.5);
}

static void testTurned(void) {
    say(@"-- the phone on its side");
    on(^{
        UIWindowSceneGeometryPreferencesIOS *side = [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscapeRight];
        [gWindow.windowScene requestGeometryUpdateWithPreferences:side errorHandler:^(NSError *e) { say([@"note: " stringByAppendingString:e.localizedDescription]); }];
    });
    BOOL turned = until(5, ^BOOL{ return UIInterfaceOrientationIsLandscape(gWindow.windowScene.interfaceOrientation); });
    if (turned) check(until(3, ^BOOL{ return bubbleWindow().hidden; }), @"no bubble then");
    else say(@"note: it did not turn in this Simulator: not tried");
    on(^{
        UIWindowSceneGeometryPreferencesIOS *up = [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskPortrait];
        [gWindow.windowScene requestGeometryUpdateWithPreferences:up errorHandler:^(__unused NSError *e) {}];
    });
    check(until(6, ^BOOL{ return !bubbleWindow().hidden && UIInterfaceOrientationIsPortrait(gWindow.windowScene.interfaceOrientation); }), @"upright again it is back");
    rest(0.6);
    on(^{
        CGRect f = bubbleWindow().frame, all = UIScreen.mainScreen.bounds;
        check(CGRectContainsRect(all, f), [@"and on the screen: " stringByAppendingString:NSStringFromCGRect(f)]);
    });
}

static void testLeaving(void) {
    say(@"-- another app in front while replies are on their way");
    on(^{ [gChat toEnd]; run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    rest(0.5);
    gAnswerWhenAway = YES;
    gAway = NO;
    gAnswerAfter = 3;
    NSInteger calls = gWriteCalls;
    on(^{ run(sheet(), @"_generate"); });
    until(20, ^BOOL{ return gWriteCalls > calls; });
    __block BOOL inBack = NO, cameThere = NO;
    __block NSTimer *watch;
    on(^{
        watch = [NSTimer timerWithTimeInterval:0.2 repeats:YES block:^(__unused NSTimer *t) {
            BOOL back = UIApplication.sharedApplication.applicationState == UIApplicationStateBackground;
            if (back) inBack = YES;
            if (back && !cameThere && !yes(cls(@"WPSheet"), @"writing")) {
                cameThere = YES;
                [@"" writeToFile:docs(@"back-now") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            }
        }];
        [NSRunLoop.mainRunLoop addTimer:watch forMode:NSRunLoopCommonModes];
    });
    ask(@"away");                                            // the app comes back by itself: once it has seen them, or after 45 seconds
    until(20, ^BOOL{ return UIApplication.sharedApplication.applicationState == UIApplicationStateActive; });
    on(^{ [watch invalidate]; });
    gAnswerWhenAway = NO;
    gAnswerAfter = 0.3;
    rest(1.0);
    check(inBack, @"the app was in the background");
    check(!gSheetInSwitcher, @"the sheet was gone before iOS took its picture for the app switcher");
    check(cameThere, @"the replies arrived there");
    on(^{ run(bubble(), @"_tap"); });
    until(3, ^BOOL{ return sheet() != nil; });
    rest(0.6);
    __block NSString *offered = nil;
    on(^{ UIButton *b = [sheet() valueForKey:@"lastChip"]; offered = b.hidden ? nil : b.currentTitle; });
    check([offered containsString:@"Last replies"], [@"the next sheet offers them: " stringByAppendingString:offered ?: @"nothing"]);
    shot(@"9-last-offered");
    on(^{ run(sheet(), @"_showLast"); });
    rest(0.8);
    on(^{ check([[sheet() valueForKey:@"allReplies"] count] == 5, @"and brings all five back"); });
    on(^{ run(sheet(), @"_close"); });
    rest(0.4);
    check(until(3, ^BOOL{ return !bubbleWindow().hidden && gWindow.isKeyWindow; }), @"afterwards the app is as it was, with the bubble");
}

static void labTest(NSString *which) {
    @autoreleasepool {
        say([NSString stringWithFormat:@"ChatLab on iOS %@, %@", UIDevice.currentDevice.systemVersion, which]);
        if ([which isEqualToString:@"die"]) {
            until(8, ^BOOL{ return [[NSUserDefaults standardUserDefaults] integerForKey:@"com.adarsh.wingman.starts"] > 0; });
            rest(1.5);
            say(@"LAB DONE: goes down now");
            [[NSUserDefaults standardUserDefaults] synchronize];
            rest(0.5);
            abort();
        }
        if ([which isEqualToString:@"guard"]) {
            rest(5);
            on(^{ say(bubbleWindow() && !bubbleWindow().hidden ? @"bubble: there" : @"bubble: none"); });
            say(@"LAB DONE: looked");
            return;
        }
        rest(1.5);
        if ([which isEqualToString:@"part"]) {
            until(8, ^BOOL{ return bubbleWindow() && !bubbleWindow().hidden; });
            testPart();
        } else if ([which isEqualToString:@"models"]) {
            until(8, ^BOOL{ return bubbleWindow() != nil; });
            testModels(60);
            testCapture();
            testReplies();
            testPart();
        } else if ([which isEqualToString:@"dating"]) {
            testDating();
        } else {
            testStart();
            testKeychain();
            testKeyboard();
            testCapture();
            testReplies();
            testBox();
            testScroll();
            testModels(24);
            testPages();
            testTurned();
            testLeaving();
        }
        check(gOtherCalls == 0 && gBadHeaders == 0, @"no request but those two kinds, all with the made-up key");
        say([NSString stringWithFormat:@"LAB DONE: %ld checks, %ld failed", (long)gChecks, (long)gFails]);
    }
}

#pragma mark - main

// The settings as the Wingman app writes them; and, as a stand-in for Watusi, a -initWithSuiteName: that knows no group.
static void prepare(void) {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:kGroup];
    [group setObject:@{ @"claudeAPIKey": @"lab-key-in-settings", @"claudeModel": @"claude-sonnet-5-6", @"plusGlass": @YES } forKey:@"wa.settings"];
    [group removeObjectForKey:@"wa.keysInKeychain"];
    [group synchronize];
    [[[NSUserDefaults alloc] initWithSuiteName:@"group.lab.one"] setObject:@"another app's" forKey:@"something"];
    Method m = class_getInstanceMethod([NSUserDefaults class], @selector(initWithSuiteName:));
    id (*was)(id, SEL, NSString *) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, NSString *name) {
        return was(me, @selector(initWithSuiteName:), [name hasPrefix:@"group."] ? @"lab.none" : name);
    }));
}

int main(int argc, char **argv) {
    @autoreleasepool {
        for (NSString *old in @[ @"lab.txt", @"capture.png", @"white.png", @"forbids.png", @"part.png", @"closedpart.png" ]) [[NSFileManager defaultManager] removeItemAtPath:docs(old) error:NULL];
        prepare();
        useLabServer();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([LabApp class]));
    }
}
