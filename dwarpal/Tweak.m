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
// Contacts may take their time, so they are asked on this queue: SpringBoard's main thread never waits for them.
static dispatch_queue_t DwarpalQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.adarsh.dwarpal.contacts", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0)); });
    return q;
}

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

static BOOL DwarpalRinging(id call) { return KitIntMsg(call, @"status", 0) == 4 && KitBoolMsg(call, @"isIncoming", NO); }

static void DwarpalUnreadable(NSString *problem) {
    KitLog(@"contacts: %@", problem);
    KitStatus(@"last", @"Contacts cannot be read: calls ring");
}

static void DwarpalDecide(id call, DwarpalCall *c) {
    NSString *why = @"";
    if ([gGate mayRing:c why:&why]) { KitLog(@"rings: %@", why); return; }
    if (!DwarpalRinging(call)) { KitLog(@"over before it was silenced: %@", why); return; }
    BOOL ok = DwarpalSilence(call);
    gSilenced++;
    KitStatus(@"last", [NSString stringWithFormat:@"%@ (%ld since the last respring)", KitClock(c.when), (long)gSilenced]);
    KitLog(@"silenced: %@%@, %.0f ms", why, ok ? @"" : @", but iOS has no way to do it", (KitNow() - c.when) * 1000);
}

static void DwarpalLook(id call) {
    if (!call || !DwarpalRinging(call)) return;
    NSString *uuid = KitStr(call, @"callUUID");
    if (uuid.length == 0 || [gJudged containsObject:uuid]) return;
    if (gJudged.count > 100) [gJudged removeAllObjects];
    [gJudged addObject:uuid];
    DwarpalCall *c = [DwarpalCall new];
    c.when = KitNow();
    c.cellular = KitBoolMsg(KitMsg(call, @"provider"), @"isTelephonyProvider", NO);
    c.emergency = KitBoolMsg(call, @"isEmergency", NO) || KitBoolMsg(call, @"isEmergencyCall", NO) || KitBoolMsg(call, @"isSOS", NO);
    c.known = KitBoolMsg(call, @"isKnownCaller", YES) || [KitMsg(call, @"contactIdentifiers") count] > 0;
    c.number = KitStr(KitMsg(call, @"handle"), @"value");
    if (!gGate.enabled || !c.cellular || c.known) { DwarpalDecide(call, c); return; }
    dispatch_async(DwarpalQueue(), ^{
        NSString *problem = nil;
        BOOL known = DwarpalInContacts(c.number, &problem);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (problem) DwarpalUnreadable(problem);
            c.known = known;
            DwarpalDecide(call, c);
        });
    });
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
        KitAfter(1, ^{ KitLog(@"made-up call: %@", c.muted ? @"silent" : @"rings"); });
        return 1.2;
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
            // the first question takes the longest (iOS loads the contacts), so it is asked before a call comes
            KitAfter(15, ^{
                dispatch_async(DwarpalQueue(), ^{
                    NSString *problem = nil;
                    double t = KitNow();
                    DwarpalInContacts(@"+910000000000", &problem);
                    if (problem) dispatch_async(dispatch_get_main_queue(), ^{ DwarpalUnreadable(problem); });
                    else KitLog(@"contacts: can be read, %.0f ms", (KitNow() - t) * 1000);
                });
            });
        });
    }
}
