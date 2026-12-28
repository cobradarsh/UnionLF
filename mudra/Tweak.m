/*  Tweak.m — Mudra: one-time codes out of any app's notification, and Smriti, the notification history.

    Loaded into SpringBoard only. It reads a notification after iOS has handled it (kit/KitNotes.m) and changes none.
    Apps that SporeX hides are left out of everything. Codes and texts never go into the log.                         */

#import "Mudra.h"
#import <UIKit/UIKit.h>
#import <notify.h>
#import <unistd.h>

#define FRESH 180.0                                            // so long a code is worth showing

static NSString *gCode, *gFrom;                                // the newest code, while it is fresh
static double gAt;
static BOOL gShown;

#pragma mark - codes

static void MudraCopy(NSString *code) {
    UIPasteboard.generalPasteboard.items = @[];
    [UIPasteboard.generalPasteboard setItems:@[ @{ @"public.utf8-plain-text": code } ]
                                     options:@{ UIPasteboardOptionLocalOnly: @YES, UIPasteboardOptionExpirationDate: [NSDate dateWithTimeIntervalSinceNow:FRESH] }];
}

static void MudraShow(void) {
    if (!gCode || gShown || KitNow() - gAt > FRESH || KitLocked()) return;
    gShown = YES;
    NSString *code = gCode;
    if (KitBool(@"copy", NO)) MudraCopy(code);
    if (!KitBool(@"pill", YES)) return;
    KitPillDrop = 92;                                          // the notification's own banner is above it
    KitPill(@"key.fill", code, [NSString stringWithFormat:KitBool(@"copy", NO) ? @"%@ · copied" : @"%@ · tap to copy", gFrom], 9, ^{
        MudraCopy(code);
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        KitPill(@"checkmark", @"Copied", nil, 1.2, nil);
        KitLog(@"copied");
    });
    KitLog(@"pill shown");
}

// For Setu: the newest code in a file only this user can read, taken away by setud at once.
static void MudraTellSetu(NSString *code, NSString *from) {
    if (!KitTestDir() && access(KitPath(@"/usr/libexec/setud").fileSystemRepresentation, F_OK) != 0) return;
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:@{ @"code": code, @"from": from, @"at": @(KitNow()) } format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    NSString *file = KitDataFile(@"code.plist");
    if (!d || !KitWriteFile(file, d, 0600)) return;
    notify_post(KIT_NOTE("code"));
    KitAfter(20, ^{ unlink(file.fileSystemRepresentation); });
}

static void MudraTake(MudraNote *n) {
    if (!KitBool(@"codes", YES) || KitNow() - n.when > 600) return;     // of a mail that took an hour it is no longer good
    NSString *text = [@[ n.title, n.subtitle, n.body ] componentsJoinedByString:@"\n"];
    MudraCode *found = MudraFindCode(text);
    if (!found) return;
    NSString *from = KitAppName(n.app);
    BOOL messages = [n.app isEqualToString:@"com.apple.MobileSMS"];
    KitLog(@"a code of %lu characters from %@", (unsigned long)found.code.length, n.app);
    KitStatus(@"last", [NSString stringWithFormat:@"%@, %@", from, KitClock(KitNow())]);
    // the same code again (a mail and a message): keep what is on the screen
    BOOL same = [found.code isEqualToString:gCode ?: @""] && KitNow() - gAt < FRESH;
    gCode = found.code;
    gFrom = from;
    gAt = KitNow();
    if (!same) gShown = NO;
    if (!messages && KitBool(@"keyboard", YES) && !same) MudraGiveToIOS(found, from);      // iOS finds the ones in Messages itself
    if (!same) MudraTellSetu(found.code, from);
    MudraShow();
}

#pragma mark - Smriti

static NSMutableArray<SmritiEntry *> *gEntries;                // not saved yet, 200 at most
static BOOL gFlushArmed;
static double gRest;                                           // it could not be saved: not again before then

static dispatch_queue_t SmritiQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.adarsh.mudra.history", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    return q;
}

static void SmritiLater(void);

static void SmritiPutBack(NSArray<SmritiEntry *> *batch) {     // the disk is full, or the app is deleting everything just now
    gRest = KitNow() + 170;
    [gEntries insertObjects:batch atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, batch.count)]];
    if (gEntries.count > 200) [gEntries removeObjectsInRange:NSMakeRange(0, gEntries.count - 200)];
    SmritiLater();
}

static void SmritiFlush(dispatch_block_t done) {
    NSArray *batch = [gEntries copy];
    [gEntries removeAllObjects];
    NSInteger most = (NSInteger)KitNumber(@"most", 5000), days = (NSInteger)KitNumber(@"days", 30);
    dispatch_async(SmritiQueue(), ^{
        static SmritiStore *store;
        @autoreleasepool {
            if (batch.count) {
                if (!store) store = [[SmritiStore alloc] initForWriting:YES];
                if ([store add:batch most:MIN(20000, MAX(100, most)) days:MIN(365, MAX(1, days))]) KitStatus(@"kept", [NSString stringWithFormat:@"%ld", (long)store.count]);
                else {
                    KitLog(@"history: %lu not saved yet", (unsigned long)batch.count);
                    [store close];
                    store = nil;                               // opened anew the next time
                    dispatch_async(dispatch_get_main_queue(), ^{ SmritiPutBack(batch); });
                }
            }
        }
        if (done) dispatch_async(dispatch_get_main_queue(), done);
    });
}

static void SmritiTake(MudraNote *n) {
    if (!KitBool(@"history", YES)) return;
    SmritiEntry *e = [SmritiEntry new];
    e.when = KitNow();                                         // when it came: a mail's own date can be hours before
    e.sent = n.when;
    e.ident = n.ident;
    e.app = n.app;
    // a code stands in one of the three, sometimes the word for it in another
    MudraCode *c = MudraFindCode([@[ n.title, n.subtitle, n.body ] componentsJoinedByString:@"\n"]);
    e.title = MudraHide(n.title, c);
    e.subtitle = MudraHide(n.subtitle, c);
    e.body = MudraHide(n.body, c);
    if (!gEntries) gEntries = [NSMutableArray array];
    [gEntries addObject:e];
    if (gEntries.count > 200) [gEntries removeObjectAtIndex:0];
    if (gEntries.count >= 40 && KitNow() >= gRest) SmritiFlush(nil); else SmritiLater();
}

static void SmritiLater(void) {
    if (gFlushArmed) return;
    gFlushArmed = YES;
    KitAfter(180, ^{ gFlushArmed = NO; if (gEntries.count) SmritiFlush(nil); });
}

#pragma mark - tests

static MudraNote *MudraMadeUp(NSString *line) {                 // <bundle id> | title | text
    NSArray<NSString *> *p = [line componentsSeparatedByString:@"|"];
    NSString *(^part)(NSUInteger) = ^NSString *(NSUInteger i) { return p.count > i ? [p[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @""; };
    MudraNote *n = [MudraNote new];
    n.app = part(0); n.title = part(1); n.subtitle = @""; n.body = part(2);
    n.ident = NSUUID.UUID.UUIDString;
    n.when = KitNow();
    return n;
}

static double MudraCommand(NSArray<NSString *> *words, NSString *line) {
    NSString *what = words[0], *rest = [[line substringFromIndex:what.length] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([what isEqualToString:@"note"]) KitNotesTest(MudraMadeUp(rest));
    else if ([what isEqualToString:@"tap"]) KitLog(@"tap: %@", KitPillTap() ? @"yes" : @"nothing to tap");
    else if ([what isEqualToString:@"clipboard"]) KitLog(@"clipboard is \"%@\"", UIPasteboard.generalPasteboard.string);
    else if ([what isEqualToString:@"flush"]) { SmritiFlush(^{ KitLog(@"flushed"); }); return 1; }
    else if ([what isEqualToString:@"forget"]) {               // made-up notifications of a test out of the history again
        dispatch_async(SmritiQueue(), ^{
            SmritiStore *store = [[SmritiStore alloc] initForWriting:YES];
            KitLog(@"forgotten: %d", [store removeApp:rest]);
            [store close];
        });
        return 1;
    }
    else if ([what isEqualToString:@"locked"]) KitLog(@"locked: %d", KitLocked());
    else if ([what isEqualToString:@"prefs"]) KitPrefsReload();
    else KitLog(@"unknown command %@", what);
    return 0.3;
}

__attribute__((constructor)) static void MudraInit(void) {
    @autoreleasepool {
        KitStart(^{
            BOOL ok = KitNotesStart(^(MudraNote *n) {
                if (!KitBool(@"enabled", YES) || [KitHiddenApps() containsObject:n.app]) return;
                MudraTake(n);
                SmritiTake(n);
            });
            KitLog(@"notifications: %@", ok ? @"watching" : @"not possible");
            KitStatus(@"state", ok ? @"Running" : @"Not possible on this iOS");
            KitWhenUnlocked(^{ MudraShow(); });
            KitListen(KIT_NOTE("prefs"), ^{ KitPrefsReload(); });
            KitListen(KIT_NOTE("flush"), ^{ SmritiFlush(^{ notify_post(KIT_NOTE("flushed")); }); });      // the app was opened
            KitListen(KIT_NOTE("try"), ^{
                MudraNote *n = MudraMadeUp([NSString stringWithFormat:@"com.apple.Preferences|Mudra|%06u is your test code", arc4random_uniform(900000) + 100000]);
                MudraTake(n);
            });
            KitCommands(^double(NSArray<NSString *> *words, NSString *line) { return MudraCommand(words, line); });
        });
    }
}
