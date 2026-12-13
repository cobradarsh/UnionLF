/*  WASettingsUITests.m — the check a person would do by hand, run by the build on the iOS Simulator.

    It opens the Settings app, goes to General › Keyboard › Keyboards › Add New Keyboard, and looks for Wingman
    in that list: the list a phone shows. When Wingman is there it adds the keyboard, opens a text box in the
    app, switches to Wingman with the globe key and takes a picture. Every page it passes is
    photographed and its text written down (out/shots/settings-check.txt), so a failure says where it stopped. */

#import <XCTest/XCTest.h>

@interface WASettingsUITests : XCTestCase
@end

@implementation WASettingsUITests {
    NSString *_dir;
    NSMutableString *_log;
}

- (void)setUp {
    self.continueAfterFailure = YES;
    _dir = NSProcessInfo.processInfo.environment[@"WA_SHOTS"];
    _log = [NSMutableString string];
}

- (void)_say:(NSString *)line {
    [_log appendFormat:@"%@\n", line];
    NSLog(@"WA: %@", line);
    if (_dir.length)
        [_log writeToFile:[_dir stringByAppendingPathComponent:@"settings-check.txt"] atomically:YES
                 encoding:NSUTF8StringEncoding error:NULL];
}

- (void)_shot:(NSString *)name {
    if (!_dir.length) return;
    NSData *png = XCUIScreen.mainScreen.screenshot.PNGRepresentation;
    [png writeToFile:[_dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]] atomically:YES];
}

// What the page says, top to bottom (the first 70 texts).
- (NSString *)_texts:(XCUIApplication *)app {
    NSMutableArray<NSString *> *all = [NSMutableArray array];
    NSArray<XCUIElement *> *els = app.staticTexts.allElementsBoundByIndex;
    for (NSUInteger i = 0; i < els.count && i < 70; i++) {
        NSString *l = els[i].label;
        if (l.length) [all addObject:l];
    }
    return [all componentsJoinedByString:@" | "];
}

// The row, button or text called `text` (or, with `starts`, beginning with it). The page is scrolled to find it.
- (XCUIElement *)_find:(NSString *)text starts:(BOOL)starts in:(XCUIApplication *)app {
    NSPredicate *p = starts ? [NSPredicate predicateWithFormat:@"label BEGINSWITH[c] %@", text]
                            : [NSPredicate predicateWithFormat:@"label ==[c] %@", text];
    for (int turn = 0; turn < 7; turn++) {
        for (XCUIElementQuery *q in @[ app.cells, app.buttons, app.staticTexts ]) {
            XCUIElement *e = [q matchingPredicate:p].firstMatch;
            if (e.exists && e.isHittable) return e;
        }
        [app swipeUp];
    }
    return nil;
}

- (BOOL)_open:(NSString *)text starts:(BOOL)starts in:(XCUIApplication *)app picture:(NSString *)picture {
    XCUIElement *e = [self _find:text starts:starts in:app];
    if (!e) {
        [self _say:[NSString stringWithFormat:@"could not find \"%@\". The page says: %@", text, [self _texts:app]]];
        [self _shot:[picture stringByAppendingString:@"-not-found"]];
        return NO;
    }
    [e tap];
    sleep(2);
    [self _shot:picture];
    [self _say:[NSString stringWithFormat:@"opened \"%@\"", text]];
    return YES;
}

- (void)testWingmanIsInTheListOfKeyboards {
    XCUIApplication *settings = [[XCUIApplication alloc] initWithBundleIdentifier:@"com.apple.Preferences"];
    [settings launch];
    sleep(3);
    BOOL there = [self _open:@"General" starts:NO in:settings picture:@"s1-general"]
              && [self _open:@"Keyboard" starts:NO in:settings picture:@"s2-keyboard"]
              && [self _open:@"Keyboards" starts:YES in:settings picture:@"s3-keyboards"]
              && [self _open:@"Add New Keyboard" starts:YES in:settings picture:@"s4-add-new-keyboard"];
    XCTAssertTrue(there, @"the Add New Keyboard page was not reached");
    if (!there) return;

    [self _say:[NSString stringWithFormat:@"Add New Keyboard says: %@", [self _texts:settings]]];
    XCUIElement *wingman = [self _find:@"Wingman" starts:YES in:settings];
    [self _say:[NSString stringWithFormat:@"Wingman is in the list of keyboards: %@", wingman ? @"yes" : @"NO"]];
    XCTAssertNotNil(wingman, @"Settings does not list the Wingman keyboard");
    if (!wingman) { [self _shot:@"s5-no-wingman"]; return; }

    [wingman tap];
    sleep(3);
    [self _shot:@"s5-keyboards-after-adding"];
    [self _say:[NSString stringWithFormat:@"after adding it, Keyboards says: %@", [self _texts:settings]]];

    // the app's own keyboard check: a text box that asks for the Wingman keyboard
    XCUIApplication *app = [[XCUIApplication alloc] initWithBundleIdentifier:@"com.adarsh.wingmanapp"];
    app.launchArguments = @[ @"-wa-screen", @"keyboard" ];
    [app launch];
    sleep(14);
    [self _shot:@"s6-wingman-keyboard-open"];
    XCUIElement *note = [app.staticTexts matchingPredicate:
                         [NSPredicate predicateWithFormat:@"label CONTAINS %@", @"iOS has the Wingman keyboard"]].firstMatch;
    NSString *said = note.exists ? note.label : @"(the keyboard check wrote nothing)";
    [self _say:[NSString stringWithFormat:@"the app's keyboard check: %@", [said stringByReplacingOccurrencesOfString:@"\n" withString:@" / "]]];
    XCTAssertTrue([said containsString:@"iOS has the Wingman keyboard: yes"], @"iOS did not hand the app the Wingman keyboard");

    // Switch keyboards the way a person does, with the globe key, until the letters are gone and Wingman is up.
    XCUIApplication *home = [[XCUIApplication alloc] initWithBundleIdentifier:@"com.apple.springboard"];
    NSPredicate *globeName = [NSPredicate predicateWithFormat:@"label ==[c] %@ OR identifier ==[c] %@", @"Next keyboard", @"Next keyboard"];
    BOOL ran = NO;
    for (int press = 1; press <= 3 && !ran; press++) {
        XCUIElement *globe = nil;
        for (XCUIApplication *where in @[ app, home ]) {
            XCUIElement *e = [where.buttons matchingPredicate:globeName].firstMatch;
            if (e.exists) { globe = e; break; }
        }
        if (!globe) { [self _say:@"the globe key was not found"]; break; }
        [globe tap];
        sleep(6);
        [self _shot:[NSString stringWithFormat:@"s7-after-globe-%d", press]];
        NSString *now = note.exists ? note.label : @"";
        ran = [now containsString:@"the keyboard has run: yes"];
        [self _say:[NSString stringWithFormat:@"globe key pressed %d time(s): letter keys on screen: %@, the Wingman keyboard has run: %@",
                    press, app.keys[@"Q"].exists || app.keys[@"q"].exists ? @"yes" : @"no", ran ? @"yes" : @"no"]];
    }
    XCTAssertTrue(ran, @"the Wingman keyboard did not say it ran");
}

@end
