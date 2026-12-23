/*  main.m — Wingman for a stock iPhone: the app that holds the settings and carries the keyboard.          */

#import "WAApp.h"

@implementation WAAppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [[WAStore defaults] setDouble:[NSDate date].timeIntervalSince1970 forKey:@"wa.appSeen"];
    return YES;
}

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *c = [[UISceneConfiguration alloc] initWithName:@"Default" sessionRole:session.role];
    c.delegateClass = [WASceneDelegate class];
    return c;
}

@end

@implementation WASceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:[UIWindowScene class]]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    WAHomeVC *home = [WAHomeVC new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:home];
    nav.navigationBar.prefersLargeTitles = YES;
    nav.view.tintColor = WA_ACCENT;
    self.window.rootViewController = nav;
    self.window.tintColor = WA_ACCENT;
    [self.window makeKeyAndVisible];

    // launch switches used by the build's self-test (never set on a phone)
    NSUserDefaults *args = [NSUserDefaults standardUserDefaults];
    NSString *screen = [args stringForKey:@"wa-screen"];
    if ([@[ @"try", @"replies", @"typing", @"last" ] containsObject:screen ?: @""]) {
        WATryVC *t = [WATryVC new];
        t.demoReplies = [screen isEqualToString:@"replies"];
        t.demoTyping = [screen isEqualToString:@"typing"];
        t.demoLast = [screen isEqualToString:@"last"];
        [nav pushViewController:t animated:NO];
    }
    if ([screen isEqualToString:@"keyboard"]) [nav pushViewController:[WAKeyboardProbeVC new] animated:NO];
    if ([args boolForKey:@"wa-selftest"]) [WASelfTest run];
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([WAAppDelegate class]));
    }
}
