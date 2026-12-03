/*  app/main.m — the Clear All app.

    It is there so SpringBoard has an icon to show: a tap on that icon never starts it (Clear All's
    SpringBoard part catches the tap and clears the notifications itself). It only runs when it is
    started some other way: Spotlight, Siri Suggestions, the App Library's search list, another
    launcher. Then it asks SpringBoard to clear (Darwin notification com.adarsh.clearall/clear),
    and when SpringBoard answers (com.adarsh.clearall/done) it steps back to the Home Screen and
    quits. If no answer comes, SpringBoard's part is not running, and the screen says so.       */

#import <UIKit/UIKit.h>
#import <notify.h>

#define NOTE_CLEAR "com.adarsh.clearall/clear"
#define NOTE_DONE  "com.adarsh.clearall/done"

static void AppLog(NSString *line) {
#if TARGET_OS_SIMULATOR
    // the simulator test reads this to see whether the app was started
    const char *dir = getenv("CLEARALL_DIR");
    if (!dir || !dir[0]) return;
    NSString *path = [@(dir) stringByAppendingPathComponent:@"ClearAllApp.log"];
    NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    [[old stringByAppendingFormat:@"%@\n", line] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
#else
    (void)line;
#endif
}

@interface ClearAllAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation ClearAllAppDelegate {
    int _token;
    NSUInteger _turn;
    BOOL _answered;
    UILabel *_label;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.blackColor;
    _label = [[UILabel alloc] initWithFrame:CGRectInset(vc.view.bounds, 32, 160)];
    _label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _label.numberOfLines = 0;
    _label.textAlignment = NSTextAlignmentCenter;
    _label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    _label.textColor = [UIColor colorWithRed:239 / 255.0 green:212 / 255.0 blue:154 / 255.0 alpha:1];
    _label.alpha = 0;
    [vc.view addSubview:_label];
    self.window.rootViewController = vc;
    [self.window makeKeyAndVisible];
    AppLog(@"launched");
    return YES;
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    NSUInteger mine = ++_turn;
    _answered = NO;
    _label.alpha = 0;
    if (!_token) {
        __weak typeof(self) weakSelf = self;
        notify_register_dispatch(NOTE_DONE, &_token, dispatch_get_main_queue(), ^(__unused int t) { [weakSelf answered]; });
    }
    AppLog(@"asking SpringBoard to clear");
    notify_post(NOTE_CLEAR);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (mine != self->_turn || self->_answered) return;
        AppLog(@"no answer from SpringBoard");
        self->_label.text = @"Clear All's SpringBoard part is not running.\n\nRespring the phone, then try again.";
        [UIView animateWithDuration:0.25 animations:^{ self->_label.alpha = 1; }];
    });
}

- (void)answered {
    if (_answered) return;
    _answered = YES;
    AppLog(@"SpringBoard answered: going back");
    UIApplication *app = UIApplication.sharedApplication;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SEL suspend = NSSelectorFromString(@"suspend");
        if ([app respondsToSelector:suspend]) ((void (*)(id, SEL))[app methodForSelector:suspend])(app, suspend);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (app.applicationState != UIApplicationStateActive) exit(0);
        });
    });
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(ClearAllAppDelegate.class));
    }
}
