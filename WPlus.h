/*  WPlus.h — Wingman Plus host layer (SpringBoard-only)

    Wingman Plus NEVER injects into a dating app. Its dylib loads only into
    com.apple.springboard, so Hinge (and any app with jailbreak detection)
    sees nothing foreign in its process and never crashes. From SpringBoard we:
      • float a bubble over whatever app is in front,
      • grab the screen with a private UIKit call (the Snapper 3 method),
      • OCR it on-device and generate a reply,
      • hand the reply back via the clipboard (and, later, the Wingman keyboard).
                                                            Adarsh · 2026   */

#import "Wingman.h"

@class WPSheet;   // defined below; WPBubble references it

// WM_IN_APP=1: the version that lives inside one app of an iPhone without a jailbreak (inapp/README.md). Its windows
// say so, so that a capture leaves them out and they have no say about the app's status bar and orientation.
#if WM_IN_APP
#import "WIApp.h"
#define WPOverlayWindow WIWindow
#define WPOverlayRoot   WIRootVC
#define WPSheetNav      WINavigationController
#else
#define WPOverlayWindow UIWindow
#define WPOverlayRoot   UIViewController
#define WPSheetNav      UINavigationController
#endif

// ── host helpers (frontmost app, installed-app list, clipboard) ──
@interface WPHost : NSObject
+ (NSString *)frontmostBundleID;                 // the app currently in front, or nil
+ (NSString *)frontmostAppName;                  // its name as the home screen shows it, or nil
+ (BOOL)wingmanEnabledForFrontmost;              // YES if the front app should show the bubble
+ (NSString *)coverOverApp;                      // "the lock screen or Notification Centre" / "Control Centre" over the app, or nil
+ (NSString *)coverDiagnostics;                  // the raw SpringBoard flags behind it (self-test log)
+ (NSArray<NSDictionary *> *)installedApps;      // @[ @{ @"id":bundleID, @"name":display } ], user apps, A–Z
+ (NSArray<NSString *> *)recentFrontmostApps;    // bundle ids recently seen in front, newest first (exact)
+ (void)copyToClipboard:(NSString *)text;        // puts a reply on the general pasteboard
+ (UIWindowScene *)mainScene;                    // SpringBoard's main scene: the bubble, toast and sheet live here
+ (BOOL)isMainScene:(UIWindowScene *)scene;      // YES only for that scene (never the Dynamic Island's)
@end

// ── whole-screen capture from SpringBoard (no app injection) ──
@interface WPCapture : NSObject
// One UIImage of the current screen (the front app), or nil. `hide`/`show`
// blocks let the caller drop its own overlay so the bubble isn't in the shot.
+ (UIImage *)captureScreenHiding:(void(^)(void))hide restore:(void(^)(void))show;
+ (CGFloat)keyboardTop;                          // the keyboard's top as SpringBoard knows it: 0-1, 1 = none, -1 = unknown
+ (UIImage *)captureNow;                         // capture without toggling any overlay (bubble already hidden)
+ (NSData *)probeSignature;                      // fingerprint of the screen right now, without keeping a frame
+ (NSData *)signatureOf:(UIImage *)img;          // tiny grayscale fingerprint for "did the screen change"
+ (BOOL)signature:(NSData *)a matches:(NSData *)b;  // YES if two frames are effectively the same (reached bottom)
@end

// ── scroll-capture: when is the screen worth a frame (a playing video must not flood or end a capture) ──
@interface WPScrollJudge : NSObject
- (instancetype)initWithFirst:(NSData *)first now:(CFAbsoluteTime)now;   // first: fingerprint of the starting frame, or nil
// Once per probe. mask: one byte per fingerprint cell, non-zero = ignore (our own bubble / hint). YES = keep a
// frame of this screen; settleKept:replacing:now: must follow.
- (BOOL)wantsFrame:(NSData *)probe mask:(NSData *)mask now:(CFAbsoluteTime)now;
// At the frame limit: index of the kept frame the wanted one should replace, or NSNotFound to leave the new one out.
- (NSInteger)frameToReplace;
- (void)settleKept:(BOOL)kept replacing:(NSInteger)idx now:(CFAbsoluteTime)now;
#if WM_IN_APP
// The page itself says it rests at a new place (WIApp mainScroll), which the pictures did not show. YES as wantsFrame's;
// NO when the probe looks like the screen kept last after all.
- (BOOL)takeFrame:(NSData *)probe mask:(NSData *)mask;
#endif
@end

// ── synthesize touch so the app under SpringBoard scrolls itself ──
@interface WPScroll : NSObject
+ (BOOL)available;                  // the private HID functions resolved (says nothing about whether the app moves)
// A synthetic one-finger swipe in normalized portrait coordinates (0..1). Blocks for about duration + hold:
// call it off the main thread. hold = how long the finger stays still before lifting (no fling).
+ (BOOL)swipeFrom:(CGPoint)a to:(CGPoint)b duration:(NSTimeInterval)duration hold:(NSTimeInterval)hold;
+ (void)watchForRealTouch;          // for a few seconds, take the touchscreen's sender ID from a real touch
+ (NSString *)diagnostics;          // one line for the self-test log
@end

// ── on-device checks run over USB SSH (see WPSelfTest.m) ──
@interface WPSelfTest : NSObject
+ (void)start;
+ (void)note:(NSString *)line;   // one line in the self-test log (counts and names only, never screen text)
+ (void)remember:(NSString *)line;   // kept in memory only (the last few); the `state` command prints them
@end

// ── keyboard focus: a SpringBoard overlay only gets the keyboard if SpringBoard takes focus ──
@interface WPFocus : NSObject
+ (void)takeKeyboardForWindow:(UIWindow *)window;   // call once the overlay window is key and visible
+ (void)giveKeyboardBack;                            // call whenever the overlay hides; the app gets focus back
#if WM_IN_APP
+ (void)noteAppWindow;                               // the app's key window, just before the overlay takes its place
#endif
@end

// ── the bubble's look: classic Wingman, or drawn in the colours of the SnowBoard icon theme in use ──
@interface WPLook : NSObject
+ (void)reload;                                  // read the setting and the theme again
+ (UIImage *)bubbleImageOfSize:(CGFloat)side recording:(BOOL)recording;   // disc, ring and wing (no count)
+ (UIColor *)countColor;                         // for the frame count written on the capturing disc
+ (CGFloat)bubbleAlpha;                          // 1 = solid; from the transparency setting
+ (NSString *)themeName;                         // the theme the look was taken from, or nil (classic)
+ (BOOL)iconThemeKey:(uint32_t *)key name:(NSString **)name;   // the icon theme's own colour, whatever the bubble wears
+ (NSString *)diagnostics;                       // one line for the self-test log
@end

// ── the reply sheet's look and the order of its vibes (WPStyle.m) ──
typedef NS_ENUM(NSInteger, WPVibeOrder) {
    WPVibeOrderDefault = 0,      // the built-in order, in two sections
    WPVibeOrderMostUsed,         // the vibes replies were written in most often come first
    WPVibeOrderRecent,           // the vibe used last comes first
    WPVibeOrderAZ,               // by name, in the two sections
    WPVibeOrderCustom,           // the owner's own order
    WPVibeOrderCount
};

// The tweak's own settings, read just as stored (implemented in WMSettings.m; the stock app has none of them).
@interface WMSettings (Plus)
- (id)plusValueForKey:(NSString *)key;
@end

@interface WPStyle : NSObject
+ (void)reload;                                  // read the settings again
// colours: Classic or one of the dark palettes
+ (NSInteger)paletteCount;
+ (NSInteger)palette;
+ (void)setPalette:(NSInteger)index;
+ (NSString *)paletteName:(NSInteger)index;
+ (NSArray<UIColor *> *)paletteColours:(NSInteger)index;   // its six colours, dark to accent (for the picker)
+ (BOOL)forcesDark;                              // a dark palette is in use: the sheet is dark whatever the phone is set to
+ (UIColor *)accent;                             // the picked chip
+ (UIColor *)onAccent;                           // text on it
+ (UIColor *)link;                               // the accent where it is used as text
+ (UIColor *)sheet;                              // the sheet's own colour (also what the glass is tinted with)
+ (UIColor *)card;                               // chips and reply cards; see-through on glass
+ (UIColor *)field;                              // the typing box
+ (UIColor *)text;
+ (UIColor *)subtext;
+ (UIColor *)stroke;
+ (UIColor *)error;
+ (UIColor *)ok;
// glass
+ (BOOL)glass;
+ (void)setGlass:(BOOL)on;
+ (CGFloat)glassBlur;                            // 0 to 1
+ (void)setGlassBlur:(CGFloat)blur;
+ (CGFloat)glassClear;                           // 0 to 1: how see-through the pane is
+ (void)setGlassClear:(CGFloat)clear;
+ (BOOL)glassSystem;                             // use the system's material in place of our own blur
+ (BOOL)glassAuto;                               // the see-through is set by how bright the app behind is
+ (void)setGlassAuto:(BOOL)on;
+ (void)setBehind:(CGFloat)brightness;           // of the screen the sheet lies over, 0 to 1 (below 0: not known)
+ (CGFloat)behind;
+ (CGFloat)tintOnLight:(BOOL)light clear:(CGFloat)clear;   // how solid the pane's tint is, by the settings above
// writing
+ (BOOL)tapWrites;                               // a tap on a vibe writes the replies at once
+ (void)setTapWrites:(BOOL)on;
+ (NSInteger)replyCount;                         // 5, or 3
+ (void)setReplyCount:(NSInteger)count;
+ (BOOL)stayOpen;                                // the sheet stays up after a reply is copied
+ (void)setStayOpen:(BOOL)on;
// the order of the vibes
+ (WPVibeOrder)vibeOrder;
+ (void)setVibeOrder:(WPVibeOrder)order;
+ (NSString *)orderName:(WPVibeOrder)order;
+ (void)noteUsed:(WMReplyMode)mode;              // replies were written in this vibe
+ (NSInteger)usesOf:(WMReplyMode)mode;
+ (void)setCustomOrder:(NSArray<NSNumber *> *)modes;
+ (NSArray<NSNumber *> *)arrange:(NSArray<NSNumber *> *)modes order:(WPVibeOrder)order;
+ (BOOL)favourites;                              // a few vibes on top, the rest folded away
+ (void)setFavourites:(BOOL)on;
+ (NSArray<NSNumber *> *)favouritesFrom:(NSArray<NSNumber *> *)modes;   // the given vibes, the ones to show on top first
+ (NSString *)diagnostics;                       // one line for the self-test log
@end

// The sheet's background: a pane of glass over the app (blur, tint, bright rim), or the plain sheet colour.
@interface WPGlassView : UIView
@property (nonatomic) CGFloat topRadius;         // of the rim's top corners
@property (nonatomic) BOOL rimless;              // no bright edge (a pane that fills the screen)
@property (nonatomic, readonly) NSString *engine;   // what is drawing it right now (self-test log)
- (void)refresh;                                 // from the settings
- (void)applyGlass:(BOOL)on blur:(CGFloat)blur clear:(CGFloat)clear;   // a look not saved yet (a slider being moved)
@end

// ── floating bubble (a SpringBoard window above the front app) ──
@interface WPBubble : NSObject
+ (instancetype)shared;
- (void)start;                 // build once SpringBoard's UI is up
- (void)evaluateVisibility;    // show over enabled apps, hide elsewhere
- (void)refreshLook;           // after the transparency or theme setting changed
- (void)beginAppendTo:(WPSheet *)sheet;  // hide the sheet; next tap adds a screen to it
@property (nonatomic, strong) UIWindow *window;
// Self-test only: one auto-scroll capture of the screen in front, forced on whatever the app; reports how it
// went instead of opening the sheet. Ignored if a capture is already running.
- (void)selfTestAutoCapture:(void (^)(NSUInteger frames, NSInteger swipes, NSString *ended))done;
// Live test (`genlive`, only when the owner asked for one): the same capture, the screens handed back, no sheet.
- (void)selfTestLiveCapture:(void (^)(NSArray<UIImage *> *frames, NSInteger swipes, NSString *ended))done;
@end

// ── reply sheet (another SpringBoard overlay window) ──
@interface WPSheet : UIViewController
- (instancetype)initWithImage:(UIImage *)shot;   // the captured screen
- (void)appendImage:(UIImage *)shot;             // "capture another screen"
- (void)presentGlobally;
- (void)dismissForAppend;                        // hide (kept alive) to capture another screen
- (void)reshowAfterAppend;                       // bring back after a screen was appended
- (BOOL)isUp;                                    // it has the window, shown or hidden; NO once it was closed
+ (void)setCovered:(BOOL)covered;                // lock screen / Notification Centre / Control Centre over the app: hide, then come back
+ (NSString *)windowState;                       // none, shown, hidden, hidden under the cover (self-test log)
// Self-test only, with Settings in front: the sheet over it on a made-up picture. Nothing it writes comes from a
// model (a tap on a vibe gets made-up replies), so its layout and its buttons can be tried without spending credit.
+ (void)selfTestOpen;
// One step on that made-up sheet ("info", "vibe <name>", "top", "bottom", "scroll <points>", "look", "order", "back",
// "close", "refresh", "long", "short", "behind <bright|dark|app>", "all", "cancel", "card <n> copy|open|like|shorter|
// bolder", "last"); returns one line of what it found. Numbers and names only. A real sheet is left alone.
+ (NSString *)selfTestDo:(NSString *)what;
+ (CGRect)selfTestFrame;                         // where the sheet is on the screen (empty: none is up)
@end
