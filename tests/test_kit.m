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

        double up = 1798370000, now = up + 7200;               // SpringBoard has been up for two hours
        CHECK("a notification of just now is new", KitNoteIsNew(now, up, now));
        CHECK("so is a mail that took an hour", KitNoteIsNew(now - 3600, up, now));
        CHECK("what iOS hands out again after a respring is not", !KitNoteIsNew(up - 600, up, up + 8) && !KitNoteIsNew(up - 60, up, up + 2));
        CHECK("a message of the seconds in between is", KitNoteIsNew(up - 20, up, up + 9) && KitNoteIsNew(up + 1, up, up + 2));
        NSMutableDictionary *seen = [NSMutableDictionary dictionary];
        CHECK("each one once", !KitNoteSeen(seen, @"a", now) && KitNoteSeen(seen, @"a", now) && !KitNoteSeen(seen, @"b", now));
        CHECK("the same words the next day are a new one", !KitNoteSeen(seen, @"a", now + 86400) && KitNoteSeen(seen, @"a", now + 86400));
        for (int i = 0; i < 5000; i++) KitNoteSeen(seen, [NSString stringWithFormat:@"%d", i], now + i * 100);
        CHECK("it does not grow for ever", seen.count <= 1500 && KitNoteSeen(seen, @"4999", now + 499900) && KitNoteSeen(seen, @"4500", now + 450000));

        unichar odd[] = { 0xDE00, 'o', 'd', 'd', 0xD83D, 0xDE00, 0xD83D, 0xD83D, 0xDE00, 'x', 0xD83D };      // half, whole, half, whole, half
        NSString *whole = KitWhole([NSString stringWithCharacters:odd length:11]);
        CHECK("half characters are replaced, whole ones stay", [whole isEqualToString:@"\uFFFDodd\U0001F600\uFFFD\U0001F600x\uFFFD"] && whole.UTF8String);
        NSString *fine = @"a\u0928\U0001F600";
        CHECK("a text without them is given back as it is", KitWhole(fine) == fine && KitWhole(@"").length == 0);

        [@{ @"Enabled": @YES, @"HiddenApps": @[ @"com.example.hidden", @7 ] } writeToFile:[KitTestDir() stringByAppendingPathComponent:@"com.adarsh.sporex.plist"] atomically:YES];
        CHECK("apps that SporeX hides", [KitHiddenApps() isEqualToSet:[NSSet setWithObject:@"com.example.hidden"]]);
        printf(failed ? "%d FAILED\n" : "all checks passed\n", failed);
    }
    return failed ? 1 : 0;
}
