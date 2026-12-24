/*  Wingman.h — master header
    Personal reply-assistant tweak for iOS 16.5 / RootHide + ElleKit
    Adarsh · 2026                                                    */

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

@class WMBubble, WMSheet, WMAPIClient, WMCapture, WMSettings;

// Our OWN URLSession. Never use [NSURLSession sharedSession] inside a host app:
// its delegate queue is shared with the host (WhatsApp), and our completion
// handlers running there collide with the host's notification/weak-ref locks
// (a recursive os_unfair_lock abort -> SIGTRAP). A private session runs every
// Wingman callback on our own serial queue, fully isolated from the host.
NSURLSession *WMPrivateSession(void);

// ── reply styles (one is picked per generation) ───────────
typedef NS_ENUM(NSInteger, WMReplyMode) {
    WMReplyModeAggressive = 0,
    WMReplyModeDecentRoast,
    WMReplyModeRoastedToHell,
    WMReplyModeInMyFavor,
    WMReplyModeDefendMe,
    WMReplyModeFunny,
    WMReplyModeFlirty,
    WMReplyModeGenZ,
    WMReplyModeLyrical,
    WMReplyModeExcited,
    WMReplyModeFormal,
    WMReplyModeChill,
    WMReplyModeEmojify,
    WMReplyModeRemix,
    WMReplyModeThankful,
    WMReplyModeWishing,
    WMReplyModeFacts,        // explain with valid, checkable facts (web search where available)
    WMReplyModeBackhand,     // backhanded compliment
    WMReplyModeExcuse,       // a believable, warm way out of a plan or a tense moment
    WMReplyModeFactCheck,    // disprove an accusation with facts, logic and persuasion (web search on Claude)
    WMReplyModeDefuse,       // cool a heated chat down with empathy and quiet persuasion, so it ends my way
    WMReplyModeFactsOnly,    // beat their argument with verified facts and named sources (web search on Claude)
    WMReplyModeClapback,     // the comeback that wins the exchange: their own jab flipped back on them
    WMReplyModeYoMama,       // a 'yo mama' joke built on what they just said, silly and never nasty
    WMReplyModeGotYou,       // GotYou: comfort when they are low: no jokes, no fixing, one small offer
    WMReplyModeMyBad,        // MyBad: the apology that repairs it: named plainly, no excuses, one thing I will do
    WMReplyModeKindNo,       // KindNo: a clear, kind no with no made up excuse and no false hope
    WMReplyModeNudge,        // Nudge: a polite chase for a reply, money or work someone owes me
    // dating / flirt styles (consenting adults)
    WMReplyModePlanDate,
    WMReplyModeRomance,
    WMReplyModeSeduce,
    WMReplyModeSensual,
    WMReplyModeLustful,
    WMReplyModeDirty,
    WMReplyModeIcebreaker,   // opener written from a dating profile (not a chat)
    WMReplyModePhotoOpener,  // opener from HER PHOTOS (appreciate her in the moment)
    WMReplyModeCatch,        // Catch!: the one message in her inbox she remembers (profile or chat)
    WMReplyModeBanter,       // keep it going: a light reaction + one creative, deep, open-ended question
    WMReplyModeEloquence,    // Banter with eloquence and class: at least a fifth of each reply is polished
    WMReplyModeRizz,         // smooth, effortless charm built on her picture and the chat; never a boring opener
    WMReplyModePoetic,       // how beautiful she is in her pictures, as one fresh image, never creepy
    WMReplyModeHotInHere,    // bold, cheeky, raunchy heat about the effect she has on me (never graphic)
    WMReplyModeUndead,       // bring a DEAD chat back (Reviver is for one that's cooling)
    WMReplyModeReviver,      // re-ignite a cooled conversation (attraction principles)
    WMReplyModeAlphaPower,   // commanding alpha-male persona (Massimo / Christian Grey)
    WMReplyModePhoneConvo,   // talking points for a phone call (local news and events via web search)
    WMReplyModeStupidLove,   // effortless, playful charm (Jacob in Crazy, Stupid, Love)
    WMReplyModeHilarify,     // stand-up style bits told as if they happened to me, set in Bangalore
    WMReplyModeHookSinker,   // HooknSinker: hook, line and sinker, three beats she falls for
    WMReplyModeCantTurnDown, // YouCantTurnMeDown: the ask made so good that yes is the easy answer
    WMReplyModeFeelSpecial,  // MakeHerFeelSpecial: she feels seen and chosen, through attention, not flattery
    WMReplyModeJustMe,       // JustMe: no persona, the natural reply; says what I typed, only better worded
    WMReplyModeAfterTheDate, // AfterTheDate: the first text after we met, built on a real moment from the date
    WMReplyModeRealTalk,     // RealTalk: a calm, honest answer to a serious question, the jokes dropped
    WMReplyModeThinkingOfYou,// ThinkingOfYou: good morning / good night hung on one thread from our chat
    WMReplyModeGameOn,       // GameOn: a small texting game with a playful stake
    WMReplyModeRainCheck,    // RainCheck: a plan is moved or called off, by her or by me, and the date survives
    WMReplyModeStoryReply,   // StoryReply: my reaction to her story, her status or a picture she sent
    WMReplyModeAskTheSame,   // ATS: her own question handed back to her with a hint of charm
    WMReplyModeMatchMe,      // MatchME: her whole profile read (photos, prompts, bio), one deep line on her beauty
    WMReplyModeShesPissedOff,// ShespissedOFF: she is upset with me; she is made to feel she matters, nothing planned today
    WMReplyModeGreetings,    // Greetings: the small greeting that fits the hour (morning, afternoon, evening, night)
    WMReplyModeMissU,        // Miss U: I miss her and why (the mushy part), classy and never needy
    WMReplyModeOstentatious, // Ostentatious: at least one uncommon word in every reply, used right and worn with a grin
    WMReplyModeCount
};

static WMReplyMode const WMReplyModeFirstDating = WMReplyModePlanDate;

typedef NS_ENUM(NSInteger, WMReplyLength) {
    WMReplyLengthShort = 0,
    WMReplyLengthLong
};

typedef NS_ENUM(NSInteger, WMAPIProvider) {
    WMAPIProviderClaude = 0,
    WMAPIProviderDeepSeek,
    WMAPIProviderKimi        // Moonshot Kimi (OpenAI-compatible, HAS vision)
};

typedef NS_ENUM(NSInteger, WMAppKind) {
    WMAppKindNone = 0,     // Wingman stays hidden
    WMAppKindChat,
    WMAppKindDating,
    WMAppKindManual        // picked by you in Settings (e.g. Hopr)
};

typedef NS_ENUM(NSInteger, WMRefine) { WMRefineNone = 0, WMRefineLike, WMRefineShorter, WMRefineBolder };
static NSInteger const kWMRepliesPerCall = 3;       // unless +[WMPrompts setReplyCount:] says another number
static NSInteger const kWMRepliesMost = 6;          // the most that can be asked for
static NSInteger const kWMShownMost = 10;           // replies already shown that go with a new batch, at most

// (Left out of the stock app's keyboard: an app extension has no UIApplication.)
#ifndef WM_APP_EXTENSION
// The app's current foreground scene (falls back to any window scene).
// Windows must attach to a live scene or iOS never shows them.
static inline UIWindowScene *WMActiveScene(void) {
    UIWindowScene *fallback = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        if (s.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)s;
        if (!fallback || s.activationState == UISceneActivationStateForegroundInactive)
            fallback = (UIWindowScene *)s;
    }
    return fallback;
}
#endif
static NSInteger const kWMQuickReplyCount = 5;

// ── settings ──────────────────────────────────────────────
@interface WMSettings : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) WMAPIProvider provider;        // default provider
@property (nonatomic, readonly, copy) NSString *claudeKey;
@property (nonatomic, readonly, copy) NSString *claudeModel;
@property (nonatomic, readonly) BOOL claudeSendsScreenshot;     // NO = text transcript only
@property (nonatomic, readonly, copy) NSString *deepseekKey;
@property (nonatomic, readonly, copy) NSString *deepseekModel;
@property (nonatomic, readonly, copy) NSString *deepseekEndpoint; // full .../chat/completions URL
@property (nonatomic, readonly, copy) NSString *soundLikeMe;
@property (nonatomic, readonly, copy) NSString *myCity;         // optional: where Phone Convo looks for local news
@property (nonatomic, copy) NSString *photoStyleExtra;   // transient: Photo Opener sub-style brief
@property (nonatomic, readonly) BOOL autoDetectApps;
@property (nonatomic, readonly) BOOL autoScroll;              // hold the bubble on a profile: it scrolls itself
@property (nonatomic, readonly, copy) NSArray<NSString *> *manualApps;
@property (nonatomic, readonly, copy) NSArray<NSString *> *hiddenApps;   // known by itself, but its tick was taken away
@property (nonatomic, readonly) CGFloat plusBubbleOpacity;   // Wingman Plus bubble: 1 = solid ... 0.15 = nearly see-through
@property (nonatomic, readonly) BOOL plusBubbleThemed;       // Wingman Plus bubble: drawn like the SnowBoard icon theme in use
+ (NSString *)jailbreakRoot;                                 // RootHide's hidden root (or nil): where themes and tweak settings live
@property (nonatomic, readonly) BOOL bubbleOnRight;
@property (nonatomic, readonly) CGFloat bubbleAlpha;
@property (nonatomic, readonly, copy) NSString *deepseekBaseURL;  // without /chat/completions
@property (nonatomic, readonly, copy) NSString *kimiKey;
@property (nonatomic, readonly, copy) NSString *kimiModel;
@property (nonatomic, readonly, copy) NSString *kimiBaseURL;      // without /chat/completions
@property (nonatomic, readonly, copy) NSString *kimiEndpoint;     // full .../chat/completions URL

- (void)reload;
- (NSString *)diagnostics;        // which stores were readable, what was found
- (void)clearLocalOverrides;      // forget values saved for this app only

- (NSString *)keyForProvider:(WMAPIProvider)p;
- (NSString *)modelForProvider:(WMAPIProvider)p;
- (BOOL)hasChosenModelForProvider:(WMAPIProvider)p;  // NO = still on the built-in default
+ (NSString *)keyPlace;           // where the key and the model are set, to end an error message with: "in Settings (...)"

// Each returns YES if the value was stored for ALL apps, NO if iOS only let
// this one app keep it (still works here, just not everywhere).
- (BOOL)saveKey:(NSString *)key forProvider:(WMAPIProvider)p;
- (BOOL)saveModel:(NSString *)modelID forProvider:(WMAPIProvider)p;
- (BOOL)saveProvider:(WMAPIProvider)p;   // remembers Claude vs DeepSeek
- (BOOL)setValue:(id)value forSettingKey:(NSString *)key;
@end

// ── model list from your API key ──────────────────────────
@interface WMModels : NSObject
// models = array of @{ @"id": ..., @"name": ... }, newest first for Claude.
// A successful fetch also proves the key is valid, so this doubles as Verify.
+ (void)fetchForProvider:(WMAPIProvider)p
                   force:(BOOL)force
              completion:(void(^)(NSArray<NSDictionary *> *models, NSError *err))done;
// key == nil uses the saved key; pass one to test it before saving
+ (void)fetchForProvider:(WMAPIProvider)p
                     key:(NSString *)key
                   force:(BOOL)force
              completion:(void(^)(NSArray<NSDictionary *> *models, NSError *err))done;
@end

// ── which apps get Wingman ────────────────────────────────
@interface WMApps : NSObject
+ (WMAppKind)kindForBundleID:(NSString *)bundleID;   // reads settings
+ (WMAppKind)currentKind;
+ (NSString *)currentAppName;
+ (BOOL)currentIsMessaging;                          // an app that only ever shows chats (WhatsApp, Telegram, Messages)
+ (void)setTestFrontApp:(NSString *)bundleID;        // self-test: the app a made-up chat is in; nil for the real one
@end

// ── per-app quick replies (stored in each app's own defaults) ─
@interface WMQuickReplies : NSObject
+ (NSArray<NSString *> *)repliesForCurrentApp;
+ (void)setReply:(NSString *)text atIndex:(NSInteger)idx;
+ (void)resetCurrentApp;
@end

// ── on-device chat reading (Apple Vision OCR) ─────────────
@interface WMOCR : NSObject
// "THEM: ... / ME: ..." transcript, system + encryption notices removed.
// Returns nil if nothing usable was read.
+ (void)transcriptFromFrames:(NSArray<UIImage *> *)frames
                        fast:(BOOL)fast
                  completion:(void(^)(NSString *, NSInteger))done;
+ (void)transcriptFromFrames:(NSArray<UIImage *> *)frames
                  completion:(void(^)(NSString *transcript, NSInteger messageCount))done;
+ (void)setMaxParallelPasses:(NSInteger)n;   // frames read at once: 2 by default, 1 where memory is tight
// The same, and the frames in chat order as well: screens are kept in the order they were taken, and in a chat
// that is often newest first (going back for more means scrolling up). Give `ordered` to the model, not `frames`.
+ (void)readFrames:(NSArray<UIImage *> *)frames
              fast:(BOOL)fast
        completion:(void(^)(NSString *transcript, NSInteger count, NSArray<UIImage *> *ordered))done;
// Self-test only: while set, every line Vision reads is appended with its box and what it was taken for.
+ (void)setDebugSink:(NSMutableString *)sink;
// Where the keyboard began on the screen when `frame` was captured, as a fraction of the screen's height (1: no
// keyboard was up). The tweak gets this from SpringBoard; without it the keyboard is looked for in the picture.
+ (void)noteKeyboardTop:(CGFloat)top forFrame:(UIImage *)frame;
#if WM_IN_APP
// `part` is a piece I cut out of `page` with a frame (inapp/WIPick.m; `frame`: 0 to 1 of the page). A piece does not show
// whose a message is, so the page is read in its place, and only the lines inside the frame are kept.
+ (void)notePart:(UIImage *)part of:(UIImage *)page frame:(CGRect)frame;
+ (UIImage *)pageOf:(UIImage *)part;         // nil: it is a whole screen
+ (CGRect)frameOf:(UIImage *)part;           // empty: it is a whole screen
#endif
// the ignore ruleset (also used by the prompt)
+ (BOOL)isSystemNotice:(NSString *)line;
@end

// ── screen capture ────────────────────────────────────────
@interface WMCapture : NSObject
+ (NSArray<UIImage *> *)screenshotHidingView:(UIView *)viewToHide;
+ (void)scrollCaptureHidingView:(UIView *)viewToHide
                     completion:(void(^)(NSArray<UIImage *> *frames))done;
@end

// ── floating bubble ───────────────────────────────────────
@interface WMBubble : NSObject
+ (instancetype)shared;
- (void)show;            // create or re-show (re-attaches to the live scene)
- (void)hide;            // temporary, e.g. while capturing
- (void)hideUntilReopen; // user dismissed it; comes back next time the app opens
- (void)refresh;         // called when the app becomes active
- (void)appWillEnterForeground;   // clears a user hide
@property (nonatomic, readonly) BOOL userHidden;
@property (nonatomic, strong) UIWindow *overlayWindow;
@property (nonatomic, strong) UIView   *bubbleView;
@end

// ── reply sheet ───────────────────────────────────────────
@interface WMSheet : UIViewController
- (instancetype)initWithImages:(NSArray<UIImage *> *)frames;
- (void)presentGlobally;
@end

// ── API client ────────────────────────────────────────────
@interface WMAPIClient : NSObject
+ (instancetype)shared;
- (void)generateRepliesWithProvider:(WMAPIProvider)provider
                             frames:(NSArray<UIImage *> *)frames
                         transcript:(NSString *)transcript
                            context:(NSString *)context
                               mode:(WMReplyMode)mode
                             length:(WMReplyLength)length
                         completion:(void(^)(NSArray<NSString *> *replies, NSError *err))done;
@end

// ── prompts  (edit WMPrompts.m to change reply style) ─────
@interface WMPrompts : NSObject
+ (NSString *)systemPromptWithSoundLikeMe:(NSString *)style;
+ (NSString *)userPromptForMode:(WMReplyMode)mode
                         length:(WMReplyLength)length
                        context:(NSString *)context
                     transcript:(NSString *)transcript
                      hasImages:(BOOL)hasImages
                      canSearch:(BOOL)canSearch;    // the model has web_search (Claude): In My Favor / Facts / Fact Check use it
+ (NSString *)labelForMode:(WMReplyMode)mode;
+ (NSString *)emojiForMode:(WMReplyMode)mode;
+ (BOOL)isTalkingPointsMode:(WMReplyMode)mode;     // YES: the three are notes to read (Phone Convo), not texts
+ (BOOL)isDatingMode:(WMReplyMode)mode;
// Where a chat stands, worked out from the reader's transcript in plain code (who spoke last, which of their
// messages came after my last one). It is added to the prompt so the model is told, not left to count bubbles.
+ (NSString *)standingForTranscript:(NSString *)transcript;   // nil when the text has no ME: / THEM: line
// morning / afternoon / evening / night for an hour of the day (0 to 23). Thinking Of You is told this, so a good
// morning text is never written at midnight.
+ (NSString *)partOfDayForHour:(NSInteger)hour;
+ (NSString *)selfCheck;    // one line per check, each starting ok or FAIL; made-up samples only
// Test only: another brief for one vibe, tried without a new build (the tweak's `genlive`). nil puts the real one back.
+ (void)setTestBrief:(NSString *)brief forMode:(WMReplyMode)mode;
// Self-test only: the hour (0 to 23) the prompt is told in place of the clock, so each greeting can be tried; -1 = the clock.
+ (void)setTestHour:(NSInteger)hour;
// How many replies one generation writes: kWMRepliesPerCall unless set (Wingman Plus asks for five). Phone Convo's
// call cards stay at kWMRepliesPerCall whatever is set.
+ (void)setReplyCount:(NSInteger)count;             // 1 to kWMRepliesMost; anything else puts kWMRepliesPerCall back
+ (NSInteger)replyCount;
+ (NSInteger)replyCountForMode:(WMReplyMode)mode;
// A second round on one reply the user picked: more like it, a shorter telling, a bolder telling. Set right before
// the prompt is put together and cleared right after; nil or WMRefineNone = an ordinary first round.
+ (void)setRefine:(NSString *)reply how:(WMRefine)how;
// A vibe asked for again on the same screen: the replies of it the user already has, newest first (up to
// kWMShownMost are told, each once), so the new set takes other answers, openings and jokes. nil clears it. Read
// while the prompt is put together, so it is set right before the request and cleared right after (1.0.82).
#if WM_IN_APP
+ (void)setLeftOut:(BOOL)some;                         // the pictures lack what the app keeps out of them (inapp/WIApp.m)
// The next request is about parts of my screen that I picked with a frame; nil: about whole screens. What +[WIPick about:]
// says of them, and `screens`: how many whole screens go before them, `around`: what was read on those.
+ (void)setParts:(NSDictionary *)parts;
#endif
+ (void)setShown:(NSArray<NSString *> *)replies;
@end
