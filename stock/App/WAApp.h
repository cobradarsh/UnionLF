/*  WAApp.h — the app's own screens (not compiled into the keyboard).                                       */

#import "WAShared.h"

@interface WAAppDelegate : UIResponder <UIApplicationDelegate>
@end

@interface WASceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

// set-up steps, AI key and model, a few words about you, status
@interface WAHomeVC : UIViewController
@end

// the keyboard inside the app: the vibes (screenshot, replies, copy) and the letters
@interface WATryVC : UIViewController
@property (nonatomic) BOOL demoReplies;      // self-test: show three sample replies for a picture of the list
@property (nonatomic) BOOL demoTyping;       // self-test: the letters, with words typed and a swipe drawn
@property (nonatomic) BOOL demoLast;         // self-test: the vibes with made-up last replies to bring back
@end

// self-test: a text box that asks for the Wingman keyboard, to see iOS open it
@interface WAKeyboardProbeVC : UIViewController
@end

// run by the build on the iOS Simulator; writes Documents/selftest.txt
@interface WASelfTest : NSObject
+ (void)run;
@end
