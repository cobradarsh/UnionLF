/*  tell.m — a small helper for the tests on the phone (tools/phone/phone.py puts it in /tmp and takes it away again).
    It is in no package.

      tell post <note>                    sends a Darwin notification
      tell state <note>                   the number that is kept with it, in hexadecimal
      tell pid <process>                  its process id and for how many seconds it has been running (0 0: not running)
      tell pref <domain> <key> [json]     as the Settings page does it: sets a value (null removes it); without one, prints it
      tell copy <text>                    copies a text the way an app does
      tell copied <text>                  yes or no: is that text in the clipboard? What else is there is not shown      */

#import <UIKit/UIKit.h>
#import <notify.h>
#import <sys/sysctl.h>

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
        if ([what isEqualToString:@"copy"] && argc == 3) { UIPasteboard.generalPasteboard.string = @(argv[2]); [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]]; return 0; }
        if ([what isEqualToString:@"copied"] && argc == 3) { printf("%s\n", [UIPasteboard.generalPasteboard.string isEqualToString:@(argv[2])] ? "yes" : "no"); return 0; }
        fprintf(stderr, "tell post|state|pid|pref|copy|copied …\n");
        return 2;
    }
}
