/*  WAApps.m — WMApps for the stock app.

    The tweak asks SpringBoard which app is in front. iOS does not tell a keyboard which app it is typing
    into, so here you say which kind it is (the Dating / Chat switch on the keyboard) and that is what the
    prompts are told. On a dating app the replies keep to 170 characters (Short) and 245 (Longer).          */

#import "WAShared.h"

@implementation WMApps

static BOOL gWADating = YES;

+ (void)wa_setDating:(BOOL)dating { gWADating = dating; }
+ (BOOL)wa_isDating { return gWADating; }

// The prompts' self-check stands in an app of its own (Settings, then WhatsApp) to test what each one is told;
// nil again when it is done, and then the switch decides as before.
static NSString *gWATestFront;
+ (void)setTestFrontApp:(NSString *)bundleID { gWATestFront = [bundleID copy]; }
static BOOL WATestWhatsApp(void) { return [gWATestFront.lowercaseString containsString:@"whatsapp"]; }

+ (WMAppKind)kindForBundleID:(NSString *)bundleID { return WMAppKindNone; }
+ (WMAppKind)currentKind {
    if (gWATestFront.length) return WATestWhatsApp() ? WMAppKindChat : WMAppKindNone;
    return gWADating ? WMAppKindDating : WMAppKindChat;
}
+ (NSString *)currentAppName {
    if (gWATestFront.length) return WATestWhatsApp() ? @"WhatsApp" : gWATestFront;
    return gWADating ? @"Dating app" : @"Messaging app";
}
// The tweak reads a chat with the profile vibes in apps that only show chats (WhatsApp, Telegram, Messages). The
// Chat switch here also covers apps where a profile can be on the screen (Instagram and the like), so the profile
// vibes keep their profile reading in this app.
+ (BOOL)currentIsMessaging { return gWATestFront.length && WATestWhatsApp(); }

@end
