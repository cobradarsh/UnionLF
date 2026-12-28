/*  Mudra's code finder on messages the way Indian banks, shops and the usual services write them (all numbers made up),
    and Smriti's history file.                                                                                        */
#import "../mudra/Mudra.h"
#import <sqlite3.h>
#import <sys/stat.h>

static int failed, passed;

static void find(NSString *want, NSString *text) {
    NSString *got = MudraFindCode(text).code;
    if (want ? [want isEqualToString:got ?: @""] : got == nil) { passed++; return; }
    failed++;
    printf("FAIL  wanted %s, got %s: %s\n", want.UTF8String ?: "nothing", got.UTF8String ?: "nothing", text.UTF8String);
}

static void check(NSString *what, BOOL ok) {
    if (ok) { passed++; return; }
    failed++;
    printf("FAIL  %s\n", what.UTF8String);
}

static SmritiEntry *entry(double when, NSString *app, NSString *title, NSString *body) {
    SmritiEntry *e = [SmritiEntry new];
    e.when = when; e.app = app; e.title = title; e.subtitle = @""; e.body = body;
    return e;
}

int main(void) {
    @autoreleasepool {
        // plain ones
        find(@"482913", @"482913 is your verification code.");
        find(@"482913", @"Your OTP is 482913");
        find(@"4821", @"Your OTP is 4821. Do not share it with anyone.");
        find(@"482913", @"Instagram\n482 913 is your Instagram code. Don't share it.");
        find(@"482913", @"WhatsApp code: 482-913. Don't share this code with others");
        find(@"482913", @"G-482913 is your Google verification code.");
        find(@"51234567", @"Your Telegram login code is 51234567");
        find(@"12345678", @"Use 1234 5678 as your one-time passcode");
        find(@"739204", @"Your one-time password for login is: 739204 (valid for 10 minutes)");
        find(@"739204", @"739204 is the OTP for your transaction of Rs. 4,500.00 at AMAZON on HDFC Bank card ending 1234. Valid till 14:05. Never share OTP.");
        find(@"739204", @"OTP is 739204 for txn of INR 4500.00 on card XX1234. Not you? Call 18002586161");
        find(@"739204", @"Dear Customer, INR 12500 is requested from a/c XX5678. Your One Time Password is 739204. -SBI");
        find(@"739204", @"Your OTP for transaction of Rs 4500 on card xx1234 is 739204");
        find(@"739204", @"Never share your OTP. Your login code: 739204. Ref no 99887766");
        find(@"739204", @"Use 739204 to log in to your account.");
        find(@"739204", @"Enter 739204 to verify your email address");
        find(@"4821", @"Share OTP 4821 with the delivery partner to receive your order #40028812");
        find(@"4821", @"Your ride is here. Start PIN: 4821. Vehicle KA 01 AB 1234");
        find(@"4821", @"Your cab KA01AB1234 is arriving in 3 mins. OTP - 4821");
        find(@"9034", @"9034 is your Uber code. Never share this code.");
        find(@"739204", @"आपका ओटीपी 739204 है। इसे किसी के साथ साझा न करें।");
        find(@"1234", @"आपका ओटीपी १२३४ है");
        find(@"739204", @"Your code is 739204.\n\n@example.com #739204");
        find(@"739204", @"[Zerodha] 739204 is your login OTP. Valid for 5 minutes.");
        find(@"739204", @"Kite: your 6 digit PIN reset OTP is 739204");
        find(@"739204", @"Sign-in code\nYour GitHub sign-in code is 739204. It expires in 15 minutes.");
        find(@"739204", @"Your Apple ID Code is: 739204. Don't share it with anyone.");
        find(@"739204", @"739204 is your Microsoft account security code");
        find(@"739204", @"Your verification code is\n739204\nIf you did not request this, ignore this email. © 2026 Example Inc, 1600 Main Street");
        find(@"X7K2P9", @"Your verification code is X7K2P9");
        find(@"AB12-CD34".length ? @"AB12CD34" : nil, @"Your login code is AB12-CD34");
        find(@"739204", @"OTP:739204 is valid for 180 seconds");
        find(@"739204", @"<#> 739204 is your OTP to log in to PhonePe. Fa+9sJ2kLm1");
        find(@"2468", @"Dear guest, your OTP to check in is 2468, room 1204, on 12-01-2027");
        // the ones that are not a code
        find(nil, @"Rs.4500.00 debited from a/c XX1234 on 12-12-26 to VPA shop@okaxis. Ref 998877665544");
        find(nil, @"Your order #40028812 has been delivered.");
        find(nil, @"Use code SAVE20 to get 20% off on your next order");
        find(nil, @"Flat 500 cashback! Use coupon code WELCOME500 before 31-12-2026");
        find(nil, @"Never share your UPI PIN or OTP with anyone. Call 18001034567 for help.");
        find(nil, @"Mom: call me at 5, I am at house 1204");
        find(nil, @"Meeting moved to 2027");
        find(nil, @"NIFTY 26150 up 0.4 %, BANKNIFTY 58210");
        find(nil, @"You have 1200 new messages");
        find(nil, @"Your PNR 4567891 is confirmed, coach B4");
        find(nil, @"The code review is done, 1204 lines changed");
        find(nil, @"Pin code 560034 is now serviceable");
        find(nil, @"Your parcel to pin code 560034 is out for delivery");
        find(nil, @"Your credit card bill of Rs 15000 is due on 05-01-2027");
        find(nil, @"");
        find(nil, [@"" stringByPaddingToLength:5000 withString:@"1" startingAtIndex:0]);

        check(@"written with a gap, copied without", [MudraFindCode(@"482 913 is your Instagram code").shown isEqualToString:@"482 913"]);
        check(@"the site a code belongs to", [MudraFindCode(@"Your code is 739204.\n\n@example.com #739204").domain isEqualToString:@"example.com"]);
        check(@"masked", [MudraMask(@"Your OTP is 482913. Do not share") isEqualToString:@"Your OTP is ••••••. Do not share"]);
        check(@"masked with a gap", [MudraMask(@"482 913 is your code, type 482913") isEqualToString:@"•••••• is your code, type ••••••"]);
        check(@"nothing to mask", [MudraMask(@"See you at 5") isEqualToString:@"See you at 5"]);

        // a long text without a code must not take long
        NSMutableString *longText = [NSMutableString stringWithString:@"Your code "];
        for (int i = 0; i < 400; i++) [longText appendString:@"A1B2 rs 12 - "];
        double t0 = KitNow();
        for (int i = 0; i < 50; i++) MudraFindCode(longText);
        double ms = (KitNow() - t0) * 1000 / 50;
        printf("a 1,800 letter text: %.2f ms\n", ms);
        check(@"quick enough", ms < 40);

        // ---- Smriti
        SmritiStore *s = [[SmritiStore alloc] initForWriting:YES];
        check(@"the history opens", s != nil);
        double now = KitNow();
        NSMutableArray *some = [NSMutableArray array];
        for (int i = 0; i < 1200; i++) [some addObject:entry(now - 1200 + i, i % 3 ? @"net.whatsapp.WhatsApp" : @"com.example.mail", [NSString stringWithFormat:@"Person %d", i % 7], [NSString stringWithFormat:@"Hello number %d, lunch at the café?", i])];
        check(@"1,200 are saved", [s add:some most:1000 days:30]);
        check(@"never more than the limit", s.count == 1000);
        NSArray<SmritiEntry *> *first = [s search:nil app:nil before:0 limit:50];
        check(@"the newest first", first.count == 50 && [first[0].body hasPrefix:@"Hello number 1199"]);
        NSArray<SmritiEntry *> *next = [s search:nil app:nil before:first.lastObject.row limit:50];
        check(@"and the next page after it", [next[0].body hasPrefix:@"Hello number 1149"]);
        check(@"search by a word", [s search:@"1150" app:nil before:0 limit:50].count == 1);
        check(@"search by the start of two words", [s search:@"lun 1150" app:nil before:0 limit:50].count == 1);
        check(@"capitals and accents do not matter", [s search:@"CAFE 1151" app:nil before:0 limit:50].count == 1);
        check(@"signs in the search do no harm", [s search:@"\"' OR 1=1; -- *" app:nil before:0 limit:50] != nil);
        check(@"search in one app", [s search:nil app:@"com.example.mail" before:0 limit:2000].count == 333 || [s search:nil app:@"com.example.mail" before:0 limit:2000].count == 334);
        check(@"apps, the most first", s.apps.count == 2 && [s.apps[0][0] isEqualToString:@"net.whatsapp.WhatsApp"]);
        check(@"old ones go", [s add:@[ entry(now - 40 * 86400, @"com.example.old", @"Old", @"forgotten") ] most:1000 days:30] && [s search:@"forgotten" app:nil before:0 limit:5].count == 0);
        check(@"one is removed", [s removeRows:@[ @(first[0].row) ]] && [s search:@"1199" app:nil before:0 limit:5].count == 0);
        SmritiStore *reader = [[SmritiStore alloc] initForWriting:NO];
        check(@"the app reads while SpringBoard writes", reader && [reader search:@"1150" app:nil before:0 limit:5].count == 1);
        check(@"new ones show up there", [s add:@[ entry(now, @"com.example.new", @"New", @"fresh") ] most:1000 days:30] && [reader search:@"fresh" app:nil before:0 limit:5].count == 1);
        check(@"an app's are removed", [s removeApp:@"net.whatsapp.WhatsApp"] && [s search:nil app:@"net.whatsapp.WhatsApp" before:0 limit:5].count == 0);
        check(@"all are removed", [s removeAll] && s.count == 0 && [s search:@"hello" app:nil before:0 limit:5].count == 0);

        // iOS hands out again what is still in Notification Centre after a respring
        BOOL (^save)(double, NSString *, NSString *) = ^(double sent, NSString *ident, NSString *body) {
            SmritiEntry *e = entry(now, @"com.example.bank", @"Bank", body);
            e.sent = sent;
            e.ident = ident;
            return [s add:@[ e, e ] most:1000 days:30];
        };
        check(@"handed out again: not saved twice", save(now - 60, @"A1", @"paid") && save(now - 60, @"A1", @"paid") && s.count == 1);
        check(@"another one with the same text is saved", save(now - 50, @"A2", @"paid") && s.count == 2);
        check(@"so is the same one with another text", save(now - 60, @"A1", @"paid back") && s.count == 3);
        check(@"and the same one on another day", save(now - 60 + 86400, @"A1", @"paid") && s.count == 4);
        check(@"what was deleted can come again", [s removeAll] && save(now - 60, @"A1", @"paid") && s.count == 1);
        struct stat st;
        check(@"only its owner may read the file", stat(KitDataFile(@"history.db").fileSystemRepresentation, &st) == 0 && (st.st_mode & 0077) == 0);
        [reader close];
        [s close];

        // a broken file is put aside, not a reason to fail for ever
        [@"this is not a database, and it is long enough to be looked at as one" writeToFile:KitDataFile(@"history.db") atomically:NO encoding:NSUTF8StringEncoding error:nil];
        unlink(KitDataFile(@"history.db-wal").fileSystemRepresentation);
        SmritiStore *again = [[SmritiStore alloc] initForWriting:YES];
        check(@"a broken file is replaced", again && [again add:@[ entry(now, @"a", @"b", @"c") ] most:10 days:30] && again.count == 1);
        check(@"and kept beside it", access(KitDataFile(@"history.db.broken").fileSystemRepresentation, F_OK) == 0);
        check(@"until everything is deleted", [again removeAll] && access(KitDataFile(@"history.db.broken").fileSystemRepresentation, F_OK) != 0);

        // half a character, as a cut-off emoji leaves it; whole ones stay as they are
        unichar half[] = { 'c', 'u', 't', ' ', 0xD83D }, odd[] = { 0xDE00, 'o', 'd', 'd', 0xD83D, 0xDE00, 0xD83D, 'x' };
        check(@"half a character is no obstacle", [again add:@[ entry(now, @"a", [NSString stringWithCharacters:odd length:8], [NSString stringWithCharacters:half length:5]), entry(now, @"a", @"b", @"whole") ] most:10 days:30] && again.count == 2);
        SmritiEntry *cut = [again search:@"cut" app:nil before:0 limit:5].firstObject;
        check(@"the rest of its text is kept", [cut.body isEqualToString:@"cut \uFFFD"]);
        check(@"and so are whole characters beside it", [cut.title isEqualToString:@"\uFFFDodd\U0001F600\uFFFDx"]);

        // apps that SporeX hides, also when they were hidden after their notifications had been saved
        [again add:@[ entry(now, @"com.example.hidden", @"H", @"whole secret") ] most:10 days:30];
        again.hidden = [NSSet setWithObject:@"com.example.hidden"];
        check(@"hidden apps are not found", [again search:@"whole" app:nil before:0 limit:5].count == 1 && [again search:nil app:nil before:0 limit:5].count == 2 && [again search:nil app:@"com.example.hidden" before:0 limit:5].count == 0);
        check(@"nor listed", again.apps.count == 1 && [again.apps[0][0] isEqualToString:@"a"]);

        // one that SQLite refuses does not cost the others; when it gives up the whole batch, nothing is half saved
        sqlite3 *db = NULL;
        sqlite3_open(KitDataFile(@"history.db").fileSystemRepresentation, &db);
        sqlite3_exec(db, "CREATE TRIGGER no1 BEFORE INSERT ON note WHEN new.body = 'refuse' BEGIN SELECT RAISE(ABORT, 'test: refused'); END;"
                         "CREATE TRIGGER no2 BEFORE INSERT ON note WHEN new.body = 'give up' BEGIN SELECT RAISE(ROLLBACK, 'test: given up'); END;", NULL, NULL, NULL);
        check(@"one bad entry is left out", [again add:@[ entry(now, @"a", @"b", @"left"), entry(now, @"a", @"b", @"refuse"), entry(now, @"a", @"b", @"right") ] most:10 days:30] && again.count == 5);
        check(@"none can be saved: said so", ![again add:@[ entry(now, @"a", @"b", @"refuse") ] most:10 days:30] && again.count == 5);
        check(@"given up in the middle: said so, nothing of it saved", ![again add:@[ entry(now, @"a", @"b", @"left"), entry(now, @"a", @"b", @"give up"), entry(now, @"a", @"b", @"right") ] most:10 days:30] && again.count == 5);
        check(@"and it goes on", [again add:@[ entry(now, @"a", @"b", @"later") ] most:10 days:30] && again.count == 6);

        // busy, or not to be opened: that is not a damaged file
        sqlite3_exec(db, "BEGIN IMMEDIATE", NULL, NULL, NULL);
        check(@"another one is writing: not saved, not thrown away", ![again add:@[ entry(now, @"a", @"b", @"busy") ] most:10 days:30]);
        sqlite3_exec(db, "ROLLBACK", NULL, NULL, NULL);
        check(@"saved the next time", [again add:@[ entry(now, @"a", @"b", @"busy") ] most:10 days:30] && again.count == 7);
        sqlite3_close(db);
        [again close];
        chmod(KitDataFile(@"history.db").fileSystemRepresentation, 0);
        check(@"it cannot be opened", [[SmritiStore alloc] initForWriting:YES] == nil && access(KitDataFile(@"history.db.broken").fileSystemRepresentation, F_OK) != 0);
        chmod(KitDataFile(@"history.db").fileSystemRepresentation, 0600);
        again = [[SmritiStore alloc] initForWriting:YES];
        check(@"later it can, with everything in it", again.count == 7);

        // damaged behind its first page: that shows only when something is written
        some = [NSMutableArray array];
        for (int i = 0; i < 500; i++) [some addObject:entry(now, @"a", @"b", [NSString stringWithFormat:@"a longer text to fill some pages, number %d", i])];
        [again add:some most:1000 days:30];
        [again close];
        NSFileHandle *f = [NSFileHandle fileHandleForUpdatingAtPath:KitDataFile(@"history.db")];
        unsigned long long size = [f seekToEndOfFile];
        [f seekToFileOffset:4096];
        [f writeData:[[@"" stringByPaddingToLength:(NSUInteger)(size - 4096) withString:@"x" startingAtIndex:0] dataUsingEncoding:NSASCIIStringEncoding]];
        [f closeFile];
        again = [[SmritiStore alloc] initForWriting:YES];
        check(@"a damaged file: begun anew, and saved there", again && [again add:@[ entry(now, @"a", @"b", @"after") ] most:10 days:30] && again.count == 1 && access(KitDataFile(@"history.db.broken").fileSystemRepresentation, F_OK) == 0);
        [again close];
        printf(failed ? "%d of %d checks failed\n" : "all %2$d checks passed\n", failed, passed + failed);
    }
    return failed != 0;
}
