/*  Tweak.m — Dwarpal: unknown numbers do not ring, except around a delivery or a cab.

    Loaded into SpringBoard only, and hooks nothing but the notification reader of the kit. iOS says itself when a call
    comes in and whether it knows the caller (contacts, earlier calls). Silencing is what pressing the volume button
    does: the sound and the vibration stop, the call screen stays, and the call is listed as usual.                   */

#import "DwarpalGate.h"
#import <Contacts/Contacts.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>

static DwarpalGate *gGate;
static NSMutableSet<NSString *> *gJudged;                      // calls that were looked at
static NSInteger gSilenced;

static NSString *DwarpalFile(void) { return KitDataFile(@"gate.plist"); }

static void DwarpalShow(void) {
    double now = KitNow();
    KitStatus(@"state", !gGate.enabled ? @"Off" : gGate.openUntil > now ? [NSString stringWithFormat:@"Open until %@ (%@)", KitClock(gGate.openUntil), gGate.openFor] : @"Closed");
}

static void DwarpalChanged(void) {                             // a respring must not close it
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:@{ @"until": @(gGate.openUntil), @"for": gGate.openFor } format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    KitWriteFile(DwarpalFile(), d, 0600);
    DwarpalShow();
    double left = gGate.openUntil - KitNow();
    if (left > 0) KitAfter(left + 1, ^{ DwarpalShow(); });
}

static void DwarpalSettings(void) {
    gGate.enabled = KitBool(@"enabled", YES);
    gGate.twice = KitBool(@"twice", YES);
    gGate.hiddenRings = KitBool(@"hidden", NO);
    gGate.minutes = KitNumber(@"minutes", 60);
    DwarpalShow();
}

// iOS's word for it can come a moment late, so the contacts are asked as well. If they cannot be read, the call rings.
static BOOL DwarpalInContacts(NSString *number, NSString **problem) {
    if (number.length == 0) return NO;
    static CNContactStore *store;
    if (!store) store = [NSClassFromString(@"CNContactStore") new];
    if (!store) { *problem = @"no contacts here"; return YES; }
    NSError *error = nil;
    NSArray *found = [store unifiedContactsMatchingPredicate:[NSClassFromString(@"CNContact") predicateForContactsMatchingPhoneNumber:[NSClassFromString(@"CNPhoneNumber") phoneNumberWithStringValue:number]]
                                                 keysToFetch:@[ @"identifier" ] error:&error];
    if (!found) { *problem = error.localizedDescription ?: @"contacts cannot be read"; return YES; }
    return found.count > 0;
}

static BOOL DwarpalSilence(id call) {
    if (KitSend(call, @"suppressRingtone")) return YES;
    return KitSendBool(call, @"setShouldSuppressRingtone:", YES);
}

static void DwarpalLook(id call) {
    if (!call || KitIntMsg(call, @"status", 0) != 4 || !KitBoolMsg(call, @"isIncoming", NO)) return;       // 4: it rings
    NSString *uuid = KitStr(call, @"callUUID");
    if (uuid.length == 0 || [gJudged containsObject:uuid]) return;
    if (gJudged.count > 100) [gJudged removeAllObjects];
    [gJudged addObject:uuid];
    double t0 = KitNow();
    DwarpalCall *c = [DwarpalCall new];
    c.when = t0;
    c.cellular = KitBoolMsg(KitMsg(call, @"provider"), @"isTelephonyProvider", NO);
    c.emergency = KitBoolMsg(call, @"isEmergency", NO) || KitBoolMsg(call, @"isEmergencyCall", NO) || KitBoolMsg(call, @"isSOS", NO);
    c.known = KitBoolMsg(call, @"isKnownCaller", YES) || [KitMsg(call, @"contactIdentifiers") count] > 0;
    c.number = KitStr(KitMsg(call, @"handle"), @"value");
    NSString *why = @"", *problem = nil;
    if (gGate.enabled && c.cellular && !c.known) c.known = DwarpalInContacts(c.number, &problem);
    if (problem) { KitLog(@"contacts: %@", problem); KitStatus(@"last", @"Contacts cannot be read: calls ring"); }
    BOOL ring = [gGate mayRing:c why:&why];
    if (!ring) {
        BOOL ok = DwarpalSilence(call);
        gSilenced++;
        KitStatus(@"last", [NSString stringWithFormat:@"%@ (%ld since the last respring)", KitClock(t0), (long)gSilenced]);
        KitLog(@"silenced: %@%@, %.0f ms", why, ok ? @"" : @", but iOS has no way to do it", (KitNow() - t0) * 1000);
    } else {
        KitLog(@"rings: %@", why);
    }
}

static void DwarpalOpen(NSString *what, double minutes) {
    [gGate openFor:what until:KitNow() + minutes * 60];
    KitLog(@"open until %@", KitClock(gGate.openUntil));
    DwarpalChanged();
}

#pragma mark - tests

@interface DwarpalMadeUp : NSObject                            // answers like a TUCall
@property (nonatomic) BOOL isKnownCaller, isTelephonyProvider, muted;
@property (nonatomic, copy) NSString *value, *callUUID;
@end
@implementation DwarpalMadeUp
- (int)status { return 4; }
- (BOOL)isIncoming { return YES; }
- (id)provider { return self; }
- (id)handle { return self; }
- (void)suppressRingtone { _muted = YES; }
@end

static double DwarpalCommand(NSArray<NSString *> *words, NSString *line) {
    if ([words[0] isEqualToString:@"call"] && words.count > 2) {               // call <number> known|unknown
        DwarpalMadeUp *c = [DwarpalMadeUp new];
        c.value = words[1];
        c.isTelephonyProvider = YES;
        c.isKnownCaller = [words[2] isEqualToString:@"known"];
        c.callUUID = NSUUID.UUID.UUIDString;
        [NSNotificationCenter.defaultCenter postNotificationName:@"TUCallCenterCallStatusChangedNotification" object:c];
        KitLog(@"made-up call: %@", c.muted ? @"silent" : @"rings");
    } else if ([words[0] isEqualToString:@"note"]) {           // note <bundle id> | title | text
        NSArray<NSString *> *p = [[line substringFromIndex:5] componentsSeparatedByString:@"|"];
        DwarpalNote *n = [DwarpalNote new];
        n.app = [p[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        n.title = p.count > 1 ? p[1] : @"";
        n.subtitle = @"";
        n.body = p.count > 2 ? p[2] : @"";
        n.ident = NSUUID.UUID.UUIDString;
        n.when = KitNow();
        KitNotesTest(n);
    } else if ([words[0] isEqualToString:@"close"]) { [gGate close]; DwarpalChanged(); }
    else if ([words[0] isEqualToString:@"state"]) KitLog(@"open until %@, for %@", KitClock(gGate.openUntil), gGate.openFor);
    else KitLog(@"unknown command %@", words[0]);
    return 0.3;
}

__attribute__((constructor)) static void DwarpalInit(void) {
    @autoreleasepool {
        KitStart(^{
            dlopen("/System/Library/Frameworks/Contacts.framework/Contacts", RTLD_LAZY);
            gGate = [DwarpalGate new];
            gJudged = [NSMutableSet set];
            NSDictionary *was = [NSDictionary dictionaryWithContentsOfFile:DwarpalFile()];
            if ([was[@"until"] doubleValue] > KitNow() && [was[@"until"] doubleValue] < KitNow() + 86400) [gGate openFor:[was[@"for"] description] until:[was[@"until"] doubleValue]];
            DwarpalSettings();
            [NSNotificationCenter.defaultCenter addObserverForName:@"TUCallCenterCallStatusChangedNotification" object:nil queue:nil usingBlock:^(NSNotification *n) {
                id call = n.object;
                if (NSThread.isMainThread) DwarpalLook(call);
                else dispatch_async(dispatch_get_main_queue(), ^{ DwarpalLook(call); });
            }];
            BOOL reads = KitNotesStart(^(DwarpalNote *n) {
                if (!gGate.enabled || !KitBool(@"deliveries", YES)) return;
                NSString *text = [@[ n.title, n.subtitle, n.body ] componentsJoinedByString:@"\n"];
                NSString *name = [KitHiddenApps() containsObject:n.app] ? @"a delivery" : KitAppName(n.app);
                if (![gGate notification:n.app text:text name:name when:KitNow()]) return;
                KitLog(@"open until %@ (a notification from %@)", KitClock(gGate.openUntil), n.app);
                DwarpalChanged();
            });
            KitLog(@"calls: watching; notifications: %@", reads ? @"watching" : @"not possible");
            KitListen(KIT_NOTE("prefs"), ^{ KitPrefsReload(); DwarpalSettings(); });
            KitListen(KIT_NOTE("look"), ^{ DwarpalShow(); });
            KitListen(KIT_NOTE("open"), ^{
                DwarpalOpen(@"by hand", 60);
                KitPill(@"door.left.hand.open", @"Unknown numbers may ring", [NSString stringWithFormat:@"until %@", KitClock(gGate.openUntil)], 2.5, nil);
            });
            KitListen(KIT_NOTE("close"), ^{
                [gGate close];
                DwarpalChanged();
                KitPill(@"door.left.hand.closed", @"Unknown numbers stay silent", nil, 2.5, nil);
            });
            KitCommands(^double(NSArray<NSString *> *words, NSString *line) { return DwarpalCommand(words, line); });
        });
    }
}
