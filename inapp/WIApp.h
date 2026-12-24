/*  WIApp.h — Wingman inside one app, on an iPhone without a jailbreak.

    On a jailbroken iPhone Wingman Plus runs in SpringBoard, above every app, and nothing of it is ever inside one.
    Without a jailbreak nothing runs there. What can run is a library inside the one app it is for: Watusi's WhatsApp was
    the first, being signed on the PC anyway. Nothing in here is WhatsApp's own: the library finds its way about by what a
    page has on it. The bubble, the sheet, the vibes, the reader and the requests are the tweak's own files, compiled with
    WM_IN_APP=1. This folder has only what differs:

      WIApp.m      the start; the app's windows, its keyboard and its message box; the log
      WICapture.m  WPCapture: the picture is drawn from the app's own windows
      WIPick.m     a part of the page, framed with a finger, instead of all of it
      WIHost.m     WPHost, WPFocus, WPScroll, WPSelfTest: what the tweak asks SpringBoard
      WIStore.m    WAStore: the App Group the Wingman app keeps its settings in (stock/Shared/WASettings.m does the rest)

    A crash in here is a crash of the app. So nothing of the app is hooked or replaced, nothing starts before the app is
    on screen, whatever touches the app's views is guarded, and a copy that keeps going down right after its start is held
    back for one launch (WIBegin).                                                         Adarsh · 2026   */

#import <UIKit/UIKit.h>
#import <Security/Security.h>

#define WI_BUILD @"5"                // counts the builds made of one tweak version

// Wingman's windows. One of these is never in a capture, never takes the keyboard (the sheet's does: WPSheetWindow) and
// has no say about the status bar.
@interface WIWindow : UIWindow
@end

// Their root: whatever the app's own page says about turning the phone and the status bar goes.
@interface WIRootVC : UIViewController
@end

// The sheet's: the phone does not turn while it is up.
@interface WINavigationController : UINavigationController
@end

@interface WIApp : NSObject
+ (UIWindowScene *)scene;                        // the app's, on the phone's own screen; nil while it has none
+ (NSArray<UIWindow *> *)windows;                // the app's visible windows, the lowest first; not Wingman's, not the keyboard's
+ (UIWindow *)mainWindow;                        // the one its pages are in
+ (UIImage *)pictureOfLongEdge:(CGFloat)pixels;  // the screen as the app draws it, that many pixels tall at most, without ...
+ (BOOL)leftOutOf:(NSArray<UIImage *> *)pictures;  // ... what the app keeps out of screenshots: whether one of these has such a place
// A piece of such a picture as a picture of its own (`frame`: 0 to 1 of it), that many pixels long at most.
+ (UIImage *)pieceOf:(UIImage *)picture frame:(CGRect)frame longEdge:(CGFloat)pixels;
+ (CGFloat)keyboardTop;                          // in points from the top; the screen's height while there is no keyboard
+ (UIView<UITextInput> *)messageBox;             // what a message is typed in, or nil: a page without one
+ (CGFloat)chatEnd;                              // where the chat stops and the box or the keyboard begins, 0 to 1 (1: neither)
+ (UIScrollView *)mainScroll;                    // the chat, or whatever large page scrolls up and down on screen; or nil

// A tap on a reply puts it into the message box (a switch in Settings; on from the start).
+ (BOOL)typesReplies;
+ (void)setTypesReplies:(BOOL)on;
// Puts it there: in the place of the last one if that is still there untouched, else where the cursor is, so nothing I
// typed is lost. NO, and a hint that it is on the clipboard, if there is no box or the text did not arrive. Never sends.
+ (BOOL)typeReply:(NSString *)reply;
+ (void)noteCursor;                              // as the sheet opens: some versions of iOS move it to the end behind the sheet

+ (NSString *)settingsNote;                      // where the settings are kept, for the Settings page
+ (void)log:(NSString *)line;                    // Documents/Wingman.log: counts, names and states only, never what is on screen
@end

// A part of the page instead of all of it, framed with a finger (WIPick.m).
@interface WIPick : NSObject
// The page as it is now, standing still, for me to drag a frame on. `done` gets the part, or nil when I took it back or
// the app went away. NO: there is no picture of this page (and `done` is not called).
+ (BOOL)pick:(void (^)(UIImage *part))done;
+ (void)cancel;
+ (BOOL)up;
+ (NSUInteger)partsIn:(NSArray<UIImage *> *)pictures;                       // how many of them are parts; the others are whole screens
// Where a new part goes among a sheet's pictures: parts of one page stand as they do on it, whichever I picked first.
+ (NSUInteger)placeOf:(UIImage *)part among:(NSArray<UIImage *> *)pictures;
// For the request (WMPrompts setParts:). count; chat: 1 cut from pages with a box to type in, 0 from pages without, -1 from
// some of each; side: -1 it stood on the left of its page, 1 on the right, 0 neither clearly (or there are several).
+ (NSDictionary *)about:(NSArray<UIImage *> *)parts;
@end

// The Keychain's own calls, past whatever the app has put in their place.
OSStatus WISecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result);
OSStatus WISecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributes);
OSStatus WISecItemAdd(CFDictionaryRef attributes, CFTypeRef *result);
