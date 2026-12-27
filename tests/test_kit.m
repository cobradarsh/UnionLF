/*  The start-up guard of the shared code: who may start, when, and how it is forgiven.                                   */
#import "../kit/Kit.h"
#import <sys/stat.h>

static int failed;
#define CHECK(what, ok) do { if (ok) printf("PASS  %s\n", what); else { printf("FAIL  %s  (line %d)\n", what, __LINE__); failed++; } } while (0)

static void put(NSString *text) { [text writeToFile:[KitLogDir() stringByAppendingPathComponent:@"Kit.boot"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
static NSString *got(void) { return [NSString stringWithContentsOfFile:[KitLogDir() stringByAppendingPathComponent:@"Kit.boot"] encoding:NSUTF8StringEncoding error:nil]; }

int main(void) {
    @autoreleasepool {
        CHECK("the count is in the log folder, under the tweak's name", [KitLogDir() isEqualToString:KitTestDir()] && !got());
        KitBoot a = KitBootStart(), b = KitBootStart(), c = KitBootStart();
        CHECK("three starts that do not last", a == KitBootNow && b == KitBootNow && c == KitBootNow && [got() isEqualToString:@"3\n"]);
        CHECK("the fourth stands by for a while", KitBootStart() == KitBootLate && [got() isEqualToString:@"3\n"]);
        CHECK("and again, as long as SpringBoard does not stay up", KitBootStart() == KitBootLate && KitBootStart() == KitBootLate);
        KitBootTry();
        KitBootGood();
        CHECK("a late start that lasts: all is forgotten", !got() && KitBootStart() == KitBootNow && [got() isEqualToString:@"1\n"]);
        put(@"3\n");
        for (int i = 0; i < 3; i++) { CHECK("a late start that does not last", KitBootStart() == KitBootLate); KitBootTry(); }
        CHECK("three of them: only a changed setting helps", KitBootStart() == KitBootNever && [got() isEqualToString:@"6\n"]);
        put(@"2\n");
        CHECK("set back by Vaidya: one more start", KitBootStart() == KitBootNow);
        CHECK("that did not last either: stands by at once", KitBootStart() == KitBootLate);
        put(@"what\n");
        CHECK("a damaged file counts as none", KitBootStart() == KitBootNow);
        struct stat st;
        CHECK("Vaidya and SpringBoard may both change it", stat([KitLogDir() stringByAppendingPathComponent:@"Kit.boot"].fileSystemRepresentation, &st) == 0 && (st.st_mode & 0777) == 0644);
        printf(failed ? "%d FAILED\n" : "all checks passed\n", failed);
    }
    return failed ? 1 : 0;
}
