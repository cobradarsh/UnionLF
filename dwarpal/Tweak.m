/*  Tweak.m — Dwarpal: unknown numbers do not ring, except around a delivery or a cab.

    Loaded into SpringBoard only, and hooks nothing but the notification reader of the kit. iOS says itself when a call
    comes in and whether it knows the caller (contacts, numbers that were dialled on this phone); the callers the user
    talked to are remembered here. Silencing is what pressing the volume button does: the sound and the vibration stop,
    the call screen stays, and the call is listed as usual. After an emergency call everything rings for a day: the one
    who calls back may have any number.                                                                               */

#import "DwarpalGate.h"
#import <Contacts/Contacts.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>

static DwarpalGate *gGate;
static NSMutableSet<NSString *> *gJudged;                      // calls that were looked at
static NSMutableDictionary<NSString *, NSNumber *> *gTalking;  // calls that came in and were answered, since when
static NSInteger gSilenced;

static NSString *DwarpalFile(void) { return KitDataFile(@"gate.plist"); }
static NSString *DwarpalTalkedFile(void) { return KitDataFile(@"talked.plist"); }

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

static void DwarpalSaveTalked(void) {
    KitWriteFile(DwarpalTalkedFile(), [NSPropertyListSerialization dataWithPropertyList:gGate.talked format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil], 0600);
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

static NSString *DwarpalNumberOf(id call) { return KitStr(KitMsg(call, @"handle"), @"value"); }
static BOOL DwarpalCellular(id call) { return KitBoolMsg(KitMsg(call, @"provider"), @"isTelephonyProvider", NO); }
static BOOL DwarpalKnown(id call) { return KitBoolMsg(call, @"isKnownCaller", YES) || [KitMsg(call, @"contactIdentifiers") count] > 0; }

// A call for help, or one for which iOS ends all the others (priority 2: an emergency service calls back).
static BOOL DwarpalUrgent(id call) {
    return KitBoolMsg(call, @"isEmergency", NO) || KitBoolMsg(call, @"isEmergencyCall", NO) || KitBoolMsg(call, @"isSOS", NO) || KitIntMsg(call, @"priority", 0) >= 2;
}

static void DwarpalDialled(id call) {
    if (!DwarpalUrgent(call) && !DwarpalIsHelp(DwarpalNumberOf(call))) return;
    double until = KitNow() + 86400;
    if (until - gGate.openUntil < 600) return;                 // each call says several things
    [gGate openFor:@"an emergency call" until:until];
    KitLog(@"open for a day: a call for help was made");
    DwarpalChanged();
}

static void DwarpalAnswered(id call, NSString *uuid, long long status) {
    if (status == 1 && !gTalking[uuid]) gTalking[uuid] = @(KitNow());
    if (status != 5 && status != 6) return;
    NSNumber *since = gTalking[uuid];
    [gTalking removeObjectForKey:uuid];
    if (!since || KitNow() - since.doubleValue < 30 || !DwarpalCellular(call) || DwarpalKnown(call)) return;
    [gGate talkedTo:DwarpalNumberOf(call) when:KitNow()];
    DwarpalSaveTalked();
    KitLog(@"talked to a caller for more than half a minute: may ring from now on (%lu such callers)", (unsigned long)gGate.talked.count);
}

static void DwarpalRang(id call, NSString *uuid, BOOL again) {
    if (!again) {
        if ([gJudged containsObject:uuid]) return;
        if (gJudged.count > 100) [gJudged removeAllObjects];
        [gJudged addObject:uuid];
    }
    DwarpalCall *c = [DwarpalCall new];
    c.when = KitNow();
    c.cellular = DwarpalCellular(call);
    c.emergency = DwarpalUrgent(call);
    c.known = DwarpalKnown(call);
    c.number = DwarpalNumberOf(call);
    if (!gGate.enabled || !c.cellular || c.known || c.emergency) { DwarpalDecide(call, c); return; }
    if (c.number.length == 0 && !again) {                      // the number can come a moment after the call
        KitAfter(0.6, ^{ if (DwarpalRinging(call)) DwarpalRang(call, uuid, YES); });
        return;
    }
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

static void DwarpalLook(id call) {
    NSString *uuid = KitStr(call, @"callUUID");
    if (uuid.length == 0) return;
    if (!KitBoolMsg(call, @"isIncoming", NO)) DwarpalDialled(call);
    else if (DwarpalRinging(call)) DwarpalRang(call, uuid, NO);
    else DwarpalAnswered(call, uuid, KitIntMsg(call, @"status", 0));
}

static void DwarpalOpen(NSString *what, double minutes) {
    [gGate openFor:what until:KitNow() + minutes * 60];
    KitLog(@"open until %@", KitClock(gGate.openUntil));
    DwarpalChanged();
}

#pragma mark - tests

@interface DwarpalMadeUp : NSObject                            // answers like a TUCall
@property (nonatomic) BOOL isKnownCaller, isTelephonyProvider, isIncoming, muted;
@property (nonatomic) int status;
@property (nonatomic, copy) NSString *value, *callUUID;
@end
@implementation DwarpalMadeUp
- (id)provider { return self; }
- (id)handle { return self; }
- (void)suppressRingtone { _muted = YES; }
@end

// The way iOS says it, but only in the simulator: on the phone other tweaks listen too, and would take it for a real call.
static void DwarpalSay(DwarpalMadeUp *c) {
    if (KitTestDir()) [NSNotificationCenter.defaultCenter postNotificationName:@"TUCallCenterCallStatusChangedNotification" object:c];
    else DwarpalLook(c);
}

static double DwarpalCommand(NSArray<NSString *> *words, NSString *line) {
    if ([words[0] isEqualToString:@"call"] && words.count > 2) {               // call <number|hidden> known|unknown|dialled
        DwarpalMadeUp *c = [DwarpalMadeUp new];
        c.value = [words[1] isEqualToString:@"hidden"] ? nil : words[1];
        c.isTelephonyProvider = YES;
        c.isKnownCaller = [words[2] isEqualToString:@"known"];
        c.isIncoming = ![words[2] isEqualToString:@"dialled"];
        c.status = c.isIncoming ? 4 : 3;
        c.callUUID = NSUUID.UUID.UUIDString;
        DwarpalSay(c);
        if (!c.isIncoming) return 0.3;
        KitAfter(1.5, ^{ KitLog(@"made-up call: %@", c.muted ? @"silent" : @"rings"); });
        return 1.7;
    } else if ([words[0] isEqualToString:@"talk"] && words.count > 1) {        // talk <number>: one that was answered 40 s ago ends
        DwarpalMadeUp *c = [DwarpalMadeUp new];
        c.value = words[1];
        c.isTelephonyProvider = c.isIncoming = YES;
        c.callUUID = NSUUID.UUID.UUIDString;
        c.status = 1;
        DwarpalSay(c);
        gTalking[c.callUUID] = @(KitNow() - 40);
        c.status = 6;
        DwarpalSay(c);
    } else if ([words[0] isEqualToString:@"forget"] && words.count > 1) {      // forget <number>: that one, not the real callers
        NSMutableDictionary<NSString *, NSNumber *> *left = [gGate.talked mutableCopy];
        for (NSString *digits in left.allKeys) if ([words[1] hasSuffix:digits]) [left removeObjectForKey:digits];
        gGate.talked = left;
        DwarpalSaveTalked();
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
            gTalking = [NSMutableDictionary dictionary];
            gGate.talked = [NSDictionary dictionaryWithContentsOfFile:DwarpalTalkedFile()] ?: @{};
            NSDictionary *was = [NSDictionary dictionaryWithContentsOfFile:DwarpalFile()];
            if ([was[@"until"] doubleValue] > KitNow() && [was[@"until"] doubleValue] < KitNow() + 90000) [gGate openFor:[was[@"for"] description] until:[was[@"until"] doubleValue]];
            DwarpalSettings();
            [NSNotificationCenter.defaultCenter addObserverForName:@"TUCallCenterCallStatusChangedNotification" object:nil queue:nil usingBlock:^(NSNotification *n) {
                id call = n.object;
                if (NSThread.isMainThread) DwarpalLook(call);
                else dispatch_async(dispatch_get_main_queue(), ^{ DwarpalLook(call); });
            }];
            BOOL reads = KitNotesStart(^(DwarpalNote *n) {
                if (!gGate.enabled || !KitBool(@"deliveries", YES)) return;
                NSString *text = [@[ n.title, n.subtitle, n.body ] componentsJoinedByString:@"\n"];
                BOOL hidden = [KitHiddenApps() containsObject:n.app];
                if (![gGate notification:n.app text:text name:hidden ? @"a delivery" : KitAppName(n.app) when:MIN(n.when, KitNow())]) return;
                if (gGate.openUntil < KitNow()) return;        // it came hours late
                KitLog(@"open until %@ (a notification from %@)", KitClock(gGate.openUntil), hidden ? @"a hidden app" : n.app);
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
