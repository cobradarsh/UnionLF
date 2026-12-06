/*  KeyboardViewController.m — the Wingman keyboard extension.

    All of the keyboard is WAPanel. This class only connects it to the text box of the app in front:
    typing a reply in, deleting, and reading what is already typed (used as a hint for the reply).         */

#import "WAShared.h"

@interface KeyboardViewController : UIInputViewController <WAPanelHost>
@end

@implementation KeyboardViewController {
    WAPanel *_panel;
    NSLayoutConstraint *_height;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _panel = [[WAPanel alloc] initWithHost:self];
    _panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_panel];
    [NSLayoutConstraint activateConstraints:@[
        [_panel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_panel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_panel.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_panel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!_height) {                                       // a keyboard states its own height
        _height = [self.view.heightAnchor constraintEqualToConstant:[WAPanel preferredHeight]];
        _height.priority = UILayoutPriorityRequired - 1;
        _height.active = YES;
    }
    [_panel panelWillAppear];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_panel panelDidDisappear];
}

#pragma mark - WAPanelHost

- (void)panelInsert:(NSString *)text { if (text.length) [self.textDocumentProxy insertText:text]; }
- (void)panelDeleteBackward { [self.textDocumentProxy deleteBackward]; }
- (void)panelReturn { [self.textDocumentProxy insertText:@"\n"]; }
- (NSString *)panelDraft { return self.textDocumentProxy.documentContextBeforeInput; }
- (void)panelNextKeyboard { [self advanceToNextInputMode]; }
- (BOOL)panelHasFullAccess { return self.hasFullAccess; }

@end
