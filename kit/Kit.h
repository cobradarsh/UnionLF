/*  Kit.h — what the packages in this repository share. Each program or library compiles its own copy
    with -DKIT_NAME=Mudra (or Prana, Vaidya…), hidden from everything else in the process, so two of
    them can live in SpringBoard side by side. C functions start with Kit; the few classes carry the
    package's name (KIT_CLASS).

    Where things are (RootHide keeps the jailbreak in a folder with a random name; it is found from
    where this code was loaded from):
      settings   <jailbreak>/var/mobile/Library/Preferences/com.adarsh.<name>.plist
      data       <jailbreak>/var/mobile/Library/<Name>/          (0700; status.plist is what the Settings page shows)
      log        /var/mobile/Library/Logs/<Name>.log             (64 KB at most, never notification text or codes)
    The simulator and Mac tests put all three under $SAPTA_DIR.                                              */

#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>

#ifndef KIT_NAME
#error "compile with -DKIT_NAME=<Name>"
#endif
#ifndef KIT_ID
#error "compile with -DKIT_ID=<name in small letters>"
#endif
#ifndef KIT_VERSION
#define KIT_VERSION 0
#endif

#define KIT_STR2(x) #x
#define KIT_STR(x) KIT_STR2(x)
#define KIT_JOIN2(a, b) a##b
#define KIT_JOIN(a, b) KIT_JOIN2(a, b)
#define KIT_CLASS(x) KIT_JOIN(KIT_NAME, x)
#define KIT_CNAME KIT_STR(KIT_NAME)
#define KIT_NSNAME @KIT_STR(KIT_NAME)
#define KIT_NOTE(x) "com.adarsh." KIT_STR(KIT_ID) "/" x                  // Darwin notifications
#define KIT_DOMAIN @"com.adarsh." @KIT_STR(KIT_ID)
#define KIT_NSVERSION @KIT_STR(KIT_VERSION)

NS_ASSUME_NONNULL_BEGIN

#pragma mark - places

NSString *KitRoot(void);                         // the jailbreak's folder, "" when there is none (simulator, Mac)
NSString *KitPath(NSString *insideJailbreak);    // KitRoot() + path
NSString *_Nullable KitTestDir(void);            // $SAPTA_DIR (simulator and Mac builds only)
NSString *KitDataDir(void);                      // made if missing
NSString *KitDataFile(NSString *name);
NSString *KitLogDir(void);                       // iOS's own folder for logs, not inside the jailbreak's
NSString *KitLogFile(void);

#pragma mark - the log

void KitLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);     // kept in memory, written within two seconds
void KitLogFlush(void);

#pragma mark - settings and status

void KitPrefsReload(void);                                    // drops what was read
id _Nullable KitPref(NSString *key);
BOOL KitBool(NSString *key, BOOL fallback);
double KitNumber(NSString *key, double fallback);
void KitStatus(NSString *key, id _Nullable value);            // a line on the Settings page (written a second later, only when changed)
void KitStatusFlush(void);

#pragma mark - small things

void KitAfter(double seconds, dispatch_block_t block);        // on the main queue
void KitListen(const char *darwinName, dispatch_block_t block);  // on the main queue
double KitNow(void);                                          // seconds since 1970
NSString *KitClock(double when);                              // "14:05"
BOOL KitWriteFile(NSString *path, NSData *_Nullable data, mode_t mode);   // replaces it in one step; nil: an empty file
NSString *KitWhole(NSString *text);                           // U+FFFD for half characters: with one, Foundation makes no UTF-8 of the text at all

// For KitNotes.m, here because the Mac tests can run them: is a notification dated `when` new, in a SpringBoard that began
// at `started`? Was it handed out before (it is remembered by asking)?
BOOL KitNoteIsNew(double when, double started, double now);
BOOL KitNoteSeen(NSMutableDictionary<NSString *, NSNumber *> *seen, NSString *key, double when);

// For the services: launchd gives one that has no entry of its own 6 MB (three times that under RootHide), and iOS ends it
// beyond. root may raise its own limit, others need the entitlement com.apple.private.memorystatus.
void KitMemoryLimit(int megabytes);

// Bundle ids that the user's SporeX tweak hides: they are not named or listed anywhere.
NSSet<NSString *> *KitHiddenApps(void);

// The start-up guard. After three starts in a row that did not last 25 s the tweak stands by. Once SpringBoard has been up
// for two minutes without it, something else was the reason and it starts after all (KitBootTry). Three of these tries that
// ended early too, and it waits for a changed setting. The count is in <log folder>/<Name>.boot, where Chakra, Shani, Clear
// All and HyperTrade have theirs: Vaidya sets them all back when it has turned off the tweak that was the reason.
typedef enum { KitBootNow = 0, KitBootLate, KitBootNever } KitBoot;
KitBoot KitBootStart(void);
void KitBootTry(void);
void KitBootGood(void);

// Tests: the marker file <log folder>/<name>_test, looked for once at the start; then <log folder>/<name>_cmd.txt is
// taken every half second and its lines are run in order. The handler returns how long to wait before the next line.
BOOL KitTestMode(void);
void KitCommands(double (^handler)(NSArray<NSString *> *words, NSString *line));

#pragma mark - calling private methods safely (a method that is missing or has another shape is not called)

BOOL KitShape(id _Nullable target, SEL sel, const char *returns, NSUInteger args);
BOOL KitArgIs(id _Nullable target, SEL sel, NSUInteger index, const char *types);
id _Nullable KitMsg(id _Nullable target, NSString *selName);
id _Nullable KitMsgObj(id _Nullable target, NSString *selName, id _Nullable arg);
NSString *_Nullable KitStr(id _Nullable target, NSString *selName);
BOOL KitBoolMsg(id _Nullable target, NSString *selName, BOOL fallback);
long long KitIntMsg(id _Nullable target, NSString *selName, long long fallback);
BOOL KitSend(id _Nullable target, NSString *selName);
BOOL KitSendObj(id _Nullable target, NSString *selName, id _Nullable arg);
BOOL KitSendBool(id _Nullable target, NSString *selName, BOOL arg);
id _Nullable KitIvar(id _Nullable target, const char *name);
BOOL KitHook(NSString *className, NSString *selName, IMP replacement, IMP _Nullable *_Nonnull original);

#pragma mark - KitPill.m (SpringBoard only)

// A pill under the Dynamic Island: OLED black, gold edge. `tap` nil: it lets touches through.
extern double KitPillDrop;                                     // so many points lower than usual (under a banner)
void KitPill(NSString *symbol, NSString *title, NSString *_Nullable detail, double seconds, dispatch_block_t _Nullable tap);
void KitPillAway(void);
BOOL KitPillTap(void);                                         // what a finger on it does (tests); NO when there is none

#pragma mark - KitNotes.m (SpringBoard only): each notification that is on its way to the screen

@interface KIT_CLASS(Note) : NSObject
@property (nonatomic, copy) NSString *app;                     // bundle id
@property (nonatomic, copy) NSString *ident;
@property (nonatomic, copy) NSString *title, *subtitle, *body;
@property (nonatomic) double when;                             // its own date: of a late message that is before it arrived
@end

// For the library's constructor. In SpringBoard only: once it is fully up, and unless the last three starts went wrong,
// `begin` runs on the main queue. After three bad starts it stands by until a setting is changed.
void KitStart(dispatch_block_t begin);

BOOL KitLocked(void);                                          // the Lock Screen is up
void KitWhenUnlocked(dispatch_block_t block);                  // called every time the phone has been unlocked

// Calls `each` on the main queue for every new notification. The ones that iOS hands out again after a respring and
// the ones seen before are left out. Notifications that Shani holds back come here when they arrive, not once more when it
// lets them go.
BOOL KitNotesStart(void (^each)(KIT_CLASS(Note) *note));
void KitNotesTest(KIT_CLASS(Note) *note);                      // as if it had come through the hook
NSString *KitAppName(NSString *bundleID);

NS_ASSUME_NONNULL_END
