/*  Helper.m — goes into the simulator's SpringBoard next to the tweaks, for tools/sim_test.py. It is in no package.

      allow <bundle id>     that app may notify, with banners
      lock | unlock         the Lock Screen
      cover on|off          Notification Centre
      home                  the Home Screen
      has <Class> <selector>   is it there, and with which types                                                    */

#import "../kit/Kit.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <stdatomic.h>

@protocol HelperGateway <NSObject>                             // BulletinBoard's settings
- (instancetype)initWithQueue:(dispatch_queue_t)queue;
- (void)getSectionInfoForSectionID:(NSString *)sectionID withCompletion:(void (^)(id info))completion;
- (void)setSectionInfo:(id)info forSectionID:(NSString *)sectionID;
@end

static void HelperSet(id target, NSString *sel, long long value) {
    SEL s = NSSelectorFromString(sel);
    if (KitShape(target, s, "v", 1)) ((void (*)(id, SEL, long long))objc_msgSend)(target, s, value);
}

static void HelperAllow(NSString *bid) {
    static id<HelperGateway> gate;
    if (!gate) gate = [(id<HelperGateway>)[NSClassFromString(@"BBSettingsGateway") alloc] initWithQueue:dispatch_get_main_queue()];
    [gate getSectionInfoForSectionID:bid withCompletion:^(id info) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!info) { KitLog(@"allow %@: it has not asked yet", bid); return; }
            HelperSet(info, @"setAuthorizationStatus:", 2);
            HelperSet(info, @"setAllowsNotifications:", YES);
            HelperSet(info, @"setAlertType:", 1);
            HelperSet(info, @"setLockScreenSetting:", 2);
            HelperSet(info, @"setNotificationCenterSetting:", 2);
            [gate setSectionInfo:info forSectionID:bid];
            KitLog(@"allowed %@: %lld", bid, KitIntMsg(info, @"authorizationStatus", -1));
        });
    }];
}

static void HelperLock(BOOL on) {
    id m = KitMsg(NSClassFromString(@"SBLockScreenManager"), @"sharedInstance");
    SEL lock = NSSelectorFromString(@"lockUIFromSource:withOptions:"), open = NSSelectorFromString(@"unlockUIFromSource:withOptions:");
    if (on && KitShape(m, lock, "vB", 2)) ((void (*)(id, SEL, int, id))objc_msgSend)(m, lock, 1, nil);
    else if (!on && KitShape(m, open, "vB", 2)) {                          // the screen on, then what a swipe up asks for
        ((void (*)(id, SEL, int, id))objc_msgSend)(m, open, 17, @{ @"SBUIUnlockOptionsTurnOnScreenFirstKey": @YES, @"SBUIUnlockOptionsStartFadeInAnimation": @NO });
        KitAfter(0.8, ^{ KitMsg(m, @"lockScreenViewControllerRequestsUnlock"); });
        KitAfter(2, ^{
            SEL finish = NSSelectorFromString(@"_finishUIUnlockFromSource:withOptions:");
            if (!KitLocked() || !KitShape(m, finish, "vB", 2)) return;
            KitLog(@"asking did not unlock, doing it");
            ((void (*)(id, SEL, int, id))objc_msgSend)(m, finish, 24, nil);
        });
    } else KitLog(@"no way to %@", on ? @"lock" : @"unlock");
    KitAfter(on ? 1.5 : 3.5, ^{ KitLog(@"%@: %d", on ? @"lock" : @"unlock", KitLocked()); });
}

static double gLongest;                                        // seconds that the main thread kept a knock waiting

static double HelperCommand(NSArray<NSString *> *w) {
    NSString *what = w[0], *a = w.count > 1 ? w[1] : @"", *b = w.count > 2 ? w[2] : @"";
    if ([what isEqualToString:@"allow"]) { HelperAllow(a); return 1; }
    if ([what isEqualToString:@"pulse"]) { KitLog(@"pulse: %.0f ms", gLongest * 1000); gLongest = 0; return 0.1; }
    if ([what isEqualToString:@"lock"] || [what isEqualToString:@"unlock"]) { HelperLock([what isEqualToString:@"lock"]); return [what isEqualToString:@"lock"] ? 2.5 : 4.5; }
    if ([what isEqualToString:@"cover"]) {
        id m = KitMsg(NSClassFromString(@"SBCoverSheetPresentationManager"), @"sharedInstance");
        SEL s = NSSelectorFromString(@"setCoverSheetPresented:animated:withCompletion:");
        if (KitShape(m, s, "v", 3)) ((void (*)(id, SEL, BOOL, BOOL, id))objc_msgSend)(m, s, [a isEqualToString:@"on"], YES, nil);
        return 1.5;
    }
    if ([what isEqualToString:@"home"]) {
        SEL s = NSSelectorFromString(@"_simulateHomeButtonPressWithCompletion:");
        if (KitShape(UIApplication.sharedApplication, s, "v", 1)) ((void (*)(id, SEL, id))objc_msgSend)(UIApplication.sharedApplication, s, nil);
        return 1.5;
    }
    if ([what isEqualToString:@"has"]) {
        Class c = NSClassFromString(a);
        Method m = class_getInstanceMethod(c, NSSelectorFromString(b));
        BOOL onClass = !m && (m = class_getClassMethod(c, NSSelectorFromString(b)));
        KitLog(@"has %@ %@: %@%s", a, b, !c ? @"no such class" : !m ? @"no" : onClass ? @"on the class, " : @"yes, ", m ? method_getTypeEncoding(m) : "");
        return 0.05;
    }
    KitLog(@"unknown command %@", what);
    return 0;
}

#pragma mark - what is the main thread doing?

typedef struct { int count; uintptr_t pc[140]; } HelperStack;

static thread_act_t gMain;
static _Atomic double gAnswered;                               // when the main thread answered last

static void HelperWalk(thread_act_t thread, HelperStack *s) {  // asks for no memory while the thread is stopped: it may hold that lock
    s->count = 0;
    if (thread_suspend(thread) != KERN_SUCCESS) return;
    uintptr_t frame = 0, first = 0, second = 0;
#if defined(__arm64__)
    arm_thread_state64_t st;
    mach_msg_type_number_t size = ARM_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, ARM_THREAD_STATE64, (thread_state_t)&st, &size) == KERN_SUCCESS) {
        first = arm_thread_state64_get_pc(st); second = arm_thread_state64_get_lr(st); frame = arm_thread_state64_get_fp(st);
    }
#else
    x86_thread_state64_t st;
    mach_msg_type_number_t size = x86_THREAD_STATE64_COUNT;
    if (thread_get_state(thread, x86_THREAD_STATE64, (thread_state_t)&st, &size) == KERN_SUCCESS) { first = st.__rip; frame = st.__rbp; }
#endif
    if (first) s->pc[s->count++] = first;
    if (second) s->pc[s->count++] = second - 1;
    while (s->count < 140 && frame && !(frame & 7)) {
        uintptr_t two[2];
        vm_size_t got = 0;
        if (vm_read_overwrite(mach_task_self(), frame, sizeof two, (vm_address_t)two, &got) != KERN_SUCCESS || got != sizeof two || !two[1]) break;
        s->pc[s->count++] = two[1] - 1;
        if (two[0] <= frame) break;
        frame = two[0];
    }
    thread_resume(thread);
}

static void HelperWrite(NSDictionary *what) {                   // a line in stacks.txt
    NSData *d = [NSJSONSerialization dataWithJSONObject:what options:0 error:nil];
    FILE *f = fopen([KitLogDir() stringByAppendingPathComponent:@"stacks.txt"].fileSystemRepresentation, "a");
    if (!f) return;
    fwrite(d.bytes, 1, d.length, f);
    fputc('\n', f);
    fclose(f);
}

static NSArray *HelperFrames(const HelperStack *s, BOOL *tweak) {
    NSMutableArray *all = [NSMutableArray array];
    for (int i = 0; i < s->count; i++) {
        Dl_info d = {0};
        NSString *image = dladdr((void *)s->pc[i], &d) && d.dli_fname ? @(d.dli_fname).lastPathComponent : @"?";
        if ([@[ @"Mudra.dylib", @"Dwarpal.dylib" ] containsObject:image]) *tweak = YES;
        [all addObject:@[ image, [NSString stringWithFormat:@"%#lx", (unsigned long)s->pc[i]] ]];
    }
    return all;
}

// The main thread has not answered for so long: where is it, and is another thread in one of the tweaks just now?
static void HelperLook(double waited) {
    static HelperStack s;
    double load[1] = { 0 };
    getloadavg(load, 1);
    HelperWalk(gMain, &s);
    BOOL tweak = NO;
    NSArray *frames = HelperFrames(&s, &tweak);
    HelperWrite(@{ @"pid": @(getpid()), @"at": @(KitNow()), @"waited": @(waited), @"load": @(load[0]), @"thread": @"main", @"tweak": @(tweak), @"frames": frames });
    thread_act_array_t list;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &list, &count) != KERN_SUCCESS) return;
    thread_act_t me = mach_thread_self();
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        if (list[i] != me && list[i] != gMain) {
            BOOL ours = NO;
            HelperWalk(list[i], &s);
            frames = HelperFrames(&s, &ours);
            if (ours) HelperWrite(@{ @"pid": @(getpid()), @"at": @(KitNow()), @"waited": @(waited), @"load": @(load[0]), @"thread": @"another", @"tweak": @YES, @"frames": frames });
        }
        mach_port_deallocate(mach_task_self(), list[i]);
    }
    mach_port_deallocate(mach_task_self(), me);
    vm_deallocate(mach_task_self(), (vm_address_t)list, count * sizeof *list);
}

// Knocks at the main thread ten times a second and notes the longest wait: a tweak that makes SpringBoard wait shows here.
static void HelperKnock(void) {
    static dispatch_source_t timer;
    gMain = mach_thread_self();                                // called on the main thread
    gAnswered = KitNow();
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_queue_create("com.adarsh.helper.knock", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0)));
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 10, NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        static double looked;
        static int looks;
        double knocked = KitNow(), waited = knocked - gAnswered;
        if (waited > 2 && knocked - looked > 3 && looks < 40) { looked = knocked; looks++; HelperLook(waited); }
        dispatch_async(dispatch_get_main_queue(), ^{
            double now = KitNow(), silent = now - gAnswered;
            gAnswered = now;
            gLongest = MAX(gLongest, now - knocked);
            if (silent > 2) HelperWrite(@{ @"pid": @(getpid()), @"at": @(now), @"lasted": @(silent) });
        });
    });
    dispatch_resume(timer);
}

__attribute__((constructor)) static void HelperInit(void) {
    @autoreleasepool {
        KitStart(^{
            for (NSString *f in @[ @"BulletinBoard", @"TelephonyUtilities", @"IMCore", @"PersistentConnection" ]) dlopen([NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%@.framework/%@", f, f].UTF8String, RTLD_LAZY);
            HelperKnock();
            KitCommands(^double(NSArray<NSString *> *words, __unused NSString *line) { return HelperCommand(words); });
        });
    }
}
