/*  WAEngine.m — screenshot(s) in, three replies out.

    The same steps as the Wingman Plus sheet: WMOCR reads who said what, WMAPIClient asks the model with the
    WMPrompts for the vibe. The one thing that is different here is memory. A keyboard extension is ended by
    iOS when it uses more than its (unpublished) share, and Vision's accurate text reader is the heaviest
    thing Wingman does. So the reader has three levels and steps down on its own:

        2  accurate   what a text-only model (DeepSeek) needs
        1  fast       enough when the model sees the screenshot itself (Claude, Kimi)
        0  off        the screenshot goes to the model unread

    Before reading, the level is written to a small file; it is removed when reading ends. If the file is
    still there at the next start, iOS ended the process in the middle of that level. Once can be chance: iOS
    ends a keyboard for other reasons too. After two in a row at a level the one below is used, for a day
    (until the next version, and after a single one, up to 1.0.19). Low free memory lowers it for a single run. */

#import "WAShared.h"

static NSString *const kWACapKey = @"wa.ocrCap";         // highest level used for now, in this process's own defaults
static NSString *const kWACapAtKey = @"wa.ocrCapAt";     // since when
static NSString *const kWACapVersionKey = @"wa.ocrCapVersion";
// the last read at this level was cut short
static NSString *WACutKey(NSInteger level) { return [NSString stringWithFormat:@"wa.ocrCut%ld", (long)level]; }

@implementation WAEngine

+ (NSString *)_flagPath {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
                    ?: NSTemporaryDirectory();
    return [dir stringByAppendingPathComponent:@"wa-reading-level"];
}

// A read that was cut short left its level in the file. The second in a row at that level lowers it.
+ (void)_noteCutShort {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *left = [NSString stringWithContentsOfFile:[self _flagPath] encoding:NSUTF8StringEncoding error:NULL];
    if (!left.length) return;
    [[NSFileManager defaultManager] removeItemAtPath:[self _flagPath] error:NULL];
    NSInteger died = MAX(1, MIN(2, left.integerValue));
    BOOL twice = [ud boolForKey:WACutKey(died)];
    [ud setBool:YES forKey:WACutKey(died)];
    if (twice) {
        [ud setInteger:died - 1 forKey:kWACapKey];
        [ud setObject:[NSDate date] forKey:kWACapAtKey];
    }
    [WAStore log:[NSString stringWithFormat:@"reading at level %ld was cut short last time%@", (long)died,
                  twice ? [NSString stringWithFormat:@", twice in a row: at most level %ld for a day", (long)died - 1] : @""]];
}

// The level allowed in this process: 2 unless two reads in a row were cut short within the last day.
+ (NSInteger)_cap {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (![[ud stringForKey:kWACapVersionKey] isEqualToString:WA_VERSION]) {     // a new version starts fresh
            for (NSString *key in @[ kWACapKey, WACutKey(1), WACutKey(2) ]) [ud removeObjectForKey:key];
            [ud setObject:WA_VERSION forKey:kWACapVersionKey];
        }
        [self _noteCutShort];
    });
    id v = [ud objectForKey:kWACapKey], at = [ud objectForKey:kWACapAtKey];
    NSTimeInterval age = [at isKindOfClass:[NSDate class]] ? -[at timeIntervalSinceNow] : -1;
    if (!v || age < 0 || age > 24 * 3600) return 2;      // (one more cut short read at the level above lowers it again)
    return MAX(0, MIN(2, [v integerValue]));
}

+ (NSInteger)selfTestCutShortAt:(NSInteger)level daysAgo:(double)days {
    if (level > 0) [[NSString stringWithFormat:@"%ld", (long)level] writeToFile:[self _flagPath] atomically:YES
                                                                       encoding:NSUTF8StringEncoding error:NULL];
    [self _cap];                                         // (its own look at the file comes first)
    [self _noteCutShort];
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (days > 0) [ud setObject:[NSDate dateWithTimeIntervalSinceNow:-days * 24 * 3600] forKey:kWACapAtKey];
    NSInteger cap = [self _cap];
    if (level <= 0) for (NSString *key in @[ kWACapKey, WACutKey(1), WACutKey(2) ]) [ud removeObjectForKey:key];
    return cap;
}

+ (NSInteger)_levelForWanted:(NSInteger)wanted {
    NSInteger level = MIN(wanted, [self _cap]);
    NSUInteger mb = [WAStore freeMemoryMB];           // 0 = iOS did not say
    if (mb > 0 && mb < 30) level = 0;
    else if (mb > 0 && mb < 70) level = MIN(level, 1);
    return level;
}

+ (NSString *)readerNote {
    NSInteger cap = [self _cap];
    NSUInteger mb = [WAStore freeMemoryMB];
    NSString *lvl = cap >= 2 ? @"accurate" : cap == 1 ? @"fast only" : @"off";
    return mb ? [NSString stringWithFormat:@"reader %@, %lu MB free", lvl, (unsigned long)mb]
              : [NSString stringWithFormat:@"reader %@", lvl];
}

+ (void)repliesForFrames:(NSArray<UIImage *> *)frames
                    mode:(WMReplyMode)mode
                  length:(WMReplyLength)length
                 context:(NSString *)context
              photoStyle:(NSInteger)photoStyle
                   shown:(NSArray<NSString *> *)shown
                progress:(void(^)(NSString *))progress
              completion:(void(^)(NSArray<NSString *> *, NSString *))done {
    // Last gate before Vision or a paid API request: a protected/blank capture is not reply context.
    for (UIImage *frame in frames) {
        NSString *problem = [WAShots validationProblemForImage:frame];
        if (problem) { if (done) done(nil, problem); return; }
    }
    WMSettings *s = [WMSettings shared];
    [s reload];
    WMAPIProvider provider = s.provider;
    if ([s keyForProvider:provider].length == 0) {
        if (done) done(nil, @"No API key yet. Add it in the Wingman app.");
        return;
    }
    s.photoStyleExtra = (mode == WMReplyModePhotoOpener) ? [WAVibes photoStyleBrief:photoStyle] : nil;

    BOOL textOnly = (provider == WMAPIProviderDeepSeek);
    NSInteger level = frames.count ? [self _levelForWanted:(textOnly ? 2 : 1)] : 0;
    NSUInteger before = [WAStore freeMemoryMB];
    NSString *what = [NSString stringWithFormat:@"%@ %@", [WMPrompts labelForMode:mode],
                      length == WMReplyLengthShort ? @"short" : @"long"];

    __block NSArray<UIImage *> *inOrder = frames;          // the screens oldest first, once the reader has seen them
    void (^ask)(NSString *) = ^(NSString *transcript) {
        if (progress) progress(@"Writing replies…");
        [WMPrompts setShown:shown];                        // read while the request is built, which is done here and now
        @try {
            [[WMAPIClient shared] generateRepliesWithProvider:provider
                                                       frames:inOrder ?: @[]
                                                   transcript:transcript ?: @""
                                                      context:context ?: @""
                                                         mode:mode
                                                       length:length
                                                   completion:^(NSArray<NSString *> *replies, NSError *err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (err || replies.count == 0) {
                        [WAStore log:[NSString stringWithFormat:@"%@: failed (%@)", what,
                                      err ? (id)@(err.code) : (id)@"no replies"]];
                        if (done) done(nil, err.localizedDescription ?: @"No replies came back. Try again.");
                        return;
                    }
                    [WAStore log:[NSString stringWithFormat:@"%@: %lu replies, %lu frame%@, level %ld, %lu MB free before",
                                  what, (unsigned long)replies.count, (unsigned long)frames.count,
                                  frames.count == 1 ? @"" : @"s", (long)level, (unsigned long)before]];
                    if (done) done(replies, nil);
                });
            }];
        } @catch (__unused id e) {
            if (done) done(nil, @"Something went wrong writing the replies. Try again.");
        }
        [WMPrompts setShown:nil];
    };

    if (level == 0) {
        if (frames.count && textOnly && context.length == 0) {
            if (done) done(nil, @"This keyboard cannot read screenshots on its own here, and DeepSeek only reads text. "
                                 "Switch to Claude or Kimi in the Wingman app, or use Try it here in the app.");
            return;
        }
        ask(nil);
        return;
    }

    if (progress) progress(frames.count > 1 ? @"Reading the screenshots…" : @"Reading the screenshot…");
    [[NSString stringWithFormat:@"%ld", (long)level] writeToFile:[self _flagPath] atomically:YES
                                                        encoding:NSUTF8StringEncoding error:NULL];
    [WMOCR setMaxParallelPasses:([WAStore isExtension] ? 1 : 2)];
    [WMOCR readFrames:frames fast:(level == 1) completion:^(NSString *transcript, NSInteger count, NSArray<UIImage *> *ordered) {
        [[NSFileManager defaultManager] removeItemAtPath:[self _flagPath] error:NULL];
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:WACutKey(level)];      // this one ended well
        if (ordered.count == frames.count) inOrder = ordered;
        ask(transcript);
    }];
}

@end
