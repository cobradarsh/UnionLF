/*  KitPill.m — the pill under the Dynamic Island, in the look of the user's other tweaks: OLED black, a hairline
    gold edge, pale gold title. It has a window of its own; only the pill itself takes a finger, and only when there
    is something to do on a tap. Swipe it up to put it away.                                                       */

#import "Kit.h"
#import <UIKit/UIKit.h>

#define KIT_RGB(r, g, b, a) [UIColor colorWithRed:(r) / 255.0 green:(g) / 255.0 blue:(b) / 255.0 alpha:(a)]

@interface KIT_CLASS(PillWindow) : UIWindow
@property (nonatomic, weak) UIView *live;                      // the part that takes a finger
@end

@implementation KIT_CLASS(PillWindow)
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *live = self.live;
    if (!live || self.hidden) return nil;
    CGPoint p = [live convertPoint:point fromView:self];
    return CGRectContainsPoint(CGRectInset(live.bounds, -6, -6), p) ? live : nil;
}
- (BOOL)canBecomeKeyWindow { return NO; }
@end

@interface KIT_CLASS(PillController) : UIViewController
@end

@implementation KIT_CLASS(PillController)
- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
@end

@interface KIT_CLASS(PillHand) : NSObject
@property (nonatomic, copy, nullable) dispatch_block_t tap;
@end

double KitPillDrop;

static KIT_CLASS(PillWindow) *gWindow;
static KIT_CLASS(PillHand) *gHand;
static UIView *gPill;
static NSUInteger gTurn;

@implementation KIT_CLASS(PillHand)
- (void)tapped { KitPillTap(); }
- (void)swiped { KitPillAway(); }
@end

BOOL KitPillTap(void) {
    dispatch_block_t tap = gPill ? gHand.tap : nil;
    if (!tap) return NO;
    gHand.tap = nil;                                           // once
    @try { tap(); } @catch (NSException *e) { KitLog(@"pill tap threw %@", e.reason); }
    return YES;
}

// On Dynamic Island phones SpringBoard has a second foreground scene, and a window put there does not show.
static UIWindowScene *KitMainScene(void) {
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

static CGFloat KitTopInset(UIWindowScene *scene) {
    CGFloat top = 0;
    for (UIWindow *w in scene.windows) top = MAX(top, w.safeAreaInsets.top);
    return top > 0 ? top : (UIScreen.mainScreen.bounds.size.height >= 800 ? 50 : 20);
}

static void KitPillGone(NSUInteger mine, UIView *pill) {
    if (mine != gTurn) return;
    if (gPill == pill) gPill = nil;
    gHand.tap = nil;
    gWindow.live = nil;
    [UIView animateWithDuration:0.28 animations:^{ pill.alpha = 0; pill.transform = CGAffineTransformMakeTranslation(0, -14); }
                     completion:^(__unused BOOL finished) {
        [pill removeFromSuperview];
        if (mine == gTurn) gWindow.hidden = YES;
    }];
}

void KitPillAway(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ KitPillAway(); }); return; }
    if (gPill) KitPillGone(gTurn, gPill);
}

void KitPill(NSString *symbol, NSString *title, NSString *detail, double seconds, dispatch_block_t tap) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ KitPill(symbol, title, detail, seconds, tap); }); return; }
#if TARGET_OS_SIMULATOR
    if (getenv("SAPTA_PILL_IN_SHOTS")) seconds *= 3;                       // a picture may take several seconds there
#endif
    @try {
        UIWindowScene *scene = KitMainScene();
        if (!scene) { KitLog(@"pill: no scene to show it in"); return; }
        if (!gWindow || gWindow.windowScene != scene) {
            gWindow = [[KIT_CLASS(PillWindow) alloc] initWithWindowScene:scene];
            gWindow.windowLevel = 1400;                                    // above apps, banners and the Lock Screen
            gWindow.backgroundColor = UIColor.clearColor;
            gWindow.opaque = NO;
            gWindow.rootViewController = [KIT_CLASS(PillController) new];
            gWindow.rootViewController.view.backgroundColor = UIColor.clearColor;
#if TARGET_OS_SIMULATOR
            if (!getenv("SAPTA_PILL_IN_SHOTS"))                            // a secure window is left out of screen pictures
#endif
            KitSendBool(gWindow, @"_setSecure:", YES);                     // drawn while the phone is locked too
        }
        if (!gHand) gHand = [KIT_CLASS(PillHand) new];
        UIView *host = gWindow.rootViewController.view;
        for (UIView *old in [host.subviews copy]) [old removeFromSuperview];
        NSUInteger mine = ++gTurn;

        UIView *pill = [UIView new];
        pill.backgroundColor = [UIColor colorWithWhite:0 alpha:0.94];
        pill.layer.cornerRadius = 26;
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        pill.layer.borderWidth = 1.0;
        pill.layer.borderColor = KIT_RGB(205, 165, 96, 0.75).CGColor;
        pill.layer.shadowColor = UIColor.blackColor.CGColor;
        pill.layer.shadowOpacity = 0.35;
        pill.layer.shadowRadius = 12;
        pill.layer.shadowOffset = CGSizeMake(0, 4);

        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightMedium];
        UIImageView *glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] ?: [UIImage systemImageNamed:@"circle" withConfiguration:cfg]];
        glyph.contentMode = UIViewContentModeCenter;
        glyph.tintColor = KIT_RGB(205, 165, 96, 1);

        UILabel *top = [UILabel new];
        top.text = title;
        top.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        top.textColor = KIT_RGB(239, 212, 154, 1);
        UILabel *bottom = [UILabel new];
        bottom.text = detail;
        bottom.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        bottom.textColor = [UIColor colorWithWhite:1 alpha:0.74];
        for (UILabel *l in @[ top, bottom ]) l.lineBreakMode = NSLineBreakByTruncatingTail;

        CGFloat screenW = host.bounds.size.width > 0 ? host.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
        CGFloat g = 34, maxText = screenW - 40 - 14 - g - 10 - 22;
        CGFloat textW = MIN(maxText, MAX([top sizeThatFits:CGSizeMake(maxText, 20)].width, [bottom sizeThatFits:CGSizeMake(maxText, 18)].width));
        CGFloat w = 14 + g + 10 + ceil(textW) + 22, h = 54;
        pill.frame = CGRectMake(round((screenW - w) / 2), KitTopInset(scene) + 6 + KitPillDrop, w, h);
        glyph.frame = CGRectMake(14, (h - g) / 2, g, g);
        top.frame = CGRectMake(14 + g + 10, detail.length ? 9 : (h - 19) / 2, ceil(textW), 19);
        bottom.frame = CGRectMake(14 + g + 10, 28, ceil(textW), 17);
        for (UIView *v in @[ glyph, top, bottom ]) [pill addSubview:v];
        [host addSubview:pill];

        gPill = pill;
        gHand.tap = tap;
        gWindow.live = tap ? pill : nil;
        if (tap) {
            pill.isAccessibilityElement = YES;
            pill.accessibilityTraits = UIAccessibilityTraitButton;
            pill.accessibilityLabel = title;
            [pill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:gHand action:@selector(tapped)]];
            UISwipeGestureRecognizer *up = [[UISwipeGestureRecognizer alloc] initWithTarget:gHand action:@selector(swiped)];
            up.direction = UISwipeGestureRecognizerDirectionUp;
            [pill addGestureRecognizer:up];
        }

        gWindow.hidden = NO;
        pill.alpha = 0;
        pill.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.92, 0.92), CGAffineTransformMakeTranslation(0, -16));
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{ pill.alpha = 1; pill.transform = CGAffineTransformIdentity; } completion:nil];
        KitAfter(seconds, ^{ KitPillGone(mine, pill); });
    } @catch (NSException *e) {
        KitLog(@"pill threw %@", e.reason);
    }
}
