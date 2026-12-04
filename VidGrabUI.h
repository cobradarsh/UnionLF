// VidGrab 2 — the parts that live on screen (apps only).
#import "VidGrab.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - what plays (VGCapture.m)

/// Puts in the three AVFoundation hooks and starts keeping the download buttons up to date.
void VGCaptureInstall(void);
NSString *VGCaptureHookSummary(void);
/// Every player layer the app has made that is still alive.
NSArray<AVPlayerLayer *> *VGKnownPlayerLayers(void);
/// What the layer's player is playing, when it is something VidGrab can save.
VGSource *_Nullable VGSourceForPlayerLayer(AVPlayerLayer *layer);
/// Where the player really fetched from, as its access log tells (newest web address first), or nil.
NSURL *_Nullable VGAccessLogURL(AVPlayerItem *item);
/// The layer's frame in its window, CGRectNull when it is not on screen in that window.
CGRect VGLayerFrameInWindow(CALayer *layer, UIWindow *window);
/// The player layer with a video under this point of the window.
AVPlayerLayer *_Nullable VGPlayerLayerAtPoint(UIWindow *window, CGPoint point);
/// The layer (a video's or a picture's) whose download button is under this point.
CALayer *_Nullable VGBadgeLayerAtPoint(UIWindow *window, CGPoint point);
/// What the button on that layer saves: its video or its picture.
VGSource *_Nullable VGSourceForBadgeLayer(CALayer *_Nullable layer);
/// The button's frame in the window (CGRectNull while it is hidden).
CGRect VGBadgeFrameInWindow(CALayer *layer, UIWindow *window);
/// Shows, hides and places the button on a layer (picture: where the layer draws it, or CGRectNull).
void VGPlaceBadge(CALayer *layer, BOOL show, CGRect picture);
BOOL VGHasBadge(CALayer *layer);
/// Buttons on videos or pictures are switched on (and VidGrab is, in this app).
BOOL VGButtonsWanted(void);
/// The view a layer belongs to (its own, or the nearest one above it).
UIView *_Nullable VGHostView(CALayer *layer);
/// YES when something opaque of the app lies over that point of the layer.
BOOL VGLayerCoveredAtPoint(CALayer *layer, UIWindow *window, CGPoint point);
/// Looks at every known layer again, soon, on the main queue. Cheap; call freely.
void VGRefreshBadgesSoon(void);
/// Keeps the buttons on their videos while the screen scrolls (call on each touch, main thread).
void VGFollowScrolling(void);

#pragma mark - pictures (VGPicture.m)

/// Hooks -[UIImageView setImage:] (and, in apps built with Texture, its display layer's
/// setContents:) to learn which layers show pictures. No hold on pictures: only the button.
void VGPicturesInstall(void);
/// Places or hides the button on every picture known (main thread; cheap enough for each frame).
void VGLayoutPictures(void);
/// Asks for VGLayoutPictures on the main queue soon, once however often it is asked.
void VGLayoutPicturesSoon(void);
NSArray<CALayer *> *VGKnownPictureLayers(void);
/// The picture a layer shows, when it is one VidGrab would put a button on.
VGSource *_Nullable VGSourceForPictureLayer(CALayer *layer);
/// A job that fetches a picture (its original where the address tells, else what is on screen).
VGJob *VGMakePictureJob(VGSource *source);
/// Tests: one line about a picture layer, and a walk through the window for anything drawn as a picture.
NSString *VGDescribePictureLayer(CALayer *layer, UIWindow *window);
void VGLogPictureScan(UIWindow *window);

#pragma mark - addresses inside an app's own objects (VGDig.m)

@interface VGDigFind : NSObject
@property (nonatomic, copy) NSString *address;               // an http(s) address
@property (nonatomic, copy) NSString *path;                  // the property names that led to it
@end

/// Every http(s) address in an object's graph (an app's own resource loader: where the video really is).
/// Only live objects of known classes are read. Main thread; bounded by objects and seconds.
NSArray<VGDigFind *> *VGDigURLs(id _Nullable root, NSUInteger maxObjects, NSTimeInterval seconds);
/// Where an app's own resource loader serves its player from, when the app keeps that address at a known place
/// (Reddit: engine.io.resourceKey, the address of the copy in its cache). Memory read only. Main thread.
NSURL *_Nullable VGLoaderSourceURL(id _Nullable delegate);
/// For a video the app plays through its own address (inAppOnly, no address known yet): the address its loader
/// serves from, so that the download can go to the full list of qualities. Main thread; does nothing otherwise.
void VGResolveInAppSource(VGSource *_Nullable source);
/// Tests: the fields of the object at a dotted path of field names from the root, and what each holds.
NSArray<NSString *> *VGDescribeFields(id _Nullable root, NSString *_Nullable path);
/// Tests: note the video addresses the app requests from now on; and what was noted.
void VGWatchRequests(void);
NSArray<NSString *> *VGWatchedRequests(void);

#pragma mark - touch (VGUI.m)

void VGGesturesInstall(void);
/// What a hold or a tap on the button does: the menu, or the action chosen in Settings.
void VGTrigger(VGSource *source, UIWindow *window, CGRect anchor);
/// The same with the action given: 0 menu, 1 save to Photos, 2 share, 3 GIF Stash.
void VGTriggerAction(VGSource *source, UIWindow *window, CGRect anchor, NSInteger action);

typedef NS_ENUM(NSInteger, VGDelivery) { VGDeliverPhotos = 1, VGDeliverShare = 2, VGDeliverStash = 3, VGDeliverNothing = 9 };

/// The window VidGrab draws in: the progress pill, menus, the share sheet. Touches elsewhere pass through.
@interface VGOverlay : NSObject
+ (void)present:(UIViewController *)controller from:(UIWindow *)window;
+ (void)dismissPresented:(void (^_Nullable)(void))completion;
+ (nullable UIViewController *)presented;
+ (void)releaseIfIdle;
+ (nullable UIWindow *)window;
@end

@interface VGPill : NSObject
+ (void)showProgress:(double)fraction text:(NSString *)text from:(nullable UIWindow *)window onCancel:(void (^_Nullable)(void))cancel;
+ (void)update:(double)fraction text:(NSString *)text;
+ (void)succeed:(NSString *)text;
+ (void)fail:(NSString *)text;
+ (void)note:(NSString *)text from:(nullable UIWindow *)window;       // a short message, no progress
+ (void)hide;
+ (NSString *)stateForLog;
@end

/// A menu whose entries can also be run by name (the tests do).
@interface VGMenu : NSObject
+ (instancetype)menuWithTitle:(nullable NSString *)title message:(nullable NSString *)message;
- (void)add:(NSString *)title run:(void (^)(void))run;
- (void)presentFrom:(UIWindow *)window anchor:(CGRect)anchor;
+ (nullable VGMenu *)current;
@property (nonatomic, readonly) NSArray<NSString *> *titles;
- (BOOL)choose:(NSString *)titlePrefix;
@end

#pragma mark - downloads (VGDeliver.m)

NSString *VGAppName(void);
void VGStartDownload(VGSource *source, VGDelivery delivery, VGVariant *_Nullable variant, UIWindow *_Nullable window);
BOOL VGDownloadRunning(void);
/// Downloads asked for while one runs wait their turn and start one after another.
NSUInteger VGQueueCount(void);
NSUInteger VGClearQueue(void);
void VGCancelDownload(void);
NSString *VGLastDownloadResult(void);

#pragma mark - tests (VGDebug.m)

/// The app's windows that carry VidGrab's recognizers, the key window first.
NSArray<UIWindow *> *VGAppWindows(void);
/// A window of the app's that VidGrab watches (not its own, not the keyboard's).
BOOL VGWindowIsWatched(UIWindow *_Nullable window);
/// The same, after giving a window of the app's its recognizers if it has none yet. Buttons are only
/// drawn where this says YES: never in the keyboard's window, where a tap on one could not be taken.
BOOL VGWatchWindow(UIWindow *_Nullable window);
/// YES for a view inside the GIF Stash Button's panel (its tiles show clips that are saved already).
BOOL VGInGifStashPanel(UIView *_Nullable view);
/// YES while a download button is drawn on the layer, in whatever window (tests count these).
BOOL VGBadgeShowing(CALayer *layer);
NSString *VGDescribeTouchAt(UIWindow *window, CGPoint point);
/// What VidGrab was asked to do since the last call (0 menu, 1 save, 2 share, 3 GIF Stash), oldest first.
NSArray<NSNumber *> *VGTakeTriggers(void);

/// Tests: a finger put down at a point of the window, held, lifted, through UIKit's own touch handling
/// (VGFinger.m, the way KIF makes touches). done: a line about how it went; nil text means it was sent.
void VGFingerPress(UIWindow *window, CGPoint point, NSTimeInterval seconds, void (^done)(NSString *_Nullable problem));

void VGDebugStart(void);

NS_ASSUME_NONNULL_END
