/*  WMApps.m — decides which apps show the Wingman bubble.
    Chat + dating apps are auto-detected; anything else (e.g. Hopr)
    is picked by you from the installed-apps list in Settings.      */

#import "Wingman.h"
#import "WPlus.h"      // WPHost: which app SpringBoard has in front

@implementation WMApps

static NSString *gWMTestFront;      // self-test only: the app a made-up chat is drawn in (WPSelfTest gen app=...)
+ (void)setTestFrontApp:(NSString *)bundleID { gWMTestFront = [bundleID copy]; }

+ (NSSet<NSString *> *)_chatApps {
    static NSSet *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[
            @"net.whatsapp.WhatsApp",           // WhatsApp
            @"net.whatsapp.WhatsAppSMB",        // WhatsApp Business
            @"ph.telegra.Telegraph",            // Telegram
            @"com.burbn.instagram",             // Instagram
            @"com.facebook.Messenger",          // Messenger
            @"com.facebook.Facebook",           // Facebook
            @"com.toyopagroup.picaboo",         // Snapchat
            @"org.whispersystems.signal",       // Signal
            @"com.hammerandchisel.discord",     // Discord
            @"com.atebits.Tweetie2",            // X / Twitter
            @"com.linkedin.LinkedIn",           // LinkedIn
            @"jp.naver.line",                   // LINE
            @"com.viber",                       // Viber
            @"com.tencent.xin",                 // WeChat
            @"com.tinyspeck.chatlyio",          // Slack
            @"com.microsoft.skype.teams",       // Teams
            @"com.google.Dynamite",             // Google Chat
            @"com.reddit.Reddit",               // Reddit
            @"com.zhiliaoapp.musically",        // TikTok
            @"com.apple.MobileSMS",             // Messages (see note in reply)
        ]];
    });
    return s;
}

+ (NSSet<NSString *> *)_datingApps {
    static NSSet *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[
            @"com.cardify.tinder",              // Tinder
            @"com.moxco.bumble",                // Bumble
            @"co.hinge.app",                    // Hinge
            @"com.okcupid.app",                 // OkCupid
            @"com.badoo.Badoo",                 // Badoo
            @"com.ftw_and_co.happn",            // happn
            @"com.grindrguy.grindrx",           // Grindr
            @"com.pof.mobileapp",               // Plenty of Fish
            @"com.match.match.com",             // Match
            @"com.coffeemeetsbagel.cmb",        // Coffee Meets Bagel
        ]];
    });
    return s;
}

// One of these names is in the ID. A short one (up to five letters) counts only as a word of its own: an ID with
// "narayana" in it is not Raya's.
+ (BOOL)_id:(NSString *)bid has:(NSArray<NSString *> *)names {
    NSString *b = bid.lowercaseString;
    NSArray<NSString *> *words = [b componentsSeparatedByCharactersInSet:[NSCharacterSet letterCharacterSet].invertedSet];
    for (NSString *t in names)
        if (t.length > 5 ? [b containsString:t] : [words containsObject:t]) return YES;
    return NO;
}

// fallback for dating apps whose bundle IDs vary by region/version
+ (BOOL)_looksLikeDating:(NSString *)bid {
    return [self _id:bid has:@[@"tinder", @"bumble", @"hinge", @"okcupid", @"badoo", @"happn",
                               @"grindr", @"feeld", @"aisle", @"trulymadly", @"quackquack",
                               @"coffeemeetsbagel", @"hily", @"dating", @"raya", @"tantan"]];
}

// Same idea for chat apps: TrollStore / sideloaded builds (dual installs, tweaked IPAs) often carry a
// changed bundle id, so an exact-id list misses them even though the app's name is right there in it.
+ (BOOL)_looksLikeChat:(NSString *)bid {
    return [self _id:bid has:@[@"whatsapp", @"telegra", @"instagram", @"messenger", @"snapchat", @"signal",
                               @"discord", @"reddit", @"tiktok", @"musically", @"viber", @"wechat", @"tencent.xin",
                               @"slack", @"chatlyio", @"skype", @"tweetie", @"twitter", @"linkedin", @"facebook",
                               @"naver.line", @"hinge", @"bumble"]];
}

+ (WMAppKind)kindForBundleID:(NSString *)bid {
    if (bid.length == 0) return WMAppKindNone;
    WMSettings *s = [WMSettings shared];
    // What an app IS comes first: a dating app you also ticked yourself is still a dating app (1.0.43 called a
    // ticked Hinge "picked by you", so auto-scroll, which is for dating apps, stayed off).
    if ([[self _datingApps] containsObject:bid] || [self _looksLikeDating:bid]) return WMAppKindDating;
    if ([[self _chatApps] containsObject:bid] || [self _looksLikeChat:bid]) return WMAppKindChat;
    // Apps you picked yourself are ADDED to the built-in lists. (They used to REPLACE them: tapping Done in
    // the picker switched auto-detection off, so one extra pick silently hid the bubble everywhere else.)
    for (NSString *m in s.manualApps)
        if ([m caseInsensitiveCompare:bid] == NSOrderedSame) return WMAppKindManual;
    return WMAppKindNone;
}

// Wingman Plus runs INSIDE SpringBoard, so the main bundle is SpringBoard's, never the app in front. Asking it made
// Hinge count as "not a dating app" (no auto-scroll) and every prompt said "APP: SpringBoard" (before 1.0.43).
+ (BOOL)_inSpringBoard { return [[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]; }

// The app the prompt is for: the self-test's stand-in, the app SpringBoard has in front, or this app itself (only
// real apps, never extensions: keyboards, share sheets, widgets).
+ (NSString *)_frontID {
    if (gWMTestFront.length) return gWMTestFront;
    if ([self _inSpringBoard]) return [WPHost frontmostBundleID];
    if (![[NSBundle mainBundle].bundlePath hasSuffix:@".app"]) return nil;
    return [NSBundle mainBundle].bundleIdentifier;
}

+ (WMAppKind)currentKind {
    return [self kindForBundleID:[self _frontID]];
}

// Apps that only ever show chats: no dating profile is ever on their screen. The profile vibes read what is there as
// a chat in them (1.0.95: in a made-up WhatsApp chat, MatchME took my own lines for her profile and praised her for
// my sunrise trip, and Photo Opener wrote of 'her spicy miso' in the third person).
+ (BOOL)currentIsMessaging {
    NSString *b = [self _frontID].lowercaseString;
    if (b.length == 0) return NO;
    for (NSString *t in @[@"whatsapp", @"telegra", @"org.whispersystems.signal", @"com.apple.mobilesms",
                          @"com.facebook.messenger", @"com.viber", @"com.tencent.xin", @"jp.naver.line"])
        if ([b containsString:t]) return YES;
    return NO;
}

+ (NSString *)currentAppName {
    if (gWMTestFront.length)
        return [gWMTestFront.lowercaseString containsString:@"whatsapp"] ? @"WhatsApp" : gWMTestFront;
    if ([self _inSpringBoard]) {
        NSString *name = [WPHost frontmostAppName];
        if (name.length) return name;
        NSString *bid = [WPHost frontmostBundleID];
        return bid.length ? bid : @"this app";
    }
    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    NSString *n = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
    return n.length ? n : ([NSBundle mainBundle].bundleIdentifier ?: @"this app");
}

@end
