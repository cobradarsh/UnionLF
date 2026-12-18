/*  WAShared.h — Wingman for a stock iPhone (no jailbreak): what the app and its keyboard share.

    The jailbreak tweak (Wingman Plus) reads the screen from inside SpringBoard and floats a bubble over the
    app. A normal app can do neither, so this build works the way App Store reply keyboards do:
      • you take a screenshot of the chat,
      • the Wingman keyboard reads your newest screenshot(s) from Photos,
      • the same OCR, prompts and API client as the tweak write three replies,
      • a tap types the reply into the app's text box.
    Everything in this folder is compiled into BOTH the app and the keyboard extension.
                                                                       Adarsh · 2026   */

#import "Wingman.h"
#import <Photos/Photos.h>
#import "WACapture.h"

#define WA_VERSION @"1.0.12"      // keep in step with MARKETING_VERSION in project.yml

// ── colours: the palette of the Wingman Plus sheet ──
UIColor *WAHex(uint32_t rgb);
UIColor *WADyn(uint32_t dark, uint32_t light);
#define WA_ACCENT  WAHex(0x7C5CFF)
#define WA_BG      WADyn(0x17171F, 0xE9E8F0)
#define WA_CARD    WADyn(0x242432, 0xFFFFFF)
#define WA_TEXT    WADyn(0xF2F2F7, 0x15151C)
#define WA_SUBTEXT WADyn(0xA3A3B5, 0x6A6A7A)
#define WA_ERROR   WADyn(0xFF8A80, 0xC62828)
#define WA_OK      WADyn(0x7BE495, 0x2E7D32)
#define WA_WARN    WADyn(0xFFC46B, 0xB26A00)
#define WA_STROKE  [UIColor colorWithRed:0x80/255.0 green:0x80/255.0 blue:0x98/255.0 alpha:0x33/255.0]

// ── storage the app and the keyboard both see (an App Group when the signing kept it) ──
@interface WAStore : NSObject
+ (NSUserDefaults *)defaults;            // the App Group's defaults, or this process's own when there is no group
+ (BOOL)isShared;                        // YES: app and keyboard read the same store
+ (NSString *)groupID;                   // the group in use, or nil
+ (BOOL)isExtension;                     // YES inside the keyboard
+ (NSString *)sharingNote;               // one line for the status text
+ (NSBundle *)broadcastBundle;           // the screen-broadcast extension inside this copy; nil = removed, or this is not the app
+ (NSBundle *)keyboardBundle;            // the keyboard extension inside this copy of the app; nil = a signing tool removed it
+ (NSString *)signingNoteForBundle:(NSBundle *)bundle;   // the kind of profile it was signed with, and until when
+ (void)log:(NSString *)line;            // rolling log: counts and names only, never chat text or keys
+ (NSString *)logText;
+ (void)copySettingsForKeyboard;         // app: put the settings on the clipboard (this phone only, 5 minutes)
+ (BOOL)importSettingsFromClipboard;     // keyboard: take them from there; YES if they were found
+ (NSUInteger)freeMemoryMB;              // what this process may still allocate; 0 = unknown
@end

// ── the app in front: a keyboard is not told which app it types into, so you say which kind ──
@interface WMApps (Stock)
+ (void)wa_setDating:(BOOL)dating;
+ (BOOL)wa_isDating;
@end

// ── vibe order and Photo Opener styles, the same lists as the Wingman Plus sheet (tests keep them equal) ──
@interface WAVibes : NSObject
+ (NSArray<NSNumber *> *)datingModes;
+ (NSArray<NSNumber *> *)generalModes;
+ (NSArray<NSString *> *)photoStyleLabels;
+ (NSString *)photoStyleBrief:(NSInteger)i;
@end

// ── your newest screenshots, from Photos ──
@interface WAShot : NSObject
@property (nonatomic, strong) PHAsset *asset;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic) BOOL isScreenshot;
@property (nonatomic, strong) UIImage *image;            // filled by loadImagesFor:
@property (nonatomic, copy) NSString *loadProblem;       // set when Photos loading or image validation rejects it
@end

@interface WAShots : NSObject
+ (PHAuthorizationStatus)status;
+ (NSString *)statusText;                                // "full access", "limited", "not asked yet", "off"
+ (BOOL)canRead;
+ (void)requestAccess:(void(^)(PHAuthorizationStatus status))done;
+ (NSArray<WAShot *> *)latest:(NSInteger)count;          // newest first; screenshots when there are any
+ (void)thumbnailFor:(WAShot *)shot side:(CGFloat)side completion:(void(^)(UIImage *image))done;
// nil = usable. Blank/near-solid images are rejected before OCR or an API request.
+ (NSString *)validationProblemForImage:(UIImage *)image;
// Loads full-size, current, non-degraded pictures; hands back usable ones, oldest first.
+ (void)loadImagesFor:(NSArray<WAShot *> *)shots completion:(void(^)(NSArray<WAShot *> *loaded))done;
+ (UIImage *)image:(UIImage *)image withoutBottom:(CGFloat)fraction;   // cut the keyboard off a screenshot
@end

// ── screenshot(s) in, three replies out: the tweak's OCR, prompts and API client ──
@interface WAEngine : NSObject
+ (void)repliesForFrames:(NSArray<UIImage *> *)frames
                    mode:(WMReplyMode)mode
                  length:(WMReplyLength)length
                 context:(NSString *)context
              photoStyle:(NSInteger)photoStyle
                progress:(void(^)(NSString *status))progress
              completion:(void(^)(NSArray<NSString *> *replies, NSString *error))done;
+ (NSString *)readerNote;                // how screenshots are read in this process right now (status text)
@end

// ── the panel: the whole keyboard UI, also shown inside the app under "Try it here" ──
@protocol WAPanelHost <NSObject>
- (void)panelInsert:(NSString *)text;
- (void)panelDeleteBackward;
- (void)panelReturn;
- (NSString *)panelDraft;                // what is in the text box before the cursor, or nil
- (void)panelNextKeyboard;
- (BOOL)panelHasFullAccess;
@end

@interface WAPanel : UIView
- (instancetype)initWithHost:(id<WAPanelHost>)host;
- (void)panelWillAppear;
- (void)panelDidDisappear;
- (void)showReplies:(NSArray<NSString *> *)replies;      // also used by the self-test for a picture of the list
+ (CGFloat)preferredHeight;
@end
