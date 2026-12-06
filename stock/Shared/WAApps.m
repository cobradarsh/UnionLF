/*  WAApps.m — WMApps for the stock app.

    The tweak asks SpringBoard which app is in front. iOS does not tell a keyboard which app it is typing
    into, so here you say which kind it is (the Dating / Chat switch on the keyboard) and that is what the
    prompts are told. On a dating app the replies keep to 170 characters (Short) and 245 (Longer).          */

#import "WAShared.h"

@implementation WMApps

static BOOL gWADating = YES;

+ (void)wa_setDating:(BOOL)dating { gWADating = dating; }
+ (BOOL)wa_isDating { return gWADating; }

+ (WMAppKind)kindForBundleID:(NSString *)bundleID { return WMAppKindNone; }
+ (WMAppKind)currentKind { return gWADating ? WMAppKindDating : WMAppKindChat; }
+ (NSString *)currentAppName { return gWADating ? @"Dating app" : @"Messaging app"; }

@end
