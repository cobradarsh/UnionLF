/*  tell.m — a small helper for the tests on the phone (tools/phone/phone.py puts it in /tmp and takes it away again).
    It is in no package.

      tell post <note>                    sends a Darwin notification
      tell state <note>                   the number that is kept with it, in hexadecimal
      tell pid <process>                  its process id and for how many seconds it has been running (0 0: not running)
      tell pref <domain> <key> [json]     as the Settings page does it: sets a value (null removes it); without one, prints it
      tell copy <text>                    copies a text the way an app does
      tell copy-old <text>                the same with an older call, which hands on the time of the copy before it
      tell copy-short <text>              the way a password manager does: gone after ten minutes
      tell life                           for how many seconds the present copy was put there
      tell copied <text>                  yes or no: is that text in the clipboard? What else is there is not shown
      tell battery                        what the battery itself counts, in mAh: finer than the percentage. No serial numbers      */

#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <sys/sysctl.h>

#if !TARGET_OS_SIMULATOR                                       // tools/sim_test.py uses it for the clipboard, and there is no battery
typedef mach_port_t io_service_t;
extern CFMutableDictionaryRef IOServiceMatching(const char *name) CF_RETURNS_RETAINED;
extern io_service_t IOServiceGetMatchingService(mach_port_t master, CFDictionaryRef matching CF_RELEASES_ARGUMENT);
extern kern_return_t IORegistryEntryCreateCFProperties(io_service_t entry, CFMutableDictionaryRef *properties, CFAllocatorRef allocator, uint32_t options);
#endif

static void Pid(const char *want) {
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t size = 0;
    sysctl(mib, 3, NULL, &size, NULL, 0);
    size += size / 4;
    struct kinfo_proc *list = malloc(size);
    int pid = 0;
    double since = 0;
    if (list && sysctl(mib, 3, list, &size, NULL, 0) == 0) {
        for (size_t i = 0; i < size / sizeof *list; i++) {
            if (strncmp(list[i].kp_proc.p_comm, want, MAXCOMLEN) != 0 || list[i].kp_proc.p_stat == SZOMB) continue;
            double t = (double)list[i].kp_proc.p_starttime.tv_sec;
            if (t > since) { since = t; pid = list[i].kp_proc.p_pid; }
        }
    }
    printf("%d %.0f\n", pid, pid ? NSDate.date.timeIntervalSince1970 - since : 0);
}

static int Life(void) {
    __block int seconds = -1;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    dlopen("/System/Library/PrivateFrameworks/Pasteboard.framework/Pasteboard", RTLD_NOW);
    id server = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"PBServerConnection"), NSSelectorFromString(@"defaultConnection"));
    SEL ask = NSSelectorFromString(@"localGeneralPasteboardCompletionBlock:");
    if (![server respondsToSelector:ask]) { fprintf(stderr, "iOS does not say\n"); return 1; }
    ((void (*)(id, SEL, id))objc_msgSend)(server, ask, ^(id entry, __unused id error) {
        NSDate *born = [entry valueForKey:@"creationDate"], *end = [entry valueForKey:@"expirationDate"];
        if (born && end) seconds = (int)round([end timeIntervalSinceDate:born]);
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    printf("%d\n", seconds);
    return 0;
}

static int Copy(void (^how)(UIPasteboard *pb)) {
    how(UIPasteboard.generalPasteboard);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
    return 0;
}

static int Battery(void) {
#if !TARGET_OS_SIMULATOR
    io_service_t s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSmartBattery")) ?: IOServiceGetMatchingService(0, IOServiceMatching("IOPMPowerSource"));
    CFMutableDictionaryRef p = NULL;
    if (!s || IORegistryEntryCreateCFProperties(s, &p, kCFAllocatorDefault, 0) != KERN_SUCCESS || !p) { fprintf(stderr, "no battery\n"); return 1; }
    NSDictionary *b = CFBridgingRelease(p);
    for (NSString *key in @[ @"CurrentCapacity", @"AppleRawCurrentCapacity", @"AppleRawMaxCapacity", @"NominalChargeCapacity", @"InstantAmperage", @"Amperage", @"Voltage",
                             @"AppleRawBatteryVoltage", @"Temperature", @"IsCharging", @"FullyCharged", @"ExternalConnected", @"PredictiveChargingInhibit" ]) {
        if ([b[key] isKindOfClass:NSNumber.class]) printf("%s %d\n", key.UTF8String, (int)[b[key] longLongValue]);
    }
    for (NSString *part in @[ @"ChargerData", @"PowerTelemetryData", @"BatteryData" ]) {
        NSDictionary *d = b[part];
        if (![d isKindOfClass:NSDictionary.class]) continue;
        for (NSString *key in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            if ([d[key] isKindOfClass:NSNumber.class] && ![key containsString:@"Serial"]) printf("%s.%s %lld\n", part.UTF8String, key.UTF8String, [d[key] longLongValue]);
        }
    }
#endif
    return 0;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        NSString *what = argc > 1 ? @(argv[1]) : @"";
        if ([what isEqualToString:@"post"] && argc == 3) return (int)notify_post(argv[2]);
        if ([what isEqualToString:@"state"] && argc == 3) {
            int token = 0;
            uint64_t state = 0;
            uint32_t rc = notify_register_check(argv[2], &token);
            if (rc == NOTIFY_STATUS_OK) rc = notify_get_state(token, &state);
            printf("%016llx\n", state);
            return (int)rc;
        }
        if ([what isEqualToString:@"pid"] && argc == 3) { Pid(argv[2]); return 0; }
        if ([what isEqualToString:@"battery"]) return Battery();
        if ([what isEqualToString:@"pref"] && argc >= 4) {
            CFStringRef domain = (__bridge CFStringRef)@(argv[2]), key = (__bridge CFStringRef)@(argv[3]);
            if (argc > 4) {
                id v = [NSJSONSerialization JSONObjectWithData:[@(argv[4]) dataUsingEncoding:NSUTF8StringEncoding] options:NSJSONReadingFragmentsAllowed error:nil];
                CFPreferencesSetAppValue(key, v == NSNull.null ? NULL : (__bridge CFPropertyListRef)v, domain);
                if (!CFPreferencesAppSynchronize(domain)) { fprintf(stderr, "not saved\n"); return 1; }
            }
            id now = CFBridgingRelease(CFPreferencesCopyAppValue(key, domain));
            printf("%s\n", now ? [now description].UTF8String : "(not set)");
            return 0;
        }
        NSString *text = argc == 3 ? @(argv[2]) : nil, *plain = @"public.utf8-plain-text";
        if ([what isEqualToString:@"copy"] && text) return Copy(^(UIPasteboard *pb) { pb.string = text; });
        if ([what isEqualToString:@"copy-old"] && text) return Copy(^(UIPasteboard *pb) { [pb setData:[text dataUsingEncoding:NSUTF8StringEncoding] forPasteboardType:plain]; });
        if ([what isEqualToString:@"copy-short"] && text) return Copy(^(UIPasteboard *pb) {
            [pb setItems:@[ @{ plain: text } ] options:@{ UIPasteboardOptionExpirationDate: [NSDate dateWithTimeIntervalSinceNow:600] }];
        });
        if ([what isEqualToString:@"life"]) return Life();
        if ([what isEqualToString:@"copied"] && argc == 3) { printf("%s\n", [UIPasteboard.generalPasteboard.string isEqualToString:@(argv[2])] ? "yes" : "no"); return 0; }
        fprintf(stderr, "tell post|state|pid|pref|copy|copy-old|copy-short|copied|life|battery …\n");
        return 2;
    }
}
