/*  KeyboardViewController.m — the Wingman keyboard extension.

    All of the keyboard is WAKeyboard: the letters first, the vibes one tap away. This class only connects it to
    the text box of the app in front: typing in, deleting, moving the cursor, reading what is typed around the
    cursor and what kind of text the box wants, and the names and Text Replacements iOS hands a keyboard.  */

#import "WAShared.h"

// The keyboard's own view: a UIInputView that may play the key click (when the phone has keyboard clicks on).
@interface WAInputView : UIInputView <UIInputViewAudioFeedback>
@end

@implementation WAInputView
- (BOOL)enableInputClicksWhenVisible { return YES; }
@end

@interface KeyboardViewController : UIInputViewController <WAKeyboardHost>
@end

@implementation KeyboardViewController {
    WAKeyboard *_kb;
    NSLayoutConstraint *_height;
}

- (void)loadView {
    WAInputView *v = [[WAInputView alloc] initWithFrame:CGRectMake(0, 0, 390, 273) inputViewStyle:UIInputViewStyleKeyboard];
    self.inputView = v;
    if (self.viewIfLoaded != v) self.view = v;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _kb = [[WAKeyboard alloc] initWithHost:self];
    _kb.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_kb];
    [NSLayoutConstraint activateConstraints:@[
        [_kb.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_kb.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_kb.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_kb.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!_height) {                                       // a keyboard states its own height
        _height = [self.view.heightAnchor constraintEqualToConstant:_kb.wantedHeight];
        _height.priority = UILayoutPriorityRequired - 1;
        _height.active = YES;
    }
    [_kb keyboardWillAppear];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_kb keyboardDidDisappear];
}

// Turned on its side the letters get shorter keys; the vibes keep their own height rule.
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    if (!_kb.showingVibes) [self keyboardWantsHeight:[WAKeys heightForWidth:size.width]];
    [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self keyboardWantsHeight:self->_kb.wantedHeight];
    }];
}

// The app changed the text, or the cursor moved, or another text box took over.
- (void)textDidChange:(id<UITextInput>)textInput { [_kb textDidChange]; }
- (void)selectionDidChange:(id<UITextInput>)textInput { [_kb textDidChange]; }

#pragma mark - WAPanelHost

- (void)panelInsert:(NSString *)text { if (text.length) [self.textDocumentProxy insertText:text]; }
- (void)panelDeleteBackward { [self.textDocumentProxy deleteBackward]; }
- (void)panelReturn { [self.textDocumentProxy insertText:@"\n"]; }
- (NSString *)panelDraft { return self.textDocumentProxy.documentContextBeforeInput; }
- (void)panelNextKeyboard { [self advanceToNextInputMode]; }
- (BOOL)panelHasFullAccess { return self.hasFullAccess; }

#pragma mark - WAKeyboardHost

- (NSString *)keyboardContextAfter { return self.textDocumentProxy.documentContextAfterInput; }
- (void)keyboardMoveCursor:(NSInteger)offset { [self.textDocumentProxy adjustTextPositionByCharacterOffset:offset]; }
- (id<UITextInputTraits>)keyboardTraits { return self.textDocumentProxy; }
- (void)keyboardWantsHeight:(CGFloat)height { if (_height && height > 0) _height.constant = height; }
- (BOOL)keyboardNeedsGlobe { return self.needsInputModeSwitchKey; }
- (void)keyboardGlobe { [self advanceToNextInputMode]; }
- (void)keyboardClick { [[UIDevice currentDevice] playInputClick]; }

// Names from Contacts and your Text Replacements, as iOS hands them to a keyboard. Kept in this process's memory
// only: never written down, never logged.
- (void)keyboardLexicon:(void (^)(NSDictionary<NSString *, NSString *> *, NSArray<NSString *> *))done {
    [self requestSupplementaryLexiconWithCompletion:^(UILexicon *lexicon) {
        NSMutableDictionary<NSString *, NSString *> *replacements = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (UILexiconEntry *e in lexicon.entries) {
            NSString *typed = e.userInput, *meant = e.documentText;
            if (!typed.length || !meant.length) continue;
            BOOL oneWord = [typed rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location == NSNotFound;
            if ([typed isEqualToString:meant]) { if (oneWord) [names addObject:meant]; }
            else if (oneWord) replacements[typed.lowercaseString] = meant;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(replacements, names); });
    }];
}

@end
