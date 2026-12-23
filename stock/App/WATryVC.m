/*  WATryVC.m — the Wingman keyboard inside the app.

    Two uses: checking that screenshots, the key and the model all work before the keyboard is switched on,
    and as a plain copy-and-paste route (screenshot, open Wingman, tap a reply, Copy, paste in the chat).
    The box at the top stands in for a chat's text box. The whole keyboard is here, letters and vibes; it opens
    on the vibes, and ABC goes to the letters, as in the keyboard itself.                                  */

#import "WAApp.h"

@interface WATryVC () <WAKeyboardHost, UITextViewDelegate>
@end

@implementation WATryVC {
    UITextView *_box;
    UILabel *_hint;
    WAKeyboard *_kb;
    NSLayoutConstraint *_kbHeight;
    UIView *_under;               // black under the keyboard, to the bottom of the screen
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
                  "A tapped reply lands in the box; Copy puts the box on the clipboard. ABC types.";
    _hint.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_hint];

    _box = [UITextView new];
    _box.font = [UIFont systemFontOfSize:16];
    _box.textColor = WA_TEXT;
    _box.backgroundColor = WA_CARD;
    _box.layer.cornerRadius = 14;
    _box.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    _box.inputView = [[UIView alloc] initWithFrame:CGRectZero];    // the Wingman keyboard below types here
    _box.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    _box.delegate = self;
    _box.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_box];

    _under = [UIView new];
    _under.backgroundColor = UIColor.blackColor;
    _under.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_under];

    _kb = [[WAKeyboard alloc] initWithHost:self];
    _kb.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_kb];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    _kbHeight = [_kb.heightAnchor constraintEqualToConstant:[WAPanel preferredHeight]];
    [NSLayoutConstraint activateConstraints:@[
        [_hint.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [_hint.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_hint.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
        [_box.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [_box.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [_box.topAnchor constraintEqualToAnchor:_hint.bottomAnchor constant:10],
        [_box.bottomAnchor constraintEqualToAnchor:_kb.topAnchor constant:-12],
        [_kb.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_kb.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_kb.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        _kbHeight,
        [_under.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_under.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_under.topAnchor constraintEqualToAnchor:_kb.bottomAnchor],
        [_under.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.view layoutIfNeeded];
    [_kb keyboardWillAppear];                        // the letters, as the keyboard opens
    if (self.demoTyping) {
        [self.view layoutIfNeeded];
        [_kb.keys selfTestType:@"hey! are you free "];
        [_kb.keys selfTestShowTrail:@"tonight"];
        return;
    }
    if (self.demoLast) {
        WALast *l = [WALast new];
        l.replies = @[ @"A made-up reply", @"Another one" ];
        l.mode = WMReplyModeRizz;
        l.at = [NSDate dateWithTimeIntervalSinceNow:-130];
        [l keep];
    }
    [_kb showVibes];                                 // here the vibes come first
    if (self.demoReplies)
        [_kb.panel showReplies:@[
            @"Careful, a smile like that should come with a warning label. What were you laughing at? 😄",
            @"That trek photo settles it: you pick the trail, I bring the filter coffee. Deal?",
            @"I was going to play it cool, then I saw the dog. Now I just have questions about the dog 🐶" ]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_box becomeFirstResponder];                     // the cursor shows where the keys type
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_kb keyboardDidDisappear];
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

- (void)textViewDidChangeSelection:(UITextView *)textView { [_kb textDidChange]; }

#pragma mark - WAPanelHost: the box stands in for a chat's text box

- (NSRange)_cursor {
    NSRange r = _box.selectedRange;
    NSUInteger len = _box.text.length;
    if (r.location > len) r = NSMakeRange(len, 0);
    if (NSMaxRange(r) > len) r.length = len - r.location;
    return r;
}

- (void)panelInsert:(NSString *)text {
    if (!text.length) return;
    NSRange r = [self _cursor];
    _box.text = [(_box.text ?: @"") stringByReplacingCharactersInRange:r withString:text];
    _box.selectedRange = NSMakeRange(r.location + text.length, 0);
    [_box scrollRangeToVisible:_box.selectedRange];
}

- (void)panelDeleteBackward {
    NSString *t = _box.text ?: @"";
    NSRange r = [self _cursor];
    if (!r.length) {
        if (!r.location) return;
        r = [t rangeOfComposedCharacterSequenceAtIndex:r.location - 1];
    }
    _box.text = [t stringByReplacingCharactersInRange:r withString:@""];
    _box.selectedRange = NSMakeRange(r.location, 0);
}

- (void)panelReturn { [self panelInsert:@"\n"]; }
- (NSString *)panelDraft { return [_box.text ?: @"" substringToIndex:[self _cursor].location]; }
- (BOOL)panelHasFullAccess { return YES; }
- (void)panelNextKeyboard { [_kb showTyping]; }

#pragma mark - WAKeyboardHost

- (NSString *)keyboardContextAfter { return [_box.text ?: @"" substringFromIndex:NSMaxRange([self _cursor])]; }

- (void)keyboardMoveCursor:(NSInteger)offset {
    NSInteger at = (NSInteger)[self _cursor].location + offset;
    at = MAX(0, MIN((NSInteger)_box.text.length, at));
    if (at > 0 && at < (NSInteger)_box.text.length)                 // never inside an emoji
        at = (NSInteger)[_box.text rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)at].location;
    _box.selectedRange = NSMakeRange((NSUInteger)at, 0);
}

- (id<UITextInputTraits>)keyboardTraits { return _box; }

- (void)keyboardWantsHeight:(CGFloat)height {
    if (height <= 0 || fabs(_kbHeight.constant - height) < 0.5) return;
    _kbHeight.constant = height;
    if (self.view.window) [UIView animateWithDuration:0.2 animations:^{ [self.view layoutIfNeeded]; }];
}

- (BOOL)keyboardNeedsGlobe { return NO; }
- (void)keyboardGlobe {}
- (void)keyboardClick {}
- (void)keyboardLexicon:(void (^)(NSDictionary<NSString *, NSString *> *, NSArray<NSString *> *))done { done(@{}, @[]); }

@end
