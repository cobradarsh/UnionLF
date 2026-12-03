/*  ClearAllUI.m — what you see and feel after a tap.

    The pill drops in under the Dynamic Island for two and a half seconds, in the look of the
    Miso Noir themes on the phone: OLED black, a hairline champagne-gold edge, the icon's own gold
    glyph, gold title. The icon gives a short press-and-spring, and a success tap is felt.

    The pill lives in a window of its own that never takes a touch.                           */

#import "ClearAll.h"

#define CLA_RGB(r, g, b, a) [UIColor colorWithRed:(r) / 255.0 green:(g) / 255.0 blue:(b) / 255.0 alpha:(a)]

UIImage *ClearAllGlyphImage(void) {
    static UIImage *img;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSData *png = ClearAllGlyphPNG();
        if (png.length) img = [UIImage imageWithData:png scale:3.0];
        if (!img) {
            UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightMedium];
            img = [[UIImage systemImageNamed:@"xmark.circle" withConfiguration:cfg] imageWithTintColor:CLA_RGB(205, 165, 96, 1)
                                                                                         renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
    });
    return img;
}

#pragma mark - the pill

@interface ClearAllToastWindow : UIWindow
@end

@implementation ClearAllToastWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event { return nil; }      // never in the way of a touch
- (BOOL)canBecomeKeyWindow { return NO; }
@end

@interface ClearAllToastController : UIViewController
@end

@implementation ClearAllToastController
- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (BOOL)prefersStatusBarHidden { return NO; }
@end

// On Dynamic Island phones SpringBoard has a second foreground scene, and a window put there
// does not show: take SpringBoard's main one (same ranking as Shani and Chakra).
static UIWindowScene *ClearAllMainScene(void) {
    UIWindowScene *best = nil;
    NSUInteger bestRank = NSUIntegerMax;
    Class main = NSClassFromString(@"SBWindowScene");
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        NSUInteger rank = 0;
        if (!(main && [ws class] == main)) rank += 8;
        if ([NSStringFromClass([ws class]) containsString:@"Aperture"]) rank += 4;
        if (ws.screen != UIScreen.mainScreen) rank += 2;
        if (ws.activationState != UISceneActivationStateForegroundActive) rank += 1;
        if (rank < bestRank) { bestRank = rank; best = ws; }
    }
    return best;
}

static CGFloat ClearAllTopInset(UIWindowScene *scene) {
    CGFloat top = 0;
    for (UIWindow *w in scene.windows) top = MAX(top, w.safeAreaInsets.top);
    if (top <= 0) top = UIScreen.mainScreen.bounds.size.height >= 800 ? 50 : 20;
    return top;
}

void ClearAllToast(NSString *title, NSString *detail) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ ClearAllToast(title, detail); }); return; }
    static ClearAllToastWindow *window;
    static NSUInteger turn;
    @try {
        UIWindowScene *scene = ClearAllMainScene();
        if (!scene) { ClearAllLog(@"pill: no scene to show it in"); return; }
        if (!window || window.windowScene != scene) {
            window = [[ClearAllToastWindow alloc] initWithWindowScene:scene];
            window.windowLevel = 1400;                                     // above apps, banners and the Lock Screen
            window.backgroundColor = UIColor.clearColor;
            window.opaque = NO;
            window.userInteractionEnabled = NO;
            window.rootViewController = [ClearAllToastController new];
            window.rootViewController.view.backgroundColor = UIColor.clearColor;
            window.rootViewController.view.userInteractionEnabled = NO;
#if TARGET_OS_SIMULATOR
            // a secure window is left out of screen captures: the simulator test wants to photograph the pill
            if (!getenv("CLEARALL_PILL_IN_SHOTS"))
#endif
            ClearAllSendBool(window, @"_setSecure:", YES);                 // drawn while the phone is locked too
        }
        UIView *host = window.rootViewController.view;
        for (UIView *old in [host.subviews copy]) [old removeFromSuperview];
        NSUInteger mine = ++turn;

        UIView *pill = [UIView new];
        pill.backgroundColor = [UIColor colorWithWhite:0 alpha:0.94];
        pill.layer.cornerRadius = 26;
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        pill.layer.borderWidth = 1.0;
        pill.layer.borderColor = CLA_RGB(205, 165, 96, 0.75).CGColor;                    // Noir's mid gold #CDA560
        pill.layer.shadowColor = UIColor.blackColor.CGColor;
        pill.layer.shadowOpacity = 0.35;
        pill.layer.shadowRadius = 12;
        pill.layer.shadowOffset = CGSizeMake(0, 4);

        UIImageView *glyph = [[UIImageView alloc] initWithImage:ClearAllGlyphImage()];
        glyph.contentMode = UIViewContentModeScaleAspectFit;

        UILabel *top = [UILabel new];
        top.text = title;
        top.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        top.textColor = CLA_RGB(239, 212, 154, 1);                                       // Noir's pale gold #EFD49A
        UILabel *bottom = [UILabel new];
        bottom.text = detail;
        bottom.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        bottom.textColor = [UIColor colorWithWhite:1 alpha:0.74];
        for (UILabel *l in @[ top, bottom ]) { l.lineBreakMode = NSLineBreakByTruncatingTail; l.numberOfLines = 1; }

        CGFloat screenW = host.bounds.size.width > 0 ? host.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
        CGFloat g = 34, maxText = screenW - 40 - 14 - g - 10 - 22;
        CGFloat textW = MIN(maxText, MAX([top sizeThatFits:CGSizeMake(maxText, 20)].width, [bottom sizeThatFits:CGSizeMake(maxText, 18)].width));
        CGFloat w = 14 + g + 10 + ceil(textW) + 22, h = 54;
        pill.frame = CGRectMake(round((screenW - w) / 2), ClearAllTopInset(scene) + 6, w, h);
        glyph.frame = CGRectMake(14, (h - g) / 2, g, g);
        top.frame = CGRectMake(14 + g + 10, 9, ceil(textW), 19);
        bottom.frame = CGRectMake(14 + g + 10, 28, ceil(textW), 17);
        [pill addSubview:glyph];
        [pill addSubview:top];
        [pill addSubview:bottom];
        [host addSubview:pill];

        window.hidden = NO;
        pill.alpha = 0;
        pill.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.92, 0.92), CGAffineTransformMakeTranslation(0, -16));
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ pill.alpha = 1; pill.transform = CGAffineTransformIdentity; } completion:nil];
        ClearAllAfter(2.5, ^{
            if (mine != turn) return;
            [UIView animateWithDuration:0.3 animations:^{ pill.alpha = 0; pill.transform = CGAffineTransformMakeTranslation(0, -12); }
                             completion:^(__unused BOOL finished) {
                if (mine != turn) return;
                [pill removeFromSuperview];
                window.hidden = YES;
            }];
        });
    } @catch (NSException *e) {
        ClearAllLog(@"pill threw %@", e.reason);
    }
}

#pragma mark - the icon and the hand

void ClearAllPulse(UIView *view) {
    if (!view) return;
    @try {
        CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        a.values = @[ @1.0, @0.82, @1.07, @0.98, @1.0 ];
        a.keyTimes = @[ @0, @0.22, @0.55, @0.8, @1 ];
        a.duration = 0.45;
        a.timingFunctions = @[ [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
                               [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
                               [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
                               [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut] ];
        a.removedOnCompletion = YES;
        [view.layer addAnimation:a forKey:@"clearall.pulse"];
    } @catch (NSException *e) {
        ClearAllLog(@"pulse threw %@", e.reason);
    }
}

void ClearAllHaptic(BOOL somethingCleared) {
    if (somethingCleared) {
        UINotificationFeedbackGenerator *g = [UINotificationFeedbackGenerator new];
        [g notificationOccurred:UINotificationFeedbackTypeSuccess];
    } else {
        UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [g impactOccurred];
    }
}
