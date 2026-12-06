/*  WATryVC.m — the keyboard panel inside the app.

    Two uses: checking that screenshots, the key and the model all work before the keyboard is switched on,
    and as a plain copy-and-paste route (screenshot, open Wingman, tap a reply, Copy, paste in the chat).
    The box at the top stands in for a chat's text box.                                                    */

#import "WAApp.h"

@interface WATryVC () <WAPanelHost>
@end

@implementation WATryVC {
    UITextView *_box;
    UILabel *_hint;
    WAPanel *_panel;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Try it here";
    self.view.backgroundColor = WA_BG;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Copy" style:UIBarButtonItemStyleDone target:self action:@selector(_copy)];

    _hint = [UILabel new];
    _hint.numberOfLines = 0;
    _hint.font = [UIFont systemFontOfSize:13];
    _hint.textColor = WA_SUBTEXT;
    _hint.text = @"Take a screenshot of a chat, come back here, pick a vibe and tap Get replies. "
                  "A tapped reply lands in the box; Copy puts the box on the clipboard.";
    _hint.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_hint];

    _box = [UITextView new];
    _box.font = [UIFont systemFontOfSize:16];
    _box.textColor = WA_TEXT;
    _box.backgroundColor = WA_CARD;
    _box.layer.cornerRadius = 14;
    _box.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    _box.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_box];

    _panel = [[WAPanel alloc] initWithHost:self];
    _panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_panel];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_hint.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [_hint.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_hint.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [_box.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [_box.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_box.topAnchor constraintEqualToAnchor:_hint.bottomAnchor constant:10],
        [_box.bottomAnchor constraintEqualToAnchor:_panel.topAnchor constant:-12],
        [_panel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_panel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_panel.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [_panel.heightAnchor constraintEqualToConstant:[WAPanel preferredHeight]],
    ]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_panel panelWillAppear];
    if (self.demoReplies)
        [_panel showReplies:@[
            @"Careful, a smile like that should come with a warning label. What were you laughing at? 😄",
            @"That trek photo settles it: you pick the trail, I bring the filter coffee. Deal?",
            @"I was going to play it cool, then I saw the dog. Now I just have questions about the dog 🐶" ]];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_panel panelDidDisappear];
}

- (void)_copy {
    if (!_box.text.length) return;
    [UIPasteboard generalPasteboard].string = _box.text;
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    self.navigationItem.rightBarButtonItem.title = @"Copied";
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.navigationItem.rightBarButtonItem.title = @"Copy";
    });
}

#pragma mark - WAPanelHost

- (void)panelInsert:(NSString *)text { _box.text = [(_box.text ?: @"") stringByAppendingString:(text ?: @"")]; }

- (void)panelDeleteBackward {
    NSString *t = _box.text;
    if (!t.length) return;
    NSRange r = [t rangeOfComposedCharacterSequenceAtIndex:t.length - 1];
    _box.text = [t substringToIndex:r.location];
}

- (void)panelReturn { [self panelInsert:@"\n"]; }
- (NSString *)panelDraft { return _box.text; }
- (BOOL)panelHasFullAccess { return YES; }

// "ABC" in the app: bring up the iPhone keyboard to type a hint, or put it away again.
- (void)panelNextKeyboard {
    if (_box.isFirstResponder) [_box resignFirstResponder];
    else [_box becomeFirstResponder];
}

@end
