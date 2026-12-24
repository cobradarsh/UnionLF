/*  WIPick.m — a part of the page instead of all of it: I drag a frame around one message, one photo, one answer.

    The way Snapper takes a piece of the screen on a jailbroken iPhone; nothing of it is in here. The page is drawn once
    more from the app's own windows, as every picture is (WIApp pictureOfLongEdge:), and stands still under the finger. So
    what the app keeps out of pictures is grey here as well, and it is grey in the part.

    What lies outside the frame is not sent. The reader on the phone still looks at the whole page, because a piece does
    not show who wrote it: that goes by the side a bubble sits on. It keeps the lines inside the frame (WMOCR notePart:).  */

#import "WPlus.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static CGFloat const kWIPartLongEdge = 1900;                 // as every picture (WICapture.m)
static CGFloat const kWILeastWide = 40, kWILeastTall = 24;   // less than this is a slip of the finger, not a frame
static UIWindowLevel const kWIPickLevel = 100002;            // over the sheet (WPSheet.m: 100001)

static NSString *const kWIHint = @"Drag a frame around what Wingman should read";
static NSString *const kWIHintSmall = @"Too small. Keep the finger down and drag across it";

#pragma mark - the page under the finger

@interface WIPickView : UIView
@property (nonatomic, copy) void (^picked)(CGRect frame);    // in this view's points
@property (nonatomic, copy) void (^takenBack)(void);
@end

@implementation WIPickView {
    CAShapeLayer *_dim, *_line;
    UILabel *_hint;
    UIButton *_x;
    CGPoint _from;
    CGRect _frameNow;
    CGFloat _top;
    BOOL _down;
}

- (instancetype)initWithFrame:(CGRect)frame page:(UIImage *)page insets:(UIEdgeInsets)insets {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.multipleTouchEnabled = NO;
    self.backgroundColor = UIColor.blackColor;
    UIImageView *still = [[UIImageView alloc] initWithFrame:self.bounds];
    still.image = page;
    still.contentMode = UIViewContentModeScaleToFill;        // it has the screen's own shape
    [self addSubview:still];

    _dim = [CAShapeLayer layer];                             // everything but the frame is darker
    _dim.fillRule = kCAFillRuleEvenOdd;
    _dim.fillColor = [UIColor colorWithWhite:0 alpha:0.5].CGColor;
    [self.layer addSublayer:_dim];
    _line = [CAShapeLayer layer];                            // white with a dark edge: seen on any page
    _line.fillColor = UIColor.clearColor.CGColor;
    _line.strokeColor = UIColor.whiteColor.CGColor;
    _line.lineWidth = 2;
    _line.shadowColor = UIColor.blackColor.CGColor;
    _line.shadowOpacity = 0.6;
    _line.shadowRadius = 2;
    _line.shadowOffset = CGSizeZero;
    [self.layer addSublayer:_line];

    _top = MAX(insets.top, 20) + 10;
    _hint = [UILabel new];
    _hint.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _hint.textColor = UIColor.whiteColor;
    _hint.textAlignment = NSTextAlignmentCenter;
    _hint.adjustsFontSizeToFitWidth = YES;
    _hint.minimumScaleFactor = 0.7;
    _hint.backgroundColor = [UIColor colorWithWhite:0 alpha:0.8];
    _hint.layer.cornerRadius = 19;
    _hint.clipsToBounds = YES;                               // (a label takes no touches: a frame can begin on it)
    [self addSubview:_hint];
    [self _say:kWIHint];

    _x = [UIButton buttonWithType:UIButtonTypeCustom];
    [_x setTitle:@"✕  Cancel" forState:UIControlStateNormal];
    [_x setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _x.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    _x.backgroundColor = [UIColor colorWithWhite:0 alpha:0.8];
    _x.layer.cornerRadius = 22;
    _x.frame = CGRectMake(CGRectGetMidX(self.bounds) - 65, self.bounds.size.height - MAX(insets.bottom, 12) - 52, 130, 44);
    [_x addTarget:self action:@selector(_back) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_x];
    [self _frameNone];
    return self;
}

- (void)_say:(NSString *)words {
    _hint.text = words;
    CGFloat W = self.bounds.size.width, w = MIN(W - 24, ceil([_hint sizeThatFits:CGSizeMake(1000, 38)].width) + 32);
    _hint.frame = CGRectMake((W - w) / 2, _top, w, 38);
}

- (void)_draw {
    UIBezierPath *all = [UIBezierPath bezierPathWithRect:self.bounds];
    BOOL any = !CGRectIsEmpty(_frameNow);
    if (any) [all appendPath:[UIBezierPath bezierPathWithRect:_frameNow]];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];                   // it follows the finger, it does not swim after it
    _dim.path = all.CGPath;
    _line.path = any ? [UIBezierPath bezierPathWithRect:CGRectInset(_frameNow, -1, -1)].CGPath : nil;
    [CATransaction commit];
    CGFloat seen = _down && (_frameNow.size.width > 8 || _frameNow.size.height > 8) ? 0 : 1;      // out of the way
    if (_hint.alpha != seen) [UIView animateWithDuration:0.15 animations:^{ self->_hint.alpha = seen; self->_x.alpha = seen; }];
}
- (void)_frameNone { _down = NO; _frameNow = CGRectZero; [self _draw]; }
- (void)_frameTo:(NSSet<UITouch *> *)touches {
    CGPoint p = [touches.anyObject locationInView:self];
    p = CGPointMake(MAX(0, MIN(self.bounds.size.width, p.x)), MAX(0, MIN(self.bounds.size.height, p.y)));
    if (!_down) { _down = YES; _from = p; }
    _frameNow = CGRectMake(MIN(_from.x, p.x), MIN(_from.y, p.y), fabs(p.x - _from.x), fabs(p.y - _from.y));
    [self _draw];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(__unused UIEvent *)event { _down = NO; [self _frameTo:touches]; }
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(__unused UIEvent *)event { if (_down) [self _frameTo:touches]; }
- (void)touchesCancelled:(__unused NSSet<UITouch *> *)touches withEvent:(__unused UIEvent *)event { [self _frameNone]; }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(__unused UIEvent *)event {
    if (!_down) return;
    [self _frameTo:touches];
    CGRect r = _frameNow;
    if (r.size.width < kWILeastWide || r.size.height < kWILeastTall) {
        [self _say:kWIHintSmall];
        [self _frameNone];
        return;
    }
    void (^picked)(CGRect) = _picked;                        // held: this view goes while it runs
    if (picked) picked(r);
}
- (void)_back {
    void (^takenBack)(void) = _takenBack;
    if (takenBack) takenBack();
}

@end

// Upright like the sheet under it. The first swipe from an edge belongs to the frame, the second to iOS.
@interface WIPickVC : WIRootVC
@end
@implementation WIPickVC
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures { return UIRectEdgeAll; }
@end

#pragma mark - picking

@implementation WIPick

static UIWindow *gPickWindow;
static void (^gPickDone)(UIImage *);
static char kWIFromChat;                          // on a part: whether its page has a box to type in

+ (BOOL)up { return gPickWindow != nil; }

+ (void)_end:(UIImage *)part {
    if (!gPickWindow) return;
    gPickWindow.hidden = YES;
    gPickWindow = nil;
    void (^done)(UIImage *) = gPickDone;
    gPickDone = nil;
    if (done) done(part);
}
+ (void)cancel {
    if (!gPickWindow) return;
    [WIApp log:@"part: none picked"];
    [self _end:nil];
}

+ (BOOL)pick:(void (^)(UIImage *))done {
    if (gPickWindow || ![NSThread isMainThread]) return NO;
    UIWindowScene *scene = [WIApp scene];
    CGFloat end = [WPCapture keyboardTop];                   // where the chat stops on this picture
    BOOL chat = [WIApp messageBox] != nil;
    UIImage *page = nil;
    @autoreleasepool { page = scene ? [WIApp pictureOfLongEdge:CGFLOAT_MAX] : nil; }     // as sharp as the screen
    if (!page) { [WIApp log:@"part: no picture of this page"]; return NO; }

    UIWindow *w = [[WIWindow alloc] initWithWindowScene:scene];
    w.frame = [UIScreen mainScreen].bounds;
    w.windowLevel = kWIPickLevel;
    w.backgroundColor = UIColor.blackColor;
    w.rootViewController = [WIPickVC new];
    WIPickView *view = [[WIPickView alloc] initWithFrame:w.bounds page:page insets:[WIApp mainWindow].safeAreaInsets];
    CGSize size = w.bounds.size;
    view.picked = ^(CGRect r) {
        CGRect f = CGRectMake(r.origin.x / size.width, r.origin.y / size.height, r.size.width / size.width, r.size.height / size.height);
        UIImage *part = [WIApp pieceOf:page frame:f longEdge:kWIPartLongEdge];
        UIImage *whole = part ? [WIApp pieceOf:page frame:CGRectMake(0, 0, 1, 1) longEdge:kWIPartLongEdge] : nil;
        if (!whole) { [WIPick cancel]; return; }
        [WMOCR noteKeyboardTop:end forFrame:whole];
        [WMOCR notePart:part of:whole frame:f];
        objc_setAssociatedObject(part, &kWIFromChat, @(chat), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [WIApp log:[NSString stringWithFormat:@"part: %.0f x %.0f points of a page %@%@", r.size.width, r.size.height,
                    chat ? @"with a message box" : @"without a message box",
                    [WIApp leftOutOf:@[ part ]] ? @"; some of it is kept out of pictures by the app" : @""]];
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        [WIPick _end:part];
    };
    view.takenBack = ^{ [WIPick cancel]; };
    [w.rootViewController.view addSubview:view];
    gPickWindow = w;
    gPickDone = [done copy];
    w.hidden = NO;                                           // never key: the sheet's window stays that
    return YES;
}

+ (NSUInteger)partsIn:(NSArray<UIImage *> *)pictures {
    NSUInteger n = 0;
    for (UIImage *p in pictures) if ([WMOCR pageOf:p]) n++;
    return n;
}

+ (NSUInteger)placeOf:(UIImage *)part among:(NSArray<UIImage *> *)pictures {
    NSUInteger at = pictures.count;
    NSData *page = [WPCapture signatureOf:[WMOCR pageOf:part]];
    while (at > 0) {
        UIImage *before = pictures[at - 1], *its = [WMOCR pageOf:before];
        if (!its || [WMOCR frameOf:before].origin.y <= [WMOCR frameOf:part].origin.y
            || ![WPCapture signature:[WPCapture signatureOf:its] matches:page]) break;
        at--;
    }
    return at;
}

+ (NSDictionary *)about:(NSArray<UIImage *> *)parts {
    NSUInteger chats = 0;
    for (UIImage *p in parts) if ([objc_getAssociatedObject(p, &kWIFromChat) boolValue]) chats++;
    // Which side of the page it stood on: clear of the other edge, and near its own. (A chat's bubble does.)
    CGRect f = parts.count == 1 ? [WMOCR frameOf:parts[0]] : CGRectZero;
    BOOL left = f.origin.x < 0.2 && CGRectGetMaxX(f) < 0.86, right = f.origin.x > 0.14 && CGRectGetMaxX(f) > 0.8;
    NSInteger side = CGRectIsEmpty(f) || left == right ? 0 : left ? -1 : 1;
    return @{ @"count": @(parts.count), @"chat": @(chats == parts.count ? 1 : chats == 0 ? 0 : -1), @"side": @(side) };
}

@end
