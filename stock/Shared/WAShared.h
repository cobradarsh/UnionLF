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
#import "wa_lex.h"

#define WA_VERSION @"1.0.20"      // keep in step with MARKETING_VERSION in project.yml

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
// the keyboard's own look, the OLED Keyboard tweak's: pure black, gold letters that glow, faint gold rims
#define WA_GOLD    WAHex(0xF2CE85)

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

// ── the API keys ──
@interface WMSettings (Stock)
- (BOOL)wa_keysInKeychain;               // NO: in the settings (the keyboard has not moved them yet, or there is no group)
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
+ (NSArray<WAShot *> *)latest:(NSInteger)count;          // newest first; only screenshots taken together (see below)
+ (NSInteger)countTogether:(NSArray<NSDate *> *)dates wanted:(NSInteger)wanted;   // newest first: how many are within 3 minutes of it
+ (WAShot *)latestPicture;                               // the newest picture of any kind, or nil: only after a tap for it
+ (void)thumbnailFor:(WAShot *)shot side:(CGFloat)side completion:(void(^)(UIImage *image))done;
// nil = usable. Blank/near-solid images are rejected before OCR or an API request.
+ (NSString *)validationProblemForImage:(UIImage *)image;
// Loads current, non-degraded pictures, full size (two or three in the keyboard: as large as they are sent); hands back
// usable ones, oldest first.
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
                   shown:(NSArray<NSString *> *)shown     // Again: the replies you have already, or nil
                progress:(void(^)(NSString *status))progress
              completion:(void(^)(NSArray<NSString *> *replies, NSString *error))done;
+ (NSString *)readerNote;                // how screenshots are read in this process right now (status text)
// self-test: a read at this level was cut short (0: none, and forget them all after), the limit was set so many days
// ago; hands back the highest level allowed
+ (NSInteger)selfTestCutShortAt:(NSInteger)level daysAgo:(double)days;
@end

// ── the last replies, kept for ten minutes so that closing the keyboard does not lose them ──
@interface WALast : NSObject
@property (nonatomic, copy) NSArray<NSString *> *replies;
@property (nonatomic) WMReplyMode mode;
@property (nonatomic) BOOL longer;
@property (nonatomic) NSInteger photoStyle;
@property (nonatomic, strong) NSDate *at;                // when they came in
@property (nonatomic, copy) NSString *typed;             // the one tapped last: tapping another swaps it in the text box
+ (WALast *)current;                                     // nil: none, or older than ten minutes (then they are deleted)
- (void)keep;                                            // this is the current set from now, in memory and in a file
+ (void)forget;
+ (NSString *)path;                                      // self-test: the file
+ (void)selfTestStartAnew;                               // self-test: as if iOS had ended this process and started it again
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
- (void)keyboardClosed;                                  // the whole keyboard went away: nothing goes along to the next chat
- (void)showReplies:(NSArray<NSString *> *)replies;      // also used by the self-test for a picture of the list
- (NSString *)selfTestState;                             // "vibes" or "3 replies", then what the last-replies chip says
- (void)selfTestCallBack;                                // a tap on that chip
- (void)selfTestTapCard:(NSInteger)index;                // a tap on a reply
+ (CGFloat)preferredHeight;
// The screen as it is now, through Wingman's screen broadcast, with a keyboard this tall cut off the bottom.
// done(YES) once the picture is in; done(NO) when none came (the panel says why).
- (void)captureScreenWithKeyboardHeight:(CGFloat)height done:(void(^)(BOOL ok))done;
- (void)sayCaptureIsOff;                                 // the top row explains that the newest screenshot is used
+ (void)noteKeyboardOpened:(BOOL)fullAccess;             // the keyboard came on screen (the app's status shows it)
+ (void)noteKeyboardHeight:(CGFloat)height;              // from now the keyboard is this tall on screen; 0 = gone
@end

// ── the typing keyboard (stock 1.0.15): letters, swipe, suggestions, and the button that captures the screen ──
@protocol WAKeyboardHost <WAPanelHost>
- (NSString *)keyboardContextAfter;                      // the text after the cursor, or nil
- (void)keyboardMoveCursor:(NSInteger)offset;
- (id<UITextInputTraits>)keyboardTraits;                 // what the text box asks for: capitals, return key, kind
- (void)keyboardWantsHeight:(CGFloat)height;
- (BOOL)keyboardNeedsGlobe;                              // phones with a Home button: the keyboard shows its own globe
- (void)keyboardGlobe;
- (void)keyboardClick;                                   // the key click, when the phone has keyboard clicks on
// names from Contacts and your Text Replacements (iOS hands them to a keyboard); main queue
- (void)keyboardLexicon:(void(^)(NSDictionary<NSString *, NSString *> *replacements, NSArray<NSString *> *names))done;
@end

@class WAKeys;

// The whole keyboard: the letters (WAKeys) or the vibes (WAPanel), one at a time. It opens on the letters.
@interface WAKeyboard : UIView <WAPanelHost>
- (instancetype)initWithHost:(id<WAKeyboardHost>)host;
@property (nonatomic, readonly) CGFloat wantedHeight;
@property (nonatomic, readonly) BOOL showingVibes;
@property (nonatomic, readonly) WAPanel *panel;          // made the first time the vibes open
@property (nonatomic, readonly) WAKeys *keys;
- (void)showTyping;
- (void)showVibes;
- (void)captureThenShowVibes;                            // the button at the top right of the letters
- (void)keyboardWillAppear;
- (void)keyboardDidDisappear;
- (void)textDidChange;                                   // the app changed the text or moved the cursor
@end

@interface WAKeys : UIView
- (instancetype)initWithKeyboard:(WAKeyboard *)keyboard host:(id<WAKeyboardHost>)host;
+ (CGFloat)heightForWidth:(CGFloat)width;
- (void)keysWillAppear;
- (void)keysDidDisappear;
- (void)textDidChange;
@property (nonatomic) BOOL capturing;                    // the button pulses while the screen is being taken
- (WAKeyGeom)geometry;                                   // where the letter keys are, for the swipe decoder
// self-test (the Simulator only): type as taps would, swipe a made-up path, draw a trail for a picture
- (void)selfTestType:(NSString *)text;
- (void)selfTestTapBar:(NSInteger)i;                     // a tap on a suggestion
- (NSString *)selfTestSwipe:(NSString *)word seed:(uint32_t)seed;
- (void)selfTestShowTrail:(NSString *)word;
- (NSArray<NSString *> *)barWords;
@end

// The word list behind swipes and suggestions (Keyboard/wa_words_en.txt), and the words you keep.
@interface WAWords : NSObject
+ (instancetype)shared;                                  // starts loading the list on first use
- (BOOL)waitUntilLoaded;                                 // NO: the list is missing from this copy
- (NSString *)note;                                      // how many words, from where, how long it took
- (NSInteger)count;                                      // words in the list now, yours and names included
- (NSArray<NSString *> *)swipe:(const float *)points count:(int)count geometry:(WAKeyGeom)geometry;   // best first
- (NSArray<NSString *> *)completionsOf:(NSString *)prefix max:(NSInteger)max;
- (NSArray<NSString *> *)fixesFor:(NSString *)typed geometry:(WAKeyGeom)geometry sure:(NSString **)sure;
- (BOOL)isWord:(NSString *)word;
- (NSString *)apostropheFormOf:(NSString *)word;         // "cant" -> "can't" when that is far more common, else nil
- (void)learn:(NSString *)word;                          // kept on this phone; swipes and corrections know it from now
- (void)addNames:(NSArray<NSString *> *)names;
@end
NSString *WAMatchCase(NSString *typed, NSString *word);   // "Helo" -> "Hello", "HELO" -> "HELLO"
UIImage *WACaptureIconImage(void);                       // the camera in a ring, on the letters and the vibes
