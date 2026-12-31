/*  main.m — pranad, the program behind Prana. launchd keeps it running as root; it hooks nothing and lives outside
    SpringBoard, so it cannot make the phone respring.

    It pauses charging the way iOS's own Optimized Battery Charging does (PowerUIAgent): the property
    PredictiveChargingInhibit of the battery's IOPMPowerSource service. The phone then runs from the charger and the
    battery rests. Below about 30 % the battery ignores that, so there IsCharging is switched off as well, and also
    whenever it goes on charging; if it ignores both, Prana says so and leaves it alone. A little gets in all the same;
    when the level has crept up, the phone runs on its battery for a while (iOS's own switch DisableInflow, which ends
    with this process).

    Without a charger there is no timer at all. At the end (stopped, removed, SIGTERM) charging is always let go again. So that no
    pause stays behind when it was killed, it also lets go when it starts, when a plug is put in, when it is switched off,
    and again when nothing goes into a battery that is free to charge. A restart of the phone clears the pause too.

      pranad                    the service
      pranad release            charge normally (used when the package is removed)
      pranad read               what the battery says now
      pranad try <seconds> [firm]   pause, show the current every 10 s, let go again (150 s at most, also when interrupted);
                                firm: with both ways  */

#import "../kit/Kit.h"
#import "PranaLogic.h"
#import <CoreFoundation/CoreFoundation.h>
#import <mach/mach.h>
#import <notify.h>
#import <signal.h>
#import <unistd.h>

typedef mach_port_t io_service_t;
extern CFMutableDictionaryRef IOServiceMatching(const char *name) CF_RETURNS_RETAINED;
extern io_service_t IOServiceGetMatchingService(mach_port_t master, CFDictionaryRef matching CF_RELEASES_ARGUMENT);
extern kern_return_t IORegistryEntryCreateCFProperties(io_service_t entry, CFMutableDictionaryRef *properties, CFAllocatorRef allocator, uint32_t options);
extern kern_return_t IORegistryEntrySetCFProperties(io_service_t entry, CFTypeRef properties);
extern kern_return_t IOObjectRelease(io_service_t object);
extern kern_return_t IOPMAssertionCreateWithName(CFStringRef type, uint32_t level, CFStringRef name, uint32_t *made);
extern kern_return_t IOPMAssertionRelease(uint32_t assertion);

static PranaState gState;
static BOOL gStronger = YES;                                             // the second way may be in use (not known at the start): undo it too
static uint32_t gAwake;
static uint32_t gNoInflow;                                               // iOS's switch DisableInflow, while Prana holds it
static double gInflowBack = -100;                                        // when it was let go
static dispatch_source_t gTimer;
static double gTimerSeconds;

#pragma mark - the battery

static NSDictionary *PranaBattery(void) {
    for (const char *name = "AppleSmartBattery"; name; name = strcmp(name, "IOPMPowerSource") ? "IOPMPowerSource" : NULL) {
        io_service_t s = IOServiceGetMatchingService(0, IOServiceMatching(name));
        if (!s) continue;
        CFMutableDictionaryRef p = NULL;
        kern_return_t kr = IORegistryEntryCreateCFProperties(s, &p, kCFAllocatorDefault, 0);
        IOObjectRelease(s);
        if (kr == KERN_SUCCESS && p) return CFBridgingRelease(p);
    }
    return nil;
}

static double PranaNumber(NSDictionary *d, NSString *key, double fallback) {
    id v = d[key];
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : fallback;
}

static int PranaAmps(NSDictionary *b) { return (int)(int32_t)[(NSNumber *)(b[@"InstantAmperage"] ?: b[@"Amperage"] ?: @0) longLongValue]; }

static double PranaClock(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9; }     // goes on while the phone sleeps

static BOOL PranaLocked(void) {
    static int token = -1;
    uint64_t locked = 0;
    if (token < 0 && notify_register_check("com.apple.springboard.lockstate", &token) != NOTIFY_STATUS_OK) { token = -1; return NO; }
    return notify_get_state(token, &locked) == NOTIFY_STATUS_OK && locked != 0;
}

static PranaReading PranaRead(NSDictionary *b) {
    PranaReading r = { .level = -1, .temp = -100 };
    r.now = PranaClock();
    if (!b) return r;
    double most = PranaNumber(b, @"MaxCapacity", 100), now = PranaNumber(b, @"CurrentCapacity", -1);
    if (now >= 0 && most > 0) r.level = (int)(now * 100 / most + 0.5);
    double t = PranaNumber(b, @"Temperature", 0);
    if (t > 0) r.temp = t / 100;
    // While the inflow is off, iOS takes the phone for unplugged, and for a moment longer. What it knows about the charger
    // stays until the cable is really pulled.
    NSDictionary *charger = [b[@"AdapterDetails"] isKindOfClass:NSDictionary.class] ? b[@"AdapterDetails"] : nil;
    BOOL there = PranaNumber(charger, @"FamilyCode", 0) != 0;
    r.plugged = [b[@"ExternalConnected"] boolValue] || (there && (gNoInflow || r.now < gInflowBack + 10));
    r.wired = there && ![charger[@"IsWireless"] boolValue];
    r.locked = PranaLocked();
    r.charging = [b[@"IsCharging"] boolValue] && PranaAmps(b) > 30;
    return r;
}

static kern_return_t PranaTell(NSDictionary *what) {
    io_service_t s = IOServiceGetMatchingService(0, IOServiceMatching("IOPMPowerSource"));
    if (!s) return KERN_FAILURE;
    kern_return_t kr = IORegistryEntrySetCFProperties(s, (__bridge CFTypeRef)what);
    IOObjectRelease(s);
    return kr;
}

static void PranaPauseCharging(BOOL pause, BOOL stronger) {
    kern_return_t a = PranaTell(@{ @"PredictiveChargingInhibit": pause ? @YES : @NO }), b = 0;
    BOOL both = stronger || (gStronger && !pause);
    if (both) b = PranaTell(@{ @"IsCharging": pause ? @NO : @YES });
    gStronger = pause && (stronger || gStronger);
    KitLog(@"told the battery to %@ (%#x%@)", pause ? @"rest" : @"charge", a, both ? [NSString stringWithFormat:@", second way %#x", b] : @"");
}

// Off: the phone runs on its battery although a charger is there. powerd ties this switch to the process that asked for it:
// however Prana ends, the power is back by itself. If Prana hangs, the alarm ends it after half an hour.
static void PranaInflow(BOOL off) {
    static BOOL refused;
    if (off && !gNoInflow && !refused) {
        kern_return_t kr = IOPMAssertionCreateWithName(CFSTR("DisableInflow"), 255, CFSTR("com.adarsh.prana"), &gNoInflow);
        if (kr != KERN_SUCCESS) { gNoInflow = 0; refused = YES; }
        KitLog(@"power from outside: off (%#x)", kr);
    } else if (!off && gNoInflow) {
        IOPMAssertionRelease(gNoInflow);
        gNoInflow = 0;
        gInflowBack = PranaClock();
        KitLog(@"power from outside: on");
    }
    alarm(gNoInflow ? 1800 : 0);
}

#pragma mark - the service

static PranaSettings PranaWanted(void) {
    PranaSettings s;
    s.enabled = KitBool(@"enabled", YES);
    s.limit = (int)KitNumber(@"limit", 80);
    s.gap = (int)KitNumber(@"gap", 5);
    s.heat = KitBool(@"heat", YES);
    s.hot = KitNumber(@"hot", 38);
    s.cool = s.hot - 2;
    s.hold = KitBool(@"hold", YES);
    return prana_sane(s);
}

static void PranaKeepAwake(BOOL on) {
    if (on == (gAwake != 0)) return;
    if (on) { if (IOPMAssertionCreateWithName(CFSTR("PreventUserIdleSystemSleep"), 255, CFSTR("com.adarsh.prana"), &gAwake) != KERN_SUCCESS) gAwake = 0; }
    else { IOPMAssertionRelease(gAwake); gAwake = 0; }
}

static void PranaLook(void);

static void PranaTimer(double seconds) {
    if (seconds == gTimerSeconds) return;
    gTimerSeconds = seconds;
    if (gTimer) { dispatch_source_cancel(gTimer); gTimer = nil; }
    if (seconds <= 0) return;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    // by the clock on the wall: the other one stands still while the phone sleeps
    dispatch_source_set_timer(gTimer, dispatch_walltime(NULL, (int64_t)(seconds * NSEC_PER_SEC)), (uint64_t)(seconds * NSEC_PER_SEC), NSEC_PER_SEC * 5);
    dispatch_source_set_event_handler(gTimer, ^{ PranaLook(); });
    dispatch_resume(gTimer);
}

static void PranaShow(PranaSettings s, PranaReading r) {
    KitStatus(@"level", r.level >= 0 ? [NSString stringWithFormat:@"%d %%", r.level] : nil);
    KitStatus(@"temp", r.temp > -40 ? [NSString stringWithFormat:@"%.1f °C", r.temp] : nil);
    NSString *state;
    if (!s.enabled) state = @"Off";
    else if (!r.plugged) state = @"On battery";
    else if (gState.deaf) state = @"The battery ignores it";
    else if (gNoInflow) state = [NSString stringWithFormat:@"On battery, back to %d %%", gState.rest];
    else if (gState.reason == PranaAtLimit) state = [NSString stringWithFormat:@"Resting, limit %d %%", s.limit];
    else if (gState.reason == PranaTooHot) state = @"Paused, too warm";
    else if (gState.full) state = @"Charging to 100 % once";
    else state = r.charging ? @"Charging" : @"Plugged in";
    KitStatus(@"state", state);
}

static void PranaLook(void) {
    @autoreleasepool {
        PranaSettings s = PranaWanted();
        PranaReading r = PranaRead(PranaBattery());
        PranaReason was = gState.reason;
        BOOL full = gState.full, deaf = gState.deaf, drain = gState.drain;
        PranaOrder order = prana_step(s, &gState, r);
        if (order != PranaNothing) {
            KitLog(@"%d %%, %.1f °C, %@, %@: %@", r.level, r.temp, r.plugged ? @"plugged in" : @"on battery", r.charging ? @"charging" : @"not charging",
                   order == PranaResume ? (gState.deaf ? @"it does not listen, left alone until the next plug" : @"charge") :
                   gState.reason == PranaTooHot ? @"too warm, rest" : @"limit reached, rest");
            PranaPauseCharging(order == PranaPause, order == PranaPause && gState.firm);
        }
        if (drain != gState.drain) KitLog(@"%d %%, the rest began at %d %%: %@", r.level, gState.rest, gState.drain ? @"on battery until it is back" : @"enough");
        PranaInflow(gState.drain);
        if (order != PranaNothing || was != gState.reason || full != gState.full || deaf != gState.deaf || drain != gState.drain) PranaShow(s, r);
        BOOL close = prana_watch_closely(s, &gState, r);
        PranaKeepAwake(close);
        PranaTimer(!s.enabled || !r.plugged ? 0 : close ? 45 : 90);
    }
}

static void PranaEnd(int code) {
    PranaInflow(NO);
    PranaPauseCharging(NO, NO);
    PranaKeepAwake(NO);
    KitLog(@"stopped: charging is left to iOS");
    KitLogFlush();
    exit(code);
}

static void PranaServe(void) {
    KitMemoryLimit(30);
    KitLog(@"Prana %@ (pid %d)", KIT_NSVERSION, getpid());
    for (int i = 0; i < 3; i++) {
        int number = (int[]){ SIGTERM, SIGINT, SIGHUP }[i];
        signal(number, SIG_IGN);
        dispatch_source_t end = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)number, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(end, ^{ PranaEnd(0); (void)end; });
        dispatch_resume(end);
    }
    // powerd says these whenever the percentage, the plug or the estimate changes
    for (int i = 0; i < 4; i++) {
        KitListen((const char *[]){ "com.apple.system.powersources.percent", "com.apple.system.powersources.source",
                                    "com.apple.system.powersources.attach", "com.apple.system.powersources.timeremaining" }[i], ^{ PranaLook(); });
    }
    KitListen(KIT_NOTE("prefs"), ^{
        KitAfter(0.7, ^{
            static BOOL off;
            KitPrefsReload();
            PranaLook();
            if (!PranaWanted().enabled && !off) PranaPauseCharging(NO, YES);     // switched off: nothing stays behind
            off = !PranaWanted().enabled;
            PranaShow(PranaWanted(), PranaRead(PranaBattery()));
        });
    });
    KitListen(KIT_NOTE("look"), ^{ PranaLook(); PranaShow(PranaWanted(), PranaRead(PranaBattery())); });
    KitListen(KIT_NOTE("creep"), ^{                                      // tests: as if it had crept up, and the next time as if it was back
        int level = PranaRead(PranaBattery()).level;
        if (!KitTestMode() || gState.reason != PranaAtLimit || level < 0) return;
        gState.rest = gState.drain ? level + 30 : level - 3;
        PranaLook();
    });
    KitListen(KIT_NOTE("full"), ^{
        gState.full = PranaRead(PranaBattery()).plugged;
        KitLog(@"asked for 100 %% once%@", gState.full ? @"" : @": not plugged in, nothing changes");
        PranaLook();
        PranaShow(PranaWanted(), PranaRead(PranaBattery()));
    });
    NSDictionary *b = PranaBattery();
    if (!b) KitLog(@"no battery service: nothing to do here");
    PranaReading r = PranaRead(b);
    KitLog(@"%d %%, %.1f °C, %@", r.level, r.temp, r.plugged ? @"plugged in" : @"on battery");
    PranaLook();
    if (gState.reason == PranaFree && gStronger) PranaPauseCharging(NO, YES);  // not done yet: on battery, or switched off
    PranaShow(PranaWanted(), r);
    CFRunLoopRun();
}

static volatile sig_atomic_t gStop;
static void PranaStop(__unused int number) { gStop = 1; }

int main(int argc, char *argv[]) {
    @autoreleasepool {
        NSString *what = argc > 1 ? @(argv[1]) : @"serve";
        if ([what isEqualToString:@"serve"]) { PranaServe(); return 0; }
        if ([what isEqualToString:@"release"]) { PranaPauseCharging(NO, YES); KitLogFlush(); return 0; }
        NSDictionary *b = PranaBattery();
        if (!b) { fprintf(stderr, "no battery service\n"); return 1; }
        if ([what isEqualToString:@"read"]) {
            PranaReading r = PranaRead(b);
            printf("level %d %%  temperature %.2f C  plugged %d  charging %d  current %d mA  voltage %.0f mV\n", r.level, r.temp, r.plugged,
                   [b[@"IsCharging"] boolValue], PranaAmps(b), PranaNumber(b, @"Voltage", 0));
            return 0;
        }
        if ([what isEqualToString:@"try"]) {
            int seconds = argc > 2 ? MAX(10, MIN(150, atoi(argv[2]))) : 120;
            for (int i = 0; i < 4; i++) signal((int[]){ SIGINT, SIGTERM, SIGHUP, SIGPIPE }[i], PranaStop);     // let go before it ends
            printf("before: charging %d, %d mA\n", [b[@"IsCharging"] boolValue], PranaAmps(b));
            PranaPauseCharging(YES, argc > 3 && !strcmp(argv[3], "firm"));
            for (int t = 10; t <= seconds && !gStop; t += 10) {
                sleep(10);
                b = PranaBattery();
                printf("%3d s: charging %d, %d mA, plugged %d\n", t, [b[@"IsCharging"] boolValue], PranaAmps(b), [b[@"ExternalConnected"] boolValue]);
                fflush(stdout);
            }
            PranaPauseCharging(NO, NO);
            KitLogFlush();
            sleep(5);
            b = PranaBattery();
            printf("let go: charging %d, %d mA\n", [b[@"IsCharging"] boolValue], PranaAmps(b));
            return 0;
        }
        fprintf(stderr, "pranad [release | read | try <seconds> [firm]]\n");
        return 2;
    }
}
