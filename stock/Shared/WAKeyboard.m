/*  WAKeyboard.m — the Wingman keyboard as one view: the letters (WAKeys) or the vibes (WAPanel), one at a time.

    It opens on the letters every time, like any keyboard. The button at the top right of the letters takes the
    screen as it is (through Wingman's screen broadcast, when one is running) and opens the vibes with it; ABC on
    the vibes goes back to the letters. The keyboard is shorter while it shows letters (273 points on a Pro Max)
    than while it shows the vibes (372), so a picture of the screen is cut by the height it had when it was taken.
    When it closes, the vibes let go of the screen they had (WAPanel keyboardClosed): the next box may be another chat.

    The same view sits in the app under "Try it here", typing into the box there.                            */

#import "WAShared.h"

@implementation WAKeyboard {
    __weak id<WAKeyboardHost> _host;
    WAKeys *_keys;
    WAPanel *_panel;
    BOOL _vibes, _visible;
}

- (instancetype)initWithHost:(id<WAKeyboardHost>)host {
    self = [super initWithFrame:CGRectMake(0, 0, 390, 273)];
    if (!self) return nil;
    _host = host;
    self.backgroundColor = UIColor.blackColor;
    self.clipsToBounds = YES;
    _keys = [[WAKeys alloc] initWithKeyboard:self host:host];
    _keys.frame = self.bounds;
    _keys.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:_keys];
    [WAWords shared];                     // the word list starts loading now, while nothing is being typed yet
    return self;
}

- (WAKeys *)keys { return _keys; }
- (BOOL)showingVibes { return _vibes; }

- (WAPanel *)panel {
    if (!_panel) {
        _panel = [[WAPanel alloc] initWithHost:self];
        _panel.frame = self.bounds;
        _panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _panel.hidden = YES;
        [self addSubview:_panel];
    }
    return _panel;
}

- (CGFloat)wantedHeight {
    if (_vibes) return [WAPanel preferredHeight];
    CGSize s = [UIScreen mainScreen].bounds.size;
    return [WAKeys heightForWidth:(self.bounds.size.width > 100 ? self.bounds.size.width : s.width)];
}

- (void)_heightChanged {
    [_host keyboardWantsHeight:self.wantedHeight];
    if (_visible) [WAPanel noteKeyboardHeight:self.wantedHeight];
}

- (void)showVibes {
    if (_vibes) return;
    WAPanel *p = self.panel;
    _vibes = YES;
    [_keys keysDidDisappear];
    _keys.hidden = YES;
    p.hidden = NO;
    [self _heightChanged];
    [p panelWillAppear];
}

- (void)showTyping {
    if (!_vibes) return;
    _vibes = NO;
    [_panel panelDidDisappear];
    _panel.hidden = YES;
    _keys.hidden = NO;
    [self _heightChanged];
    [_keys keysWillAppear];
}

- (void)keyboardWillAppear {
    if (_visible) [_panel keyboardClosed];            // opened again without a word that it had closed
    _visible = YES;
    [WAPanel noteKeyboardOpened:[_host panelHasFullAccess]];
    if (_vibes) {                                     // every time it opens: the letters first
        _vibes = NO;
        [_panel panelDidDisappear];
        _panel.hidden = YES;
        _keys.hidden = NO;
    }
    [self _heightChanged];
    [_keys keysWillAppear];
}

- (void)keyboardDidDisappear {
    if (_vibes) [_panel panelDidDisappear];
    [_panel keyboardClosed];
    _keys.capturing = NO;
    [_keys keysDidDisappear];
    _visible = NO;
    [WAPanel noteKeyboardHeight:0];
}

- (void)textDidChange {
    if (!_vibes) [_keys textDidChange];
}

// The button at the top right of the letters. With the screen broadcast running, the screen is taken first (the
// letters still on it, so they are what gets cut off) and the vibes open once the picture is in. Without one,
// the vibes open at once and use your newest screenshot.
- (void)captureThenShowVibes {
    WAPanel *p = self.panel;
    if ([_host panelHasFullAccess] && WACaptureFile() && WACaptureRunning()) {
        _keys.capturing = YES;
        __weak WAKeyboard *weak = self;
        [p captureScreenWithKeyboardHeight:_keys.bounds.size.height done:^(BOOL ok) {
            WAKeyboard *me = weak;
            if (!me) return;
            me->_keys.capturing = NO;
            [me showVibes];
        }];
    } else {
        [self showVibes];
        [p sayCaptureIsOff];
    }
}

#pragma mark - WAPanelHost (the vibes type through the same text box)

- (void)panelInsert:(NSString *)text { [_host panelInsert:text]; }
- (void)panelDeleteBackward { [_host panelDeleteBackward]; }
- (void)panelReturn { [_host panelReturn]; }
- (NSString *)panelDraft { return [_host panelDraft]; }
- (void)panelNextKeyboard { [self showTyping]; }            // ABC on the vibes: back to the letters
- (BOOL)panelHasFullAccess { return [_host panelHasFullAccess]; }

@end
