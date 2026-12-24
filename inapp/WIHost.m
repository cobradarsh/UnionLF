/*  WIHost.m — inside an app: the answers the tweak gets from SpringBoard (WPHost.m, WPFocus.m, WPScroll.m,
    WPSelfTest.m).                                                                                        */

#import "WPlus.h"

@implementation WPHost

// The one app this is in, for as long as it is on screen: the sheet watches it and closes when it is gone.
+ (NSString *)frontmostBundleID {
    return [UIApplication sharedApplication].applicationState == UIApplicationStateBackground
        ? nil : [NSBundle mainBundle].bundleIdentifier;
}
+ (NSString *)frontmostAppName {
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    id name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
    return [name isKindOfClass:[NSString class]] ? name : nil;
}
// Upright only: turned on its side the app shows a film or a call, and the reader knows upright screens only.
+ (BOOL)wingmanEnabledForFrontmost {
    UIWindowScene *scene = [WIApp scene];
    return scene && scene.activationState != UISceneActivationStateBackground
        && scene.activationState != UISceneActivationStateUnattached
        && !UIInterfaceOrientationIsLandscape(scene.interfaceOrientation);
}
+ (NSString *)coverOverApp { return nil; }        // iOS lays the lock screen and Notification Centre over the app and all in it
+ (NSString *)coverDiagnostics { return @"inside an app"; }
+ (NSArray<NSDictionary *> *)installedApps { return @[]; }
+ (NSArray<NSString *> *)recentFrontmostApps { return @[]; }
+ (void)copyToClipboard:(NSString *)text { if (text.length) [UIPasteboard generalPasteboard].string = text; }
+ (UIWindowScene *)mainScene { return [WIApp scene]; }
+ (BOOL)isMainScene:(UIWindowScene *)scene { return scene && scene == [WIApp scene]; }

@end

// Inside an app the keyboard goes to the key window's text box. The sheet's window is key while it is up; afterwards the
// app's own window has to be again, and then whatever I was typing in there has its keyboard back by itself.
@implementation WPFocus

static __weak UIWindow *gAppWindow;

+ (void)noteAppWindow {
    UIWindow *key = [WIApp scene].keyWindow;
    if (key && ![key isKindOfClass:[WIWindow class]]) gAppWindow = key;
    [WIApp noteCursor];
}
+ (void)takeKeyboardForWindow:(__unused UIWindow *)window {}       // it is key already, and that is all it takes
+ (void)giveKeyboardBack {
    UIWindow *w = gAppWindow;
    if (!w || w.hidden || !w.windowScene) w = [WIApp mainWindow];
    [w makeKeyWindow];
}

@end

@implementation WPScroll                          // an app cannot touch itself: I scroll, Wingman watches

+ (BOOL)available { return NO; }
+ (BOOL)swipeFrom:(__unused CGPoint)a to:(__unused CGPoint)b duration:(__unused NSTimeInterval)d hold:(__unused NSTimeInterval)h { return NO; }
+ (void)watchForRealTouch {}
+ (NSString *)diagnostics { return @"not inside an app"; }

@end

@implementation WPSelfTest                        // the tweak's checks over USB SSH: only their log is left, in WIApp's

+ (void)start {}
+ (void)note:(NSString *)line { [WIApp log:line]; }
+ (void)remember:(__unused NSString *)line {}

@end
