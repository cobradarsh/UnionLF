/*  ClearAllDebug.m — test commands, so Clear All can be driven and looked at without touching the screen.

    On only when the file <log dir>/clearall_test exists when SpringBoard starts. Then the command
    file <log dir>/clearall_cmd.txt is watched: SpringBoard deletes it and runs its lines in order.

        state [apps]                    how many notifications there are, in which lists (apps: by bundle id)
        notify <bundle id> <title> | <text>
                                        a test notification for that app, made inside SpringBoard (no bulletin)
        burst <bundle id> <n>           n of them at once
        scope <bundle id> | scope off   while set, clearing touches only that app's notifications and badge
        badges [apps]                   how many apps show a badge (apps: which, with the value)
        badge <bundle id> <n> | none    set an app's badge (a test badge on Clear All's own icon)
        clear                           clear, as a tap on the icon does (without the icon)
        icon                            is the Clear All icon there, where, which class
        tap                             tap the Clear All icon through SpringBoard's own tap handling
        page icon | page next | page <n>  scroll the Home Screen to the Clear All icon / the next page / page n
        launch                          start the Clear All app the way Spotlight would
        home                            go to the Home Screen
        cover on|off                    pull down / put away the notification list
        lockscreen                      lock (simulator)
        toast <title> | <text>          show the pill
        allow <bundle id>               (simulator) let that app notify, with banners
        classes <part of a name> | methods <Class> ... | impl <selector> [part of class name]
        shot [name]                     screenshot -> <log dir>/clearall_<name>.jpg
        wait <seconds> | mark <word>

    Notification text never goes into the log.                                                   */

#import "ClearAll.h"
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>

static NSString *ClearAllCmdPath(void) { return [ClearAllLogDir() stringByAppendingPathComponent:@"clearall_cmd.txt"]; }

static void ClearAllLogLong(NSString *title, NSArray<NSString *> *words) {
    ClearAllLog(@"%@: %lu", title, (unsigned long)words.count);
    NSMutableString *line = [NSMutableString string];
    for (NSString *w in words) {
        if (line.length + w.length > 900) { ClearAllLog(@"    %@", line); [line setString:@""]; }
        [line appendFormat:@"%@  ", w];
    }
    if (line.length) ClearAllLog(@"    %@", line);
}

static void ClearAllDumpClasses(NSString *part) {
    unsigned int n = 0;
    Class *all = objc_copyClassList(&n);
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (unsigned int i = 0; i < n; i++) {
        NSString *name = @(class_getName(all[i]));
        if ([name rangeOfString:part options:NSCaseInsensitiveSearch].location != NSNotFound) [hits addObject:name];
    }
    free(all);
    [hits sortUsingSelector:@selector(compare:)];
    ClearAllLogLong([NSString stringWithFormat:@"classes with \"%@\"", part], hits);
}

static void ClearAllDumpMethods(NSString *className) {
    Class cls = NSClassFromString(className);
    if (!cls) { ClearAllLog(@"methods: no class %@", className); return; }
    for (int meta = 0; meta < 2; meta++) {
        unsigned int n = 0;
        Method *list = class_copyMethodList(meta ? object_getClass(cls) : cls, &n);
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (unsigned int i = 0; i < n; i++) {
            [names addObject:[NSString stringWithFormat:@"%@[%s]", NSStringFromSelector(method_getName(list[i])), method_getTypeEncoding(list[i]) ?: "?"]];
        }
        free(list);
        [names sortUsingSelector:@selector(compare:)];
        ClearAllLogLong([NSString stringWithFormat:@"%@ %@ (super %@)", meta ? @"+" : @"-", className, NSStringFromClass(class_getSuperclass(cls))], names);
    }
}

static void ClearAllDumpImplementers(NSString *selName, NSString *part) {
    SEL sel = NSSelectorFromString(selName);
    unsigned int n = 0;
    Class *all = objc_copyClassList(&n);
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (unsigned int i = 0; i < n; i++) {
        NSString *name = @(class_getName(all[i]));
        if ([name rangeOfString:part options:NSCaseInsensitiveSearch].location != NSNotFound) [names addObject:name];
    }
    free(all);
    NSMutableArray<NSString *> *hits = [NSMutableArray array];
    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (!cls) continue;
        unsigned int m = 0;
        Method *list = class_copyMethodList(cls, &m);
        for (unsigned int j = 0; j < m; j++) if (method_getName(list[j]) == sel) { [hits addObject:name]; break; }
        free(list);
    }
    [hits sortUsingSelector:@selector(compare:)];
    ClearAllLogLong([NSString stringWithFormat:@"classes named *%@* implementing %@ (of %lu)", part, selName, (unsigned long)names.count], hits);
}

static void ClearAllShot(NSString *name) {
    UIImage *(*grab)(void) = (UIImage *(*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    if (!grab) { ClearAllLog(@"shot: no screen grab on this iOS"); return; }
    UIImage *raw = grab();
    if (!raw) { ClearAllLog(@"shot: no screen image"); return; }
    CGSize sz = raw.size;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.scale = 1400.0 / MAX(1, MAX(sz.width, sz.height));
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt]
                    imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) { [raw drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
    NSData *jpg = UIImageJPEGRepresentation(img, 0.7);
    NSString *file = [NSString stringWithFormat:@"clearall_%@.jpg", name.length ? name : @"shot"];
    BOOL ok = [jpg writeToFile:[ClearAllLogDir() stringByAppendingPathComponent:file] atomically:YES];
    ClearAllLog(@"shot -> %@ (%lu bytes)%@", file, (unsigned long)jpg.length, ok ? @"" : @" WRITE FAILED");
}

#pragma mark - test notifications

static NSUInteger gTestCount;

// Made with the constructor UserNotificationsKit keeps for its own tests and posted through the
// dispatcher as an app's notification is. It has no bulletin behind it.
static BOOL ClearAllPostTest(NSString *bid, NSString *title, NSString *message, BOOL say) {
    Class cls = NSClassFromString(@"NCNotificationRequest");
    SEL make = NSSelectorFromString(@"notificationRequestWithSectionId:notificationId:threadId:title:message:timestamp:destinations:");
    id dispatcher = [ClearAllEngine shared].dispatcher;
    if (!cls || ![cls respondsToSelector:make] || !dispatcher) {
        ClearAllLog(@"notify: cannot (class %d, constructor %d, dispatcher %d)", cls != Nil, (int)[cls respondsToSelector:make], dispatcher != nil);
        return NO;
    }
    NSString *nid = [NSString stringWithFormat:@"clearall-test-%lu-%.0f", (unsigned long)++gTestCount, [[NSDate date] timeIntervalSince1970]];
    NSSet *dest = [NSSet setWithObjects:@"BulletinDestinationBanner", @"BulletinDestinationCoverSheet", @"BulletinDestinationNotificationCenter",
                   @"BulletinDestinationLockScreen", nil];
    id request = ((id (*)(id, SEL, id, id, id, id, id, id, id))objc_msgSend)(cls, make, bid, nid, @"clearall-test", title, message, [NSDate date], dest);
    if (!request) { ClearAllLog(@"notify: no request was made"); return NO; }
    if (say) ClearAllLog(@"notify: %@ %@", bid, nid);
    ClearAllSendObj(dispatcher, @"postNotificationWithRequest:", request);
    return YES;
}

#if TARGET_OS_SIMULATOR
// BulletinBoard's settings gateway (private), as far as the simulator test uses it
@protocol ClearAllBBGateway <NSObject>
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (void)getSectionInfoForSectionID:(NSString *)sectionID withCompletion:(void (^)(id info))completion;
- (void)setSectionInfo:(id)info forSectionID:(NSString *)sectionID;
@end

static void ClearAllAllowNotifications(NSString *bid) {
    static id<ClearAllBBGateway> gateway;
    Class cls = NSClassFromString(@"BBSettingsGateway");
    if (!cls || ![cls instancesRespondToSelector:@selector(initWithQueue:)] ||
        ![cls instancesRespondToSelector:@selector(getSectionInfoForSectionID:withCompletion:)] ||
        ![cls instancesRespondToSelector:@selector(setSectionInfo:forSectionID:)]) {
        ClearAllLog(@"allow %@: this iOS has no settings gateway of the known shape", bid);
        return;
    }
    if (!gateway) gateway = [(id<ClearAllBBGateway>)[cls alloc] initWithQueue:dispatch_get_main_queue()];
    [gateway getSectionInfoForSectionID:bid withCompletion:^(id info) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!info) { ClearAllLog(@"allow %@: no section yet (the app has not asked for permission)", bid); return; }
            long long before = ClearAllIntMsg(info, @"authorizationStatus", -1);
            ClearAllSendInt(info, @"setAuthorizationStatus:", 2);
            ClearAllSendBool(info, @"setAllowsNotifications:", YES);
            ClearAllSendInt(info, @"setAlertType:", 1);
            ClearAllSendInt(info, @"setLockScreenSetting:", 2);
            ClearAllSendInt(info, @"setNotificationCenterSetting:", 2);
            ClearAllSendBool(info, @"setShowsInLockScreen:", YES);
            ClearAllSendBool(info, @"setShowsInNotificationCenter:", YES);
            @try { [gateway setSectionInfo:info forSectionID:bid]; }
            @catch (NSException *e) { ClearAllLog(@"allow %@ threw %@", bid, e.reason); return; }
            ClearAllLog(@"allow %@: authorization %lld -> %lld", bid, before, ClearAllIntMsg(info, @"authorizationStatus", -1));
        });
    }];
}
#endif

static void ClearAllDescribeIcon(void) {
    UIView *v = ClearAllFindIconView();
    if (!v) { ClearAllLog(@"icon: no Clear All icon view in SpringBoard's windows"); return; }
    CGRect f = [v convertRect:v.bounds toView:nil];
    id icon = ClearAllMsg(v, @"icon");
    NSMutableArray<NSString *> *chain = [NSMutableArray array];
    for (UIView *p = v.superview; p && chain.count < 4; p = p.superview) [chain addObject:NSStringFromClass([p class])];
    ClearAllLog(@"icon: %@ (%@) at %.0f,%.0f %.0fx%.0f in window %@ (hidden %d) · location %@ · inside %@", NSStringFromClass([v class]),
                NSStringFromClass([icon class]), f.origin.x, f.origin.y, f.size.width, f.size.height, NSStringFromClass([v.window class]), (int)v.window.hidden,
                ClearAllStr(v, @"location") ?: @"?", [chain componentsJoinedByString:@" < "]);
}

#pragma mark - the runner

static double ClearAllRunLine(NSString *raw) {
    NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (line.length == 0 || [line hasPrefix:@"#"]) return 0;
    NSArray<NSString *> *words = [line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    words = [words filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    NSString *cmd = words.firstObject.lowercaseString;
    NSString *a1 = words.count > 1 ? words[1] : nil;
    NSArray<NSString *> *rest = words.count > 1 ? [words subarrayWithRange:NSMakeRange(1, words.count - 1)] : @[];
    ClearAllEngine *engine = [ClearAllEngine shared];
    id app = UIApplication.sharedApplication;
    double delay = 0.25;
    @try {
        if ([cmd isEqualToString:@"wait"]) {
            delay = MAX(0, MIN(600, a1.doubleValue));
        } else if ([cmd isEqualToString:@"mark"]) {
            ClearAllLog(@"mark: %@", a1 ?: @"");
        } else if ([cmd isEqualToString:@"state"]) {
            ClearAllLog(@"state: %@", [engine debugState:[a1 isEqualToString:@"apps"]]);
        } else if ([cmd isEqualToString:@"notify"] && a1) {
            NSString *text = words.count > 2 ? [[words subarrayWithRange:NSMakeRange(2, words.count - 2)] componentsJoinedByString:@" "] : @"Test";
            NSArray<NSString *> *parts = [text componentsSeparatedByString:@"|"];
            NSString *title = [parts[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSString *message = parts.count > 1 ? [parts[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"A test notification from Clear All.";
            ClearAllPostTest(a1, title, message, YES);
        } else if ([cmd isEqualToString:@"burst"] && words.count >= 3) {
            NSInteger n = MAX(1, MIN(500, words[2].integerValue)), made = 0;
            for (NSInteger i = 0; i < n; i++) if (ClearAllPostTest(a1, [NSString stringWithFormat:@"Test %ld of %ld", (long)i + 1, (long)n], @"Clear All test.", NO)) made++;
            ClearAllLog(@"burst: %ld test notification(s) for %@", (long)made, a1);
        } else if ([cmd isEqualToString:@"badges"]) {
            ClearAllLog(@"%@", [engine debugBadges:[a1 isEqualToString:@"apps"]]);
        } else if ([cmd isEqualToString:@"badge"] && words.count >= 3) {
            id app = ClearAllMsgObj(ClearAllShared(@"SBApplicationController"), @"applicationWithBundleIdentifier:", a1);
            id value = [words[2] isEqualToString:@"none"] ? nil : @(words[2].integerValue);
            BOOL ok = ClearAllSendObj(app, @"setBadgeValue:", value);
            ClearAllLog(@"badge %@: %@ (now %@)", a1, ok ? @"set" : @"cannot", ClearAllMsg(app, @"badgeValue"));
        } else if ([cmd isEqualToString:@"scope"]) {
            engine.testScope = (!a1 || [a1 isEqualToString:@"off"]) ? nil : a1;
            ClearAllLog(@"scope: %@", engine.testScope ?: @"off (everything)");
        } else if ([cmd isEqualToString:@"clear"]) {
            [engine clearFrom:@"test" done:nil];
            delay = 1.6;
        } else if ([cmd isEqualToString:@"icon"]) {
            ClearAllDescribeIcon();
        } else if ([cmd isEqualToString:@"tap"]) {
            UIView *v = ClearAllFindIconView();
            id mgr = ClearAllIconManager();
            if (!v) ClearAllLog(@"tap: no Clear All icon to tap");
            else if (ClearAllShape(mgr, NSSelectorFromString(@"iconTapped:"), "v", 1)) {
                ClearAllLog(@"tap: -[%@ iconTapped:]", NSStringFromClass([mgr class]));
                ClearAllSendObj(mgr, @"iconTapped:", v);
            } else ClearAllLog(@"tap: the icon manager (%@) has no iconTapped:", NSStringFromClass([mgr class]));
            delay = 1.8;
        } else if ([cmd isEqualToString:@"launch"]) {
            SEL s = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
            if (ClearAllShape(app, s, "Bc", 2)) {
                BOOL ok = ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(app, s, CLEARALL_APP_ID, NO);
                ClearAllLog(@"launch: %@", ok ? @"asked" : @"refused");
            } else ClearAllLog(@"launch: not on this iOS");
            delay = 3.0;
        } else if ([cmd isEqualToString:@"page"] && a1) {
            id mgr = ClearAllIconManager();
            id rfc = ClearAllMsg(mgr, @"rootFolderController");
            long long now = ClearAllIntMsg(rfc, @"currentPageIndex", -1);
            if ([a1 isEqualToString:@"icon"]) {
                id icon = ClearAllOurIcon();
                SEL s = NSSelectorFromString(@"scrollToIconListContainingIcon:animate:");
                if (icon && ClearAllShape(mgr, s, "v", 2)) {
                    ((void (*)(id, SEL, id, BOOL))objc_msgSend)(mgr, s, icon, NO);
                    ClearAllLog(@"page icon: %@ scrolled (page %lld -> %lld)", NSStringFromClass([icon class]), now, ClearAllIntMsg(rfc, @"currentPageIndex", -1));
                } else ClearAllLog(@"page icon: cannot (icon %@, scroll call %d)", NSStringFromClass([icon class]), (int)ClearAllShape(mgr, s, "v", 2));
            } else {
                long long want = [a1 isEqualToString:@"next"] ? now + 1 : a1.longLongValue;
                SEL s = NSSelectorFromString(@"setCurrentPageIndex:animated:");
                if (ClearAllShape(rfc, s, "Bcv", 2) && ClearAllArgIs(rfc, s, 2, "qQiIlL")) {
                    ((BOOL (*)(id, SEL, long long, BOOL))objc_msgSend)(rfc, s, want, NO);
                    ClearAllLog(@"page: %lld -> asked %lld, now %lld", now, want, ClearAllIntMsg(rfc, @"currentPageIndex", -1));
                } else ClearAllLog(@"page: cannot (controller %@)", NSStringFromClass([rfc class]));
            }
            delay = 1.2;
        } else if ([cmd isEqualToString:@"home"]) {
            SEL s = NSSelectorFromString(@"_simulateHomeButtonPressWithCompletion:");
            if (ClearAllShape(app, s, "v", 1)) ((void (*)(id, SEL, id))objc_msgSend)(app, s, nil);
            else ClearAllSend(app, @"_simulateHomeButtonPress");
            delay = 1.5;
        } else if ([cmd isEqualToString:@"cover"] && a1) {
            id mgr = ClearAllShared(@"SBCoverSheetPresentationManager");
            SEL set = NSSelectorFromString(@"setCoverSheetPresented:animated:withCompletion:");
            if (ClearAllShape(mgr, set, "v", 3)) ((void (*)(id, SEL, BOOL, BOOL, id))objc_msgSend)(mgr, set, [a1 isEqualToString:@"on"], YES, nil);
            else ClearAllLog(@"cover: not on this iOS");
            delay = 1.5;
        } else if ([cmd isEqualToString:@"lockscreen"]) {
            id mgr = ClearAllShared(@"SBLockScreenManager");
            SEL lock = NSSelectorFromString(@"lockUIFromSource:withOptions:");
            if (ClearAllShape(mgr, lock, "v", 2)) ((void (*)(id, SEL, int, id))objc_msgSend)(mgr, lock, 1, nil);
            else ClearAllLog(@"lockscreen: not on this iOS");
            delay = 2.0;
        } else if ([cmd isEqualToString:@"toast"]) {
            NSArray<NSString *> *parts = [[rest componentsJoinedByString:@" "] componentsSeparatedByString:@"|"];
            ClearAllToast([parts[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet],
                          parts.count > 1 ? [parts[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"Test");
#if TARGET_OS_SIMULATOR
        } else if ([cmd isEqualToString:@"allow"] && a1) {
            ClearAllAllowNotifications(a1);
#endif
        } else if ([cmd isEqualToString:@"classes"] && a1) {
            ClearAllDumpClasses(a1);
        } else if ([cmd isEqualToString:@"methods"] && a1) {
            for (NSString *name in rest) ClearAllDumpMethods(name);
        } else if ([cmd isEqualToString:@"impl"] && a1) {
            ClearAllDumpImplementers(a1, words.count > 2 ? words[2] : @"NCNotification");
        } else if ([cmd isEqualToString:@"shot"]) {
            ClearAllShot(a1);
        } else {
            ClearAllLog(@"cmd: unknown '%@'", cmd);
        }
    } @catch (NSException *e) {
        ClearAllLog(@"cmd '%@' threw %@", cmd, e.reason);
    }
    ClearAllLogFlush();
    return delay;
}

static NSMutableArray<NSString *> *gQueue;
static BOOL gRunning;

static void ClearAllRunNext(void) {
    if (gQueue.count == 0) { gRunning = NO; return; }
    gRunning = YES;
    NSString *line = gQueue.firstObject;
    [gQueue removeObjectAtIndex:0];
    double delay = ClearAllRunLine(line);
    ClearAllAfter(delay, ^{ ClearAllRunNext(); });
}

static void ClearAllCheckCommands(void) {
    NSString *path = ClearAllCmdPath();
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) return;
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    [fm removeItemAtPath:path error:nil];
    if (text.length == 0) return;
    if (!gQueue) gQueue = [NSMutableArray array];
    [gQueue addObjectsFromArray:[text componentsSeparatedByString:@"\n"]];
    if (!gRunning) ClearAllRunNext();
}

void ClearAllDebugStart(void) {
    static dispatch_source_t source;
    if (source || !ClearAllTestMode()) return;
    int fd = open(ClearAllLogDir().fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) { ClearAllLog(@"tests: can't watch %@", ClearAllLogDir()); return; }
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE, dispatch_get_main_queue());
    if (!source) { close(fd); return; }
    dispatch_source_set_event_handler(source, ^{ ClearAllCheckCommands(); });
    dispatch_source_set_cancel_handler(source, ^{ close(fd); });
    dispatch_resume(source);
    ClearAllLog(@"tests: watching %@ for clearall_cmd.txt", ClearAllLogDir());
    ClearAllCheckCommands();
}
