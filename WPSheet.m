/*  WPSheet.m — Wingman Plus reply sheet, shown as a SpringBoard overlay.

    Flow: the bubble captured the screen -> we OCR it on-device -> you pick a
    style -> Claude/DeepSeek writes 5 replies -> tap one to copy it, then paste
    it in the dating app. Settings (API key, "sound like me", which apps show the
    bubble) live behind the gear. Everything runs in SpringBoard; nothing is ever
    injected into the dating app.

    A closed sheet is not gone at once: for ten minutes the next one has a "Last replies"
    button that brings it back, also when its replies were still being written.   */

#import "WPlus.h"
#import <QuartzCore/QuartzCore.h>

NSString *const kWPVersion = @"1.0.105";

// ── palette: Classic is the Android Wingman look (purple accent, deep-night sheet / clean light sheet). The other
// palettes, and how see-through chips and cards are on a pane of glass, are WPStyle's business (WPStyle.m).
static UIColor *WPHex(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0 alpha:1];
}
#define WP_ACCENT    [WPStyle accent]
#define WP_ON_ACCENT [WPStyle onAccent]
#define WP_LINK      [WPStyle link]
#define WP_SHEET     [WPStyle sheet]
#define WP_CARD      [WPStyle card]
#define WP_FIELD     [WPStyle field]
#define WP_TEXT      [WPStyle text]
#define WP_SUBTEXT   [WPStyle subtext]
#define WP_ERROR     [WPStyle error]
#define WP_OK        [WPStyle ok]
#define WP_STROKE    [WPStyle stroke]
static CGFloat const kWPSheetTopPad = 14;

// Two chip sections, like the Android sheet: dating & flirt first (this is a dating tool), then every
// general vibe. A chip's tag is the WMReplyMode value itself.
static WMReplyMode const kWPDatingModes[] = {
    WMReplyModeIcebreaker, WMReplyModePhotoOpener, WMReplyModeMatchMe, WMReplyModeStoryReply, WMReplyModeRizz, WMReplyModePoetic, WMReplyModeCatch, WMReplyModeHookSinker, WMReplyModeBanter, WMReplyModeEloquence, WMReplyModeOstentatious, WMReplyModeAskTheSame,
    WMReplyModeGameOn,     WMReplyModeJustMe,      WMReplyModeFeelSpecial, WMReplyModeShesPissedOff, WMReplyModeRealTalk, WMReplyModeThinkingOfYou, WMReplyModeMissU, WMReplyModeGreetings,
    WMReplyModeReviver,    WMReplyModeUndead,      WMReplyModePhoneConvo,
    WMReplyModePlanDate,   WMReplyModeCantTurnDown, WMReplyModeRainCheck, WMReplyModeAfterTheDate, WMReplyModeRomance,     WMReplyModeSeduce,   WMReplyModeStupidLove,
    WMReplyModeHilarify,   WMReplyModeAlphaPower,  WMReplyModeFlirty,   WMReplyModeHotInHere, WMReplyModeSensual,
    WMReplyModeLustful,    WMReplyModeDirty
};
static WMReplyMode const kWPGeneralModes[] = {
    WMReplyModeAggressive, WMReplyModeDecentRoast, WMReplyModeRoastedToHell, WMReplyModeClapback, WMReplyModeYoMama,
    WMReplyModeInMyFavor,  WMReplyModeDefendMe,    WMReplyModeFactCheck, WMReplyModeFactsOnly, WMReplyModeDefuse, WMReplyModeMyBad, WMReplyModeGotYou,
    WMReplyModeExcuse,     WMReplyModeKindNo,      WMReplyModeNudge,    WMReplyModeFunny,
    WMReplyModeGenZ,       WMReplyModeLyrical,     WMReplyModeExcited,  WMReplyModeThankful,
    WMReplyModeWishing,    WMReplyModeFormal,      WMReplyModeChill,    WMReplyModeEmojify,
    WMReplyModeRemix,      WMReplyModeFacts,       WMReplyModeBackhand
};
static NSInteger const kWPDatingCount  = sizeof(kWPDatingModes)/sizeof(kWPDatingModes[0]);
static NSInteger const kWPGeneralCount = sizeof(kWPGeneralModes)/sizeof(kWPGeneralModes[0]);

// Photo Opener sub-styles — a little sub-menu under the vibe when Photo Opener is picked.
// The brief is appended to the Photo Opener prompt via WMSettings.photoStyleExtra.
static NSString *const kWPPhotoStyleLabels[] = {
    @"Combination", @"Classy", @"Bold", @"Flirty", @"Cheeky", @"Story", @"Witty"
};
static NSInteger const kWPPhotoStyleCount = sizeof(kWPPhotoStyleLabels)/sizeof(kWPPhotoStyleLabels[0]);
static NSString *WPPhotoStyleBrief(NSInteger i) {
    switch (i) {
        case 1: return @"FLAVOUR — refined and eloquent: graceful, polished wording with a touch of poetry, like a "
                        "well-read man with taste; still all three steps, never flowery.";
        case 2: return @"FLAVOUR — bold and alpha: confident and direct, owning the admiration (her look, her figure and "
                        "the way she carries herself in that shot, tastefully), then the outshine line and a confident "
                        "close that leads; never crude.";
        case 3: return @"FLAVOUR — flirty: charming and a little teasing, a playful spark in the compliments and the "
                        "outshine line, ending on a flirty but warm invitation to know her more.";
        case 4: return @"FLAVOUR — cheeky: a playful mock complaint that the background never stood a chance against her, "
                        "a grin in every line, still warm and still all three steps.";
        case 5: return @"FLAVOUR — story spin: paint the moment in the photo like a tiny scene (the light, her smile, the "
                        "place around her) before the outshine line and the warm close.";
        case 6: return @"FLAVOUR — witty: clever, fresh phrasing in the compliments and in the outshine line (no stock "
                        "lines), warmth intact, and the warm close at the end.";
        default: return @"FLAVOUR — the full blend: warm and sincere with a light, playful touch, following the three "
                        "steps exactly (her beauty in detail, how she outshines the background, the warm close).";
    }
}

static UIWindow *gWPWindow;   // strong ref so the overlay isn't deallocated while up

// What the context box asks for. A few vibes are only as good as what is typed here: the phone cannot know what
// happened on a date, what I got wrong or what my honest answer is. (Kept below gWPWindow on purpose: everything
// above it is copied into the stock app's WAVibes.m.)
static NSString *WPContextHint(WMReplyMode mode) {
    switch (mode) {
        case WMReplyModeJustMe:        return @"What I want to say (optional)…";
        case WMReplyModeAfterTheDate:  return @"A moment from the date, a joke…";
        case WMReplyModeRealTalk:      return @"My honest answer, in a few words…";
        case WMReplyModeMyBad:         return @"What I got wrong, the real reason…";
        case WMReplyModeKindNo:        return @"What I am saying no to, and why…";
        case WMReplyModeRainCheck:     return @"New day or time, the real reason…";
        case WMReplyModeStoryReply:    return @"What her story shows (optional)…";
        case WMReplyModeNudge:         return @"What they owe me, since when…";
        case WMReplyModeGotYou:        return @"What they are going through…";
        case WMReplyModeThinkingOfYou: return @"What she has on today (optional)…";
        case WMReplyModeAskTheSame:    return @"My own answer (optional)…";
        case WMReplyModeMatchMe:       return @"Something about me (optional)…";
        case WMReplyModeShesPissedOff: return @"What upset her, what I can promise…";
        case WMReplyModeGreetings:     return @"Something about her day (optional)…";
        case WMReplyModeMissU:         return @"What I miss about her (optional)…";
        case WMReplyModeOstentatious:  return @"A word to show off (optional)…";
        default:                       return @"Context (optional): the situation, what I want to say…";
    }
}

// How bright a picture is, 0 to 1, from the given fraction of its height down: half its mean, half where its
// brightest tenth starts, so a white page with dark writing on it still counts as bright. Below 0: no picture.
static CGFloat WPBrightness(UIImage *img, CGFloat fromFraction) {
    enum { BW = 24, BH = 52 };
    if (!img.CGImage) return -1;
    uint8_t px[BW * BH * 4];
    memset(px, 0, sizeof(px));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, BW, BH, 8, BW * 4, cs,
                                             (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return -1;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, BW, BH), img.CGImage);       // row 0 of px is the top of the picture
    CGContextRelease(ctx);
    int first = (int)lround(MAX(0.0, MIN(0.9, fromFraction)) * BH), hist[32] = { 0 }, n = 0;
    double sum = 0;
    for (int row = first; row < BH; row++)
        for (int col = 0; col < BW; col++) {
            const uint8_t *p = px + (row * BW + col) * 4;
            double l = (0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]) / 255.0;
            sum += l;
            hist[MIN(31, (int)(l * 32))]++;
            n++;
        }
    if (n == 0) return -1;
    int seen = 0, bin = 31;
    for (; bin > 0; bin--) { seen += hist[bin]; if (seen * 10 >= n) break; }
    return (CGFloat)(0.5 * sum / n + 0.5 * (bin + 0.5) / 32.0);
}

// The built-in lists as arrays (WPStyle puts them in the order picked in Settings), and a chip's words.
static NSArray<NSNumber *> *WPModeList(const WMReplyMode *modes, NSInteger n) {
    NSMutableArray<NSNumber *> *a = [NSMutableArray arrayWithCapacity:(NSUInteger)n];
    for (NSInteger i = 0; i < n; i++) [a addObject:@((NSInteger)modes[i])];
    return a;
}
static NSArray<NSNumber *> *WPAllModes(void) {
    return [WPModeList(kWPDatingModes, kWPDatingCount)
            arrayByAddingObjectsFromArray:WPModeList(kWPGeneralModes, kWPGeneralCount)];
}
static NSString *WPVibeTitle(WMReplyMode md) {
    return [NSString stringWithFormat:@"%@ %@", [WMPrompts emojiForMode:md], [WMPrompts labelForMode:md]];
}
// Rows of the pages behind the sheet, in the palette's colours.
static void WPThemeCell(UITableViewCell *c) {
    c.backgroundColor = WP_CARD;
    c.textLabel.textColor = WP_TEXT;
    c.detailTextLabel.textColor = WP_SUBTEXT;
}
// A dark palette keeps the sheet and its pages dark whatever the phone is set to; Classic follows the phone.
static void WPApplyDark(void);

// The sheet belongs to the app it was opened over. Once that app leaves the front (home screen, app switcher,
// another app, the lock screen) the sheet closes itself; up to 1.0.24 it stayed up over whatever came next.
// Two misses in a row are needed, so one odd answer from SpringBoard can't close it.
static NSTimeInterval const kWPHostCheckSeconds = 0.3;

// A key-capable window: a plain overlay UIWindow in SpringBoard won't bring up the
// keyboard. canBecomeKeyWindow + makeKeyAndVisible makes it key, and WPFocus asks
// SpringBoard for keyboard focus while the sheet is up (without that the app in front
// keeps the keyboard). The clipboard "Paste" buttons stay as a fallback.
@interface WPSheetWindow : WPOverlayWindow
@end
@implementation WPSheetWindow
- (BOOL)canBecomeKeyWindow { return YES; }
#if WM_IN_APP
- (void)makeKeyAndVisible { [WPFocus noteAppWindow]; [super makeKeyAndVisible]; }   // who gets the keyboard back afterwards
#endif
@end

// Ask SpringBoard for keyboard focus on the next run-loop turn, once the sheet window is
// really on screen; skipped if the sheet was closed or hidden again in the meantime.
static void WPTakeKeyboardSoon(void) {
    UIWindow *w = gWPWindow;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (w && gWPWindow == w && !w.hidden) [WPFocus takeKeyboardForWindow:w];
    });
}

// The lock screen, Notification Centre or Control Centre over the app: nothing of the sheet may show there (the
// replies are private, and up to 1.0.58 it sat on top of the notifications). The window is hidden, not closed,
// and comes back once the cover has gone and the app it was opened over is still in front.
static BOOL gWPCovered;       // something lies over the app right now (told by the bubble's visibility check)
static BOOL gWPCoverHid;      // the sheet window is hidden for that reason and no other

// The sheet closed last. Its replies are paid for, and up to 1.0.104 they were gone with it: another app in front for
// a second or a tap beside the sheet was enough, even while they were still being written. It is kept in memory only
// (nothing of it is written to disk) and for ten minutes; the next sheet has a button that brings it back.
static WPSheet *gWPLast;
static CFAbsoluteTime gWPLastAt;                      // when it was closed, or when its last replies came in
static NSTimeInterval const kWPLastFor = 600;

static void WPShowAfterCover(void) {
    gWPCoverHid = NO;
    if (!gWPWindow) return;
    gWPWindow.hidden = NO;
    [gWPWindow makeKeyAndVisible];
    WPTakeKeyboardSoon();
}

static void WPApplyDark(void) {
    gWPWindow.overrideUserInterfaceStyle = [WPStyle forcesDark] ? UIUserInterfaceStyleDark : UIUserInterfaceStyleUnspecified;
    UINavigationController *nav = (UINavigationController *)gWPWindow.rootViewController;
    if ([nav isKindOfClass:[UINavigationController class]]) nav.navigationBar.tintColor = WP_LINK;   // Back, Reset
}

// The look page and the order page (further down) are opened from Settings and from the sheet itself.
@interface WPLookVC : UIViewController
@end
@interface WPVibeOrderVC : UITableViewController
@end

#pragma mark - app picker

@interface WPAppPickerVC : UITableViewController
@end
@implementation WPAppPickerVC {
    NSArray<NSDictionary *> *_apps;
    NSArray<NSString *> *_recent;          // exact bundle ids SpringBoard recently reported in front
    NSMutableSet<NSString *> *_chosen, *_hidden;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Show bubble over…";
    self.tableView.backgroundColor = WP_SHEET;
    _apps = [WPHost installedApps];
    _recent = [WPHost recentFrontmostApps];
    _chosen = [NSMutableSet setWithArray:[WMSettings shared].manualApps];
    _hidden = [NSMutableSet setWithArray:[WMSettings shared].hiddenApps];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self action:@selector(_done)];
}
- (void)_done { [self.navigationController popViewControllerAnimated:YES]; }     // kept as the page goes
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self _keepTyped];
}
// Done, Back, or the sheet closing with this page open.
- (void)_keepTyped {
    WMSettings *s = [WMSettings shared];
    if (!self.isViewLoaded) return;
    if (![_hidden isEqualToSet:[NSSet setWithArray:s.hiddenApps]]) [s setValue:_hidden.allObjects forSettingKey:@"hiddenApps"];
    if ([_chosen isEqualToSet:[NSSet setWithArray:s.manualApps]]) return;
    [s setValue:_chosen.allObjects forSettingKey:@"manualApps"];
    // Your picks ADD to the built-in chat/dating list. (This used to switch auto-detection OFF, so picking
    // one extra app silently hid the bubble everywhere else.)
    [s setValue:@YES forSettingKey:@"autoDetectApps"];
}
// A chat or dating app Wingman knows by itself, and that is not one of your own picks.
- (BOOL)_builtIn:(NSString *)bid {
    WMAppKind kind = [WMApps kindForBundleID:bid];
    return ![_chosen containsObject:bid] && (kind == WMAppKindChat || kind == WMAppKindDating);
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"Recently in front" : @"All apps";
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s != 0) return @"A grey tick means the bubble shows there by itself. Tap it to hide the bubble in that app. To bring it back, open this list over another app: Messages always has the bubble.";
    return _recent.count
        ? @"Exactly as SpringBoard reports them. If an app doesn't get the bubble, open it, come back here and tick it in this list: that works whatever its bundle ID is (TrollStore and dual builds often have unusual ones)."
        : @"Nothing yet. Open the app once, then come back here and tick it.";
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return s == 0 ? _recent.count : _apps.count; }
- (NSString *)_bidAt:(NSIndexPath *)ip { return ip.section == 0 ? _recent[ip.row] : _apps[ip.row][@"id"]; }
- (NSString *)_nameFor:(NSString *)bid {
    for (NSDictionary *a in _apps) if ([a[@"id"] isEqualToString:bid]) return a[@"name"];
    return bid;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"c"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    NSString *bid = [self _bidAt:ip];
    BOOL picked = [_chosen containsObject:bid], builtIn = [self _builtIn:bid], hidden = builtIn && [_hidden containsObject:bid];
    WPThemeCell(c);
    c.textLabel.text = [self _nameFor:bid];
    c.detailTextLabel.text = hidden ? [bid stringByAppendingString:@"   ·  hidden"]
                           : builtIn ? [bid stringByAppendingString:@"   ·  built-in"] : bid;
    c.detailTextLabel.textColor = WP_SUBTEXT;
    c.accessoryType = (picked || (builtIn && !hidden)) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.tintColor = builtIn ? WP_SUBTEXT : WP_LINK;        // grey tick = on by itself, accent = your pick
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSString *bid = [self _bidAt:ip];
    NSMutableSet<NSString *> *set = [self _builtIn:bid] ? _hidden : _chosen;
    if ([set containsObject:bid]) [set removeObject:bid]; else [set addObject:bid];
    [t reloadData];                       // the same app can appear in both sections
    [t deselectRowAtIndexPath:ip animated:YES];
}
@end

#pragma mark - settings

// The models this key can use, for the provider picked in Settings. Opens any time from "Choose model",
// not only after Save & verify (that one-off action sheet was the only way to change it before 1.0.39).
@interface WPModelPickerVC : UITableViewController
- (instancetype)initWithProvider:(WMAPIProvider)p;
@end
@implementation WPModelPickerVC {
    WMAPIProvider _p;
    NSArray<NSDictionary *> *_models;
    NSString *_note;
}
- (instancetype)initWithProvider:(WMAPIProvider)p {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) { _p = p; _note = @"Loading the models your key can use…"; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Model";
    self.tableView.backgroundColor = WP_SHEET;
    NSString *cur = [[WMSettings shared] modelForProvider:_p];
    _models = @[ @{ @"id": cur, @"name": cur } ];                 // until the list arrives
    __weak typeof(self) ws = self;
    [WMModels fetchForProvider:_p force:NO completion:^(NSArray<NSDictionary *> *models, NSError *err) {
        WPModelPickerVC *ss = ws;
        if (!ss) return;
        if (models.count) {
            ss->_models = models;
            ss->_note = [NSString stringWithFormat:@"%lu models on this key. Tap one to use it.", (unsigned long)models.count];
        } else {
            ss->_note = err.localizedDescription ?: @"Couldn't load the model list.";
        }
        [ss.tableView reloadData];
    }];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:NO animated:animated];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)_models.count; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s { return _note; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"m"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"m"];
    NSDictionary *m = _models[(NSUInteger)ip.row];
    BOOL old = [m[@"lifecycle"] isEqual:@"deprecated"];
    WPThemeCell(c);
    c.textLabel.text = m[@"name"];
    c.detailTextLabel.text = old ? [m[@"id"] stringByAppendingString:@"   ·  deprecated"] : m[@"id"];
    c.detailTextLabel.textColor = WP_SUBTEXT;
    c.accessoryType = [m[@"id"] isEqual:[[WMSettings shared] modelForProvider:_p]]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.tintColor = WP_LINK;
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [[WMSettings shared] saveModel:_models[(NSUInteger)ip.row][@"id"] forProvider:_p];
    [t reloadData];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@interface WPSettingsVC : UIViewController <UITextFieldDelegate, UITextViewDelegate>
@end
@implementation WPSettingsVC {
    UISegmentedControl *_provider;
    UITextField *_key, *_city;
    UITextView  *_style;
    UILabel     *_status, *_model, *_transLabel, *_themeNote;
    UIImageView *_bubbleSample;
    WMAPIProvider _keyOf;                  // whose key the field shows
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Settings";
    self.view.backgroundColor = WP_SHEET;
    self.view.tintColor = WP_LINK;
    WMSettings *s = [WMSettings shared]; [s reload];

    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    sc.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    sc.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways;
    [self.view addSubview:sc];
    CGFloat W = self.view.bounds.size.width, m = 16, y = 16;

    _provider = [[UISegmentedControl alloc] initWithItems:@[@"Claude", @"DeepSeek", @"Kimi"]];
    _provider.frame = CGRectMake(m, y, W-2*m, 34);
    _provider.selectedSegmentIndex = (NSInteger)s.provider;
    [_provider addTarget:self action:@selector(_providerChanged) forControlEvents:UIControlEventValueChanged];
    [sc addSubview:_provider]; y += 48;

    _key = [[UITextField alloc] initWithFrame:CGRectMake(m, y, W-2*m, 40)];
    _key.borderStyle = UITextBorderStyleRoundedRect;
    _key.placeholder = @"Paste API key";
    _key.secureTextEntry = YES; _key.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _key.autocorrectionType = UITextAutocorrectionTypeNo; _key.delegate = self;
    _keyOf = s.provider;
    _key.text = [s keyForProvider:_keyOf];
    [sc addSubview:_key]; y += 48;

    // The keyboard is unreliable in a SpringBoard overlay, so offer a no-keyboard
    // path: copy the key anywhere (e.g. Notes), then tap this to paste it in.
    UIButton *paste = [UIButton buttonWithType:UIButtonTypeSystem];
    paste.frame = CGRectMake(m, y, W-2*m, 36);
    paste.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [paste setTitle:@"📋  Paste key from clipboard" forState:UIControlStateNormal];
    [paste addTarget:self action:@selector(_pasteKey) forControlEvents:UIControlEventTouchUpInside];
    [sc addSubview:paste]; y += 44;

    UIButton *verify = [UIButton buttonWithType:UIButtonTypeSystem];
    verify.frame = CGRectMake(m, y, W-2*m, 40);
    verify.backgroundColor = WP_ACCENT;
    [verify setTitleColor:WP_ON_ACCENT forState:UIControlStateNormal];
    verify.layer.cornerRadius = 8;
    [verify setTitle:@"Save & verify key" forState:UIControlStateNormal];
    [verify addTarget:self action:@selector(_verify) forControlEvents:UIControlEventTouchUpInside];
    [sc addSubview:verify]; y += 48;

    _model = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 20)];
    _model.font = [UIFont systemFontOfSize:13]; _model.textColor = WP_SUBTEXT;
    _model.text = [NSString stringWithFormat:@"Model: %@", [s modelForProvider:s.provider]];
    [sc addSubview:_model]; y += 24;

    UIButton *pick = [UIButton buttonWithType:UIButtonTypeSystem];
    pick.frame = CGRectMake(m, y, W-2*m, 36);
    pick.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    pick.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [pick setTitle:@"Choose model…" forState:UIControlStateNormal];
    [pick addTarget:self action:@selector(_chooseModel) forControlEvents:UIControlEventTouchUpInside];
    [sc addSubview:pick]; y += 42;

    _status = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 20)];
    _status.font = [UIFont systemFontOfSize:13]; _status.textColor = WP_SUBTEXT;
    [sc addSubview:_status]; y += 28;

    // Colours, the glass background, what a tap on a vibe does, how many replies, the order of the vibes.
    UIButton *look = [UIButton buttonWithType:UIButtonTypeSystem];
    look.frame = CGRectMake(m, y, W-2*m, 40);
    look.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    look.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [look setTitle:@"Look, glass and vibe order…" forState:UIControlStateNormal];
    [look addTarget:self action:@selector(_openLook) forControlEvents:UIControlEventTouchUpInside];
    [sc addSubview:look]; y += 48;

    UILabel *sl = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 20)];
    sl.text = @"Sound like me (optional)"; sl.font = [UIFont boldSystemFontOfSize:14];
    [sc addSubview:sl]; y += 26;
    _style = [[UITextView alloc] initWithFrame:CGRectMake(m, y, W-2*m, 80)];
    _style.layer.borderColor = WP_STROKE.CGColor; _style.layer.borderWidth = 1;
    _style.layer.cornerRadius = 8; _style.font = [UIFont systemFontOfSize:15];
    _style.text = s.soundLikeMe;
    [sc addSubview:_style]; y += 92;

    UILabel *cl = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 20)];
    cl.text = @"My city (optional, for Phone Convo's local news)"; cl.font = [UIFont boldSystemFontOfSize:14];
    [sc addSubview:cl]; y += 26;
    _city = [[UITextField alloc] initWithFrame:CGRectMake(m, y, W-2*m, 40)];
    _city.borderStyle = UITextBorderStyleRoundedRect;
    _city.placeholder = @"The city you live in";
    _city.autocorrectionType = UITextAutocorrectionTypeNo; _city.delegate = self;
    _city.text = s.myCity;
    [sc addSubview:_city]; y += 52;

    UILabel *al = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m-64, 44)];
    al.text = @"Hold 🪽 on a profile to scroll it for me"; al.font = [UIFont systemFontOfSize:15]; al.numberOfLines = 2;
#if WM_IN_APP
    al.text = @"A tap on a reply puts it into the message box";      // (nothing scrolls by itself in here)
#endif
    [sc addSubview:al];
    UISwitch *auto_ = [[UISwitch alloc] init];
    CGSize sw = auto_.intrinsicContentSize;
    auto_.frame = CGRectMake(W - m - sw.width, y + (44 - sw.height) / 2, sw.width, sw.height);
    auto_.on = s.autoScroll; auto_.onTintColor = WP_ACCENT;
#if WM_IN_APP
    auto_.on = [WIApp typesReplies];
    [auto_ addTarget:self action:@selector(_typesChanged:) forControlEvents:UIControlEventValueChanged];
#else
    [auto_ addTarget:self action:@selector(_autoScrollChanged:) forControlEvents:UIControlEventValueChanged];
#endif
    [sc addSubview:auto_]; y += 52;

    // The floating bubble: how see-through it is, and whether it is drawn like the icon theme in use. A sample
    // sits on a patch of colour so the transparency shows.
    UILabel *bh = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 20)];
    bh.text = @"Floating bubble"; bh.font = [UIFont boldSystemFontOfSize:14];
    [sc addSubview:bh]; y += 28;
    UIView *patch = [[UIView alloc] initWithFrame:CGRectMake(W - m - 68, y, 68, 68)];
    patch.layer.cornerRadius = 14; patch.clipsToBounds = YES;
    CAGradientLayer *pg = [CAGradientLayer layer];
    pg.frame = patch.bounds;
    pg.colors = @[ (id)WPHex(0x4FC3F7).CGColor, (id)WPHex(0xF06292).CGColor, (id)WPHex(0xFFD54F).CGColor ];
    pg.startPoint = CGPointMake(0, 0); pg.endPoint = CGPointMake(1, 1);
    [patch.layer addSublayer:pg];
    [sc addSubview:patch];
    _bubbleSample = [[UIImageView alloc] initWithFrame:CGRectMake(8, 8, 52, 52)];
    [patch addSubview:_bubbleSample];
    _transLabel = [[UILabel alloc] initWithFrame:CGRectMake(m, y + 4, W-2*m-80, 20)];
    _transLabel.font = [UIFont systemFontOfSize:15];
    [sc addSubview:_transLabel];
    UISlider *tr = [[UISlider alloc] initWithFrame:CGRectMake(m, y + 32, W-2*m-80, 32)];
    tr.minimumValue = 0; tr.maximumValue = 0.85; tr.value = (float)(1 - s.plusBubbleOpacity);
    tr.minimumTrackTintColor = WP_ACCENT;
    [tr addTarget:self action:@selector(_transparencyMoved:) forControlEvents:UIControlEventValueChanged];
    [tr addTarget:self action:@selector(_transparencySet:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [sc addSubview:tr]; y += 80;
#if !WM_IN_APP                          // no icon themes and no other apps in here
    UILabel *tl = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m-64, 22)];
    tl.text = @"Match my icon theme"; tl.font = [UIFont systemFontOfSize:15];
    [sc addSubview:tl];
    _themeNote = [[UILabel alloc] initWithFrame:CGRectMake(m, y + 22, W-2*m-64, 18)];
    _themeNote.font = [UIFont systemFontOfSize:12]; _themeNote.textColor = WP_SUBTEXT;
    [sc addSubview:_themeNote];
    UISwitch *match = [[UISwitch alloc] init];
    CGSize ms = match.intrinsicContentSize;
    match.frame = CGRectMake(W - m - ms.width, y + (40 - ms.height) / 2, ms.width, ms.height);
    match.on = s.plusBubbleThemed; match.onTintColor = WP_ACCENT;
    [match addTarget:self action:@selector(_themeMatchChanged:) forControlEvents:UIControlEventValueChanged];
    [sc addSubview:match]; y += 52;
#endif
    [self _showBubbleSample:(CGFloat)tr.value];

#if WM_IN_APP
    UILabel *where = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 36)];
    where.text = [WIApp settingsNote];
    where.font = [UIFont systemFontOfSize:12]; where.textColor = WP_SUBTEXT; where.numberOfLines = 2;
    [sc addSubview:where]; y += 44;
#else
    UIButton *apps = [UIButton buttonWithType:UIButtonTypeSystem];
    apps.frame = CGRectMake(m, y, W-2*m, 40);
    [apps setTitle:@"Choose apps that show the bubble…" forState:UIControlStateNormal];
    apps.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [apps addTarget:self action:@selector(_pickApps) forControlEvents:UIControlEventTouchUpInside];
    [sc addSubview:apps]; y += 48;
#endif

    sc.contentSize = CGSizeMake(W, y + 20);

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self action:@selector(_save)];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:NO animated:animated];   // the sheet hides it
    if (_provider) _model.text = [NSString stringWithFormat:@"Model: %@", [[WMSettings shared] modelForProvider:[self _p]]];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self _keepTyped];
}
// However the page is left: Done, Back, another page, or the sheet closing with it. (Up to 1.0.104 only Done kept it.)
- (void)_keepTyped {
    if (!self.isViewLoaded) return;
    WMSettings *s = [WMSettings shared];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *style = [_style.text stringByTrimmingCharactersInSet:ws] ?: @"", *city = [_city.text stringByTrimmingCharactersInSet:ws] ?: @"";
    [self _keepKey];
    if (![style isEqualToString:s.soundLikeMe]) [s setValue:style forSettingKey:@"soundLikeMe"];
    if (![city isEqualToString:s.myCity]) [s setValue:city forSettingKey:@"myCity"];
}
// A new key, for the provider the field was showing. Only what looks like one: a stray key press empties hidden text
// and leaves one letter, and the clipboard may hold other text. (Done and Save & verify take whatever is there.)
- (void)_keepKey {
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *typed = [_key.text stringByTrimmingCharactersInSet:ws];
    if (typed.length < 20 || [typed rangeOfCharacterFromSet:ws].location != NSNotFound) return;
    WMSettings *s = [WMSettings shared];
    if (![typed isEqualToString:[s keyForProvider:_keyOf]]) [s saveKey:typed forProvider:_keyOf];
}
- (void)_chooseModel {
    [self _keepKey];                       // the list needs the key
    [self.navigationController pushViewController:[[WPModelPickerVC alloc] initWithProvider:[self _p]] animated:YES];
}
- (void)_autoScrollChanged:(UISwitch *)sw { [[WMSettings shared] setValue:@(sw.on) forSettingKey:@"autoScroll"]; }
#if WM_IN_APP
- (void)_typesChanged:(UISwitch *)sw { [WIApp setTypesReplies:sw.on]; }
#endif
// The sample bubble, its transparency in words, and which theme (if any) it is drawn like.
- (void)_showBubbleSample:(CGFloat)transparency {
    _bubbleSample.image = [WPLook bubbleImageOfSize:52 recording:NO];
    _bubbleSample.alpha = 1 - transparency;
    _transLabel.text = [NSString stringWithFormat:@"Transparency  %d%%", (int)lround(transparency * 100)];
    NSString *theme = [WPLook themeName];
    if (theme) _themeNote.text = [@"Drawn like " stringByAppendingString:theme];
    else _themeNote.text = [WMSettings shared].plusBubbleThemed ? @"No SnowBoard icon theme found: classic look"
                                                               : @"Classic Wingman look";
}
- (void)_transparencyMoved:(UISlider *)sl { [self _showBubbleSample:(CGFloat)sl.value]; }
- (void)_transparencySet:(UISlider *)sl {                  // saved when the finger lifts, not on every step
    [[WMSettings shared] setValue:@(1 - sl.value) forSettingKey:@"plusBubbleOpacity"];
    [[WPBubble shared] refreshLook];
}
- (void)_themeMatchChanged:(UISwitch *)sw {
    [[WMSettings shared] setValue:@(sw.on) forSettingKey:@"plusBubbleThemed"];
    [WPLook reload];
    [[WPBubble shared] refreshLook];
    [self _showBubbleSample:1 - _bubbleSample.alpha];
}
- (void)_providerChanged {
    WMSettings *s = [WMSettings shared];
    WMAPIProvider p = [self _p];
    [self _keepKey];                    // typed for the provider before
    [s saveProvider:p];                 // the segmented control IS the active-provider picker
    _keyOf = p;
    _key.text = [s keyForProvider:p];
    _model.text = [NSString stringWithFormat:@"Model: %@", [s modelForProvider:p]];
    _status.text = @"";
}
- (void)_pasteKey {
    NSString *c = [[UIPasteboard generalPasteboard].string
                   stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (c.length) {
        _key.text = c;
        _status.textColor = WP_SUBTEXT;
        _status.text = @"Pasted. Now tap Save & verify key.";
    } else {
        _status.textColor = WP_ERROR;
        _status.text = @"Clipboard empty — copy your key (e.g. in Notes) first.";
    }
}
- (WMAPIProvider)_p { return (WMAPIProvider)_provider.selectedSegmentIndex; }
- (void)_verify {
    [_key resignFirstResponder];
    WMAPIProvider p = [self _p];
    WMSettings *s = [WMSettings shared];
    [s saveProvider:p];
    [s saveKey:_key.text forProvider:p];
    _status.textColor = WP_SUBTEXT;
    _status.text = @"Verifying…";
    [WMModels fetchForProvider:p force:YES completion:^(NSArray<NSDictionary *> *models, NSError *err) {
        if (err || models.count == 0) {
            self->_status.textColor = WP_ERROR;
            self->_status.text = err ? err.localizedDescription : @"No models returned.";
            return;
        }
        // None chosen yet: the built-in default if this key has it. Only without it the first of the list, which is
        // the newest and may be the most expensive one (up to 1.0.104 that was always the one saved).
        if (![s hasChosenModelForProvider:p]) {
            NSString *want = [s modelForProvider:p], *pick = models.firstObject[@"id"];
            for (NSDictionary *m in models) if ([m[@"id"] isEqual:want]) { pick = want; break; }
            [s saveModel:pick forProvider:p];
        }
        self->_status.textColor = WP_OK;
        self->_status.text = [NSString stringWithFormat:@"Key OK — %lu models.", (unsigned long)models.count];
        self->_model.text = [NSString stringWithFormat:@"Model: %@", [s modelForProvider:p]];
        [self _chooseModel];
    }];
}
- (void)_pickApps { [self.navigationController pushViewController:[WPAppPickerVC new] animated:YES]; }
- (void)_openLook { [self.navigationController pushViewController:[WPLookVC new] animated:YES]; }
- (void)_save {
    WMSettings *s = [WMSettings shared];
    [s saveProvider:[self _p]];
    [s saveKey:_key.text forProvider:[self _p]];
    [self.navigationController popViewControllerAnimated:YES];       // the rest is kept as the page goes
}
@end

#pragma mark - look

// One tile of the colour picker: the palette's six colours as bands, dark at the top, the accent at the bottom.
static UIImage *WPPaletteImage(NSInteger index, CGSize size) {
    NSArray<UIColor *> *colours = [WPStyle paletteColours:index];
    if (size.width < 1 || size.height < 1 || colours.count == 0) return nil;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        CGFloat band = size.height / (CGFloat)colours.count;
        for (NSUInteger i = 0; i < colours.count; i++) {
            [colours[i] setFill];
            UIRectFill(CGRectMake(0, band * (CGFloat)i, size.width, band + 0.5));
        }
    }];
}

// Colours, the glass background, what a tap on a vibe does, how many replies are written, the order of the vibes.
// The page is itself a pane of the glass it sets, over the app: what the sliders do shows while they move.
@implementation WPLookVC {
    WPGlassView *_glass;
    UIScrollView *_sc;
    UIView *_content;
    UISlider *_blur, *_clear;
    UILabel *_blurLabel, *_clearLabel;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Look";
    self.view.backgroundColor = UIColor.clearColor;
    UIViewAutoresizing fill = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _glass = [[WPGlassView alloc] initWithFrame:self.view.bounds];
    _glass.autoresizingMask = fill;
    _glass.rimless = YES;
    [self.view addSubview:_glass];
    _sc = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _sc.autoresizingMask = fill;
    _sc.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentAlways;
    _sc.alwaysBounceVertical = YES;
    [self.view addSubview:_sc];
    _content = [[UIView alloc] initWithFrame:CGRectZero];
    [_sc addSubview:_content];
    [self setContentScrollView:_sc forEdge:NSDirectionalRectEdgeTop];    // the bar turns solid once rows pass under it
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:NO animated:animated];   // the sheet hides it
    [self _build];                                   // also on the way back from the order page: its name shows here
}

- (CGFloat)_head:(NSString *)t at:(CGFloat)y {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, y, self.view.bounds.size.width - 32, 20)];
    l.text = t;
    l.font = [UIFont boldSystemFontOfSize:14];
    l.textColor = WP_TEXT;
    [_content addSubview:l];
    return y + 30;
}
- (CGFloat)_note:(NSString *)t at:(CGFloat)y {
    CGFloat w = self.view.bounds.size.width - 32;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, y, w, 18)];
    l.text = t;
    l.font = [UIFont systemFontOfSize:12];
    l.textColor = WP_SUBTEXT;
    l.numberOfLines = 0;
    CGSize fit = [l sizeThatFits:CGSizeMake(w, 200)];
    l.frame = CGRectMake(16, y, w, ceil(fit.height));
    [_content addSubview:l];
    return y + ceil(fit.height) + 14;
}
- (CGFloat)_switch:(NSString *)t on:(BOOL)on action:(SEL)action at:(CGFloat)y {
    CGFloat W = self.view.bounds.size.width;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, y, W - 32 - 64, 36)];
    l.text = t;
    l.font = [UIFont systemFontOfSize:15];
    l.textColor = WP_TEXT;
    l.numberOfLines = 2;
    [_content addSubview:l];
    UISwitch *sw = [[UISwitch alloc] init];
    CGSize size = sw.intrinsicContentSize;
    sw.frame = CGRectMake(W - 16 - size.width, y + (36 - size.height) / 2, size.width, size.height);
    sw.on = on;
    sw.onTintColor = WP_ACCENT;
    [sw addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    [_content addSubview:sw];
    return y + 44;
}
- (UISlider *)_slider:(CGFloat)value label:(UILabel *)label at:(CGFloat)y {
    CGFloat W = self.view.bounds.size.width;
    label.frame = CGRectMake(16, y, W - 32, 20);
    label.font = [UIFont systemFontOfSize:15];
    label.textColor = WP_TEXT;
    [_content addSubview:label];
    UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(16, y + 24, W - 32, 32)];
    sl.minimumValue = 0;
    sl.maximumValue = 1;
    sl.value = (float)value;
    sl.minimumTrackTintColor = WP_ACCENT;
    sl.enabled = [WPStyle glass];
    sl.alpha = sl.enabled ? 1 : 0.4;
    [sl addTarget:self action:@selector(_glassMoved) forControlEvents:UIControlEventValueChanged];
    [sl addTarget:self action:@selector(_glassSet)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [_content addSubview:sl];
    return sl;
}

- (void)_build {
    for (UIView *v in [_content.subviews copy]) [v removeFromSuperview];
    WPApplyDark();
    self.view.tintColor = WP_LINK;
    [_glass refresh];
    CGFloat W = self.view.bounds.size.width, m = 16, y = 16;
    if (W < 1) return;

    // ── colours: Classic and the dark palettes, the one in use ringed
    y = [self _head:@"Colours" at:y];
    CGFloat tw = 78, th = 102, gap = 10, x = 0, nowX = 0;
    NSInteger now = [WPStyle palette], count = [WPStyle paletteCount];
    UIScrollView *strip = [[UIScrollView alloc] initWithFrame:CGRectMake(0, y, W, th)];
    strip.showsHorizontalScrollIndicator = NO;
    strip.contentInset = UIEdgeInsetsMake(0, m, 0, m);
    for (NSInteger i = 0; i < count; i++) {
        if ([WPStyle paletteName:i].length == 0) continue;        // no icon theme switched on: nothing to build it from
        if (i == now) nowX = x;
        UIButton *tile = [UIButton buttonWithType:UIButtonTypeCustom];
        tile.frame = CGRectMake(x, 0, tw, th);
        tile.tag = i;
        tile.accessibilityLabel = [WPStyle paletteName:i];
        [tile addTarget:self action:@selector(_pickPalette:) forControlEvents:UIControlEventTouchUpInside];
        UIImageView *bands = [[UIImageView alloc] initWithFrame:CGRectMake(3, 3, tw - 6, 72)];
        bands.image = WPPaletteImage(i, CGSizeMake(tw - 6, 72));
        bands.layer.cornerRadius = 14;
        bands.clipsToBounds = YES;
        bands.layer.borderWidth = (i == now) ? 3 : 1;
        bands.layer.borderColor = ((i == now) ? WP_TEXT : WP_STROKE).CGColor;
        [tile addSubview:bands];
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(0, 80, tw, 18)];
        name.text = [WPStyle paletteName:i];
        name.font = [UIFont systemFontOfSize:11 weight:(i == now) ? UIFontWeightBold : UIFontWeightRegular];
        name.textAlignment = NSTextAlignmentCenter;
        name.textColor = (i == now) ? WP_TEXT : WP_SUBTEXT;
        name.adjustsFontSizeToFitWidth = YES;
        name.minimumScaleFactor = 0.8;
        [tile addSubview:name];
        [strip addSubview:tile];
        x += tw + gap;
    }
    strip.contentSize = CGSizeMake(MAX(0, x - gap), th);
    CGFloat farthest = MAX(-m, strip.contentSize.width - W + m);              // the palette in use is in sight
    CGFloat centred = nowX - (W - tw) / 2;
    strip.contentOffset = CGPointMake(MAX(-m, MIN(farthest, centred)), 0);
    [_content addSubview:strip];
    y += th + 16;

    // ── the background: a pane of glass over the app, or the plain sheet
    y = [self _head:@"Background" at:y];
    y = [self _switch:@"Glass background" on:[WPStyle glass] action:@selector(_glassChanged:) at:y];
    y = [self _switch:@"Set the see-through by what is behind" on:[WPStyle glassAuto] action:@selector(_glassAutoChanged:) at:y];
    _blurLabel = [[UILabel alloc] init];
    _blur = [self _slider:[WPStyle glassBlur] label:_blurLabel at:y];
    y += 64;
    _clearLabel = [[UILabel alloc] init];
    _clear = [self _slider:[WPStyle glassClear] label:_clearLabel at:y];
    _clear.enabled = [WPStyle glass] && ![WPStyle glassAuto];     // by itself: the slider has no say
    _clear.alpha = _clear.enabled ? 1 : 0.4;
    y += 60;
    [self _glassLabels];
    y = [self _note:@"The glass shows the app behind the sheet. Left to itself it is clear over a dark screen and more solid "
                     "over a bright one, so the words always read. With that switch off, the see-through is yours to set."
                 at:y];

    // ── writing
    y = [self _head:@"Writing" at:y];
    y = [self _switch:@"Write as soon as I tap a vibe" on:[WPStyle tapWrites] action:@selector(_tapWritesChanged:) at:y];
    UILabel *rl = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W - 2 * m - 110, 32)];
    rl.text = @"Replies each time";
    rl.font = [UIFont systemFontOfSize:15];
    rl.textColor = WP_TEXT;
    [_content addSubview:rl];
    UISegmentedControl *replies = [[UISegmentedControl alloc] initWithItems:@[ @"3", @"5" ]];
    replies.frame = CGRectMake(W - m - 100, y, 100, 32);
    replies.selectedSegmentIndex = [WPStyle replyCount] == 3 ? 0 : 1;
    [replies addTarget:self action:@selector(_repliesChanged:) forControlEvents:UIControlEventValueChanged];
    [_content addSubview:replies];
    y += 44;
    y = [self _switch:@"Keep the sheet open after I copy a reply" on:[WPStyle stayOpen] action:@selector(_stayOpenChanged:) at:y];
    y = [self _note:@"After a tap on a vibe nothing is sent for a moment: Cancel beside the status line takes a slip back. "
                     "With the first switch off a tap only picks the vibe, and a Write button under the vibes does the rest. "
                     "Phone Convo always writes three cards."
                 at:y];

    // ── the order of the vibes
    y = [self _head:@"Vibes" at:y];
    y = [self _switch:@"Favourites on top, the rest folded away" on:[WPStyle favourites] action:@selector(_favouritesChanged:) at:y];
    y = [self _note:@"The favourites are the vibes I write in most; with My order or Recently used picked, the first of that order."
                 at:y];
    UIButton *order = [UIButton buttonWithType:UIButtonTypeSystem];
    order.frame = CGRectMake(m, y, W - 2 * m, 40);
    order.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    order.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [order setTitle:[NSString stringWithFormat:@"Order: %@ ›", [WPStyle orderName:[WPStyle vibeOrder]]]
           forState:UIControlStateNormal];
    [order addTarget:self action:@selector(_openOrder) forControlEvents:UIControlEventTouchUpInside];
    [_content addSubview:order];
    y += 48;

    _content.frame = CGRectMake(0, 0, W, y + 20);
    _sc.contentSize = CGSizeMake(W, y + 20);
}

- (void)_glassLabels {
    _blurLabel.text = [NSString stringWithFormat:@"Blur  %d%%", (int)lround(_blur.value * 100)];
    _clearLabel.text = [WPStyle glassAuto] ? @"See-through  set by itself"
                                           : [NSString stringWithFormat:@"See-through  %d%%", (int)lround(_clear.value * 100)];
}
- (void)_glassMoved {                                // shown while the finger moves, saved when it lifts
    [self _glassLabels];
    [_glass applyGlass:[WPStyle glass] blur:(CGFloat)_blur.value clear:(CGFloat)_clear.value];
}
- (void)_glassSet {
    [WPStyle setGlassBlur:(CGFloat)_blur.value];
    [WPStyle setGlassClear:(CGFloat)_clear.value];
    [_glass refresh];
}
- (void)_glassChanged:(UISwitch *)sw { [WPStyle setGlass:sw.on]; [self _build]; }
- (void)_glassAutoChanged:(UISwitch *)sw { [WPStyle setGlassAuto:sw.on]; [self _build]; }
- (void)_stayOpenChanged:(UISwitch *)sw { [WPStyle setStayOpen:sw.on]; }
- (void)_favouritesChanged:(UISwitch *)sw { [WPStyle setFavourites:sw.on]; }
- (void)_tapWritesChanged:(UISwitch *)sw { [WPStyle setTapWrites:sw.on]; }
- (void)_repliesChanged:(UISegmentedControl *)seg { [WPStyle setReplyCount:seg.selectedSegmentIndex == 0 ? 3 : 5]; }
- (void)_pickPalette:(UIButton *)tile { [WPStyle setPalette:tile.tag]; [self _build]; }
- (void)_openOrder { [self.navigationController pushViewController:[WPVibeOrderVC new] animated:YES]; }
@end

#pragma mark - the order of the vibes

// Which order the sheet shows the vibes in; with "My order" picked, every vibe in a list to drag into place.
@implementation WPVibeOrderVC {
    NSMutableArray<NSNumber *> *_mine;               // every vibe, in my own order
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Vibe order";
    self.tableView.backgroundColor = WP_SHEET;
    self.tableView.tintColor = WP_LINK;
    self.tableView.allowsSelectionDuringEditing = YES;
    _mine = [[WPStyle arrange:WPAllModes() order:WPVibeOrderCustom] mutableCopy];
    [self _sync];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:NO animated:animated];
}
- (BOOL)_own { return [WPStyle vibeOrder] == WPVibeOrderCustom; }
- (void)_sync {                                      // the list of vibes, with its handles, only for "My order"
    BOOL own = [self _own];
    [self.tableView setEditing:own animated:NO];
    self.navigationItem.rightBarButtonItem = own
        ? [[UIBarButtonItem alloc] initWithTitle:@"Reset" style:UIBarButtonItemStylePlain target:self action:@selector(_reset)]
        : nil;
    [self.tableView reloadData];
}
- (void)_reset {
    _mine = [WPAllModes() mutableCopy];
    [WPStyle setCustomOrder:_mine];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return [self _own] ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? (NSInteger)WPVibeOrderCount : (NSInteger)_mine.count;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"Show the vibes" : @"My order"; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s == 1) return @"Drag a vibe by the handle on its right, or tap it to send it to the top. Reset puts the built-in order back.";
    return @"Most used and Recently used go by the vibes replies are written in, counted from now on. Vibes not used yet "
            "follow in the built-in order.";
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"o"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"o"];
    WPThemeCell(c);
    c.tintColor = WP_LINK;
    UITableViewCellAccessoryType mark = UITableViewCellAccessoryNone;
    if (ip.section == 0) {
        WPVibeOrder order = (WPVibeOrder)ip.row;
        c.textLabel.text = [WPStyle orderName:order];
        c.detailTextLabel.text = order == WPVibeOrderMostUsed ? @"The vibes I write in most come first"
            : order == WPVibeOrderRecent ? @"The vibe I used last comes first"
            : order == WPVibeOrderAZ ? @"By name, dating vibes first"
            : order == WPVibeOrderCustom ? @"I drag them into place below"
            : @"As Wingman comes: dating vibes, then the rest";
        if (order == [WPStyle vibeOrder]) mark = UITableViewCellAccessoryCheckmark;
        c.showsReorderControl = NO;
    } else {
        WMReplyMode md = (WMReplyMode)_mine[(NSUInteger)ip.row].integerValue;
        NSInteger uses = [WPStyle usesOf:md];
        c.textLabel.text = WPVibeTitle(md);
        c.detailTextLabel.text = uses > 0 ? [NSString stringWithFormat:@"used %ld time%@", (long)uses, uses == 1 ? @"" : @"s"] : nil;
        c.showsReorderControl = YES;
    }
    c.accessoryType = mark;
    c.editingAccessoryType = mark;
    return c;
}
- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)t editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return UITableViewCellEditingStyleNone;
}
- (BOOL)tableView:(UITableView *)t shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip { return NO; }
- (BOOL)tableView:(UITableView *)t canMoveRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1; }
- (NSIndexPath *)tableView:(UITableView *)t targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from
       toProposedIndexPath:(NSIndexPath *)to {
    return to.section == 1 ? to : [NSIndexPath indexPathForRow:0 inSection:1];      // a vibe stays among the vibes
}
- (void)_move:(NSInteger)from to:(NSInteger)to {
    if (from < 0 || from >= (NSInteger)_mine.count || from == to) return;
    NSNumber *m = _mine[(NSUInteger)from];
    [_mine removeObjectAtIndex:(NSUInteger)from];
    [_mine insertObject:m atIndex:(NSUInteger)MAX(0, MIN(to, (NSInteger)_mine.count))];
    [WPStyle setCustomOrder:_mine];
}
- (void)tableView:(UITableView *)t moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    if (from.section == 1 && to.section == 1) [self _move:from.row to:to.row];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) {                           // a tap sends that vibe to the top
        if (ip.row == 0) return;
        [self _move:ip.row to:0];
        [t moveRowAtIndexPath:ip toIndexPath:[NSIndexPath indexPathForRow:0 inSection:1]];
        return;
    }
    [WPStyle setVibeOrder:(WPVibeOrder)ip.row];
    if ([self _own]) [WPStyle setCustomOrder:_mine];  // saved as it stands: the sheet shows this very list
    [self _sync];
}
@end

#pragma mark - main sheet

@interface WPSheet () <UIGestureRecognizerDelegate, UITextViewDelegate>
@property (nonatomic, strong) NSMutableArray<UIImage *> *frames;
@property (nonatomic) WMReplyMode mode;
@property (nonatomic) WMReplyLength length;
@property (nonatomic) NSInteger photoStyle;                       // Photo Opener sub-style
@property (nonatomic, strong) NSMutableArray<NSString *> *allReplies;  // accumulated, newest first
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIView *results;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) UIButton *genBtn;
@property (nonatomic, strong) NSArray<UIButton *> *chips;
@property (nonatomic, strong) NSArray<UIButton *> *photoChips;
@property (nonatomic, strong) UIView *sheet;                           // the bottom sheet itself
@property (nonatomic, strong) UIButton *shortChip, *longChip;
@property (nonatomic) BOOL appeared, animatingIn;
@property (nonatomic) CGFloat builtWidth;
@property (nonatomic) CGRect lastBounds;
@property (nonatomic, strong) UITextView *contextBox;                  // optional situation / what I want to say
@property (nonatomic, strong) UILabel *contextHint;
@property (nonatomic, copy)   NSString *contextText;                   // survives _rebuild (chip taps rebuild)
@property (nonatomic) CGFloat kbHeight;                                // keyboard overlap while typing context
@property (nonatomic, copy)   NSString *hostApp;                       // bundle id of the app the sheet opened over
@property (nonatomic, strong) NSTimer *hostTimer;                      // watches that app stays in front
@property (nonatomic) NSInteger hostMisses;
@property (nonatomic, strong) NSMutableSet<NSString *> *noteReplies;   // Phone Convo cards: copy without closing
@property (nonatomic, strong) WPGlassView *glass;                      // the sheet's background: glass over the app, or plain
@property (nonatomic, strong) UIButton *topBtn;                        // floats at the bottom once scrolled: back to the top
@property (nonatomic, strong) UIActivityIndicatorView *spinner;        // beside the status line while replies are written
@property (nonatomic) NSInteger pending;                               // generations in flight
@property (nonatomic, copy)   NSString *busyText;                      // what the status line says while they are
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlight;      // what is being written now: a second tap on it is ignored
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *replyMeta;   // a reply -> what it was written with
@property (nonatomic, copy)   NSArray<NSString *> *shownReplies;       // the cards on the sheet, top to bottom
@property (nonatomic, copy)   NSString *refineOpen;                    // the reply whose three ways are on show
@property (nonatomic, copy)   NSString *copiedReply;                   // marked as copied (when the sheet stays open)
@property (nonatomic) NSInteger holdCount, heldToken;                  // the batch held back after a tap (0: none)
@property (nonatomic, copy)   NSString *heldTicket;
@property (nonatomic, strong) UIButton *cancelBtn;                     // beside the status line while a batch is held back
@property (nonatomic) BOOL allOpen;                                    // the vibes under the favourites are unfolded
@property (nonatomic, strong) NSArray<NSNumber *> *favRanked;          // every vibe, the favourites first; once per showing
@property (nonatomic) NSInteger favShown;
@property (nonatomic, strong) NSArray<NSDictionary *> *vibeSections;   // the vibes as shown, worked out once per showing
@property (nonatomic) NSInteger chipRows, chipRowsFull;                // rows of vibe chips, and how many end at the right edge
@property (nonatomic) BOOL demo;                                       // self-test: made-up replies, nothing sent to a model
@property (nonatomic, strong) UIButton *lastChip;                      // brings back the sheet that was closed before this one
@property (nonatomic, copy)   NSString *failText;                      // why the last batch did not come, until the next one is asked for
@property (nonatomic) CGFloat openedOver;                              // brought back over another screen: how bright that is; below 0: not so
@end

@implementation WPSheet

- (instancetype)initWithImage:(UIImage *)shot {
    if ((self = [super init])) {
        _frames = shot ? [NSMutableArray arrayWithObject:shot] : [NSMutableArray array];
        _allReplies = [NSMutableArray array];
        _noteReplies = [NSMutableSet set];
        _inFlight = [NSMutableSet set];
        _replyMeta = [NSMutableDictionary dictionary];
        _mode = WMReplyModeIcebreaker;
        _length = WMReplyLengthShort;
        _photoStyle = 0;   // Combination
        _openedOver = -1;
    }
    return self;
}
- (void)appendImage:(UIImage *)shot {
    if (!shot) return;
    [_frames addObject:shot];
    _openedOver = -1;
    [self _measureBehind];
}
// The newest captured screen is what lies behind the sheet: how bright it is sets how solid the glass has to be.
- (void)_measureBehind { [WPStyle setBehind:[self _behind]]; }
- (CGFloat)_behind {
    UIImage *last = _frames.lastObject;
#if WM_IN_APP
    last = [WMOCR pageOf:last] ?: last;              // a part I picked says nothing about the page behind the sheet
#endif
    return _openedOver >= 0 ? _openedOver : WPBrightness(last, 0.12);
}

- (void)presentGlobally {
    WPSheet *up = [WPSheet _current];
    if (up != self) [up _close];                     // one sheet at a time; its replies can be brought back too
    BOOL again = self.isViewLoaded;                  // brought back: on show from now
    if (gWPLast == self) gWPLast = nil;
    _appeared = _animatingIn = NO;                   // slides up, and is laid out for its new window
    _lastBounds = CGRectZero;
    _kbHeight = 0;
    UINavigationController *nav = [[WPSheetNav alloc] initWithRootViewController:self];
    nav.view.backgroundColor = UIColor.clearColor;   // the app stays visible behind the sheet
    [nav setNavigationBarHidden:YES animated:NO];    // the sheet draws its own header
    // Same iOS 13+ rule as the bubble: a UIWindow only renders when it belongs to a foreground
    // UIWindowScene. It has to be SpringBoard's main scene, the only one keyboard focus can lock to.
    UIWindowScene *scene = [WPHost mainScene];
    gWPWindow = scene ? [[WPSheetWindow alloc] initWithWindowScene:scene]
                      : [[WPSheetWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    gWPWindow.frame = [UIScreen mainScreen].bounds;
    gWPWindow.windowLevel = 100001;                 // above everything (its keyboard relies on that); setCovered: hides it under a cover
    gWPWindow.rootViewController = nav;
    [WPLook reload];                                 // the icon theme may have been changed since the last sheet
    [WPStyle reload];
    [self _measureBehind];
    WPApplyDark();
    gWPCoverHid = gWPCovered;                        // opened behind the lock screen: appears when that has gone
    if (!gWPCovered) {
        [gWPWindow makeKeyAndVisible];
        WPTakeKeyboardSoon();                        // so the context and key boxes get a keyboard
    }
    if (again) [self _showAnew];                     // laid out again whether or not UIKit says that it appears
    [self _watchHostApp];
}

// The cover has gone. Back on screen at once when the app the sheet was opened over is still in front; if another
// app came up from under the cover, the host check decides (it closes the sheet, or shows it if that was one odd
// answer from SpringBoard).
- (void)_coverGone {
    if (_hostTimer && ![[WPHost frontmostBundleID] isEqualToString:_hostApp]) return;
    WPShowAfterCover();
}

// Told by the bubble's visibility check, four times a second, whether the lock screen, Notification Centre or
// Control Centre lies over the app.
+ (void)setCovered:(BOOL)covered {
    if (covered == gWPCovered) return;
    gWPCovered = covered;
    if (!gWPWindow) { gWPCoverHid = NO; return; }
    if (covered) {
        if (gWPWindow.hidden) return;                // already out of sight (waiting for another screen)
        [gWPWindow endEditing:YES];
        [WPFocus giveKeyboardBack];                  // whatever is in front now gets the keyboard
        gWPWindow.hidden = YES;
        gWPCoverHid = YES;
        return;
    }
    if (!gWPCoverHid) return;
    WPSheet *root = [self _current];
    if (root) [root _coverGone];
    else WPShowAfterCover();
}

// The sheet whose window is up (shown or hidden), or nil.
+ (WPSheet *)_current {
    UINavigationController *nav = (UINavigationController *)gWPWindow.rootViewController;
    id root = [nav isKindOfClass:[UINavigationController class]] ? nav.viewControllers.firstObject : nil;
    return [root isKindOfClass:[WPSheet class]] ? (WPSheet *)root : nil;
}

- (BOOL)isUp { return [WPSheet _current] == self; }

+ (NSString *)windowState {
    if (!gWPWindow) return @"none";
    if (!gWPWindow.hidden) return @"shown";
    return gWPCoverHid ? @"hidden under the cover" : @"hidden";
}

- (void)_watchHostApp {
    [_hostTimer invalidate];
    _hostTimer = nil;
    _hostMisses = 0;
    _hostApp = [WPHost frontmostBundleID];
    if (_hostApp.length == 0) return;                // opened over nothing we can name: the user closes it
    __weak typeof(self) ws = self;
    _hostTimer = [NSTimer scheduledTimerWithTimeInterval:kWPHostCheckSeconds repeats:YES block:^(NSTimer *t) {
        WPSheet *sheet = ws;
        if (sheet) [sheet _checkHostApp]; else [t invalidate];
    }];
}

// Also runs while the sheet is hidden for "Add another screen": leaving the app ends that capture too.
- (void)_checkHostApp {
    if (!gWPWindow || gWPWindow.rootViewController != self.navigationController) {   // a newer sheet took over
        [_hostTimer invalidate];
        _hostTimer = nil;
        return;
    }
    if ([[WPHost frontmostBundleID] isEqualToString:_hostApp]) {
        _hostMisses = 0;
        if (gWPCoverHid && !gWPCovered) WPShowAfterCover();   // the cover has gone and the app is still here
        [self _refreshLast];
        return;
    }
    if (++_hostMisses >= 2) [self _close];
}

- (void)_close {
    [self _dropHeld:nil];                            // a batch still held back is never sent from a closed sheet
    if (![self isUp]) return;                        // closed already (a copy closes it a moment later): not the next one
#if WM_IN_APP
    [WIPick cancel];                                 // the page I was to draw a frame on lies over this sheet
#endif
    [_hostTimer invalidate];
    _hostTimer = nil;
    [gWPWindow endEditing:YES];
    [WPFocus giveKeyboardBack];                      // the app in front gets its keyboard back
    gWPWindow.hidden = YES;
    for (UIViewController *page in self.navigationController.viewControllers)    // Settings or the list of apps, still open
        if ([page respondsToSelector:@selector(_keepTyped)]) [(id)page _keepTyped];
    [self _putAside];
    gWPWindow = nil;                                 // let it deallocate (this sheet too, unless it was put aside)
    gWPCoverHid = NO;
}

#pragma mark - the sheet closed last

// A closed sheet with replies, or still waiting for some, is kept for ten minutes. The one kept before it goes.
- (void)_putAside {
    if (_allReplies.count == 0 && _pending == 0) return;
    if (_demo && gWPLast && !gWPLast.demo) return;   // the self-test never pushes out a real one
    gWPLast = self;
    self.navigationController.viewControllers = @[]; // out of the window that goes now: it gets a new one when it is back
    [self.viewIfLoaded removeFromSuperview];
    [self _keepFromNow];
}

- (void)_keepFromNow {
    gWPLastAt = CFAbsoluteTimeGetCurrent();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((kWPLastFor + 1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [WPSheet _kept];                             // lets go of it if its time is over by then
        [[WPSheet _current] _refreshLast];
    });
}

// The sheet that can be brought back, or nil. One that is still waiting for replies is not let go.
+ (WPSheet *)_kept {
    CFAbsoluteTime age = CFAbsoluteTimeGetCurrent() - gWPLastAt;
    if (gWPLast.pending == 0 && (age > kWPLastFor || age < -60)) gWPLast = nil;     // (below 0: the clock was set back)
    return gWPLast;
}

// iOS is short of memory. A long capture (up to 12 screens at some 7 MB each) goes before SpringBoard has to.
- (void)_memoryShort {
    WPSheet *me = self;                              // may be all that still holds it
    if (gWPLast != me || me.pending > 0 || me.frames.count <= 3) return;
    gWPLast = nil;
    [[WPSheet _current] _refreshLast];
}

// What the button beside "Add another screen" says; nil: there is nothing to bring back.
- (NSString *)_lastTitle {
    WPSheet *last = [WPSheet _kept];
    if (!last || last == self || last.demo != _demo) return nil;
    if (last.pending > 0) return @"↩\uFE0E Last replies · writing…";
    if (last.allReplies.count == 0) return @"↩\uFE0E Last replies · did not come";
    NSInteger minutes = (NSInteger)((CFAbsoluteTimeGetCurrent() - gWPLastAt) / 60);
    return minutes < 1 ? @"↩\uFE0E Last replies · just now"
                       : [NSString stringWithFormat:@"↩\uFE0E Last replies · %ld min ago", (long)minutes];
}

- (void)_refreshLast {
    if (!_lastChip) return;
    NSString *t = [self _lastTitle];
    _lastChip.hidden = (t == nil);
    if (t && ![t isEqualToString:_lastChip.currentTitle]) [_lastChip setTitle:t forState:UIControlStateNormal];
}

// Brings the last sheet back with its screens, its replies and what was typed on it. This one is put aside in turn
// if it has replies, so the same button then goes back to it.
- (void)_showLast {
    WPSheet *last = [WPSheet _kept];
    if (!last || last == self) { [self _refreshLast]; return; }
    last.openedOver = [self _behind];                // the app behind is as this sheet found it
    [self _close];
    [last presentGlobally];
    if (last.allReplies.count) [last _revealResults];
}

// A batch came in, or failed. If this sheet was closed meanwhile, its ten minutes start now, and the button that
// brings it back says so.
- (void)_batchDone {
    if (gWPLast != self) return;
    [self _keepFromNow];
    [[WPSheet _current] _refreshLast];
}

#pragma mark - on screen

- (void)viewDidLoad {
    [super viewDidLoad];
    // A bottom sheet over a dimmed view of the app, like the Android version: the dating app stays
    // visible behind it, and a tap outside the sheet closes it.
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_close)];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];

    _sheet = [[UIView alloc] initWithFrame:CGRectZero];
    _sheet.backgroundColor = UIColor.clearColor;     // the glass view under the scroll view draws the background
    _sheet.layer.cornerRadius = 26;
    _sheet.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    _sheet.clipsToBounds = YES;
    [self.view addSubview:_sheet];
    _glass = [[WPGlassView alloc] initWithFrame:CGRectZero];
    _glass.topRadius = 26;
    [_sheet addSubview:_glass];

    _scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    _scroll.alwaysBounceVertical = YES;
    _scroll.showsVerticalScrollIndicator = NO;
    _scroll.delegate = self;                         // shows and hides the back-to-top button
    [_sheet addSubview:_scroll];

    // Back to the top in one tap: the vibes and the box to type in are a long way up once replies are on screen.
    _topBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    _topBtn.frame = CGRectMake(0, 0, 46, 46);
    _topBtn.layer.cornerRadius = 23;
    _topBtn.layer.shadowColor = UIColor.blackColor.CGColor;
    _topBtn.layer.shadowOpacity = 0.35;
    _topBtn.layer.shadowRadius = 6;
    _topBtn.layer.shadowOffset = CGSizeMake(0, 2);
    [_topBtn setImage:[UIImage systemImageNamed:@"arrow.up"
                              withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18
                                                                                                weight:UIImageSymbolWeightBold]]
             forState:UIControlStateNormal];
    _topBtn.accessibilityLabel = @"Back to the top";
    _topBtn.alpha = 0;
    [_topBtn addTarget:self action:@selector(_toTop) forControlEvents:UIControlEventTouchUpInside];
    [_sheet addSubview:_topBtn];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_kbChange:)
                                                 name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_memoryShort)
                                                 name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    [self _rebuild];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

// only taps on the dimmed backdrop close the sheet, never taps inside it
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isDescendantOfView:_sheet];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];   // the sheet draws its own header
    if (_appeared) _failText = nil;                                             // back from a page: that may be settled
    [self _showAnew];
}

// Returning from settings, or brought back: refresh the "add key" hint / button state, the colours and the order of
// the vibes.
- (void)_showAnew {
    [[WMSettings shared] reload];
    [WPStyle reload];
    _vibeSections = nil;
    _favRanked = nil;
    [self _rebuild];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_appeared) return;
    _appeared = YES;
    // slide up from the bottom edge
    CGRect end = _sheet.frame;
    _sheet.frame = CGRectOffset(end, 0, end.size.height);
    _animatingIn = YES;
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{ self->_sheet.frame = end; }
                     completion:^(BOOL done) { self->_animatingIn = NO; }];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (CGRectEqualToRect(self.view.bounds, _lastBounds)) return;
    _lastBounds = self.view.bounds;
    // first real layout (bounds were empty in viewDidLoad) or a rotation: chip wrapping depends on the width
    if (fabs(self.view.bounds.size.width - _builtWidth) > 0.5) [self _rebuild];
    else [self _layoutSheet:NO];
}

- (void)_settings { [self.navigationController pushViewController:[WPSettingsVC new] animated:YES]; }

- (NSString *)_genTitle {
    if (_mode == WMReplyModeIcebreaker) return @"Write icebreaker";
    if (_mode == WMReplyModePhoneConvo) return @"Plan my call";
    return [NSString stringWithFormat:@"Write %ld replies", (long)[WPStyle replyCount]];
}

- (void)_look  { [self.navigationController pushViewController:[WPLookVC new] animated:YES]; }
- (void)_order { [self.navigationController pushViewController:[WPVibeOrderVC new] animated:YES]; }
- (void)_toTop { [_scroll setContentOffset:CGPointZero animated:YES]; }
- (void)_toggleAll { _allOpen = !_allOpen; [self _rebuild]; }     // unfold or fold the vibes under the favourites

- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if (sv != _scroll) return;                       // the box to type in is a scroll view too
    BOOL show = sv.contentOffset.y > 90;
    if (show == (_topBtn.alpha > 0.5)) return;
    [UIView animateWithDuration:0.18 animations:^{ self->_topBtn.alpha = show ? 1 : 0; }];
}

// The vibes as the sheet shows them: two sections in the built-in order or by name, one list when they go by use or
// by my own order. Worked out once per showing, so a vibe does not move under the finger after it is used.
- (NSArray<NSDictionary *> *)_sections {
    if (_vibeSections) return _vibeSections;
    WPVibeOrder order = [WPStyle vibeOrder];
    NSArray<NSNumber *> *dating = WPModeList(kWPDatingModes, kWPDatingCount);
    NSArray<NSNumber *> *general = WPModeList(kWPGeneralModes, kWPGeneralCount);
    if (order == WPVibeOrderDefault || order == WPVibeOrderAZ) {
        _vibeSections = @[ @{ @"title": @"Dating & flirt", @"modes": [WPStyle arrange:dating order:order] },
                           @{ @"title": @"Pick a vibe",    @"modes": [WPStyle arrange:general order:order] } ];
    } else {
        NSString *title = order == WPVibeOrderCustom ? @"My vibes"
                        : order == WPVibeOrderMostUsed ? @"Most used first" : @"Last used first";
        _vibeSections = @[ @{ @"title": title,
                              @"modes": [WPStyle arrange:[dating arrayByAddingObjectsFromArray:general] order:order] } ];
    }
    return _vibeSections;
}

- (void)_addScreen { [[WPBubble shared] beginAppendTo:self]; }

- (void)dismissForAppend {
    [gWPWindow endEditing:YES];
    [WPFocus giveKeyboardBack];      // the app is used while the sheet is hidden
    gWPWindow.hidden = YES;
    gWPCoverHid = NO;                // hidden for another screen now, whatever lies over the app
}
- (void)reshowAfterAppend {
    if (gWPCovered) gWPCoverHid = YES;               // comes back when the lock screen / notifications have gone
    else { gWPWindow.hidden = NO; [gWPWindow makeKeyAndVisible]; WPTakeKeyboardSoon(); }
    [self _rebuild];                 // refresh the captured-screen count
}

- (void)_rebuild {
    for (UIView *v in _scroll.subviews) [v removeFromSuperview];
    CGFloat W = self.view.bounds.size.width, m = 20, y = 2;
    _builtWidth = W;
    if (W < 1) return;
    // the look: glass or plain, the palette (a dark one keeps the sheet dark), less dimming behind glass
    WPApplyDark();
    [_glass refresh];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:[WPStyle glass] ? 0.28 : 0.45];
    _topBtn.backgroundColor = WP_ACCENT;
    _topBtn.tintColor = WP_ON_ACCENT;
    _chipRows = 0;
    _chipRowsFull = 0;
    WMSettings *s = [WMSettings shared];
    BOOL hasKey = [s keyForProvider:s.provider].length > 0;
    NSString *providerName = @[@"Claude", @"DeepSeek", @"Kimi"][MIN((NSUInteger)s.provider, (NSUInteger)2)];

    // ── header: 🪽 Wingman · provider chip (opens settings) · ✕
    UIButton *x = [UIButton buttonWithType:UIButtonTypeCustom];
    [x setTitle:@"✕" forState:UIControlStateNormal];
    [x setTitleColor:WP_SUBTEXT forState:UIControlStateNormal];
    x.titleLabel.font = [UIFont systemFontOfSize:20];
    x.frame = CGRectMake(W - m - 24, y, 32, 36);
    [x addTarget:self action:@selector(_close) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:x];

    UIButton *prov = [self _makeChip:providerName size:14];
    [self _styleChip:prov selected:NO];
    [prov addTarget:self action:@selector(_settings) forControlEvents:UIControlEventTouchUpInside];
    prov.frame = CGRectMake(CGRectGetMinX(x.frame) - 6 - prov.bounds.size.width, y, prov.bounds.size.width, 36);
    [_scroll addSubview:prov];

    UIButton *look = [self _makeChip:@"🎨" size:14];     // colours, glass, what a tap does, the order of the vibes
    [self _styleChip:look selected:NO];
    look.accessibilityLabel = @"Look";
    [look addTarget:self action:@selector(_look) forControlEvents:UIControlEventTouchUpInside];
    look.frame = CGRectMake(CGRectGetMinX(prov.frame) - 6 - look.bounds.size.width, y, look.bounds.size.width, 36);
    [_scroll addSubview:look];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(m, y, CGRectGetMinX(look.frame) - m - 8, 36)];
    title.text = @"🪽  Wingman";
    title.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    title.textColor = WP_TEXT;
    [_scroll addSubview:title];
    y += 44;

    // ── what was captured
    UILabel *cap = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 18)];
    cap.font = [UIFont systemFontOfSize:13];
    cap.textColor = hasKey ? WP_SUBTEXT : WP_ERROR;
    cap.numberOfLines = 3;
    BOOL tapWrites = [WPStyle tapWrites];
    cap.text = hasKey
        ? [NSString stringWithFormat:@"%lu screen%@ captured. For a whole profile, add screens top to bottom.%@",
           (unsigned long)_frames.count, _frames.count == 1 ? @"" : @"s",
           tapWrites ? [NSString stringWithFormat:@" Tap a vibe and %ld replies are written.", (long)[WPStyle replyCount]] : @""]
        : [NSString stringWithFormat:@"Tap %@ above to add your API key first.", providerName];
#if WM_IN_APP
    NSUInteger parts = [WIPick partsIn:_frames], screens = _frames.count - parts;
    if (hasKey && (parts || [WIApp leftOutOf:_frames])) {
        NSMutableString *t = [NSMutableString string];
        if (parts) [t appendFormat:@"%lu part%@ picked", (unsigned long)parts, parts == 1 ? @"" : @"s"];
        else [t appendFormat:@"%lu screen%@ captured", (unsigned long)screens, screens == 1 ? @"" : @"s"];
        if ([WIApp leftOutOf:_frames]) [t appendFormat:@", without what %@ keeps out of pictures", [WMApps currentAppName]];
        [t appendString:@"."];
        if (parts) [t appendFormat:@" The replies are about %@%@.", parts == 1 ? @"it" : @"them",
                    screens ? [NSString stringWithFormat:@", with %lu screen%@ as background", (unsigned long)screens, screens == 1 ? @"" : @"s"]
                            : @" alone"];
        if (tapWrites) [t appendFormat:@" Tap a vibe and %ld %@are written.", (long)[WPStyle replyCount], parts ? @"" : @"replies "];
        cap.text = t;
    }
#endif
    CGSize cs = [cap sizeThatFits:CGSizeMake(W-2*m, 80)];
    cap.frame = CGRectMake(m, y, W-2*m, MAX(18, cs.height));
    [_scroll addSubview:cap];
    y += cap.frame.size.height + 10;

    // thumbnails of every captured screen, so you can see what Wingman is reading
    if (_frames.count) {
        CGFloat th = 100, tx = 0;
        UIScrollView *strip = [[UIScrollView alloc] initWithFrame:CGRectMake(m, y, W-2*m, th)];
        strip.showsHorizontalScrollIndicator = NO;
        for (UIImage *f in _frames) {
            CGFloat ratio = (f.size.width > 0 && f.size.height > 0) ? (f.size.width / f.size.height) : 0.46;
            CGFloat tw = th * ratio;
#if WM_IN_APP
            BOOL part = [WMOCR pageOf:f] != nil;
            if (part) tw = MAX(64, MIN(tw, (W - 2*m) * 0.8));    // one line of a chat is ten times as wide as it is high
#endif
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(tx, 0, tw, th)];
            iv.image = f; iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.backgroundColor = WP_FIELD; iv.clipsToBounds = YES; iv.layer.cornerRadius = 10;
            [strip addSubview:iv];
#if WM_IN_APP
            if (part) {                                          // a slip of the finger can be taken off again
                UIButton *off = [UIButton buttonWithType:UIButtonTypeCustom];
                [off setTitle:@"✕" forState:UIControlStateNormal];
                [off setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
                off.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
                off.backgroundColor = [UIColor colorWithWhite:0 alpha:0.65];
                off.layer.cornerRadius = 14;
                off.frame = CGRectMake(tx + tw - 32, 4, 28, 28);
                off.tag = (NSInteger)[_frames indexOfObjectIdenticalTo:f];
                off.accessibilityLabel = @"Take this part off";
                [off addTarget:self action:@selector(_dropPart:) forControlEvents:UIControlEventTouchUpInside];
                [strip addSubview:off];
            }
#endif
            tx += tw + 8;
        }
        strip.contentSize = CGSizeMake(tx, th);
        [_scroll addSubview:strip];
        y += th + 12;
    }

    // ── actions
    UIButton *add = [self _makeChip:@"➕  Add another screen" size:14];
    [self _styleChip:add selected:NO];
    [add addTarget:self action:@selector(_addScreen) forControlEvents:UIControlEventTouchUpInside];
    add.frame = CGRectMake(m, y, add.bounds.size.width, 36);
    [_scroll addSubview:add];
#if WM_IN_APP
    UIButton *pick = [self _makeChip:@"✂️  Select a part" size:14];      // a frame round one message, one photo, one answer
    [self _styleChip:pick selected:NO];
    [pick addTarget:self action:@selector(_pickPart) forControlEvents:UIControlEventTouchUpInside];
    pick.frame = CGRectMake(CGRectGetMaxX(add.frame) + 8, y, pick.bounds.size.width, 36);
    if (CGRectGetMaxX(pick.frame) > W - m) { y += 44; pick.frame = CGRectMake(m, y, pick.bounds.size.width, 36); }
    [_scroll addSubview:pick];
#endif
    _lastChip = nil;
    NSString *lastTitle = [self _lastTitle];         // the sheet closed before this one can be brought back
    if (lastTitle) {
        UIButton *back = [self _makeChip:lastTitle size:13];
        [self _styleChip:back selected:NO];
        [back setTitleColor:WP_LINK forState:UIControlStateNormal];
        back.titleLabel.adjustsFontSizeToFitWidth = YES;
        back.titleLabel.minimumScaleFactor = 0.8;
        [back addTarget:self action:@selector(_showLast) forControlEvents:UIControlEventTouchUpInside];
        CGFloat bx = CGRectGetMaxX(add.frame) + 8;
#if WM_IN_APP
        bx = m;                                             // that row is full
        y += 44;
#endif
        back.frame = CGRectMake(bx, y, W - m - bx, 36);     // the rest of the row, whatever the title says later
        [_scroll addSubview:back];
        _lastChip = back;
    }
    y += 36 + 14;

    // ── context (optional): the situation for Defend Me / In My Favor / Wishing, or anything I want said.
    // The keyboard can be flaky in a SpringBoard overlay, so there's a Paste button too.
    CGFloat pasteW = 92;
    _contextBox = [[UITextView alloc] initWithFrame:CGRectMake(m, y, W - 2*m - 8 - pasteW, 44)];
    _contextBox.backgroundColor = WP_FIELD;
    _contextBox.layer.cornerRadius = 12;
    _contextBox.font = [UIFont systemFontOfSize:14];
    _contextBox.textColor = WP_TEXT;
    _contextBox.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    _contextBox.delegate = self;
    _contextBox.text = _contextText ?: @"";
    [_scroll addSubview:_contextBox];
    _contextHint = [[UILabel alloc] initWithFrame:CGRectMake(m + 15, y, W - 2*m - 8 - pasteW - 30, 44)];
    _contextHint.text = WPContextHint(_mode);
    _contextHint.font = [UIFont systemFontOfSize:14];
    _contextHint.textColor = WP_SUBTEXT;
    _contextHint.userInteractionEnabled = NO;
    _contextHint.hidden = _contextBox.text.length > 0;
    [_scroll addSubview:_contextHint];
    UIButton *paste = [self _makeChip:@"📋 Paste" size:13];
    [self _styleChip:paste selected:NO];
    [paste addTarget:self action:@selector(_pasteContext) forControlEvents:UIControlEventTouchUpInside];
    paste.frame = CGRectMake(W - m - pasteW, y + 4, pasteW, 36);
    [_scroll addSubview:paste];
    y += 44 + 14;

    // ── length
    y = [self _sectionLabel:@"How long?" at:y width:W];
    _shortChip = [self _makeChip:@"Short" size:14];
    _longChip  = [self _makeChip:@"Longer" size:14];
    [_shortChip addTarget:self action:@selector(_pickShort) forControlEvents:UIControlEventTouchUpInside];
    [_longChip  addTarget:self action:@selector(_pickLong)  forControlEvents:UIControlEventTouchUpInside];
    _shortChip.frame = CGRectMake(m, y, _shortChip.bounds.size.width, 36);
    _longChip.frame  = CGRectMake(CGRectGetMaxX(_shortChip.frame) + 8, y, _longChip.bounds.size.width, 36);
    [self _styleLength];
    [_scroll addSubview:_shortChip];
    [_scroll addSubview:_longChip];
    y += 36 + 14;

    // ── vibes: every one visible at once (no horizontal scrolling), in rows that fill the width, in the order
    // picked in Settings (the button beside the first heading opens that page)
    NSMutableArray *chips = [NSMutableArray array];
    BOOL folded = [WPStyle favourites], firstSection = YES;
    _favShown = 0;
    if (folded) {
        // 62 vibes are 22 rows, and the replies landed a long way under them. The few that get used stay on top;
        // one row unfolds the rest (Look switches this off).
        y = [self _favouriteStrip:y width:W into:chips];
        firstSection = NO;
        BOOL pickedShown = NO;                       // a vibe picked from the full list may not be among the favourites
        for (UIButton *b in chips) if (b.tag == _mode) pickedShown = YES;
        NSString *foldTitle = _allOpen ? @"Fold the other vibes away  ▴"
            : [NSString stringWithFormat:@"All %ld vibes  ▾%@", (long)(kWPDatingCount + kWPGeneralCount),
               pickedShown ? @"" : [NSString stringWithFormat:@"   ·   %@ is picked", [WMPrompts labelForMode:_mode]]];
        UIButton *fold = [self _makeChip:foldTitle size:14];
        [self _styleChip:fold selected:NO];
        [fold setTitleColor:WP_LINK forState:UIControlStateNormal];
        fold.frame = CGRectMake(m, y, W - 2*m, 36);
        [fold addTarget:self action:@selector(_toggleAll) forControlEvents:UIControlEventTouchUpInside];
        [_scroll addSubview:fold];
        y += 36 + 14;
    }
    if (!folded || _allOpen) {
        for (NSDictionary *section in [self _sections]) {
            y = [self _chipSection:section[@"title"] modes:section[@"modes"] orderButton:firstSection at:y width:W into:chips];
            firstSection = NO;
        }
    }
    _chips = chips;

    // ── Photo Opener sub-style, only when Photo Opener is picked
    _photoChips = nil;
    if (_mode == WMReplyModePhotoOpener) {
        y = [self _sectionLabel:@"Photo style" at:y width:W];
        CGFloat rowH2 = 32;
        NSMutableArray<UIButton *> *pchips = [NSMutableArray array];
        for (NSInteger i = 0; i < kWPPhotoStyleCount; i++) {
            UIButton *b = [self _makeChip:kWPPhotoStyleLabels[i] size:13];
            b.tag = i;
            [b addTarget:self action:@selector(_photoChip:) forControlEvents:UIControlEventTouchUpInside];
            b.layer.cornerRadius = rowH2 / 2;
            [self _styleChip:b selected:(i == _photoStyle)];
            [_scroll addSubview:b];
            [pchips addObject:b];
        }
        _photoChips = pchips;
        y = [self _fillRows:pchips at:y width:W rowHeight:rowH2 counted:NO lastFill:0.7] + 14;
    }

    // ── generate: a tap on a vibe writes straight away; with that switched off in Settings, this button does
    _genBtn = nil;
    if (!tapWrites) {
        BOOL ready = hasKey && _pending == 0;
        _genBtn = [UIButton buttonWithType:UIButtonTypeCustom];
        _genBtn.frame = CGRectMake(m, y, W-2*m, 48);
        _genBtn.backgroundColor = WP_ACCENT;
        [_genBtn setTitleColor:WP_ON_ACCENT forState:UIControlStateNormal];
        _genBtn.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
        _genBtn.layer.cornerRadius = 24;
        [_genBtn setTitle:[self _genTitle] forState:UIControlStateNormal];
        [_genBtn addTarget:self action:@selector(_generate) forControlEvents:UIControlEventTouchUpInside];
        _genBtn.enabled = ready;
        _genBtn.alpha = ready ? 1 : 0.5;
        [_scroll addSubview:_genBtn];
        y += 56;
    }

    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = WP_LINK;
    _spinner.hidesWhenStopped = YES;
    _spinner.frame = CGRectMake(m, y + 7, 20, 20);
    [_scroll addSubview:_spinner];
    _status = [[UILabel alloc] initWithFrame:CGRectMake(m, y, W-2*m, 34)];
    _status.font = [UIFont systemFontOfSize:13];
    BOOL failed = _pending == 0 && _failText.length > 0;
    _status.textColor = failed ? WP_ERROR : WP_SUBTEXT;
    _status.numberOfLines = 2;
    _status.text = _pending > 0 ? (_busyText ?: @"Writing replies…") : failed ? _failText
                                : [NSString stringWithFormat:@"%@ · Wingman Plus %@", providerName, kWPVersion];
#if WM_IN_APP
    if (_pending == 0 && !failed) _status.text = [NSString stringWithFormat:@"%@ · Wingman %@ in %@", providerName, kWPVersion, [WMApps currentAppName]];
#endif
    [_scroll addSubview:_status];
    // While a batch is held back after a tap on a vibe: one tap here and nothing is sent.
    _cancelBtn = [self _makeChip:@"✕  Cancel" size:13];
    [self _styleChip:_cancelBtn selected:NO];
    _cancelBtn.frame = CGRectMake(W - m - _cancelBtn.bounds.size.width, y + 1, _cancelBtn.bounds.size.width, 32);
    _cancelBtn.layer.cornerRadius = 16;
    [_cancelBtn addTarget:self action:@selector(_cancelHeld) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:_cancelBtn];
    [self _showBusy];
    y += 38;

    _results = [[UIView alloc] initWithFrame:CGRectMake(0, y, W, 0)];
    [_scroll addSubview:_results];
    _scroll.contentSize = CGSizeMake(W, y + 8);
    if (_allReplies.count) [self _showReplies:_allReplies];   // keep accumulated replies on screen
    else [self _layoutSheet:NO];
}

// pill chip sized to its title (Android: 14sp, 14x9 padding, radius 20)
- (UIButton *)_makeChip:(NSString *)t size:(CGFloat)size {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:t forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
    [b sizeToFit];
    b.bounds = CGRectMake(0, 0, ceil(b.bounds.size.width) + 28, 36);
    b.layer.cornerRadius = 18;
    return b;
}

- (CGFloat)_sectionLabel:(NSString *)t at:(CGFloat)y width:(CGFloat)W {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, y, W - 40, 16)];
    l.text = t;
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    l.textColor = WP_SUBTEXT;
    [_scroll addSubview:l];
    return y + 22;
}

- (void)_styleChip:(UIButton *)b selected:(BOOL)sel {
    b.backgroundColor = sel ? WP_ACCENT : WP_CARD;
    [b setTitleColor:(sel ? WP_ON_ACCENT : WP_TEXT) forState:UIControlStateNormal];
    b.layer.borderWidth = sel ? 0 : 1;
    b.layer.borderColor = WP_STROKE.CGColor;
}
- (void)_styleLength {
    [self _styleChip:_shortChip selected:(_length == WMReplyLengthShort)];
    [self _styleChip:_longChip  selected:(_length == WMReplyLengthLong)];
}
- (void)_pickShort { _length = WMReplyLengthShort; [self _styleLength]; }
- (void)_pickLong  { _length = WMReplyLengthLong;  [self _styleLength]; }

// "Order: … ›" at the right of the first vibe heading: the order in use, and a tap opens the order page.
- (void)_orderButtonAt:(CGFloat)y width:(CGFloat)W {
    UIButton *o = [UIButton buttonWithType:UIButtonTypeCustom];
    [o setTitle:[NSString stringWithFormat:@"Order: %@ ›", [WPStyle orderName:[WPStyle vibeOrder]]]
       forState:UIControlStateNormal];
    [o setTitleColor:WP_LINK forState:UIControlStateNormal];
    o.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    o.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    [o sizeToFit];
    CGFloat ow = ceil(o.bounds.size.width) + 16;
    o.frame = CGRectMake(W - 20 - ow, y - 10, ow, 36);       // centred on the heading's line, 36 high for the finger
    [o addTarget:self action:@selector(_order) forControlEvents:UIControlEventTouchUpInside];
    [_scroll addSubview:o];
}

// One vibe's chip, not yet on the sheet.
- (UIButton *)_vibeChip:(WMReplyMode)md {
    UIButton *b = [self _makeChip:WPVibeTitle(md) size:14];
    b.tag = md;
    [b addTarget:self action:@selector(_chip:) forControlEvents:UIControlEventTouchUpInside];
    [self _styleChip:b selected:(md == _mode)];
    return b;
}

// One labelled grid of vibe chips, in rows that fill the width. Returns the y below it.
- (CGFloat)_chipSection:(NSString *)title modes:(NSArray<NSNumber *> *)modes orderButton:(BOOL)orderButton
                     at:(CGFloat)y width:(CGFloat)W into:(NSMutableArray *)chips {
    if (orderButton) [self _orderButtonAt:y width:W];
    y = [self _sectionLabel:title at:y width:W];
    NSMutableArray<UIButton *> *mine = [NSMutableArray array];
    for (NSNumber *n in modes) {
        UIButton *b = [self _vibeChip:(WMReplyMode)n.integerValue];
        [_scroll addSubview:b];
        [mine addObject:b];
    }
    [chips addObjectsFromArray:mine];
    return [self _fillRows:mine at:y width:W rowHeight:36 counted:YES lastFill:0.7] + 14;
}

// The vibes kept on top while the rest is folded away: the first of the ranking (WPStyle favouritesFrom:), as
// many as fill three rows.
- (CGFloat)_favouriteStrip:(CGFloat)y width:(CGFloat)W into:(NSMutableArray *)chips {
    [self _orderButtonAt:y width:W];
    y = [self _sectionLabel:@"Favourites" at:y width:W];
    if (!_favRanked) _favRanked = [WPStyle favouritesFrom:WPAllModes()];    // once per showing: no chip moves under the finger
    NSMutableArray<UIButton *> *made = [NSMutableArray array];
    for (NSNumber *n in _favRanked) {
        if (made.count == 14) break;
        [made addObject:[self _vibeChip:(WMReplyMode)n.integerValue]];
    }
    NSUInteger end = 0;
    for (NSInteger row = 0; row < 3 && end < made.count; row++) end = [self _rowEnd:made from:end avail:W - 40 used:NULL];
    NSArray<UIButton *> *mine = [made subarrayWithRange:NSMakeRange(0, end)];
    for (UIButton *b in mine) [_scroll addSubview:b];
    [chips addObjectsFromArray:mine];
    _favShown = (NSInteger)mine.count;
    return [self _fillRows:mine at:y width:W rowHeight:36 counted:YES lastFill:0.5] + 12;
}

// Where the row that starts at chip i ends (one past its last chip), and the width its chips and gaps take. A row
// takes as many chips as fit; each may give up a few points of its padding to let one more in.
- (NSUInteger)_rowEnd:(NSArray<UIButton *> *)all from:(NSUInteger)i avail:(CGFloat)avail used:(CGFloat *)usedOut {
    CGFloat gap = 8, squeeze = 8, used = 0;
    NSUInteger j = i, n = all.count;
    while (j < n) {
        CGFloat total = used + (j > i ? gap : 0) + MIN(all[j].bounds.size.width, avail);
        if (j > i && total - squeeze * (CGFloat)(j - i + 1) > avail) break;
        used = total;
        j++;
    }
    if (usedOut) *usedOut = used;
    return j;
}

// Chips in rows that fill the width: what a row has left over is shared out among its chips, so every row ends at
// the right edge. Up to 1.0.73 each chip kept its own width and a row ended wherever it happened to: a ragged
// right edge, with up to a third of a row empty. A last row filled to less than lastFill of the width keeps its
// chips as they are. Returns the y under the rows.
- (CGFloat)_fillRows:(NSArray<UIButton *> *)all at:(CGFloat)y width:(CGFloat)W rowHeight:(CGFloat)rowH
             counted:(BOOL)counted lastFill:(CGFloat)lastFill {
    CGFloat m = 20, gap = 8, avail = W - 2 * m;
    NSUInteger n = all.count, i = 0;
    if (n == 0 || avail < 40) return y;
    while (i < n) {
        CGFloat used = 0;                                         // the chips' own widths and the gaps between them
        NSUInteger j = [self _rowEnd:all from:i avail:avail used:&used];
        CGFloat extra = avail - used;                             // shared out equally (given up, when negative)
        BOOL lastRow = (j == n);
        if (extra > 0 && lastRow && used < avail * lastFill) extra = 0;
        CGFloat each = extra / (CGFloat)(j - i), x = m;
        for (NSUInteger k = i; k < j; k++) {
            CGFloat w = MIN(all[k].bounds.size.width, avail) + each;
            CGFloat right = (k == j - 1 && extra != 0) ? m + avail : x + w;
            all[k].frame = CGRectMake(round(x), y, round(right) - round(x), rowH);
            x = right + gap;
        }
        if (counted) {
            _chipRows++;
            if (extra != 0 || fabs(used - avail) < 0.5) _chipRowsFull++;
        }
        y += rowH + gap;
        i = j;
    }
    return y - gap;
}

- (void)textViewDidChange:(UITextView *)tv {
    _contextText = tv.text;
    _contextHint.hidden = tv.text.length > 0;
}

- (void)_pasteContext {
    NSString *c = [[UIPasteboard generalPasteboard].string
                   stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!c.length) {
        _status.textColor = WP_ERROR;
        _status.text = @"Clipboard is empty — copy the context first.";
        return;
    }
    _contextText = c;
    _contextBox.text = c;
    _contextHint.hidden = YES;
    _status.textColor = WP_SUBTEXT;
    _status.text = @"Context pasted.";
}

// Keep the context box reachable above the keyboard: the overlap becomes extra scroll inset.
- (void)_kbChange:(NSNotification *)n {
    if (![self isUp]) return;                        // put aside: that is some other keyboard
    CGRect end = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect inView = [self.view convertRect:end fromView:nil];
    BOOL hidden = CGRectGetMinY(inView) >= CGRectGetMaxY(self.view.bounds) - 1;
    _kbHeight = hidden ? 0 : MAX(0, CGRectGetMaxY(_sheet.frame) - CGRectGetMinY(inView));
    [self _layoutSheet:NO];
    if (_kbHeight > 0 && _contextBox)
        [_scroll scrollRectToVisible:CGRectInset(_contextBox.frame, 0, -40) animated:YES];
}

// Size the sheet to its content: grows as replies arrive, capped at 88% of the screen (then scrolls).
- (void)_layoutSheet:(BOOL)animated {
    if (_animatingIn) return;
    CGRect b = self.view.bounds;
    if (b.size.width < 1) return;
    CGFloat bottomSafe = self.view.safeAreaInsets.bottom;
    CGFloat maxH = floor(b.size.height * 0.88);
    CGFloat want = kWPSheetTopPad + _scroll.contentSize.height + bottomSafe + 8;
    CGFloat h = MIN(maxH, MAX(want, 240));
    CGRect f = CGRectMake(0, b.size.height - h, b.size.width, h);
    // a sheet that scrolls keeps room under its last card for the back-to-top button
    _scroll.contentInset = UIEdgeInsetsMake(0, 0, bottomSafe + 8 + _kbHeight + (want > maxH ? 58 : 0), 0);
    CGFloat kb = _kbHeight;
    void (^apply)(void) = ^{
        self->_sheet.frame = f;
        self->_glass.frame = CGRectMake(0, 0, f.size.width, f.size.height);
        self->_scroll.frame = CGRectMake(0, kWPSheetTopPad, f.size.width, f.size.height - kWPSheetTopPad);
        self->_topBtn.frame = CGRectMake(f.size.width - 20 - 46, f.size.height - MAX(bottomSafe, 10) - 8 - 46 - kb, 46, 46);
    };
    if (animated && !CGRectEqualToRect(_sheet.frame, f))
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:apply completion:nil];
    else apply();
}

// New replies may start below the fold of a capped sheet: scroll them into view once it has resized.
- (void)_revealResults {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CGFloat maxOff = MAX(0, self->_scroll.contentSize.height + self->_scroll.contentInset.bottom
                                - self->_scroll.bounds.size.height);
        CGFloat target = MIN(maxOff, MAX(0, self->_results.frame.origin.y - 56));
        [self->_scroll setContentOffset:CGPointMake(0, target) animated:YES];
    });
}

// The line that says what is happening sits under the vibes: bring it into view (this never scrolls back up).
- (void)_revealStatus {
    if (!_status || _scroll.bounds.size.height < 1) return;
    CGFloat visible = _scroll.bounds.size.height - _scroll.contentInset.bottom;
    CGFloat maxOff = MAX(0, _scroll.contentSize.height - visible);
    CGFloat target = MIN(maxOff, CGRectGetMaxY(_status.frame) + 10 - visible);
    if (target > _scroll.contentOffset.y + 1) [_scroll setContentOffset:CGPointMake(0, target) animated:YES];
}

// The wheel beside the status line turns while replies are being written.
- (void)_showBusy {
    BOOL busy = _pending > 0, held = _heldToken != 0;
    if (busy) [_spinner startAnimating]; else [_spinner stopAnimating];
    _cancelBtn.hidden = !held;
    CGFloat x = busy ? 48 : 20, right = held ? CGRectGetMinX(_cancelBtn.frame) - 8 : self.view.bounds.size.width - 20;
    _status.frame = CGRectMake(x, _status.frame.origin.y, MAX(0, right - x), _status.frame.size.height);
}

// A tap on a vibe picks it and, unless that is switched off in Settings, writes the replies at once (up to 1.0.73
// it only picked the vibe, and "Write 3 replies" under all the vibes had to be found and tapped).
- (void)_chip:(UIButton *)b {
    [self _dropHeld:nil];            // a tap on another vibe while one is still held back: that one was the slip
    _mode = (WMReplyMode)b.tag;
    [self _rebuild];                 // re-render so the Photo Opener sub-menu shows/hides
    if (![WPStyle tapWrites]) return;
    if (_mode == WMReplyModePhotoOpener) {           // its styles are on show now: the tap on one of them writes
        _status.textColor = WP_SUBTEXT;
        _status.text = @"Now tap a photo style just above, and the replies are written.";
        [self _revealStatus];
        return;
    }
    [self _writeHeld:YES refine:nil how:WMRefineNone];
}
- (void)_photoChip:(UIButton *)b {
    _photoStyle = b.tag;
    for (UIButton *c in _photoChips) [self _styleChip:c selected:(c.tag == _photoStyle)];
    if ([WPStyle tapWrites]) [self _writeHeld:YES refine:nil how:WMRefineNone];
}
- (void)_len:(UISegmentedControl *)s { _length = s.selectedSegmentIndex == 1 ? WMReplyLengthLong : WMReplyLengthShort; }

#pragma mark - generate

// After a tap on a vibe nothing is sent for this long: time to take a slip of the finger back, for free.
static NSTimeInterval const kWPHoldSeconds = 1.2;

- (void)_generate { [self _writeHeld:NO refine:nil how:WMRefineNone]; }      // the Write button: no slip to catch

// Drops the batch that is still being held back. Nothing of it has been sent.
- (void)_dropHeld:(NSString *)say {
    if (_heldToken == 0) return;
    if (_heldTicket) [_inFlight removeObject:_heldTicket];
    _heldTicket = nil;
    _heldToken = 0;
    _pending = MAX(0, _pending - 1);
    if (_pending == 0) { _genBtn.enabled = YES; _genBtn.alpha = 1; }
    if (say.length) { _status.textColor = WP_SUBTEXT; _status.text = say; }
    [self _showBusy];
}
- (void)_cancelHeld { [self _dropHeld:@"Cancelled. Nothing was sent."]; }

// The replies of a vibe on the sheet already, newest first. They go with a new batch of that vibe, so that it is
// written with other answers, openings and jokes (1.0.82). Call cards are left out.
- (NSArray<NSString *> *)_shownForMode:(WMReplyMode)mode {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *r in _allReplies) {
        NSNumber *m = _replyMeta[r][@"mode"];
        if (m && m.integerValue == (NSInteger)mode && ![_noteReplies containsObject:r]) [out addObject:r];
    }
    return out;
}

// Writes one batch of replies. From a tap on a vibe it is held back for a moment first (Cancel, or a tap on
// another vibe, takes it back before anything is sent). With a picked reply it is a second round on that reply,
// in the vibe, the length and the photo style that reply was written in. Several batches may be on their way at once; the same
// thing asked twice is written once.
- (void)_writeHeld:(BOOL)held refine:(NSString *)picked how:(WMRefine)how {
    WMSettings *s = [WMSettings shared];
    if (!_demo && [s keyForProvider:s.provider].length == 0) {
        _status.textColor = WP_ERROR;
        _status.text = @"Add your API key first: tap the provider's name at the top.";
        [self _revealStatus];
        return;
    }
    [self.view endEditing:YES];
    if (held) [self _dropHeld:nil];                  // a second tap on a vibe while one is held back: the first was the slip
    NSDictionary *from = picked.length ? _replyMeta[picked] : nil;
    if (!from) { picked = nil; how = WMRefineNone; }
    WMReplyMode mode = from ? (WMReplyMode)[from[@"mode"] integerValue] : _mode;   // chips stay tappable meanwhile
    WMReplyLength length = from ? (WMReplyLength)[from[@"length"] integerValue] : _length;
    NSString *context = [_contextText copy] ?: @"";
    // the photo sub-style only applies to Photo Opener (cleared otherwise)
    NSInteger style = from ? [from[@"style"] integerValue] : _photoStyle;
    NSString *extra = (mode == WMReplyModePhotoOpener) ? WPPhotoStyleBrief(style) : nil;
    NSString *ticket = [NSString stringWithFormat:@"%ld|%ld|%ld|%@|%ld|%lu", (long)mode, (long)length,
                        (long)(extra ? style : -1), context, (long)how, (unsigned long)picked.hash];
#if WM_IN_APP
    for (UIImage *f in _frames) ticket = [ticket stringByAppendingFormat:@"|%p", (void *)f];     // of another part it is another question
#endif
    if ([_inFlight containsObject:ticket]) {         // a second tap on what is already being written
        [self _revealStatus];
        return;
    }
    [_inFlight addObject:ticket];
    _pending++;
    _failText = nil;
    NSInteger token = 0;
    if (held) { token = ++_holdCount; _heldToken = token; _heldTicket = ticket; }
    _genBtn.enabled = NO; _genBtn.alpha = 0.5;
    NSString *label = [WMPrompts labelForMode:mode];
    _busyText = held ? [NSString stringWithFormat:@"%@ picked. Writing in a moment…", label] : @"Reading the screen…";
    _status.textColor = WP_SUBTEXT;
    _status.text = _busyText;
    [self _showBusy];
    if (picked) [self _revealResults]; else [self _revealStatus];
    [WMPrompts setReplyCount:[WPStyle replyCount]];

    BOOL notes = [WMPrompts isTalkingPointsMode:mode];
    NSString *tag = how == WMRefineShorter ? @"shorter" : how == WMRefineBolder ? @"bolder"
                  : how == WMRefineLike ? @"more like it" : @"";
    CFAbsoluteTime tapped = CFAbsoluteTimeGetCurrent();
    NSArray<UIImage *> *frames = [_frames copy];
#if WM_IN_APP
    // Parts I picked are what the replies are about. Whole screens beside them only show what they belong to.
    NSIndexSet *cut = [frames indexesOfObjectsPassingTest:^BOOL(UIImage *f, __unused NSUInteger i, __unused BOOL *stop) {
        return [WMOCR pageOf:f] != nil;
    }];
    NSArray<UIImage *> *parts = [frames objectsAtIndexes:cut];
    NSMutableArray<UIImage *> *screens = [frames mutableCopy];
    [screens removeObjectsAtIndexes:cut];
    __block NSString *around = nil;                  // what was read on those screens
#endif
    void (^finish)(NSArray<NSString *> *, NSError *) = ^(NSArray<NSString *> *replies, NSError *err) {
        [self->_inFlight removeObject:ticket];
        self->_pending = MAX(0, self->_pending - 1);
        if (self->_pending == 0) { self->_genBtn.enabled = YES; self->_genBtn.alpha = 1; }
        [self _showBusy];
        if (err || replies.count == 0) {
            self->_failText = err ? err.localizedDescription : @"No replies — try again.";
            self->_status.textColor = WP_ERROR;
            self->_status.text = self->_failText;
            [self _batchDone];
            return;
        }
        if (notes) [self->_noteReplies addObjectsFromArray:replies];
        for (NSString *r in replies)                 // what each was written with: the line under it, a second round on it
            self->_replyMeta[r] = @{ @"mode": @(mode), @"length": @(length), @"style": @(style), @"label": label, @"tag": tag };
        self->_status.textColor = WP_SUBTEXT;
        // Dating apps: Short at most 170 characters, Long at most 245. Say so if a reply still runs over.
        NSInteger cap = (!notes && [WMApps currentKind] == WMAppKindDating)
            ? (length == WMReplyLengthShort ? 170 : 245) : 0;
        NSUInteger over = 0;
        if (cap) for (NSString *r in replies) if ((NSInteger)r.length > cap) over++;
        NSString *said = notes ? @"Tap a card to copy it for the call."
            : over ? [NSString stringWithFormat:@"Tap a reply to copy it. %@ over %ld characters.",
                      over == 1 ? @"One reply is" : [NSString stringWithFormat:@"%lu replies are", (unsigned long)over],
                      (long)cap]
            : @"Tap a reply to copy it. Refine takes one further.";
#if WM_IN_APP
        if (!notes && [WIApp typesReplies] && ![WPStyle stayOpen])
            said = @"Tap a reply: it goes into the message box. Refine takes one further.";
#endif
        self->_status.text = self->_pending > 0 ? [said stringByAppendingString:@" More are being written…"] : said;
        if (!self->_allReplies) self->_allReplies = [NSMutableArray array];
        // newest batch on top, older replies kept below
        [self->_allReplies insertObjects:replies
            atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, replies.count)]];
        while (self->_allReplies.count > 30) [self->_allReplies removeLastObject];
        [self _showReplies:self->_allReplies];
        [self _revealResults];
        [self _batchDone];
    };

    // The request itself, once the screen is read and the moment for taking a slip back is over. Main queue.
    void (^send)(NSString *, NSArray<UIImage *> *) = ^(NSString *transcript, NSArray<UIImage *> *ordered) {
        if (held) {
            if (self->_heldToken != token) return;   // taken back meanwhile: all of it was cleared away then
            self->_heldToken = 0;
            self->_heldTicket = nil;
        }
        if (!self->_demo) [WPStyle noteUsed:mode];   // counted for "Most used" and "Recently used"; never a self-test
        NSString *busy = @"Writing replies…";
        if (s.provider == WMAPIProviderClaude && notes) busy = @"Checking what's on near you…";
        else if (s.provider == WMAPIProviderClaude && mode == WMReplyModeHilarify) busy = @"Finding fresh local material…";
        else if (s.provider == WMAPIProviderClaude && mode == WMReplyModeFactCheck) busy = @"Checking the facts…";
        else if (s.provider == WMAPIProviderClaude && mode == WMReplyModeFactsOnly) busy = @"Pulling up the facts…";
        else if (mode == WMReplyModeDefuse) busy = @"Cooling things down…";
        else if (mode == WMReplyModeCatch) busy = @"Finding the hook…";
        else if (mode == WMReplyModeBanter) busy = @"Keeping it rolling…";
        else if (mode == WMReplyModeEloquence) busy = @"Adding a touch of class…";
        else if (mode == WMReplyModeRizz) busy = @"Turning on the charm…";
        else if (mode == WMReplyModePoetic) busy = @"Finding the words…";
        else if (mode == WMReplyModeHotInHere) busy = @"Turning up the heat…";
        else if (mode == WMReplyModeUndead) busy = @"Raising the dead…";
        else if (mode == WMReplyModeHookSinker) busy = @"Baiting the hook…";
        else if (mode == WMReplyModeCantTurnDown) busy = @"Making it an easy yes…";
        else if (mode == WMReplyModeFeelSpecial) busy = @"Noticing what others miss…";
        else if (mode == WMReplyModeClapback) busy = @"Loading the comeback…";
        else if (mode == WMReplyModeYoMama) busy = @"Asking yo mama…";
        else if (mode == WMReplyModeJustMe) busy = @"Keeping it natural…";
        else if (mode == WMReplyModeGotYou) busy = @"Being there…";
        else if (mode == WMReplyModeMyBad) busy = @"Owning it…";
        else if (mode == WMReplyModeAfterTheDate) busy = @"Thinking back on the date…";
        else if (mode == WMReplyModeRealTalk) busy = @"Getting real…";
        else if (mode == WMReplyModeThinkingOfYou) busy = @"Checking the time…";
        else if (mode == WMReplyModeKindNo) busy = @"Finding the kind words…";
        else if (mode == WMReplyModeGameOn) busy = @"Setting up the game…";
        else if (mode == WMReplyModeRainCheck) busy = @"Moving the plan…";
        else if (mode == WMReplyModeStoryReply) busy = @"Looking at her story…";
        else if (mode == WMReplyModeNudge) busy = @"Nudging politely…";
        else if (mode == WMReplyModeAskTheSame) busy = @"Turning the question round…";
        else if (mode == WMReplyModeMatchMe) busy = @"Reading her whole profile…";
        else if (mode == WMReplyModeShesPissedOff) busy = @"Making it up to her…";
        else if (mode == WMReplyModeGreetings) busy = @"Checking the time…";
        else if (mode == WMReplyModeMissU) busy = @"Missing her, with class…";
        else if (mode == WMReplyModeOstentatious) busy = @"Opening the thesaurus…";
        if (how != WMRefineNone) busy = @"Taking that one further…";
        self->_busyText = busy;
        if (self->_pending > 0) { self->_status.textColor = WP_SUBTEXT; self->_status.text = busy; }
        [self _showBusy];
        if (self->_demo) {                           // self-test: made-up replies, nothing is sent anywhere
            NSInteger n = [WMPrompts replyCountForMode:mode];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                NSMutableArray<NSString *> *made = [NSMutableArray array];
                NSUInteger batch = self->_allReplies.count / (NSUInteger)MAX(n, 1) + 1;
                for (NSInteger i = 1; i <= n; i++)
                    [made addObject:[NSString stringWithFormat:@"Made-up reply %ld of %ld in %@ (%@%@%@), batch %lu. %@",
                                     (long)i, (long)n, label, length == WMReplyLengthShort ? @"short" : @"longer",
                                     tag.length ? @", " : @"", tag, (unsigned long)batch,
                                     i % 2 ? @"Nothing was sent to a model for this one."
                                           : @"It only shows how a card sits on the sheet when a reply runs to a second or a third line."]];
                finish(made, nil);
            });
            return;
        }
        @try {
            // All of these are read while the prompt is put together, inside this call: set here, not when the tap
            // came, so a second batch started meanwhile cannot change them under this one. A new batch of a vibe
            // takes along the replies of it the sheet shows already (1.0.82: the same request again gave the same
            // first answers in the same order).
#if WM_IN_APP
            [WMPrompts setLeftOut:[WIApp leftOutOf:frames]];
            NSMutableDictionary *picks = parts.count ? [[WIPick about:parts] mutableCopy] : nil;
            picks[@"screens"] = @(screens.count);
            picks[@"around"] = around;
            [WMPrompts setParts:picks];
#endif
            [WMSettings shared].photoStyleExtra = extra;
            [WMPrompts setReplyCount:[WPStyle replyCount]];
            [WMPrompts setRefine:picked how:how];
            [WMPrompts setShown:(how == WMRefineNone && !notes) ? [self _shownForMode:mode] : nil];
            [[WMAPIClient shared] generateRepliesWithProvider:s.provider
                                                       frames:ordered ?: frames     // oldest screen first
                                                   transcript:transcript ?: @""
                                                      context:context
                                                         mode:mode
                                                       length:length
                                                   completion:finish];
        } @catch (id e) {
            finish(nil, [NSError errorWithDomain:@"Wingman" code:2
                                        userInfo:@{ NSLocalizedDescriptionKey: @"Something went wrong generating. Try again." }]);
        }
        [WMPrompts setRefine:nil how:WMRefineNone];
        [WMPrompts setShown:nil];
    };
    void (^afterHold)(NSString *, NSArray<UIImage *> *) = ^(NSString *transcript, NSArray<UIImage *> *ordered) {
        NSTimeInterval left = held ? kWPHoldSeconds - (CFAbsoluteTimeGetCurrent() - tapped) : 0;
        if (left <= 0) { send(transcript, ordered); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(left * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            send(transcript, ordered);
        });
    };

    if (_demo) { afterHold(@"", nil); return; }      // self-test: nothing is read and nothing is sent
    // Claude / Kimi see the frames themselves, so the OCR text is only a ME/THEM hint there: use Vision's
    // fast recognizer (several times quicker on a multi-screen capture). DeepSeek is text-only: accurate.
    BOOL fastOCR = (s.provider != WMAPIProviderDeepSeek) && frames.count > 0;
#if WM_IN_APP
    if (parts.count) {
        // A piece does not show whose words are whose, so what the reader says of it has to be right: the accurate one.
        void (^readParts)(NSArray<UIImage *> *) = ^(NSArray<UIImage *> *before) {
            [WMOCR readFrames:parts fast:NO completion:^(NSString *transcript, __unused NSInteger count, NSArray<UIImage *> *ordered) {
                afterHold(transcript, [before arrayByAddingObjectsFromArray:ordered ?: parts]);
            }];
        };
        if (screens.count == 0) { readParts(@[]); return; }
        [WMOCR readFrames:screens fast:fastOCR completion:^(NSString *transcript, __unused NSInteger count, NSArray<UIImage *> *ordered) {
            around = transcript;
            readParts(ordered ?: screens);
        }];
        return;
    }
#endif
    [WMOCR readFrames:frames fast:fastOCR completion:^(NSString *transcript, NSInteger count, NSArray<UIImage *> *ordered) {
        afterHold(transcript, ordered);              // the reading runs during the wait, so the wait costs next to nothing
    }];
}

- (void)_showReplies:(NSArray<NSString *> *)replies {
    for (UIView *v in _results.subviews) [v removeFromSuperview];
    _shownReplies = [replies copy];
    CGFloat W = self.view.bounds.size.width, m = 20, y = 0;
    NSInteger index = 0;
    for (NSString *r in _shownReplies) {
        NSDictionary *meta = _replyMeta[r];
        BOOL note = [_noteReplies containsObject:r];              // call cards: nothing to refine
        BOOL open = !note && [_refineOpen isEqualToString:r];
        CGFloat tw = W - 2*m - 28;
        CGRect box = [r boundingRectWithSize:CGSizeMake(tw, CGFLOAT_MAX)
                                     options:NSStringDrawingUsesLineFragmentOrigin
                                  attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:15]} context:nil];
        // pad, text, gap, the line under it, (the three ways to take it further), pad
        CGFloat textH = ceil(box.size.height), lineY = 12 + textH + 8, h = lineY + 16 + (open ? 10 + 32 : 0) + 14;
        UIButton *card = [UIButton buttonWithType:UIButtonTypeCustom];
        card.frame = CGRectMake(m, y, W-2*m, h);
        card.tag = index;
        card.backgroundColor = WP_CARD;
        card.layer.cornerRadius = 16;
        card.layer.borderWidth = 1;
        card.layer.borderColor = (open ? WP_LINK : WP_STROKE).CGColor;
        [card addTarget:self action:@selector(_copyCard:) forControlEvents:UIControlEventTouchUpInside];

        UILabel *txt = [[UILabel alloc] initWithFrame:CGRectMake(14, 12, tw, textH)];
        txt.numberOfLines = 0; txt.font = [UIFont systemFontOfSize:15]; txt.textColor = WP_TEXT;
        txt.text = r; txt.userInteractionEnabled = NO;
        [card addSubview:txt];

        // which vibe wrote it: with five to a batch and several batches on the sheet, the cards need telling apart
        NSString *vibe = meta[@"label"], *tag = meta[@"tag"];
        NSMutableString *line = [NSMutableString stringWithString:[_copiedReply isEqualToString:r] ? @"Copied ✓" : @"Tap to copy"];
#if WM_IN_APP
        if (!note && [WIApp typesReplies] && ![WPStyle stayOpen]) [line setString:@"Tap to use it"];
#endif
        if (vibe.length) [line appendFormat:@"  ·  %@", vibe];
        if (tag.length) [line appendFormat:@"  ·  %@", tag];
        UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(14, lineY, tw - (note ? 0 : 84), 16)];
        hint.text = line;
        hint.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        hint.textColor = WP_LINK; hint.userInteractionEnabled = NO;
        hint.adjustsFontSizeToFitWidth = YES; hint.minimumScaleFactor = 0.8;
        [card addSubview:hint];

        if (!note) {
            // A second round on this reply: "Refine" (or a long press on the card) shows the three ways.
            UIButton *refine = [UIButton buttonWithType:UIButtonTypeCustom];
            [refine setTitle:(open ? @"Refine ▴" : @"Refine ▾") forState:UIControlStateNormal];
            [refine setTitleColor:WP_LINK forState:UIControlStateNormal];
            refine.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
            refine.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
            refine.frame = CGRectMake(card.bounds.size.width - 14 - 84, lineY - 12, 84, 40);
            refine.tag = index;
            [refine addTarget:self action:@selector(_refineToggle:) forControlEvents:UIControlEventTouchUpInside];
            [card addSubview:refine];
            [card addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                    action:@selector(_refineHold:)]];
        }
        if (open) {
            NSArray<NSString *> *ways = @[ @"More like this", @"Shorter", @"Bolder" ];   // WMRefineLike, Shorter, Bolder
            CGFloat x = 14;
            for (NSInteger k = 0; k < (NSInteger)ways.count; k++) {
                UIButton *b = [self _makeChip:ways[(NSUInteger)k] size:13];
                [self _styleChip:b selected:NO];
                b.frame = CGRectMake(x, lineY + 16 + 10, b.bounds.size.width, 32);
                b.layer.cornerRadius = 16;
                b.tag = index * 10 + (k + 1);
                [b addTarget:self action:@selector(_refineTap:) forControlEvents:UIControlEventTouchUpInside];
                [card addSubview:b];
                x += b.bounds.size.width + 8;
            }
        }

        [_results addSubview:card];
        y += h + 10;
        index++;
    }
    _results.frame = CGRectMake(0, _results.frame.origin.y, W, y);
    _scroll.contentSize = CGSizeMake(W, _results.frame.origin.y + y + 8);
    [self _layoutSheet:YES];
}

// Opens the three ways under a card, or shuts them if that card's are open.
- (void)_refineOpenAt:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_shownReplies.count) return;
    NSString *r = _shownReplies[(NSUInteger)index];
    _refineOpen = [_refineOpen isEqualToString:r] ? nil : r;
    [self _showReplies:_allReplies];
}
- (void)_refineToggle:(UIButton *)b { [self _refineOpenAt:b.tag]; }
- (void)_refineHold:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) [self _refineOpenAt:g.view.tag];
}
- (void)_refineTap:(UIButton *)b {
    NSInteger index = b.tag / 10;
    WMRefine how = (WMRefine)(b.tag % 10);
    if (index < 0 || index >= (NSInteger)_shownReplies.count) return;
    NSString *picked = _shownReplies[(NSUInteger)index];
    _refineOpen = nil;
    [self _showReplies:_allReplies];
    [self _writeHeld:NO refine:picked how:how];      // two deliberate taps led here: nothing to hold back
}

- (void)_copyCard:(UIButton *)card {
    UILabel *txt = nil;
    for (UIView *v in card.subviews) if ([v isKindOfClass:[UILabel class]] && ((UILabel *)v).numberOfLines == 0) { txt = (UILabel *)v; break; }
    if (!txt.text.length) return;
    if (!_demo) [WPHost copyToClipboard:txt.text];   // the self-test's made-up replies never reach the clipboard
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    _status.textColor = WP_OK;
    if ([_noteReplies containsObject:txt.text]) {   // call notes, not a text: stay open so every card can be copied
        _status.text = @"Copied. Paste it into Notes before the call.";
        return;
    }
    if ([WPStyle stayOpen]) {                        // set in Look: compare, copy another, refine one
        _copiedReply = txt.text;
        _status.text = @"Copied. The sheet stays open: ✕ closes it.";
        [self _showReplies:_allReplies];
        return;
    }
#if WM_IN_APP
    if ([WIApp typesReplies]) {                      // in here it can go where it belongs; it is on the clipboard as well
        NSString *reply = [txt.text copy];
        _status.text = @"Into the message box…";
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (![self isUp]) return;                // a second tap on it: done already
            [self _close];
            [WIApp typeReply:reply];
        });
        return;
    }
#endif
    _status.text = @"Copied — paste it in the app.";
    // auto-close so the user lands straight back on the dating app to paste
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self _close]; });
}

#if WM_IN_APP
#pragma mark - inside an app

// A part of the page in the place of all of it. The page comes up over the sheet, standing still, and I drag a frame on it.
- (void)_pickPart {
    BOOL typing = [WIApp keyboardTop] < [UIScreen mainScreen].bounds.size.height - 1;
    [gWPWindow endEditing:YES];
    if (!typing) { [self _pickNow]; return; }
    // The page behind may have gone up with this sheet's keyboard: it is pictured once it is down again.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([self isUp]) [self _pickNow];
    });
}
- (void)_pickNow {
    BOOL up = [WIPick pick:^(UIImage *part) { if (part && [self isUp]) [self _takePart:part]; }];
    if (up || [WIPick up]) return;
    _status.textColor = WP_ERROR;
    _status.text = @"There is no picture of this page to pick from.";
    [self _revealStatus];
}

// The sheet opened with a picture of the whole page. What I picked stands for it now, unless there is more than that one:
// several screens stay, as background.
- (void)_takePart:(UIImage *)part {
    if (_frames.count == 1 && ![WMOCR pageOf:_frames[0]]) [_frames removeAllObjects];
    [_frames insertObject:part atIndex:[WIPick placeOf:part among:_frames]];
    [self _rebuild];
}

// The ✕ on a part. With the last one gone the whole page is back.
- (void)_dropPart:(UIButton *)b {
    NSUInteger i = (NSUInteger)b.tag;
    UIImage *page = i < _frames.count ? [WMOCR pageOf:_frames[i]] : nil;
    if (!page) return;
    [_frames removeObjectAtIndex:i];
    if (_frames.count == 0) [_frames addObject:page];
    [self _rebuild];
}

// The app goes to the background: the sheet closes now, before iOS takes the picture for the app switcher (the replies
// are private). As on every close they are kept for ten minutes.
+ (void)leftTheApp { [[self _current] _close]; }

// Replies are still on their way, to the sheet that is up or to the one closed last.
+ (BOOL)writing { return [self _current].pending > 0 || gWPLast.pending > 0; }
#endif

#pragma mark - self-test (Settings in front; nothing is sent to a model)

+ (void)selfTestOpen {
    CGSize size = [UIScreen mainScreen].bounds.size;
    if (size.width < 1 || size.height < 1) return;
    WPSheet *up = [self _current];
    if (up && !up.demo) return;                      // a real sheet is up: not ours to replace
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *made = [r imageWithActions:^(UIGraphicsImageRendererContext *rc) {       // stands in for a captured screen
        [WPHex(0x20222C) setFill];
        UIRectFill(CGRectMake(0, 0, size.width, size.height));
        [@"Made-up screen for the sheet's self-test" drawAtPoint:CGPointMake(24, size.height * 0.45)
            withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15], NSForegroundColorAttributeName: UIColor.whiteColor }];
    }];
    WPSheet *sheet = [[WPSheet alloc] initWithImage:made];
    sheet.demo = YES;
    [sheet presentGlobally];
}

+ (CGRect)selfTestFrame {
    WPSheet *s = [self _current];
    if (!s || !s.demo || gWPWindow.hidden) return CGRectZero;
    if (s.navigationController.topViewController != s) return gWPWindow.bounds;       // a page fills the screen
    return [s.sheet convertRect:s.sheet.bounds toView:nil];
}

+ (NSString *)selfTestDo:(NSString *)what {
    WPSheet *s = [self _current];
    if (!s) return @"no sheet is up";
    if (!s.demo) return @"the sheet that is up is a real one, not the self-test's: left alone";
    UINavigationController *nav = s.navigationController;
    NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSString *verb = [what stringByTrimmingCharactersInSet:spaces], *arg = @"";
    NSRange gap = [verb rangeOfString:@" "];
    if (gap.location != NSNotFound) {
        arg = [[verb substringFromIndex:gap.location + 1] stringByTrimmingCharactersInSet:spaces];
        verb = [verb substringToIndex:gap.location];
    }
    NSString *(^plain)(NSString *) = ^NSString *(NSString *t) {
        return [[t lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
    };
    UIScrollView *sc = s.scroll;
    CGFloat maxOff = MAX(0, sc.contentSize.height + sc.contentInset.bottom - sc.bounds.size.height);
    if ([verb isEqualToString:@"close"]) { [s _close]; return @"closed"; }
    if ([verb isEqualToString:@"back"]) { [nav popToRootViewControllerAnimated:NO]; return @"back on the sheet"; }
    if ([verb isEqualToString:@"look"] || [verb isEqualToString:@"order"]) {
        [nav popToRootViewControllerAnimated:NO];
        UIViewController *page = nil;
        if ([verb isEqualToString:@"look"]) page = [WPLookVC new];
        else page = [WPVibeOrderVC new];
        [nav pushViewController:page animated:NO];
        return [verb stringByAppendingString:@" page opened"];
    }
    if ([verb isEqualToString:@"refresh"]) {
        [WPStyle reload];
        s.vibeSections = nil;
        s.favRanked = nil;
        if (nav.topViewController == s) [s _rebuild];
        else [nav.topViewController viewWillAppear:NO];           // the look page builds itself there
        return [@"rebuilt: " stringByAppendingString:[WPStyle diagnostics]];
    }
    if ([verb isEqualToString:@"behind"]) {           // a made-up bright or dark screen behind the glass, or none
        static NSInteger const kBehindTag = 0x57504244;
        [[nav.view viewWithTag:kBehindTag] removeFromSuperview];
        BOOL bright = [arg isEqualToString:@"bright"], dark = [arg isEqualToString:@"dark"];
        if (!bright && !dark) {
            [s _measureBehind];
            [s _rebuild];
            return @"behind: the app itself";
        }
        CGSize size = nav.view.bounds.size;
        if (size.width < 1 || size.height < 1) return @"behind: no room";
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size];
        UIImage *made = [r imageWithActions:^(UIGraphicsImageRendererContext *rc) {
            [(bright ? UIColor.whiteColor : UIColor.blackColor) setFill];
            UIRectFill(CGRectMake(0, 0, size.width, size.height));
            NSArray<UIColor *> *blocks = @[ WPHex(0xE4572E), WPHex(0x17BEBB), WPHex(0xFFC914), WPHex(0x76B041), WPHex(0x7C5CFF) ];
            CGFloat y = 60;
            for (NSUInteger i = 0; y < size.height; i++) {            // picture-sized blocks and lines of "text"
                [blocks[i % blocks.count] setFill];
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(20, y, size.width - 40, 150) cornerRadius:18] fill];
                [(bright ? UIColor.blackColor : UIColor.whiteColor) setFill];
                for (int line = 0; line < 3; line++)
                    UIRectFill(CGRectMake(20, y + 166 + 22 * line, (size.width - 40) * (line == 2 ? 0.55 : 1), 10));
                y += 250;
            }
        }];
        UIImageView *behind = [[UIImageView alloc] initWithFrame:nav.view.bounds];
        behind.image = made;
        behind.tag = kBehindTag;
        [nav.view insertSubview:behind atIndex:0];
        [WPStyle setBehind:WPBrightness(made, 0.12)];             // as the sheet measures the screen it was opened over
        [s _rebuild];
        return [NSString stringWithFormat:@"behind: a made-up %@ screen, %.0f%% bright", bright ? @"bright" : @"dark",
                (double)([WPStyle behind] * 100)];
    }
    if ([verb isEqualToString:@"all"]) {              // the row that unfolds and folds the vibes under the favourites
        if (![WPStyle favourites]) return @"favourites are off: every vibe is on show";
        [s _toggleAll];
        return s.allOpen ? @"the other vibes are unfolded" : @"the other vibes are folded away";
    }
    if ([verb isEqualToString:@"cancel"]) {
        if (s.cancelBtn.hidden || s.heldToken == 0) return @"nothing is held back";
        [s.cancelBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
        return [NSString stringWithFormat:@"Cancel was pressed: %ld being written, status line: %@", (long)s.pending, s.status.text ?: @""];
    }
    if ([verb isEqualToString:@"card"]) {             // card <n> copy | open | like | shorter | bolder (n from the top, 1 first)
        NSArray<NSString *> *bits = [arg componentsSeparatedByString:@" "];
        NSInteger n = bits.firstObject.integerValue;
        NSString *act = bits.count > 1 ? bits[1] : @"";
        if (n < 1 || n > (NSInteger)s.shownReplies.count) return @"no card with that number";
        UIButton *card = nil;
        for (UIView *v in s.results.subviews) if ([v isKindOfClass:[UIButton class]] && v.tag == n - 1) card = (UIButton *)v;
        if (!card) return @"no card with that number";
        if ([act isEqualToString:@"copy"]) {
            [card sendActionsForControlEvents:UIControlEventTouchUpInside];
            return [NSString stringWithFormat:@"card %ld tapped: window %@, status line: %@", (long)n, [WPSheet windowState], s.status.text ?: @""];
        }
        if ([act isEqualToString:@"open"]) {
            [s _refineOpenAt:n - 1];
            return [NSString stringWithFormat:@"card %ld: its three ways are %@", (long)n, s.refineOpen ? @"on show" : @"put away"];
        }
        NSInteger how = [act isEqualToString:@"like"] ? WMRefineLike : [act isEqualToString:@"shorter"] ? WMRefineShorter
                      : [act isEqualToString:@"bolder"] ? WMRefineBolder : WMRefineNone;
        if (how == WMRefineNone) return @"card <n> copy | open | like | shorter | bolder";
        if (![s.refineOpen isEqualToString:s.shownReplies[(NSUInteger)(n - 1)]]) [s _refineOpenAt:n - 1];
        for (UIView *v in s.results.subviews) if ([v isKindOfClass:[UIButton class]] && v.tag == n - 1) card = (UIButton *)v;
        UIButton *way = nil;
        for (UIView *v in card.subviews) if ([v isKindOfClass:[UIButton class]] && v.tag == (n - 1) * 10 + how && how != 0
                                             && ((UIButton *)v).currentTitle.length && ![((UIButton *)v).currentTitle hasPrefix:@"Refine"])
            way = (UIButton *)v;
        if (!way) return @"that card has no such button";
        [way sendActionsForControlEvents:UIControlEventTouchUpInside];
        return [NSString stringWithFormat:@"card %ld, %@ pressed: %ld being written", (long)n, way.currentTitle, (long)s.pending];
    }
    if ([verb isEqualToString:@"last"]) {             // the button that brings back the sheet closed before this one
        if (!s.lastChip || s.lastChip.hidden) return gWPLast && !gWPLast.demo ? @"a real sheet is kept: left alone" : @"no last sheet to bring back";
        NSString *said = s.lastChip.currentTitle;
        [s.lastChip sendActionsForControlEvents:UIControlEventTouchUpInside];
        WPSheet *now = [self _current];
        return [NSString stringWithFormat:@"\"%@\" pressed: %@ is up, window %@, %lu replies on it, %ld being written", said,
                now == s ? @"the same sheet" : now ? @"the last sheet" : @"none", [WPSheet windowState],
                (unsigned long)now.allReplies.count, (long)now.pending];
    }
    if ([verb isEqualToString:@"long"])  { [s _pickLong];  return @"length: longer"; }
    if ([verb isEqualToString:@"short"]) { [s _pickShort]; return @"length: short"; }
    if ([verb isEqualToString:@"bottom"]) {
        [sc setContentOffset:CGPointMake(0, maxOff) animated:NO];
        return [NSString stringWithFormat:@"scrolled to %.0f; top button %@", (double)sc.contentOffset.y,
                s.topBtn.alpha > 0.5 ? @"showing" : @"hidden"];
    }
    if ([verb isEqualToString:@"scroll"]) {
        [sc setContentOffset:CGPointMake(0, MAX(0, MIN(maxOff, (CGFloat)arg.doubleValue))) animated:NO];
        return [NSString stringWithFormat:@"scrolled to %.0f of %.0f", (double)sc.contentOffset.y, (double)maxOff];
    }
    if ([verb isEqualToString:@"top"]) {
        if (s.topBtn.alpha < 0.5) return @"the top button is not showing";
        [s.topBtn sendActionsForControlEvents:UIControlEventTouchUpInside];
        return @"the top button was pressed";
    }
    if ([verb isEqualToString:@"vibe"]) {
        for (UIButton *chip in s.chips) {
            if (![plain([WMPrompts labelForMode:(WMReplyMode)chip.tag]) isEqualToString:plain(arg)]) continue;
            [chip sendActionsForControlEvents:UIControlEventTouchUpInside];
            return [NSString stringWithFormat:@"tapped %@: %ld being written", [WMPrompts labelForMode:(WMReplyMode)chip.tag],
                    (long)s.pending];
        }
        return @"no chip with that name";
    }
    if ([verb isEqualToString:@"info"]) {
        CGRect f = [self selfTestFrame];
        CGSize screen = [UIScreen mainScreen].bounds.size;
        NSMutableArray<NSString *> *first = [NSMutableArray array];
        for (UIButton *chip in s.chips) {
            if (first.count == 6) break;
            [first addObject:[WMPrompts labelForMode:(WMReplyMode)chip.tag]];
        }
        return [NSString stringWithFormat:@"sheet %.0f x %.0f at y %.0f of a %.0f x %.0f screen, window %@; content %.0f tall, "
                @"scrolled %.0f of %.0f; %lu vibes in %ld rows, %ld of them end at the right edge; first: %@; picked %@; "
                @"%lu replies shown, %ld being written; write button %@; top button %@ at %.0f,%.0f; background: %@; %@; "
                @"status line: %@; favourites %ld on top, the rest %@; held back: %@; of %@ on the sheet already: %lu; "
                @"last sheet: %@",
                (double)f.size.width, (double)f.size.height, (double)f.origin.y, (double)screen.width, (double)screen.height,
                [WPSheet windowState], (double)sc.contentSize.height, (double)sc.contentOffset.y, (double)maxOff,
                (unsigned long)s.chips.count, (long)s.chipRows, (long)s.chipRowsFull, [first componentsJoinedByString:@", "],
                [WMPrompts labelForMode:s.mode], (unsigned long)s.allReplies.count, (long)s.pending,
                s.genBtn ? @"shown" : @"not shown", s.topBtn.alpha > 0.5 ? @"showing" : @"hidden",
                (double)CGRectGetMidX(s.topBtn.frame), (double)(f.origin.y + CGRectGetMidY(s.topBtn.frame)),
                s.glass.engine, [WPStyle diagnostics], s.status.text ?: @"", (long)s.favShown,
                ![WPStyle favourites] ? @"on show (favourites off)" : s.allOpen ? @"unfolded" : @"folded away",
                s.heldToken ? @"one batch" : @"nothing", [WMPrompts labelForMode:s.mode],
                (unsigned long)[s _shownForMode:s.mode].count,
                s.lastChip && !s.lastChip.hidden ? s.lastChip.currentTitle : @"none offered"];
    }
    return @"unknown step (info, vibe <name>, top, bottom, scroll <points>, long, short, look, order, back, refresh, "
            "behind <bright|dark|app>, all, cancel, card <n> copy|open|like|shorter|bolder, last, close)";
}

@end
