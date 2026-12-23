/*  WAHomeVC.m — the app's one screen: the three set-up steps, the AI key and model, a few words about you,
    a way to try Wingman without the keyboard, and a status text to send when something does not work.     */

#import "WAApp.h"
#import <ReplayKit/ReplayKit.h>

@interface WAHomeVC () <UITextFieldDelegate>
@end

@implementation WAHomeVC {
    UIScrollView *_scroll;
    UIStackView *_stack;
    UILabel *_stepKeyboard, *_stepAccess, *_stepPhotos, *_missingNote;
    UIButton *_photosButton;
    UISegmentedControl *_providerSeg;
    UITextField *_keyField, *_styleField, *_cityField;
    UIButton *_modelButton, *_copyButton;
    UILabel *_aiNote, *_shareNote, *_diag, *_capNote;
    UIButton *_capButton;
    RPSystemBroadcastPickerView *_picker;     // iOS's own start/stop sheet for a screen broadcast
    WMAPIProvider _keyProvider;               // whose key is being typed: the provider picked when the field was opened
}

static NSString *WAProviderName(WMAPIProvider p) {
    return p == WMAPIProviderDeepSeek ? @"DeepSeek" : p == WMAPIProviderKimi ? @"Kimi" : @"Claude";
}

#pragma mark - building blocks

- (UILabel *)_label:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *l = [UILabel new];
    l.text = text;
    l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:size weight:weight];
    l.textColor = color;
    return l;
}

- (UIButton *)_button:(NSString *)title primary:(BOOL)primary action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.75;
    b.backgroundColor = primary ? WA_ACCENT : WA_BG;
    [b setTitleColor:(primary ? UIColor.whiteColor : WA_TEXT) forState:UIControlStateNormal];
    b.layer.cornerRadius = 12;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [b.heightAnchor constraintEqualToConstant:46].active = YES;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UITextField *)_field:(NSString *)placeholder {
    UITextField *f = [UITextField new];
    f.placeholder = placeholder;
    f.font = [UIFont systemFontOfSize:16];
    f.textColor = WA_TEXT;
    f.backgroundColor = WA_BG;
    f.layer.cornerRadius = 10;
    f.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 10)];
    f.leftViewMode = UITextFieldViewModeAlways;
    f.rightView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 10)];
    f.rightViewMode = UITextFieldViewModeAlways;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.returnKeyType = UIReturnKeyDone;
    f.delegate = self;
    [f.heightAnchor constraintEqualToConstant:44].active = YES;
    return f;
}

- (UIView *)_card:(NSString *)title rows:(NSArray<UIView *> *)rows {
    UIView *card = [UIView new];
    card.backgroundColor = WA_CARD;
    card.layer.cornerRadius = 16;
    NSMutableArray *all = [NSMutableArray arrayWithObject:
        [self _label:title size:13 weight:UIFontWeightBold color:WA_SUBTEXT]];
    [all addObjectsFromArray:rows];
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:all];
    s.axis = UILayoutConstraintAxisVertical;
    s.spacing = 10;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
        [s.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
        [s.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [s.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
    ]];
    return card;
}

#pragma mark - view

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Wingman";
    self.view.backgroundColor = WA_BG;

    _scroll = [UIScrollView new];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll.alwaysBounceVertical = YES;
    _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:_scroll];

    // 1. set up
    _stepKeyboard = [self _label:@"" size:15 weight:UIFontWeightMedium color:WA_TEXT];
    _stepAccess   = [self _label:@"" size:15 weight:UIFontWeightMedium color:WA_TEXT];
    _stepPhotos   = [self _label:@"" size:15 weight:UIFontWeightMedium color:WA_TEXT];
    _photosButton = [self _button:@"Allow Photos" primary:YES action:@selector(_photos)];
    // Shown only when this copy has no keyboard extension in it (see +[WAStore keyboardBundle]).
    _missingNote = [self _label:@"The tool that signed this copy took the keyboard out, so iOS has no Wingman keyboard "
                                 "to list in Settings. Sign the .ipa again with the switch that removes app extensions "
                                 "(also called PlugIns) turned off.\n\nUntil then Try it here below still works: take a "
                                 "screenshot, open Wingman, tap a reply, Copy."
                           size:13 weight:UIFontWeightMedium color:WA_ERROR];
    _missingNote.hidden = YES;
    UILabel *how = [self _label:@"Add the keyboard in Settings › General › Keyboard › Keyboards › Add New Keyboard › "
                                 "Wingman, then tap Wingman in that list and turn on Allow Full Access.\n\nIn a chat: take a "
                                 "screenshot, hold the globe key, choose Wingman, pick a vibe, tap a reply."
                           size:13 weight:UIFontWeightRegular color:WA_SUBTEXT];
    UIView *setup = [self _card:@"SET UP" rows:@[ _stepKeyboard, _missingNote, _stepAccess, _stepPhotos, _photosButton,
        [self _button:@"Open iPhone Settings" primary:NO action:@selector(_openSettings)], how ]];

    // 2. AI
    _providerSeg = [[UISegmentedControl alloc] initWithItems:@[@"Claude", @"DeepSeek", @"Kimi"]];
    _providerSeg.selectedSegmentTintColor = WA_ACCENT;
    [_providerSeg setTitleTextAttributes:@{ NSForegroundColorAttributeName: UIColor.whiteColor } forState:UIControlStateSelected];
    [_providerSeg addTarget:self action:@selector(_providerChanged) forControlEvents:UIControlEventValueChanged];
    _keyField = [self _field:@"Paste your API key"];
    _keyField.secureTextEntry = YES;
    _keyField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _modelButton = [self _button:@"Model" primary:NO action:@selector(_pickModel)];
    _aiNote = [self _label:@"" size:13 weight:UIFontWeightRegular color:WA_SUBTEXT];
    UIView *ai = [self _card:@"AI" rows:@[ _providerSeg, _keyField,
        [self _button:@"Paste key from clipboard" primary:NO action:@selector(_pasteKey)], _modelButton, _aiNote ]];

    // 3. about me
    _styleField = [self _field:@"Sound like me (a few words on how you text)"];
    _cityField = [self _field:@"My city (for Phone Convo)"];
    UIView *me = [self _card:@"ABOUT ME" rows:@[ _styleField, _cityField ]];

    // 4. use it
    _shareNote = [self _label:@"" size:13 weight:UIFontWeightRegular color:WA_SUBTEXT];
    _copyButton = [self _button:@"Copy settings to the keyboard" primary:NO action:@selector(_copySettings)];
    UIView *use = [self _card:@"USE IT" rows:@[
        [self _button:@"Try it here" primary:YES action:@selector(_try)], _copyButton, _shareNote ]];

    // 4b. the screen without a screenshot
    _capNote = [self _label:@"" size:15 weight:UIFontWeightMedium color:WA_TEXT];
    _capButton = [self _button:@"Start screen capture" primary:NO action:@selector(_capture)];
    UILabel *capHow = [self _label:@"iOS lets no keyboard take a screenshot, so there are two ways to skip the buttons.\n\n"
        "1. Back Tap. Settings › Accessibility › Touch › Back Tap › Double Tap › Screenshot. Two taps on the back of "
        "the phone take a screenshot and the keyboard picks it up by itself.\n\n"
        "2. Screen capture. Start it here and tap Start Broadcast. While iOS shows its red recording mark, the 📸 "
        "button in the keyboard takes the screen as it is. Wingman keeps only the newest frame in memory and saves one "
        "only when you tap 📸. Stop it from the red mark, or here. It uses some battery, and apps that hide their "
        "screen from recordings come out blank."
                              size:13 weight:UIFontWeightRegular color:WA_SUBTEXT];
    UIView *cap = [self _card:@"NO-BUTTON SCREENSHOT" rows:@[ _capNote, _capButton, capHow ]];
    _picker = [[RPSystemBroadcastPickerView alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    _picker.showsMicrophoneButton = NO;
    _picker.preferredExtension = [WAStore broadcastBundle].bundleIdentifier;
    _picker.hidden = YES;
    [self.view addSubview:_picker];

    // 5. status
    _diag = [self _label:@"" size:11.5 weight:UIFontWeightRegular color:WA_SUBTEXT];
    _diag.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    UIView *status = [self _card:@"STATUS" rows:@[ _diag,
        [self _button:@"Copy status" primary:NO action:@selector(_copyStatus)] ]];

    _stack = [[UIStackView alloc] initWithArrangedSubviews:@[ setup, ai, me, use, cap, status ]];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 16;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_scroll addSubview:_stack];

    UILayoutGuide *content = _scroll.contentLayoutGuide, *frame = _scroll.frameLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16],
        [_stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-16],
        [_stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [_stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [_stack.widthAnchor constraintEqualToAnchor:frame.widthAnchor constant:-32],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_refresh)
                                                 name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self _refresh];
}

#pragma mark - state

- (NSString *)_keyboardID { return [WAStore keyboardBundle].bundleIdentifier; }

// iOS lists the keyboards you have added in a setting every app can read.
- (BOOL)_keyboardAdded {
    NSString *kb = [self _keyboardID];
    id list = [[NSUserDefaults standardUserDefaults] objectForKey:@"AppleKeyboards"];
    if (!kb.length || ![list isKindOfClass:[NSArray class]]) return NO;
    for (id k in list) if ([k isKindOfClass:[NSString class]] && [k containsString:kb]) return YES;
    return NO;
}

- (void)_step:(UILabel *)l done:(BOOL)done text:(NSString *)text {
    l.text = [NSString stringWithFormat:@"%@  %@", done ? @"✓" : @"○", text];
    l.textColor = done ? WA_OK : WA_TEXT;
}

- (void)_refresh {
    WMSettings *s = [WMSettings shared];
    [s reload];
    NSUserDefaults *ud = [WAStore defaults];

    BOOL inside = ([WAStore keyboardBundle] != nil);
    BOOL added = inside && [self _keyboardAdded];
    [self _step:_stepKeyboard done:added text:added ? @"Wingman keyboard added" : @"Add the Wingman keyboard"];
    if (!inside) {
        _stepKeyboard.text = @"✗  This copy of Wingman has no keyboard inside";
        _stepKeyboard.textColor = WA_ERROR;
    }
    _missingNote.hidden = inside;

    BOOL seen = [WAStore isShared] && [ud doubleForKey:@"wa.kbSeen"] > 0;
    BOOL access = seen && [ud boolForKey:@"wa.kbFullAccess"];
    [self _step:_stepAccess done:access
           text:access ? @"Allow Full Access is on"
              : seen ? @"Turn on Allow Full Access for Wingman"
              : @"Allow Full Access (shown here once the keyboard has been opened)"];

    PHAuthorizationStatus ph = [WAShots status];
    BOOL full = (ph == PHAuthorizationStatusAuthorized);
    [self _step:_stepPhotos done:full
           text:full ? @"Photos: full access"
                     : [NSString stringWithFormat:@"Photos: %@. Choose Full Access", [WAShots statusText]]];
    _photosButton.hidden = full;
    [_photosButton setTitle:(ph == PHAuthorizationStatusNotDetermined ? @"Allow Photos" : @"Change Photos access in Settings")
                   forState:UIControlStateNormal];

    WMAPIProvider p = s.provider;
    _providerSeg.selectedSegmentIndex = (p == WMAPIProviderDeepSeek) ? 1 : (p == WMAPIProviderKimi) ? 2 : 0;
    BOOL hasKey = [s keyForProvider:p].length > 0;
    if (!_keyField.isFirstResponder) {
        _keyField.text = @"";
        _keyField.placeholder = hasKey ? @"Key saved. Paste a new one to replace it" : @"Paste your API key";
    }
    [_modelButton setTitle:[NSString stringWithFormat:@"Model: %@", [s modelForProvider:p]] forState:UIControlStateNormal];
    if (!_aiNote.text.length)
        _aiNote.text = hasKey ? @"Tap the model to check the key and choose another model."
                              : @"The key stays on this iPhone and is only sent to the AI service you chose.";
    if (!_styleField.isFirstResponder) _styleField.text = s.soundLikeMe;
    if (!_cityField.isFirstResponder) _cityField.text = s.myCity;

    BOOL shared = [WAStore isShared];
    _copyButton.hidden = shared;
    _shareNote.text = shared
        ? @"Try it here reads your newest screenshot inside the app: handy for a test, or when you would rather copy and paste."
        : @"This install did not keep the storage the app and the keyboard share. After changing anything here, tap Copy "
           "settings to the keyboard, switch to the Wingman keyboard and tap Import settings.";

    NSBundle *bc = [WAStore broadcastBundle];
    BOOL running = WACaptureRunning();
    if (!bc) { _capNote.text = @"✗  This copy has no screen-capture part (removed when it was signed)"; _capNote.textColor = WA_ERROR; }
    else if (!WACaptureDir()) { _capNote.text = @"✗  Signed without shared storage: 📸 cannot work, Back Tap can"; _capNote.textColor = WA_ERROR; }
    else [self _step:_capNote done:running text:running ? @"Screen capture is running: tap 📸 in the keyboard" : @"Screen capture is off"];
    _capButton.hidden = !bc || !WACaptureDir();
    [_capButton setTitle:(running ? @"Stop screen capture" : @"Start screen capture") forState:UIControlStateNormal];

    _diag.text = [self _statusText];
}

// The picker is iOS's own control; its one button opens the Start Broadcast sheet with Wingman chosen.
- (void)_capture {
    _picker.preferredExtension = [WAStore broadcastBundle].bundleIdentifier;
    BOOL sent = NO;
    for (UIView *v in _picker.subviews)
        if ([v isKindOfClass:[UIButton class]]) { [(UIButton *)v sendActionsForControlEvents:UIControlEventAllTouchEvents]; sent = YES; }
    if (!sent) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Start it from Control Centre"
            message:@"Open Control Centre, hold the Screen Recording button, choose Wingman and tap Start Broadcast."
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
    }
    __weak WAHomeVC *weak = self;                       // the mark appears a moment after the sheet's countdown
    for (NSNumber *t in @[ @4, @8, @14 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(),
                       ^{ [weak _refresh]; });
}

- (NSString *)_statusText {
    NSUserDefaults *ud = [WAStore defaults];
    WMSettings *s = [WMSettings shared];
    NSMutableString *t = [NSMutableString string];
    [t appendFormat:@"Wingman %@ (%@)\n", WA_VERSION, [NSBundle mainBundle].bundleIdentifier];
    [t appendFormat:@"iOS %@\n", [UIDevice currentDevice].systemVersion];
    [t appendFormat:@"%@\n", [WAStore sharingNote]];
    if ([WAStore groupID]) [t appendFormat:@"group: %@\n", [WAStore groupID]];
    NSBundle *kb = [WAStore keyboardBundle];
    [t appendFormat:@"keyboard inside this copy: %@\n",
        kb ? [NSString stringWithFormat:@"yes (%@)", kb.bundleIdentifier] : @"NO, removed when it was signed"];
    [t appendFormat:@"signed, app: %@\n", [WAStore signingNoteForBundle:[NSBundle mainBundle]]];
    [t appendFormat:@"signed, keyboard: %@\n", [WAStore signingNoteForBundle:kb]];
    NSBundle *bc = [WAStore broadcastBundle];
    [t appendFormat:@"screen capture inside this copy: %@\n",
        bc ? [NSString stringWithFormat:@"yes (%@)", bc.bundleIdentifier] : @"NO, removed when it was signed"];
    [t appendFormat:@"signed, screen capture: %@\n", [WAStore signingNoteForBundle:bc]];
    [t appendFormat:@"screen capture: %@\n", WACaptureRunning() ? @"running" : @"off"];
    [t appendFormat:@"keyboard: %@, %@\n", [self _keyboardAdded] ? @"added" : @"not added",
        [ud doubleForKey:@"wa.kbSeen"] > 0 ? ([ud boolForKey:@"wa.kbFullAccess"] ? @"full access on" : @"full access OFF")
                                           : @"not opened yet"];
    [t appendFormat:@"photos: %@\n", [WAShots statusText]];
    [t appendFormat:@"AI: %@, model %@, key %@\n",
        WAProviderName(s.provider),
        [s modelForProvider:s.provider], ![s keyForProvider:s.provider].length ? @"missing"
            : [s wa_keysInKeychain] ? @"saved in the Keychain"
            : [WAStore isShared] ? @"saved in the settings (it goes into the Keychain when the keyboard is opened)"
            : @"saved in the settings"];
    [t appendFormat:@"app: %@\n\n", [WAEngine readerNote]];
    [t appendString:[WAStore logText]];
    return t;
}

#pragma mark - actions

- (void)_openSettings {
    NSURL *u = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
    if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
}

- (void)_photos {
    if ([WAShots status] == PHAuthorizationStatusNotDetermined) {
        [WAShots requestAccess:^(PHAuthorizationStatus status) {
            [WAStore log:[NSString stringWithFormat:@"photos asked: %@", [WAShots statusText]]];
            [self _refresh];
        }];
    } else [self _openSettings];
}

- (WMAPIProvider)_pickedProvider {
    NSInteger i = _providerSeg.selectedSegmentIndex;
    return i == 1 ? WMAPIProviderDeepSeek : i == 2 ? WMAPIProviderKimi : WMAPIProviderClaude;
}

static NSString *WATrim(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// The switch has moved by now, and a key may still be being typed for the provider before. Ending the edit saves
// that key, and _refresh then puts the switch back to the provider that is saved. So the pick is read first and
// saved last. (Up to 1.0.19 the key was saved under the provider just picked, and the pick itself was undone.)
- (void)_providerChanged {
    WMAPIProvider picked = [self _pickedProvider], before = _keyProvider;
    BOOL typing = _keyField.isFirstResponder && WATrim(_keyField.text).length > 0;
    [self.view endEditing:YES];
    [[WMSettings shared] saveProvider:picked];
    _aiNote.text = typing ? [NSString stringWithFormat:@"The key you were typing was saved for %@.", WAProviderName(before)] : @"";
    _aiNote.textColor = typing ? WA_OK : WA_SUBTEXT;
    [self _refresh];
}

- (void)_saveKey:(NSString *)key forProvider:(WMAPIProvider)p {
    NSString *t = WATrim(key);
    if (!t.length) return;
    [[WMSettings shared] saveKey:t forProvider:p];
    [WAStore log:@"API key saved"];
    _aiNote.textColor = WA_OK;
    _aiNote.text = @"Key saved. Tap the model to check it.";
    _keyField.text = @"";
    [self _refresh];
}

- (void)_pasteKey {
    [self.view endEditing:YES];
    NSString *c = [UIPasteboard generalPasteboard].string;
    if (!WATrim(c).length) {
        _aiNote.textColor = WA_ERROR;
        _aiNote.text = @"The clipboard is empty. Copy your API key first.";
        return;
    }
    [self _saveKey:c forProvider:[self _pickedProvider]];
}

- (void)_pickModel {
    [self.view endEditing:YES];
    WMSettings *s = [WMSettings shared];
    WMAPIProvider p = [self _pickedProvider];
    if ([s keyForProvider:p].length == 0) {
        _aiNote.textColor = WA_ERROR;
        _aiNote.text = @"Add the API key first.";
        return;
    }
    _aiNote.textColor = WA_SUBTEXT;
    _aiNote.text = @"Checking the key…";
    [WMModels fetchForProvider:p force:YES completion:^(NSArray<NSDictionary *> *models, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (err || models.count == 0) {
                self->_aiNote.textColor = WA_ERROR;
                self->_aiNote.text = err.localizedDescription ?: @"No models came back for this key.";
                return;
            }
            self->_aiNote.textColor = WA_OK;
            self->_aiNote.text = [NSString stringWithFormat:@"The key works: %lu models.", (unsigned long)models.count];
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Model" message:nil
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
            NSUInteger shown = 0;
            for (NSDictionary *m in models) {
                NSString *mid = [m[@"id"] isKindOfClass:[NSString class]] ? m[@"id"] : nil;
                if (!mid.length) continue;
                NSString *name = [m[@"name"] isKindOfClass:[NSString class]] && [m[@"name"] length] ? m[@"name"] : mid;
                [a addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                    [[WMSettings shared] saveModel:mid forProvider:p];
                    [self _refresh];
                }]];
                if (++shown >= 16) break;
            }
            [a addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            a.popoverPresentationController.sourceView = self->_modelButton;
            [self presentViewController:a animated:YES completion:nil];
        });
    }];
}

- (void)_try { [self.navigationController pushViewController:[WATryVC new] animated:YES]; }

- (void)_copySettings {
    [self.view endEditing:YES];                     // saves what is still being typed
    [WAStore copySettingsForKeyboard];
    _shareNote.text = @"Copied. Now switch to the Wingman keyboard and tap Import settings (within 5 minutes).";
}

- (void)_copyStatus {
    [UIPasteboard generalPasteboard].string = [self _statusText];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

#pragma mark - text fields

- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }

- (void)textFieldDidBeginEditing:(UITextField *)f { if (f == _keyField) _keyProvider = [self _pickedProvider]; }

- (void)textFieldDidEndEditing:(UITextField *)f {
    WMSettings *s = [WMSettings shared];
    if (f == _keyField) [self _saveKey:f.text forProvider:_keyProvider];
    else if (f == _styleField) [s setValue:(f.text ?: @"") forSettingKey:@"soundLikeMe"];
    else if (f == _cityField) [s setValue:(f.text ?: @"") forSettingKey:@"myCity"];
}

@end
