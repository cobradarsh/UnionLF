/*  ClearAllEngine.m — finds every notification and clears it.

    Where the notifications are (iOS 16.5, same names on 16.4 and 17):

      SBLockScreenManager.sharedInstance
        .coverSheetViewController                    CSCoverSheetViewController
        .mainPageContentViewController               CSMainPageContentViewController
        .combinedListViewController                  CSCombinedListViewController
        ._structuredListViewController (ivar)        NCNotificationStructuredListViewController
        .masterList                                  NCNotificationMasterList

    The master list has a section list for what came in since the phone was last unlocked
    (incoming, prominent incoming), one for Notification Centre (history, a combined list of
    lists), and the scheduled summaries (current / upcoming digest, upcoming missed). Each section
    list answers allNotificationRequests; it also keeps requests it does not show at the moment
    (filteredNotificationRequests, hiddenNotificationRequests). All of them are read, each request
    is taken once.

    How they are cleared: -[NCNotificationDispatcher destination:requestsClearingNotificationRequests:]
    is the call the Clear button of a notification group ends in. The dispatcher passes it to the
    notification's source (BulletinBoard), which deletes the notification for good, and every place
    that shows it lets go of it. One call per app, as the system's own Clear makes. (Shani uses the
    same call on this phone since 2026-11-22.) A request that has no bulletin behind it (one made
    inside SpringBoard) has nothing to delete: it is only taken off the screen (withdrawn).

    After 0.6 s the lists are read again; anything still there gets a second pass.             */

#import "ClearAll.h"

NSString *ClearAllBundleOf(id request) {
    return ClearAllStr(request, @"sectionIdentifier") ?: @"";
}

static NSString *ClearAllKeyOf(id request) {
    NSString *nid = ClearAllStr(request, @"notificationIdentifier");
    if (!nid.length) nid = [NSString stringWithFormat:@"%p", request];
    return [NSString stringWithFormat:@"%@|%@", ClearAllBundleOf(request), nid];
}

@implementation ClearAllEngine {
    BOOL _busy;
    NSMutableArray *_waiting;                  // done blocks of clearings asked for while one ran
}

+ (instancetype)shared {
    static ClearAllEngine *e;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ e = [ClearAllEngine new]; });
    return e;
}

- (id)dispatcher {
    return ClearAllMsg(ClearAllMsg(UIApplication.sharedApplication, @"notificationDispatcher"), @"dispatcher");
}

#pragma mark - finding them

- (id)_masterList:(NSString **)trail {
    id lsm = ClearAllShared(@"SBLockScreenManager");
    id cover = ClearAllMsg(lsm, @"coverSheetViewController");
    id page = ClearAllMsg(cover, @"mainPageContentViewController");
    id combined = ClearAllMsg(page, @"combinedListViewController");
    id structured = ClearAllMsg(combined, @"structuredListViewController") ?: ClearAllIvar(combined, "_structuredListViewController");
    id master = ClearAllMsg(structured, @"masterList");
    if (!master && trail) {
        *trail = [NSString stringWithFormat:@"no list: lock screen manager %d, cover sheet %d, main page %d, combined list %d, structured list %d",
                  lsm != nil, cover != nil, page != nil, combined != nil, structured != nil];
    }
    return master;
}

- (void)_collect:(id)thing into:(NSMutableArray *)out keys:(NSMutableSet *)keys seen:(NSHashTable *)seen depth:(int)depth {
    if (!thing || depth > 8 || [seen containsObject:thing]) return;
    [seen addObject:thing];
    static Class requestClass;
    if (!requestClass) requestClass = NSClassFromString(@"NCNotificationRequest");
    @try {
        if (requestClass && [thing isKindOfClass:requestClass]) {
            NSString *key = ClearAllKeyOf(thing);
            if (![keys containsObject:key]) { [keys addObject:key]; [out addObject:thing]; }
            return;
        }
        if ([thing isKindOfClass:NSDictionary.class]) {
            for (id v in [(NSDictionary *)thing allValues]) [self _collect:v into:out keys:keys seen:seen depth:depth + 1];
            return;
        }
        if ([thing isKindOfClass:NSArray.class] || [thing isKindOfClass:NSSet.class] || [thing isKindOfClass:NSOrderedSet.class]) {
            NSArray *items = [thing isKindOfClass:NSArray.class] ? [(NSArray *)thing copy]
                           : ([thing isKindOfClass:NSSet.class] ? [(NSSet *)thing allObjects] : [(NSOrderedSet *)thing array]);
            for (id v in items) [self _collect:v into:out keys:keys seen:seen depth:depth + 1];
            return;
        }
        // a section list, a combined list (lists inside), a group list
        for (NSString *sel in @[ @"allNotificationRequests", @"filteredNotificationRequests", @"hiddenNotificationRequests",
                                 @"sectionLists", @"chronologicalSectionLists" ]) {
            [self _collect:ClearAllMsg(thing, sel) into:out keys:keys seen:seen depth:depth + 1];
        }
    } @catch (NSException *e) {
        ClearAllLog(@"reading %@ threw %@", NSStringFromClass([thing class]), e.reason);
    }
}

- (NSArray *)currentRequests:(NSString **)lists {
    NSString *trail = nil;
    id master = [self _masterList:&trail];
    if (!master) {
        if (lists) *lists = trail;
        return @[];
    }
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *keys = [NSMutableSet set];
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality];
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    NSArray *names = @[ @"incomingSectionList", @"prominentIncomingSectionList", @"historySectionList", @"currentDigestSectionList",
                        @"upcomingDigestSectionList", @"upcomingMissedSectionList", @"notificationSections" ];
    for (NSString *name in names) {
        NSUInteger before = out.count;
        id list = ClearAllMsg(master, name);
        [self _collect:list into:out keys:keys seen:seen depth:0];
        NSString *shortName = [[name stringByReplacingOccurrencesOfString:@"SectionList" withString:@""]
                               stringByReplacingOccurrencesOfString:@"notificationSections" withString:@"other"];
        if (!list) [words addObject:[shortName stringByAppendingString:@" -"]];
        else [words addObject:[NSString stringWithFormat:@"%@ %lu", shortName, (unsigned long)(out.count - before)]];
    }
    NSString *scope = self.testScope;
    if (scope.length) {
        NSUInteger all = out.count;
        [out filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id r, __unused NSDictionary *b) { return [ClearAllBundleOf(r) isEqualToString:scope]; }]];
        [words addObject:[NSString stringWithFormat:@"(test scope %@: %lu of %lu)", scope, (unsigned long)out.count, (unsigned long)all]];
    }
    if (lists) *lists = [words componentsJoinedByString:@" · "];
    return out;
}

static NSUInteger ClearAllAppCount(NSArray *requests) {
    NSMutableSet *apps = [NSMutableSet set];
    for (id r in requests) [apps addObject:ClearAllBundleOf(r)];
    return apps.count;
}

#pragma mark - badges

// An app's badge (the number or dot on its icon) is SpringBoard's own: -[SBApplication setBadgeValue:] shows it and
// keeps it (FrontBoard's application data store, key SBApplicationBadgeKey), and it is where an app's own
// "badge = 0" ends up too. Clearing notifications leaves badges alone, so they are cleared here as well.
static BOOL ClearAllBadgeShows(id value) {
    if (!value) return NO;
    if ([value isKindOfClass:NSNumber.class]) return [value integerValue] != 0;
    if ([value isKindOfClass:NSString.class]) return [value length] > 0 && ![value isEqualToString:@"0"];
    return YES;
}

- (NSArray *)badgedApplications {
    id all = ClearAllMsg(ClearAllShared(@"SBApplicationController"), @"allApplications");
    if ([all isKindOfClass:NSSet.class]) all = [all allObjects];
    NSMutableArray *out = [NSMutableArray array];
    if (![all isKindOfClass:NSArray.class]) return out;
    NSString *scope = self.testScope;
    for (id app in (NSArray *)all) {
        if (scope.length && ![ClearAllStr(app, @"bundleIdentifier") isEqualToString:scope]) continue;
        if (ClearAllBadgeShows(ClearAllMsg(app, @"badgeValue"))) [out addObject:app];
    }
    return out;
}

- (NSUInteger)_clearBadges:(NSArray *)apps {
    NSUInteger n = 0;
    for (id app in apps) {
        if (!ClearAllSendObj(app, @"setBadgeValue:", nil)) continue;
        if (ClearAllBadgeShows(ClearAllMsg(app, @"badgeValue"))) ClearAllSendObj(app, @"setBadgeValue:", @0);
        if (!ClearAllBadgeShows(ClearAllMsg(app, @"badgeValue"))) n++;
    }
    return n;
}

#pragma mark - clearing

// Returns how many were handed over (cleared for good + withdrawn).
- (NSUInteger)_clearRequests:(NSArray *)requests note:(NSMutableArray<NSString *> *)note {
    id dispatcher = self.dispatcher;
    if (!dispatcher) { [note addObject:@"no dispatcher"]; return 0; }
    SEL clear = NSSelectorFromString(@"destination:requestsClearingNotificationRequests:");
    BOOL canClear = ClearAllShape(dispatcher, clear, "v", 2);
    NSMutableDictionary<NSString *, NSMutableSet *> *bySection = [NSMutableDictionary dictionary];
    NSUInteger withdrawn = 0, handed = 0;
    for (id r in requests) {
        if (canClear && ClearAllMsg(r, @"bulletin")) {
            NSString *sec = ClearAllBundleOf(r);
            if (!bySection[sec]) bySection[sec] = [NSMutableSet set];
            [bySection[sec] addObject:r];
        } else if (ClearAllSendObj(dispatcher, @"withdrawNotificationWithRequest:", r)) {
            withdrawn++;
        }
    }
    for (NSString *sec in bySection) {
        @try {
            ((void (*)(id, SEL, id, id))objc_msgSend)(dispatcher, clear, nil, [bySection[sec] copy]);
            handed += bySection[sec].count;
        } @catch (NSException *e) {
            ClearAllLog(@"clearing one app's notifications threw %@", e.reason);
        }
    }
    if (!canClear) [note addObject:@"the dispatcher has no clear call: withdrawn only"];
    [note addObject:[NSString stringWithFormat:@"%lu cleared for good in %lu call(s), %lu withdrawn", (unsigned long)handed,
                     (unsigned long)bySection.count, (unsigned long)withdrawn]];
    return handed + withdrawn;
}

- (void)clearFrom:(NSString *)where done:(void (^)(NSUInteger, NSUInteger))done {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self clearFrom:where done:done]; }); return; }
    if (_busy) {
        ClearAllLog(@"clear (%@): one is already running", where);
        if (done) { if (!_waiting) _waiting = [NSMutableArray array]; [_waiting addObject:[done copy]]; }
        return;
    }
    _busy = YES;
    CFAbsoluteTime began = CFAbsoluteTimeGetCurrent();
    NSString *lists = nil;
    NSArray *requests = [self currentRequests:&lists];
    NSUInteger before = requests.count, apps = ClearAllAppCount(requests);
    NSMutableArray<NSString *> *note = [NSMutableArray array];
    BOOL found = ![lists hasPrefix:@"no list"];
    if (requests.count) [self _clearRequests:requests note:note];
    NSArray *badged = [self badgedApplications];
    NSUInteger badgesBefore = badged.count;
    if (badged.count) [self _clearBadges:badged];

    void (^finish)(NSUInteger, NSString *) = ^(NSUInteger left, NSString *second) {
        NSUInteger cleared = before > left ? before - left : 0;
        NSUInteger badgesLeft = [self badgedApplications].count;
        NSUInteger badgesGone = badgesBefore > badgesLeft ? badgesBefore - badgesLeft : 0;
        ClearAllLog(@"clear (%@): %lu of %lu from %lu app(s) in %.2f s · %@ · %@%@ · %lu left · badges %lu of %lu cleared", where, (unsigned long)cleared,
                    (unsigned long)before, (unsigned long)apps, CFAbsoluteTimeGetCurrent() - began, lists ?: @"?",
                    note.count ? [note componentsJoinedByString:@", "] : @"nothing to do", second ?: @"", (unsigned long)left,
                    (unsigned long)badgesGone, (unsigned long)badgesBefore);
        NSString *what = cleared == 1 ? @"1 notification" : [NSString stringWithFormat:@"%lu notifications", (unsigned long)cleared];
        NSString *dots = badgesGone == 1 ? @"1 badge" : [NSString stringWithFormat:@"%lu badges", (unsigned long)badgesGone];
        if (!found) {
            ClearAllToast(@"Clear All", badgesGone ? [NSString stringWithFormat:@"%@ cleared; couldn't reach the notification list", dots]
                                                   : @"Couldn't reach the notification list");
            ClearAllHaptic(badgesGone > 0);
        } else if (cleared > 0 && badgesGone > 0) {
            ClearAllToast(@"All clear", [NSString stringWithFormat:@"%@ and %@ cleared", what, dots]);
            ClearAllHaptic(YES);
        } else if (cleared > 0) {
            NSString *from = apps <= 1 ? @"" : [NSString stringWithFormat:@" from %lu apps", (unsigned long)apps];
            ClearAllToast(@"All clear", [NSString stringWithFormat:@"%@ cleared%@", what, from]);
            ClearAllHaptic(YES);
        } else if (badgesGone > 0) {
            ClearAllToast(@"All clear", [NSString stringWithFormat:@"%@ cleared", dots]);
            ClearAllHaptic(YES);
        } else {
            ClearAllToast(@"All clear", left ? @"These notifications can't be cleared" : @"No notifications or badges to clear");
            ClearAllHaptic(NO);
        }
        ClearAllLogFlush();
        self->_busy = NO;
        NSArray *waiting = self->_waiting;
        self->_waiting = nil;
        if (done) done(cleared, left);
        for (void (^w)(NSUInteger, NSUInteger) in waiting) w(cleared, left);
    };

    if (!found || before == 0) { finish(0, nil); return; }
    ClearAllAfter(0.6, ^{
        NSArray *left = [self currentRequests:NULL];
        if (left.count == 0) { finish(0, nil); return; }
        // what is still there gets one more pass (a list may have handed out more while the first ran)
        NSMutableArray<NSString *> *again = [NSMutableArray array];
        [self _clearRequests:left note:again];
        ClearAllAfter(0.6, ^{
            NSArray *still = [self currentRequests:NULL];
            NSString *second = [NSString stringWithFormat:@" · second pass for %lu: %@", (unsigned long)left.count, [again componentsJoinedByString:@", "]];
            if (still.count) {
                NSMutableDictionary<NSString *, NSNumber *> *by = [NSMutableDictionary dictionary];
                for (id r in still) { NSString *b = ClearAllBundleOf(r); by[b] = @(by[b].integerValue + 1); }
                second = [second stringByAppendingFormat:@" · still there: %lu request(s) of %lu app(s), bulletins %lu", (unsigned long)still.count,
                          (unsigned long)by.count, (unsigned long)[[still filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id r, __unused NSDictionary *b) {
                              return ClearAllMsg(r, @"bulletin") != nil; }]] count]];
            }
            finish(still.count, second);
        });
    });
}

#pragma mark - tests

- (NSString *)debugState:(BOOL)withApps {
    NSString *lists = nil;
    NSArray *requests = [self currentRequests:&lists];
    NSUInteger bulletins = 0;
    NSMutableDictionary<NSString *, NSNumber *> *by = [NSMutableDictionary dictionary];
    for (id r in requests) {
        if (ClearAllMsg(r, @"bulletin")) bulletins++;
        NSString *b = ClearAllBundleOf(r);
        by[b] = @(by[b].integerValue + 1);
    }
    NSMutableString *s = [NSMutableString stringWithFormat:@"%lu notification(s) of %lu app(s), %lu with a bulletin · %@ · dispatcher %@",
                          (unsigned long)requests.count, (unsigned long)by.count, (unsigned long)bulletins, lists ?: @"?",
                          NSStringFromClass([self.dispatcher class]) ?: @"none"];
    if (withApps) {
        for (NSString *b in [by.allKeys sortedArrayUsingSelector:@selector(compare:)]) [s appendFormat:@" · %@ %@", b, by[b]];
    }
    [s appendFormat:@" · %@", [self debugBadges:withApps]];
    return s;
}

- (NSString *)debugBadges:(BOOL)withApps {
    NSArray *apps = [self badgedApplications];
    NSMutableString *s = [NSMutableString stringWithFormat:@"badges: %lu app(s) with a badge", (unsigned long)apps.count];
    if (withApps) for (id app in apps) [s appendFormat:@" · %@=%@", ClearAllStr(app, @"bundleIdentifier"), ClearAllMsg(app, @"badgeValue")];
    return s;
}

@end
