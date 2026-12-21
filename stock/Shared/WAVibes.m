/*  WAVibes.m — the vibe order and the Photo Opener styles of the stock app.

    The block between the two markers is a copy of the same lists in WPSheet.m (the Wingman Plus sheet).
    tests/test_wingman.py fails when the two differ, so a vibe added to one cannot be forgotten in the other.
    Regenerate with the script named in stock/README.md rather than editing the block by hand.            */

#import "WAShared.h"

// ── copied from WPSheet.m: begin ──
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
// ── copied from WPSheet.m: end ──

@implementation WAVibes

+ (NSArray<NSNumber *> *)datingModes {
    NSMutableArray *a = [NSMutableArray array];
    for (NSInteger i = 0; i < kWPDatingCount; i++) [a addObject:@(kWPDatingModes[i])];
    return a;
}

+ (NSArray<NSNumber *> *)generalModes {
    NSMutableArray *a = [NSMutableArray array];
    for (NSInteger i = 0; i < kWPGeneralCount; i++) [a addObject:@(kWPGeneralModes[i])];
    return a;
}

+ (NSArray<NSString *> *)photoStyleLabels {
    NSMutableArray *a = [NSMutableArray array];
    for (NSInteger i = 0; i < kWPPhotoStyleCount; i++) [a addObject:kWPPhotoStyleLabels[i]];
    return a;
}

+ (NSString *)photoStyleBrief:(NSInteger)i { return WPPhotoStyleBrief(i); }

@end
