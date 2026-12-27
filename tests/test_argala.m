/*  Argala against a stand-in for the App Store's task: the real hook, the real lock files.                            */
#import "../argala/ArgalaLocks.h"
#import <dlfcn.h>

@interface PerformUpdatesTask : NSObject
@property (nonatomic, copy) NSArray *orderedBundleIDs;
@property (nonatomic) BOOL ran;
@property (nonatomic, copy) NSArray *seen;
@end
@implementation PerformUpdatesTask
- (void)main { self.ran = YES; self.seen = self.orderedBundleIDs; }
@end

// The Mac has LSApplicationWorkspace too: for this test it lists other apps.
@interface MadeUpApp : NSObject
@property (nonatomic, copy) NSString *applicationIdentifier;
@end
@implementation MadeUpApp
@end
static NSArray *gApps;
static void listOtherApps(void) {
    Method m = class_getInstanceMethod(NSClassFromString(@"LSApplicationWorkspace"), NSSelectorFromString(@"allInstalledApplications"));
    method_setImplementation(m, imp_implementationWithBlock(^NSArray *(__unused id self) {
        NSMutableArray *out = [NSMutableArray array];
        for (NSString *bid in gApps) { MadeUpApp *p = [MadeUpApp new]; p.applicationIdentifier = bid; [out addObject:p]; }
        return out;
    }));
}

static int failed, passed;
static void check(NSString *what, BOOL ok) { if (ok) passed++; else { failed++; printf("FAIL  %s\n", what.UTF8String); } }
static NSArray *run(NSArray *asked) {
    PerformUpdatesTask *t = [PerformUpdatesTask new];
    t.orderedBundleIDs = asked;
    [t main];
    check(@"the App Store's own code runs", t.ran);
    return t.seen;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        listOtherApps();
        gApps = @[ @"a.one", @"b.two", @"c.three" ];
        if (!dlopen(argv[1], RTLD_NOW)) { printf("FAIL  %s\n", dlerror()); return 1; }
        check(@"no lock, Update All: untouched", run(nil) == nil);
        check(@"no lock, a list: untouched", [run(@[ @"b.two" ]) isEqual:@[ @"b.two" ]]);
        check(@"a lock is set", ArgalaSetLocked(@"b.two", YES) && ArgalaLocked(@"b.two") && ArgalaCount() == 1);
        check(@"Update All leaves it out", [run(nil) isEqual:(@[ @"a.one", @"c.three" ])]);
        check(@"an empty list means all, too", [run(@[]) isEqual:(@[ @"a.one", @"c.three" ])]);
        check(@"a list loses it", [run(@[ @"b.two", @"a.one" ]) isEqual:@[ @"a.one" ]]);
        NSArray *nothing = run(@[ @"b.two" ]);
        check(@"nothing left: not an empty list, which would mean all", nothing.count == 1 && ![gApps containsObject:nothing[0]]);
        ArgalaSetOn(NO);
        check(@"switched off: untouched", run(nil) == nil && ArgalaHasLock(@"b.two"));
        ArgalaSetOn(YES);
        gApps = @[];
        check(@"the apps cannot be listed: left to iOS", run(nil) == nil);
        gApps = @[ @"a.one", @"b.two" ];
        check(@"unlocked again", ArgalaSetLocked(@"b.two", NO) && run(nil) == nil && ArgalaCount() == 0);
        printf(failed ? "%d of %d checks failed\n" : "all %2$d checks passed\n", failed, passed + failed);
    }
    return failed != 0;
}
