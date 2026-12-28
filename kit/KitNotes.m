/*  KitNotes.m — every notification on its way to a banner, the Lock Screen or Notification Centre passes
    -[NCNotificationDispatcher postNotificationWithRequest:]. The original runs first; only then is a copy of the
    text handed on, so nothing here can hold up or change a notification.

    After a respring iOS hands out everything that is still in Notification Centre again. So what is dated before this
    start counts only when it is less than two minutes old and comes after the first five seconds. A late message or mail
    is dated earlier than it arrives and is new all the same. What was seen before is left out.                        */

#import "Kit.h"
#import <UIKit/UIKit.h>
#import <unistd.h>

@implementation KIT_CLASS(Note)
@end

#pragma mark - starting

static BOOL gBegun;

static void KitBegin(dispatch_block_t begin) {
    if (gBegun) return;
    gBegun = YES;
    KitLog(@"%@ %@ (pid %d)", KIT_NSNAME, KIT_NSVERSION, getpid());
    @try { begin(); } @catch (NSException *e) { KitLog(@"start threw %@", e.reason); }
    KitAfter(25, ^{ KitBootGood(); });
}

static double KitLateStart(void) {
#if TARGET_OS_SIMULATOR
    const char *test = getenv("SAPTA_LATE");
    if (test) return atof(test);
#endif
    return 120;
}

void KitStart(dispatch_block_t begin) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    KitBoot how = KitBootStart();
    if (how != KitBootNow) {
        KitLog(@"standing by: SpringBoard stopped right after the last starts. A changed setting starts it again%@", how == KitBootLate ? @", and so do two good minutes" : @"");
        KitStatus(@"state", @"Standing by");
        KitListen(KIT_NOTE("prefs"), ^{
            if (gBegun) return;
            KitBootGood();
            KitPrefsReload();
            KitBegin(begin);
        });
        if (how == KitBootLate) KitAfter(KitLateStart(), ^{
            if (gBegun) return;
            KitLog(@"SpringBoard stays up: starting");
            KitBootTry();
            KitBegin(begin);
        });
        return;
    }
    // SpringBoard says this once the Home Screen is there; 20 s is for the case that it was said already
    KitListen("com.apple.springboard.finishedstartup", ^{ KitAfter(1.5, ^{ KitBegin(begin); }); });
    KitAfter(20, ^{ KitBegin(begin); });
}

BOOL KitLocked(void) { return KitBoolMsg(KitMsg(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance"), @"isUILocked", NO); }

void KitWhenUnlocked(dispatch_block_t block) {
    static BOOL was;
    was = KitLocked();
    KitListen("com.apple.springboard.lockstate", ^{
        KitAfter(0.5, ^{
            BOOL now = KitLocked();
            if (was && !now) block();
            was = now;
        });
    });
}

#pragma mark - notifications

static void (^gEach)(KIT_CLASS(Note) *);
static NSMutableDictionary<NSString *, NSNumber *> *gSeen;     // main queue: app, identifier and text -> its date
static double gStarted;

static NSString *KitClip(NSString *s, NSUInteger most) {
    if (s.length <= most) return s ?: @"";
    return [s substringToIndex:[s rangeOfComposedCharacterSequenceAtIndex:most].location];
}

static void KitNoteTake(KIT_CLASS(Note) *note) {
    if (!gSeen) gSeen = [NSMutableDictionary dictionary];
    if (KitNoteSeen(gSeen, [NSString stringWithFormat:@"%@|%@|%lu", note.app, note.ident, (unsigned long)[note.body hash]], note.when)) return;
    if (gEach) @try { gEach(note); } @catch (NSException *e) { KitLog(@"notification handling threw %@", e.reason); }
}

static KIT_CLASS(Note) *KitNoteFrom(id request) {
    KIT_CLASS(Note) *n = [KIT_CLASS(Note) new];
    n.app = KitStr(request, @"sectionIdentifier") ?: @"";
    if (n.app.length == 0) return nil;
    n.ident = KitStr(request, @"notificationIdentifier") ?: @"";
    id date = KitMsg(request, @"timestamp"), content = KitMsg(request, @"content");
    n.when = [date isKindOfClass:NSDate.class] ? [(NSDate *)date timeIntervalSince1970] : KitNow();
    n.title = KitClip(KitStr(content, @"title"), 200);
    n.subtitle = KitClip(KitStr(content, @"subtitle"), 200);
    NSString *body = KitStr(content, @"message");
    n.body = KitClip(body.length ? body : KitStr(content, @"attributedMessage"), 1500);
    return n.title.length || n.subtitle.length || n.body.length ? n : nil;
}

// The test of Smriti: all that iOS hands out again counts as new, as if the phone had been too busy to do it at once.
static BOOL KitTakeOld(void) {
#if TARGET_OS_SIMULATOR
    return getenv("SAPTA_AGAIN") != NULL;
#else
    return NO;
#endif
}

static void (*orig_post)(id, SEL, id);
static void hook_post(id self, SEL _cmd, id request) {
    orig_post(self, _cmd, request);
    if (!request) return;
    @try {
        id date = KitMsg(request, @"timestamp");               // hundreds of old ones come after a respring: not even read
        double when = [date isKindOfClass:NSDate.class] ? [(NSDate *)date timeIntervalSince1970] : KitNow();
        if (when < gStarted && KitTakeOld()) KitLog(@"handed out again");
        else if (!KitNoteIsNew(when, gStarted, KitNow())) return;
        KIT_CLASS(Note) *note = KitNoteFrom(request);
        if (note) dispatch_async(dispatch_get_main_queue(), ^{ KitNoteTake(note); });
    } @catch (NSException *e) {
        KitLog(@"notification hook threw %@", e.reason);
    }
}

BOOL KitNotesStart(void (^each)(KIT_CLASS(Note) *)) {
    gEach = [each copy];
    gStarted = KitNow();
    static BOOL hooked;
    if (!hooked) hooked = KitHook(@"NCNotificationDispatcher", @"postNotificationWithRequest:", (IMP)hook_post, (IMP *)&orig_post);
    return hooked;
}

void KitNotesTest(KIT_CLASS(Note) *note) { KitNoteTake(note); }

NSString *KitAppName(NSString *bundleID) {
    static NSCache<NSString *, NSString *> *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ names = [NSCache new]; names.countLimit = 200; });
    NSString *name = [names objectForKey:bundleID];
    if (name) return name;
    @try { name = KitStr(KitMsgObj(NSClassFromString(@"LSApplicationProxy"), @"applicationProxyForIdentifier:", bundleID), @"localizedName"); }
    @catch (__unused id e) {}
    if (name.length == 0) name = bundleID;
    [names setObject:name forKey:bundleID];
    return name;
}
