/*  WIApp.m — the start of Wingman inside an app, and where things are in that app. See WIApp.h.   */

#import "WPlus.h"
#import "WAShared.h"
#import <objc/message.h>
#import <objc/runtime.h>

extern NSString *const kWPVersion;      // WPSheet.m

// What this version adds to the tweak's classes (implemented there, in their WM_IN_APP parts).
@interface WPBubble (InApp)
- (void)keyboardMoved;
- (void)sayInApp:(NSString *)words;
@end
@interface WPSheet (InApp)
+ (void)leftTheApp;
+ (BOOL)writing;
@end

static NSString *const kWITypesKey = @"inAppTypesReplies";          // in the Wingman app's settings, like the sheet's look

#pragma mark - windows

@implementation WIWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)_canAffectStatusBarAppearance { return NO; }                // UIKit asks every window this; not public
@end

// The page of the app's that is on top.
static UIViewController *WITopPage(void) {
    UIViewController *vc = [WIApp mainWindow].rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

@implementation WIRootVC
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    UIViewController *vc = WITopPage();
    return vc && vc != self ? vc.supportedInterfaceOrientations : UIInterfaceOrientationMaskPortrait;
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *vc = WITopPage();
    return vc && vc != self ? vc.preferredStatusBarStyle : UIStatusBarStyleDefault;
}
- (BOOL)prefersStatusBarHidden {
    UIViewController *vc = WITopPage();
    return vc && vc != self && vc.prefersStatusBarHidden;
}
@end

@implementation WINavigationController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
@end

#pragma mark - the app

@implementation WIApp

static CGFloat gKeyboardTop = -1;         // in points; below 0: no keyboard has shown yet
static NSString *gLastReply;              // the reply put into the message box last
static NSString *gDraft;                  // what was in the box as the sheet opened, ...
static NSInteger gCursorAt, gSelected;    // ... where its cursor was, and how much was selected
static BOOL gBegun;

+ (UIWindowScene *)scene {
    UIWindowScene *best = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        if (![s.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) continue;     // not a car's, not a TV's
        UIWindowScene *ws = (UIWindowScene *)s;
        if (s.activationState == UISceneActivationStateForegroundActive) return ws;
        if (!best || s.activationState == UISceneActivationStateForegroundInactive) best = ws;
    }
    return best;
}

// The keyboard's windows, and the one UIKit keeps for its menus and handles.
static BOOL WIKeyboardWindow(UIWindow *w) {
    NSString *name = NSStringFromClass([w class]);
    return [name containsString:@"Keyboard"] || [name containsString:@"TextEffects"];
}

+ (NSArray<UIWindow *> *)windows {
    NSMutableArray<UIWindow *> *out = [NSMutableArray array];
    for (UIWindow *w in [self scene].windows) {
        if (w.hidden || w.alpha < 0.01 || CGRectIsEmpty(w.bounds)) continue;
        if ([w isKindOfClass:[WIWindow class]] || WIKeyboardWindow(w)) continue;
        [out addObject:w];
    }
    [out sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
        return a.windowLevel < b.windowLevel ? NSOrderedAscending : a.windowLevel > b.windowLevel ? NSOrderedDescending : NSOrderedSame;
    }];
    return out;
}

+ (UIWindow *)mainWindow {
    UIWindow *best = nil;
    CGFloat height = [UIScreen mainScreen].bounds.size.height;
    for (UIWindow *w in [self windows]) {
        if (w.windowLevel != UIWindowLevelNormal || !w.rootViewController || w.bounds.size.height < height * 0.6) continue;
        if (w.isKeyWindow) return w;
        best = w;                                                   // of several, the one in front
    }
    return best;
}

#pragma mark - what the app keeps out of pictures

// An app can close a part of its page to every screenshot and recording: iOS leaves out what lies on the canvas of a password
// field, and some apps put other people's photos on one. What is closed to a screenshot is closed to Wingman too. Whatever
// iOS would draw for the app itself, such a place is painted over; nothing is switched off and nothing is worked around.
static BOOL WIClosed(CALayer *l) {
    static SEL mask;                              // CALayer's own, not public: which pictures the layer is left out of
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mask = NSSelectorFromString(@"disableUpdateMask"); });
    return [l respondsToSelector:mask] && ((uint32_t (*)(id, SEL))objc_msgSend)(l, mask) != 0;
}

// How far a layer and what is on it reach, in its own points.
static CGRect WIReach(CALayer *l, int depth) {
    CGRect r = l.bounds;
    if (l.masksToBounds || depth > 20) return r;
    for (CALayer *s in l.sublayers)
        if (!s.hidden && s.opacity > 0.01) r = CGRectUnion(r, [l convertRect:WIReach(s, depth + 1) fromLayer:s]);
    return r;
}

// The closed places of a window that can be seen, in its points.
static void WILookForClosed(CALayer *l, CALayer *top, CGRect clip, int depth, NSMutableArray<NSValue *> *out) {
    if (depth > 120 || l.hidden || l.opacity < 0.01) return;
    if (WIClosed(l)) {
        CGRect r = CGRectIntersection([top convertRect:WIReach(l, 0) fromLayer:l], clip);
        if (!CGRectIsNull(r) && r.size.width > 1 && r.size.height > 1) [out addObject:[NSValue valueWithCGRect:r]];
        return;
    }
    if (l.masksToBounds) {
        clip = CGRectIntersection(clip, [top convertRect:l.bounds fromLayer:l]);
        if (CGRectIsEmpty(clip)) return;
    }
    for (CALayer *s in l.sublayers) WILookForClosed(s, top, clip, depth + 1, out);
}

// Grey with a crossed-out eye. No words: the reader would take them for a message. WMPrompts.m tells the model what it means.
static void WIPaintClosed(CGRect r) {
    [[UIColor colorWithWhite:0.45 alpha:1] setFill];
    UIRectFill(r);
    CGFloat side = MIN(56, MIN(r.size.width, r.size.height) * 0.6);
    UIImage *eye = side < 16 ? nil : [[UIImage systemImageNamed:@"eye.slash.fill"] imageWithTintColor:UIColor.whiteColor
                                                                                        renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (eye.size.width <= 0) return;
    CGFloat tall = side * eye.size.height / eye.size.width;
    [eye drawInRect:CGRectMake(CGRectGetMidX(r) - side / 2, CGRectGetMidY(r) - tall / 2, side, tall)];
}

static char kWILeftOut;                           // on a picture: the places that were painted over, 0 to 1 of it

+ (BOOL)leftOutOf:(NSArray<UIImage *> *)pictures {
    for (UIImage *p in pictures) if (objc_getAssociatedObject(p, &kWILeftOut)) return YES;
    return NO;
}
static void WINoteClosed(UIImage *img, NSArray<NSValue *> *places) {
    if (places.count) objc_setAssociatedObject(img, &kWILeftOut, [places copy], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Everything on screen that is the app's, as it stands (nothing is laid out again for it, so nothing flickers).
+ (UIImage *)pictureOfLongEdge:(CGFloat)pixels {
    CGSize size = [UIScreen mainScreen].bounds.size;
    NSArray<UIWindow *> *all = [self windows];
    if (all.count == 0 || size.width < 1 || size.height < 1) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.preferredRange = UIGraphicsImageRendererFormatRangeStandard;   // 4 bytes a pixel, as the tweak keeps them
    fmt.scale = MIN([UIScreen mainScreen].scale, pixels / MAX(size.width, size.height));
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    NSMutableArray<NSValue *> *closed = [NSMutableArray array];         // on the screen, looked for before anything is drawn
    @try {
        for (UIWindow *w in all) {
            NSMutableArray<NSValue *> *here = [NSMutableArray array];
            WILookForClosed(w.layer, w.layer, w.bounds, 0, here);
            for (NSValue *v in here) [closed addObject:[NSValue valueWithCGRect:[w convertRect:v.CGRectValue toWindow:nil]]];
        }
    } @catch (__unused id e) { return nil; }                            // not known what is closed: no picture then
    __block NSInteger drawn = 0;
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.blackColor setFill];
        UIRectFill(CGRectMake(0, 0, size.width, size.height));
        for (UIWindow *w in all) {
            @try { if ([w drawViewHierarchyInRect:w.frame afterScreenUpdates:NO]) drawn++; }
            @catch (__unused id e) {}
        }
        for (NSValue *v in closed) WIPaintClosed(v.CGRectValue);
    }];
    if (drawn == 0 || !img.CGImage) return nil;
    NSMutableArray<NSValue *> *places = [NSMutableArray array];
    for (NSValue *v in closed) {
        CGRect r = v.CGRectValue;
        [places addObject:[NSValue valueWithCGRect:CGRectMake(r.origin.x / size.width, r.origin.y / size.height,
                                                              r.size.width / size.width, r.size.height / size.height)]];
    }
    WINoteClosed(img, places);
    return img;
}

+ (UIImage *)pieceOf:(UIImage *)picture frame:(CGRect)f longEdge:(CGFloat)pixels {
    CGImageRef all = picture.CGImage;
    if (!all) return nil;
    CGFloat w = CGImageGetWidth(all), h = CGImageGetHeight(all);
    CGRect r = CGRectIntersection(CGRectIntegral(CGRectMake(f.origin.x * w, f.origin.y * h, f.size.width * w, f.size.height * h)),
                                  CGRectMake(0, 0, w, h));
    if (CGRectIsEmpty(r)) return nil;
    CGImageRef cut = CGImageCreateWithImageInRect(all, r);
    if (!cut) return nil;
    CGFloat k = MIN(1, pixels / MAX(r.size.width, r.size.height));
    CGSize size = CGSizeMake(MAX(1, round(r.size.width * k)), MAX(1, round(r.size.height * k)));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1; fmt.opaque = YES;
    fmt.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIImage *out = nil;
    @autoreleasepool {                            // drawn anew: a cut alone would keep the memory of the whole picture
        UIImage *from = [UIImage imageWithCGImage:cut];
        out = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt] imageWithActions:^(__unused UIGraphicsImageRendererContext *c) {
            [from drawInRect:CGRectMake(0, 0, size.width, size.height)];
        }];
    }
    CGImageRelease(cut);
    if (!out.CGImage) return nil;
    NSMutableArray<NSValue *> *places = [NSMutableArray array];
    for (NSValue *v in objc_getAssociatedObject(picture, &kWILeftOut)) {
        CGRect c = CGRectIntersection(v.CGRectValue, f);
        if (CGRectIsNull(c) || c.size.width < 0.004 || c.size.height < 0.002) continue;       // two points: its edge only
        [places addObject:[NSValue valueWithCGRect:CGRectMake((c.origin.x - f.origin.x) / f.size.width, (c.origin.y - f.origin.y) / f.size.height,
                                                              c.size.width / f.size.width, c.size.height / f.size.height)]];
    }
    WINoteClosed(out, places);
    return out;
}

#pragma mark - the keyboard

+ (CGFloat)keyboardTop {
    CGFloat H = [UIScreen mainScreen].bounds.size.height;
    return gKeyboardTop > 0 && gKeyboardTop < H ? gKeyboardTop : H;
}

+ (void)_keyboard:(NSNotification *)n {
    if (![NSThread isMainThread]) return;
    CGRect screen = [UIScreen mainScreen].bounds;
    id end = n.userInfo[UIKeyboardFrameEndUserInfoKey];
    CGRect f = [end isKindOfClass:[NSValue class]] ? [end CGRectValue] : CGRectNull;
    CGFloat top = screen.size.height;
    // a real keyboard: as wide as the phone, down to its bottom edge, and more than a bar
    if (!CGRectIsNull(f) && f.size.width > screen.size.width * 0.9 && f.origin.y < screen.size.height - 60
        && CGRectGetMaxY(f) > screen.size.height - 2 && ![n.name isEqualToString:UIKeyboardWillHideNotification]) top = f.origin.y;
    if (fabs(top - gKeyboardTop) < 0.5) return;
    gKeyboardTop = top;
    [[WPBubble shared] keyboardMoved];
}

#pragma mark - the message box

// A field for words: not for a password, a number, an e-mail address, a web address or a code from a message.
static BOOL WIForWords(UITextField *f) {
    if (f.isSecureTextEntry || f.textContentType.length) return NO;
    return f.keyboardType == UIKeyboardTypeDefault || f.keyboardType == UIKeyboardTypeASCIICapable || f.keyboardType == UIKeyboardTypeTwitter;
}

// How likely a view is what a message is typed in; 0: not at all. WhatsApp's is a WAChatBarInputTextView. The search
// field above its list of chats is a text view too, so names count. A field of one line (a dating app's comment on a
// like) counts only while I am typing in it.
static NSInteger WIBoxRank(UIView *v) {
    BOOL page = [v isKindOfClass:[UITextView class]] && ((UITextView *)v).isEditable;
    BOOL line = [v isKindOfClass:[UITextField class]] && v.isFirstResponder && WIForWords((UITextField *)v);
    if (!page && !line) return 0;
    for (UIView *up = v; up; up = up.superview)
        if ([NSStringFromClass([up class]) rangeOfString:@"search" options:NSCaseInsensitiveSearch].location != NSNotFound) return 0;
    NSInteger rank = 1;
    if ([NSStringFromClass([v class]) containsString:@"ChatBar"]) rank += 2;
    if (v.isFirstResponder) rank += 1;
    return rank;
}

static void WILookForBox(UIView *v, UIWindow *win, int depth, UIView **best, NSInteger *bestRank, CGFloat *bestY) {
    if (depth > 90 || v.hidden || v.alpha < 0.01) return;
    NSInteger rank = WIBoxRank(v);
    if (rank > 0) {
        CGRect r = [v convertRect:v.bounds toView:nil];
        if (CGRectIntersectsRect(r, win.bounds) && r.size.width > 60 && r.size.height > 14
            && (rank > *bestRank || (rank == *bestRank && CGRectGetMaxY(r) > *bestY))) {
            *best = v; *bestRank = rank; *bestY = CGRectGetMaxY(r);
        }
        return;
    }
    if ([v isKindOfClass:[UITextView class]] || [v isKindOfClass:[UITextField class]]) return;
    for (UIView *s in v.subviews) WILookForBox(s, win, depth + 1, best, bestRank, bestY);
}

+ (UIView<UITextInput> *)messageBox {
    UIView *best = nil;
    NSInteger rank = 0;
    CGFloat y = -1;
    @try {
        for (UIWindow *w in [self scene].windows) {                 // the keyboard's own windows too: a bar can hang on it
            if (w.hidden || [w isKindOfClass:[WIWindow class]]) continue;
            WILookForBox(w, w, 0, &best, &rank, &y);
        }
    } @catch (__unused id e) { best = nil; }
    return (UIView<UITextInput> *)best;
}

+ (CGFloat)chatEnd {
    CGFloat H = [UIScreen mainScreen].bounds.size.height, end = [self keyboardTop];
    if (H < 1) return 1;
    UIView *box = [self messageBox];
    if (box.window) {
        CGRect r = [box convertRect:box.bounds toView:nil];
        r.origin.y += box.window.frame.origin.y;
        // the box at the foot of a chat; not one in the middle of some form
        if (r.origin.y > H * 0.35 && CGRectGetMaxY(r) > end - 160) end = MIN(end, r.origin.y - 2);
    }
    return MAX(0, MIN(1, end / H));
}

#pragma mark - the page that scrolls

static void WILookForList(UIView *v, UIWindow *win, int depth, UIScrollView **best, CGFloat *bestArea) {
    if (depth > 90 || v.hidden || v.alpha < 0.01) return;
    if ([v isKindOfClass:[UIScrollView class]] && ![v isKindOfClass:[UITextView class]]) {
        UIScrollView *s = (UIScrollView *)v;
        CGRect r = CGRectIntersection([s convertRect:s.bounds toView:nil], win.bounds);
        CGFloat area = CGRectIsNull(r) ? 0 : r.size.width * r.size.height;
        if (area > *bestArea && s.contentSize.height > s.bounds.size.height && s.contentSize.width < s.bounds.size.width * 1.2) {
            *best = s; *bestArea = area;
        }
    }
    for (UIView *s in v.subviews) WILookForList(s, win, depth + 1, best, bestArea);
}

+ (UIScrollView *)mainScroll {
    UIScrollView *best = nil;
    @try {
        UIWindow *win = [self mainWindow];
        UIView *page = WITopPage().view;
        if (!win) return nil;
        CGFloat area = win.bounds.size.width * win.bounds.size.height * 0.3;       // a list in a corner is not the page
        WILookForList(page.window ? page : win, win, 0, &best, &area);
    } @catch (__unused id e) { best = nil; }
    return best;
}

#pragma mark - a reply into the message box

+ (BOOL)typesReplies {
    id v = [[WMSettings shared] plusValueForKey:kWITypesKey];
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : YES;
}
+ (void)setTypesReplies:(BOOL)on { [[WMSettings shared] setValue:@(on) forSettingKey:kWITypesKey]; }

static NSString *WITextIn(id<UITextInput> box) {
    UITextRange *all = [box textRangeFromPosition:box.beginningOfDocument toPosition:box.endOfDocument];
    return (all ? [box textInRange:all] : nil) ?: @"";
}

+ (void)noteCursor {
    gDraft = nil;
    @try {
        UIView<UITextInput> *box = [self messageBox];
        UITextRange *at = box.isFirstResponder && !box.markedTextRange ? box.selectedTextRange : nil;
        if (!at) return;
        gCursorAt = [box offsetFromPosition:box.beginningOfDocument toPosition:at.start];
        gSelected = [box offsetFromPosition:at.start toPosition:at.end];
        gDraft = [WITextIn(box) copy];
    } @catch (__unused id e) { gDraft = nil; }
}

+ (BOOL)_type:(NSString *)reply into:(UIView<UITextInput> *)box {
    if (!box.isFirstResponder && ![box becomeFirstResponder]) return NO;
    if (box.markedTextRange) [box unmarkText];
    NSString *had = WITextIn(box);
    NSString *put = reply;
    if (gLastReply.length && [had isEqualToString:gLastReply]) {    // the one before, not touched since: this one instead
        box.selectedTextRange = [box textRangeFromPosition:box.beginningOfDocument toPosition:box.endOfDocument];
    } else {
        if (gDraft && [had isEqualToString:gDraft]) {               // back to where it was when the sheet opened
            UITextPosition *a = [box positionFromPosition:box.beginningOfDocument offset:gCursorAt];
            UITextPosition *b = a ? [box positionFromPosition:a offset:gSelected] : nil;
            UITextRange *there = b ? [box textRangeFromPosition:a toPosition:b] : nil;
            if (there) box.selectedTextRange = there;
        }
        UITextPosition *cursor = box.selectedTextRange.start;
        UITextRange *before = cursor ? [box textRangeFromPosition:box.beginningOfDocument toPosition:cursor] : nil;
        NSString *left = (before ? [box textInRange:before] : nil) ?: @"";
        if (left.length && ![[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:[left characterAtIndex:left.length - 1]])
            put = [@" " stringByAppendingString:reply];
        UITextPosition *end = box.selectedTextRange.end;
        UITextRange *after = end ? [box textRangeFromPosition:end toPosition:box.endOfDocument] : nil;
        NSString *right = (after ? [box textInRange:after] : nil) ?: @"";
        if (right.length && [[NSCharacterSet alphanumericCharacterSet] characterIsMember:[right characterAtIndex:0]])
            put = [put stringByAppendingString:@" "];
    }
    [box insertText:put];                                           // as typed: the app sees it and shows its send button
    NSString *now = WITextIn(box);
    if ([now rangeOfString:reply].location == NSNotFound) return NO;
    gLastReply = [now isEqualToString:reply] ? [reply copy] : nil;
    return YES;
}

+ (BOOL)typeReply:(NSString *)reply {
    if (reply.length == 0) return NO;
    BOOL there = NO;
    NSString *what = @"no box on this page";
    UIView<UITextInput> *box = [self messageBox];
    if (box) {
        @try { there = [self _type:reply into:box]; }
        @catch (NSException *e) { [self log:[@"reply: stopped by " stringByAppendingString:e.name ?: @"?"]]; }
        what = [NSString stringWithFormat:@"%@ %@", there ? @"into" : @"not taken by", NSStringFromClass([box class])];
    }
    [self log:[NSString stringWithFormat:@"reply: %@, %lu characters", what, (unsigned long)reply.length]];
    if (!there) {
        [WPHost copyToClipboard:reply];
        [[WPBubble shared] sayInApp:@"Copied. Hold the message box and tap Paste."];
    }
    return there;
}

+ (NSString *)settingsNote {
    return [WAStore isShared] ? @"The key, the model and what is set here are shared with the Wingman app on this iPhone."
                              : [NSString stringWithFormat:@"The Wingman app's settings were not found, so these are kept in %@ only.", [WMApps currentAppName]];
}

#pragma mark - log

+ (void)log:(NSString *)line {
    if (line.length == 0) return;
    static dispatch_queue_t q;
    static NSDateFormatter *df;
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.adarsh.wingman.log", DISPATCH_QUEUE_SERIAL);
        df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        path = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
                stringByAppendingPathComponent:@"Wingman.log"];
    });
    NSDate *now = [NSDate date];
    dispatch_async(q, ^{
        @try {
            NSData *d = [[NSString stringWithFormat:@"%@ %@\n", [df stringFromDate:now], line] dataUsingEncoding:NSUTF8StringEncoding];
            NSFileManager *fm = [NSFileManager defaultManager];
            if ([[fm attributesOfItemAtPath:path error:NULL] fileSize] > 64 * 1024) {              // the newer half stays
                NSData *all = [NSData dataWithContentsOfFile:path];
                NSUInteger keep = MIN(all.length, (NSUInteger)32 * 1024);
                [[all subdataWithRange:NSMakeRange(all.length - keep, keep)] writeToFile:path atomically:YES];
            }
            NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
            if (!h) { [d writeToFile:path atomically:NO]; return; }
            [h seekToEndOfFile];
            [h writeData:d];
            [h closeFile];
        } @catch (__unused id e) {}
    });
}

#pragma mark - the start

static UIBackgroundTaskIdentifier gKeep;          // UIBackgroundTaskInvalid is 0 up to iOS 12 and a constant since: set in WIBegin
static NSTimer *gLook;
static NSString *const kWIStarts = @"com.adarsh.wingman.starts";    // starts in a row the app did not outlive (its own defaults)

static void WIKeepEnd(void) {
    if (gKeep == UIBackgroundTaskInvalid) return;
    UIBackgroundTaskIdentifier task = gKeep;
    gKeep = UIBackgroundTaskInvalid;
    [[UIApplication sharedApplication] endBackgroundTask:task];
}

// The app went to the background with replies on their way (they are paid for): a little time, so they arrive.
static void WIKeepWhileWriting(void) {
    if (![WPSheet writing] || [UIApplication sharedApplication].applicationState != UIApplicationStateBackground) { WIKeepEnd(); return; }
    if (gKeep == UIBackgroundTaskInvalid)
        gKeep = [[UIApplication sharedApplication] beginBackgroundTaskWithName:@"Wingman" expirationHandler:^{ WIKeepEnd(); }];
    if (gKeep == UIBackgroundTaskInvalid) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WIKeepWhileWriting(); });
}

// The bubble, twice a second while the app is on screen: its scene can be a new one, or the phone may have been turned.
static void WILookAfterBubble(void) {
    [gLook invalidate];
    gLook = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *t) { [[WPBubble shared] evaluateVisibility]; }];
    gLook.tolerance = 0.2;
    [[NSRunLoop mainRunLoop] addTimer:gLook forMode:NSRunLoopCommonModes];
}

static void WISurvived(void) {                    // this start did no harm
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud integerForKey:kWIStarts] != 0) [ud removeObjectForKey:kWIStarts];
}

static void WIBackground(void) {
    WISurvived();
    [gLook invalidate];
    gLook = nil;
    [WPSheet leftTheApp];
    WIKeepWhileWriting();
}

static void WIBegin(void) {
    if (gBegun) return;
    gBegun = YES;
    // Three starts in a row that ended within seconds: this once the app opens without Wingman, so it can always be used.
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSInteger starts = [ud integerForKey:kWIStarts];
    if (starts >= 3) {
        WISurvived();
        [WIApp log:@"held back for this launch: the last three ended right after the start"];
        return;
    }
    [ud setInteger:starts + 1 forKey:kWIStarts];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WISurvived(); });

    gKeep = UIBackgroundTaskInvalid;
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSNotificationName name in @[ UIKeyboardWillShowNotification, UIKeyboardWillChangeFrameNotification,
                                       UIKeyboardDidChangeFrameNotification, UIKeyboardWillHideNotification ])
        [nc addObserver:[WIApp class] selector:@selector(_keyboard:) name:name object:nil];
    NSOperationQueue *mainQueue = [NSOperationQueue mainQueue];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:mainQueue usingBlock:^(__unused NSNotification *n) {
        WIBackground();
    }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:mainQueue usingBlock:^(__unused NSNotification *n) {
        WILookAfterBubble();
        [[WMSettings shared] reload];             // the Wingman app may have been open meanwhile
        [[WPBubble shared] refreshLook];
    }];
    [[WPBubble shared] start];
    WILookAfterBubble();

    WMSettings *s = [WMSettings shared];
    NSBundle *me = [NSBundle mainBundle];
    [WIApp log:[NSString stringWithFormat:@"start: Wingman %@, build %@, in %@ %@ on iOS %@; %@; %@; model %@; bubble %@; before: %ld",
                kWPVersion, WI_BUILD, me.bundleIdentifier, me.infoDictionary[@"CFBundleShortVersionString"] ?: @"?",
                [UIDevice currentDevice].systemVersion, [WAStore sharingNote],
                [s keyForProvider:s.provider].length ? @"key found" : @"NO KEY", [s modelForProvider:s.provider],
                [WPBubble shared].window && ![WPBubble shared].window.hidden ? @"shown" : @"not shown", (long)starts]];
}

// Only the app itself, never one of its extensions, and only once it is on screen: at this point the app has not even
// begun. (WhatsApp is also started in the background, for a message or a call: then nothing happens here.)
__attribute__((constructor)) static void WIStart(void) {
    @autoreleasepool {
        if (![[NSBundle mainBundle].bundlePath hasSuffix:@".app"]) return;
        __block id token = nil;
        token = [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                                   queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            if (token) [[NSNotificationCenter defaultCenter] removeObserver:token];
            token = nil;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                @try { WIBegin(); }
                @catch (NSException *e) { [WIApp log:[@"start: stopped by " stringByAppendingString:e.name ?: @"?"]]; }
            });
        }];
    }
}

@end
