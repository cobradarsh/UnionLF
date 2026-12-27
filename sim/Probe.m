/*  Probe.m — the app that the simulator test uses. It is in no package.

      (nothing)             asks for permission to notify; the test sends it push notifications
      --code                a text field for a one-time code, with the keyboard up
      --page <bundle> [class]   shows a package's page the way Settings does                                          */

#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <dlfcn.h>
#import <objc/message.h>

static void Say(NSString *line) {
    const char *dir = getenv("SAPTA_DIR");
    if (!dir) return;
    FILE *f = fopen([@(dir) stringByAppendingPathComponent:@"probe.log"].fileSystemRepresentation, "a");
    if (f) { fprintf(f, "%s\n", line.UTF8String); fclose(f); }
}

@interface ProbeDelegate : UIResponder <UIApplicationDelegate, UITextFieldDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation ProbeDelegate

- (UIViewController *)page:(NSArray<NSString *> *)a {
    dlopen("/System/Library/PrivateFrameworks/Preferences.framework/Preferences", RTLD_NOW);
    NSBundle *b = [NSBundle bundleWithPath:a[0]];
    NSError *e = nil;
    if (![b loadAndReturnError:&e]) { Say([NSString stringWithFormat:@"page %@: %@", a[0].lastPathComponent, e]); return [UIViewController new]; }
    NSString *name = a.count > 1 ? a[1] : b.infoDictionary[@"NSPrincipalClass"];
    UIViewController *vc = [NSClassFromString(name) new];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSUInteger rows = 0;
        if ([vc respondsToSelector:@selector(specifiers)]) rows = [((NSArray *(*)(id, SEL))objc_msgSend)(vc, @selector(specifiers)) count];
        Say([NSString stringWithFormat:@"page %@: %lu rows, title \"%@\"", name, (unsigned long)rows, vc.title]);
    });
    return vc;
}

- (UIViewController *)field {
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(40, 180, 350, 52)];
    f.borderStyle = UITextBorderStyleRoundedRect;
    f.placeholder = @"Enter the code";
    f.textContentType = UITextContentTypeOneTimeCode;
    f.keyboardType = UIKeyboardTypeNumberPad;
    f.delegate = self;
    [vc.view addSubview:f];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ Say([NSString stringWithFormat:@"field: %d", [f becomeFirstResponder]]); });
    return vc;
}

- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    NSArray<NSString *> *a = NSProcessInfo.processInfo.arguments;
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *root = nil;
    NSUInteger at = [a indexOfObject:@"--page"];
    if (at != NSNotFound) root = [self page:[a subarrayWithRange:NSMakeRange(at + 1, a.count - at - 1)]];
    else if ([a containsObject:@"--code"]) root = [self field];
    else { root = [UIViewController new]; root.view.backgroundColor = UIColor.systemTealColor; }
    self.window.rootViewController = [[UINavigationController alloc] initWithRootViewController:root];
    [self.window makeKeyAndVisible];
    if (at == NSNotFound) {
        [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionProvisional
                                                                          completionHandler:^(BOOL ok, NSError *e) { Say([NSString stringWithFormat:@"may notify: %d %@", ok, e ?: @""]); }];
    }
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(ProbeDelegate.class)); }
}
