/*  WASelfTest.m — checks the build runs on the iOS Simulator before anything goes to a phone.

    Started by the launch switch "-wa-selftest 1" (stock/selftest.sh). It writes Documents/selftest.txt, which
    the build prints. The picture it reads is a made-up chat drawn by stock/tools/make_assets.py, so nothing
    private is ever in the build log. What it cannot cover is said in stock/README.md: the keyboard extension
    itself (memory, Photos from an extension, typing into another app) only shows on a real iPhone.        */

#import "WAApp.h"
#import <objc/message.h>

@implementation WASelfTest

+ (void)run {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @try { [self _run]; }
        @catch (NSException *e) { [self _finish:[NSString stringWithFormat:@"EXCEPTION %@: %@\n", e.name, e.reason]]; }
    });
}

+ (void)_finish:(NSString *)text {
    NSString *doc = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *out = [text stringByAppendingString:@"SELFTEST DONE\n"];
    [out writeToFile:[doc stringByAppendingPathComponent:@"selftest.txt"] atomically:YES
            encoding:NSUTF8StringEncoding error:NULL];
}

+ (void)_run {
    NSMutableString *o = [NSMutableString string];
    __block NSInteger fails = 0;
    void (^check)(NSString *, BOOL) = ^(NSString *name, BOOL ok) {
        [o appendFormat:@"  %@  %@\n", ok ? @"ok  " : @"FAIL", name];
        if (!ok) fails++;
    };

    [o appendFormat:@"WINGMAN SELF-TEST %@ (%@), iOS %@\n", WA_VERSION, [NSBundle mainBundle].bundleIdentifier,
        [UIDevice currentDevice].systemVersion];

    // 1. the store
    [o appendFormat:@"1. store: %@, group %@, free memory %lu MB\n", [WAStore sharingNote], [WAStore groupID] ?: @"none",
        (unsigned long)[WAStore freeMemoryMB]];
    NSBundle *kb = [WAStore keyboardBundle];
    [o appendFormat:@"   signed, app: %@\n   signed, keyboard: %@\n", [WAStore signingNoteForBundle:[NSBundle mainBundle]],
        [WAStore signingNoteForBundle:kb]];
    check([NSString stringWithFormat:@"keyboard extension is inside the app (%@)", kb.bundleIdentifier ?: @"missing"], kb != nil);
    check(@"keyboard asks for Full Access",
          [[kb.infoDictionary valueForKeyPath:@"NSExtension.NSExtensionAttributes.RequestsOpenAccess"] boolValue]);
    check(@"keyboard and app name the same App Group",
          [kb.infoDictionary[@"WAAppGroup"] isEqual:[NSBundle mainBundle].infoDictionary[@"WAAppGroup"]]);

    // Does iOS itself know the keyboard? Asked the way Settings asks; this is not a public call, so every step
    // is checked and the answer is printed, not counted as a pass or a fail.
    @try {
        Class imc = NSClassFromString(@"UIKeyboardInputModeController");
        SEL shared = NSSelectorFromString(@"sharedInputModeController"), allowed = NSSelectorFromString(@"allowedExtensions");
        id ctl = [imc respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(imc, shared) : nil;
        id exts = [ctl respondsToSelector:allowed] ? ((id (*)(id, SEL))objc_msgSend)(ctl, allowed) : nil;
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        if ([exts isKindOfClass:[NSArray class]])
            for (id e in (NSArray *)exts) {
                id ident = [e respondsToSelector:@selector(identifier)] ? [e performSelector:@selector(identifier)] : nil;
                if ([ident isKindOfClass:[NSString class]]) [ids addObject:ident];
            }
        [o appendFormat:@"   keyboards iOS knows from apps: %@%@\n", ctl ? @"" : @"(could not ask) ",
            ids.count ? [ids componentsJoinedByString:@", "] : @"none reported"];
    } @catch (__unused id e) { [o appendString:@"   keyboards iOS knows from apps: (asking failed)\n"]; }

    // 2. settings
    [o appendString:@"2. settings\n"];
    WMSettings *s = [WMSettings shared];
    NSString *oldCity = s.myCity;
    [s setValue:@"Testville" forSettingKey:@"myCity"];
    check(@"a setting is stored and read back", [s.myCity isEqualToString:@"Testville"]);
    [WAStore copySettingsForKeyboard];
    [s setValue:@"Elsewhere" forSettingKey:@"myCity"];
    BOOL imported = [WAStore importSettingsFromClipboard];
    check(@"settings travel over the clipboard", imported && [s.myCity isEqualToString:@"Testville"]);
    [s setValue:oldCity forSettingKey:@"myCity"];
    check(@"default model for Claude is set", [s modelForProvider:WMAPIProviderClaude].length > 0);
    check(@"DeepSeek address is complete", [s.deepseekEndpoint hasSuffix:@"/chat/completions"]);

    // 3. vibes
    NSArray *dating = [WAVibes datingModes], *general = [WAVibes generalModes];
    NSMutableSet *seen = [NSMutableSet set];
    BOOL labels = YES;
    for (NSNumber *n in [dating arrayByAddingObjectsFromArray:general]) {
        [seen addObject:n];
        WMReplyMode md = (WMReplyMode)n.integerValue;
        if (![WMPrompts labelForMode:md].length || ![WMPrompts emojiForMode:md].length) labels = NO;
    }
    [o appendFormat:@"3. vibes: %lu dating + %lu general, %lu different, %ld modes in all\n", (unsigned long)dating.count,
        (unsigned long)general.count, (unsigned long)seen.count, (long)WMReplyModeCount];
    check(@"every vibe is on the keyboard exactly once",
          seen.count == dating.count + general.count && (NSInteger)seen.count == WMReplyModeCount);
    check(@"every vibe has a name and an emoji", labels);
    check(@"Photo Opener has its styles", [WAVibes photoStyleLabels].count == 7 && [WAVibes photoStyleBrief:2].length > 20);

    // 4. prompts
    NSString *chat = @"THEM: so what do you do when you are not working\nME: mostly chase good coffee";
    [WMApps wa_setDating:YES];
    NSString *pd = [WMPrompts userPromptForMode:WMReplyModeRizz length:WMReplyLengthShort context:@"" transcript:chat
                                      hasImages:NO canSearch:NO];
    [WMApps wa_setDating:NO];
    NSString *pc = [WMPrompts userPromptForMode:WMReplyModeRizz length:WMReplyLengthShort context:@"" transcript:chat
                                      hasImages:NO canSearch:NO];
    [WMApps wa_setDating:YES];
    NSString *typed = [WMPrompts userPromptForMode:WMReplyModePhotoOpener length:WMReplyLengthShort
                                           context:@"red saree, beach at sunset, laughing" transcript:@""
                                         hasImages:NO canSearch:NO];
    [o appendFormat:@"4. prompts: dating %lu chars, chat %lu chars, typed-only opener %lu chars, system %lu chars\n",
        (unsigned long)pd.length, (unsigned long)pc.length, (unsigned long)typed.length,
        (unsigned long)[WMPrompts systemPromptWithSoundLikeMe:@""].length];
    check(@"the dating switch reaches the prompt", [pd containsString:@"APP: Dating app"] && [pc containsString:@"APP: Messaging app"]);
    check(@"a dating prompt carries the 170 character limit", [pd containsString:@"170"]);
    check(@"typed words reach the prompt", [typed containsString:@"red saree"]);
    NSString *vibeCheck = [WMPrompts selfCheck];      // which message a reply answers: the same checks the tweak runs
    for (NSString *line in [vibeCheck componentsSeparatedByString:@"\n"]) if (line.length) [o appendFormat:@"   %@\n", line];
    check(@"every vibe is told which message to answer, and the reading of who spoke last is right",
          [vibeCheck containsString:@" 0 checks failed"] && ![vibeCheck containsString:@"FAIL"]);

    // 5. Photos
    NSArray<WAShot *> *shots = [WAShots latest:3];
    [o appendFormat:@"5. photos: %@, %lu recent picture%@", [WAShots statusText], (unsigned long)shots.count,
        shots.count == 1 ? @"" : @"s"];
    for (WAShot *sh in shots) [o appendFormat:@" [%@ %@x%@]", sh.isScreenshot ? @"screenshot" : @"picture",
        @(sh.asset.pixelWidth), @(sh.asset.pixelHeight)];
    [o appendString:@"\n"];

    // 6. reading a chat (Vision), then asking with no key, then loading from Photos
    UIImage *sample = [UIImage imageNamed:@"sample-chat.png"];
    check(@"the sample chat picture is in the app", sample != nil);
    if (!sample) { [self _finish:o]; return; }
    UIImage *cut = [WAShots image:sample withoutBottom:0.4];
    check(@"cutting the keyboard off keeps the top 60%",
          fabs((double)CGImageGetHeight(cut.CGImage) - 0.6 * (double)CGImageGetHeight(sample.CGImage)) < 2);
    UIGraphicsImageRenderer *solidRenderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(96, 96)];
    UIImage *solidWhite = [solidRenderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.whiteColor setFill]; [ctx fillRect:CGRectMake(0, 0, 96, 96)];
    }];
    UIImage *solidBlack = [solidRenderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.blackColor setFill]; [ctx fillRect:CGRectMake(0, 0, 96, 96)];
    }];
    check(@"a solid white screenshot is rejected", [[WAShots validationProblemForImage:solidWhite] containsString:@"blank"]);
    check(@"a solid black screenshot is rejected", [[WAShots validationProblemForImage:solidBlack] containsString:@"blank"]);
    check(@"the real sample chat passes blank-frame validation", [WAShots validationProblemForImage:sample] == nil);

    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    NSMutableString *readerView = [NSMutableString string];        // every line the reader found and what it took it for
    [WMOCR setDebugSink:readerView];                               // (the made-up sample only, never a real chat)
    [WMOCR transcriptFromFrames:@[sample] fast:NO completion:^(NSString *transcript, NSInteger count) {
        [WMOCR setDebugSink:nil];
        [o appendFormat:@"6. reading the sample chat: %ld lines in %.1f s\n", (long)count, CFAbsoluteTimeGetCurrent() - t0];
        for (NSString *l in [transcript componentsSeparatedByString:@"\n"]) if (l.length) [o appendFormat:@"     %@\n", l];
        if (![transcript containsString:@"complaint"] || count != 6) [o appendFormat:@"   line by line:\n%@", readerView];
        check(@"the chat was read", count >= 4);
        check(@"both sides were told apart", [transcript containsString:@"THEM:"] && [transcript containsString:@"ME:"]);
        check(@"a short last line of my own bubble is kept", [transcript containsString:@"complaint"]);
        check(@"six messages, none split or joined", count == 6);

        NSDictionary *saved = [[WAStore defaults] dictionaryForKey:@"wa.settings"];
        [[WAStore defaults] removeObjectForKey:@"wa.settings"];
        [WAEngine repliesForFrames:@[sample] mode:WMReplyModeRizz length:WMReplyLengthShort context:nil photoStyle:0
                          progress:nil completion:^(NSArray<NSString *> *replies, NSString *error) {
            if (saved) [[WAStore defaults] setObject:saved forKey:@"wa.settings"];
            [[WMSettings shared] reload];
            [o appendFormat:@"7. asking with no key: %@\n", error ?: @"(no error)"];
            check(@"no key is answered with a plain message, not a crash", replies == nil && error.length > 0);
            [o appendFormat:@"   %@\n", [WAEngine readerNote]];

            [WAShots loadImagesFor:shots completion:^(NSArray<WAShot *> *loaded) {
                [o appendFormat:@"8. opened %lu of %lu pictures from Photos", (unsigned long)loaded.count, (unsigned long)shots.count];
                for (WAShot *sh in loaded) [o appendFormat:@" [%.0fx%.0f]", sh.image.size.width * sh.image.scale,
                    sh.image.size.height * sh.image.scale];
                [o appendString:@"\n"];
                if (shots.count) check(@"the newest picture opens at full size", loaded.count == shots.count);
                [o appendFormat:@"%@\n", fails ? [NSString stringWithFormat:@"%ld FAILED", (long)fails] : @"ALL PASSED"];
                [self _finish:o];
            }];
        }];
    }];
}

@end
