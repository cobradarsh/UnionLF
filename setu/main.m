/*  main.m — setud, the phone's side of Setu. launchd runs it as `mobile`, outside SpringBoard; it hooks nothing.

    It waits for the PC on one TCP port, over the cable (the PC's Apple driver connects to 127.0.0.1) or on Wi-Fi. Without
    the key, which only the cable hands over, a connection ends after the greeting. While no PC is connected it does
    nothing but wait.

    What is copied here stays in memory for ten minutes, or until the PC has said that it got it. So a copy that was sent
    while the PC was just going away, or before it came, reaches it as soon as it is back. The PC does the same with what
    is copied there. Both say with their hello how long ago something was copied: only the newer one is sent.

      setud           the service
      setud key       prints the key (for setu/pc/setup.ps1, over SSH on the cable)                                 */

#import "Setu.h"
#import "SetuWire.h"
#import <arpa/inet.h>
#import <errno.h>
#import <fcntl.h>
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <signal.h>
#import <sys/socket.h>
#import <unistd.h>

static NSData *gKey;
static NSMutableArray<SetuLine *> *gLines;                     // main queue
static dispatch_source_t gDoor, gFinder;
static int gGuests[2];                                         // connections that have not greeted yet: over Wi-Fi, over the cable

// The last thing that was copied, until the PC has it.
static SetuItem *gHeld;
static double gHeldAt;
static uint32_t gHeldNumber;                                   // goes along with the ping after it and comes back
static double gCopiedAt;                                       // when something was copied here last, also what is not for the PC

#pragma mark - the key

static NSString *SetuKeyFile(void) { return KitDataFile(@"key"); }

static NSData *SetuReadKey(void) {
    NSString *hex = [[NSString stringWithContentsOfFile:SetuKeyFile() encoding:NSASCIIStringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (hex.length != 64) return nil;
    NSMutableData *key = [NSMutableData dataWithCapacity:32];
    for (NSUInteger i = 0; i < 64; i += 2) {
        unsigned v = 0;
        if (sscanf([hex substringWithRange:NSMakeRange(i, 2)].UTF8String, "%2x", &v) != 1) return nil;
        uint8_t b = (uint8_t)v;
        [key appendBytes:&b length:1];
    }
    return key;
}

static void SetuNewKey(void) {
    NSMutableString *hex = [NSMutableString string];
    NSData *key = SetuRandom(32);
    for (NSUInteger i = 0; i < 32; i++) [hex appendFormat:@"%02x", ((const uint8_t *)key.bytes)[i]];
    [hex appendString:@"\n"];
    if (!KitWriteFile(SetuKeyFile(), [hex dataUsingEncoding:NSASCIIStringEncoding], 0600)) KitLog(@"the key could not be saved");
    gKey = key;
}

#pragma mark - what goes out

static void SetuShow(void) {
    NSString *state = !KitBool(@"enabled", YES) ? @"Off" : gLines.count == 0 ? @"Waiting for the PC" : [@"Connected to " stringByAppendingString:gLines[0].name];
    KitStatus(@"state", state);
}

static void SetuLast(NSString *what) { KitStatus(@"last", [NSString stringWithFormat:@"%@, %@", what, KitClock(KitNow())]); }

static void SetuSend(SetuKind kind, NSArray<NSData *> *parts, NSData *ping, NSString *what) {
    SetuLine *line = gLines.firstObject;
    if (!line) return;
    dispatch_async(line.sender, ^{
        if (![line send:kind parts:parts]) return;
        KitLog(@"%@ to the PC, %lu bytes", what, (unsigned long)parts.lastObject.length);
        if (ping) [line send:SetuPing parts:@[ ping ]];
    });
    SetuLast([what stringByAppendingString:@" to the PC"]);
}

static void SetuSendHeld(void) {
    if (KitNow() - gHeldAt > 600) gHeld = nil;                 // the timer below stands still while the phone sleeps
    if (!gHeld || !gLines.firstObject.ready) return;
    NSData *number = [NSData dataWithBytes:&gHeldNumber length:sizeof gHeldNumber];
    if (gHeld.text) SetuSend(SetuText, @[ [KitWhole(gHeld.text) dataUsingEncoding:NSUTF8StringEncoding] ?: NSData.data ], number, @"text");
    else SetuSend(SetuImage, @[ gHeld.image ], number, @"picture");
}

static void SetuCopied(SetuItem *item) {
    gHeld = nil;                                               // this one is newer
    gCopiedAt = KitNow();
    if (item.text.length > 2000000 || item.image.length > 30000000) { KitLog(@"clipboard: too big, not sent"); return; }
    if (item.text.length == 0 && item.image.length == 0) return;
    gHeld = item;
    gHeldAt = gCopiedAt;
    gHeldNumber++;
    KitAfter(600, ^{ if (gHeld == item) gHeld = nil; });
    SetuSendHeld();
}

static SetuWish SetuWanted(void) {                             // asked before anything is read
    if (!KitBool(@"enabled", YES) || !KitBool(@"clipboard", YES)) return SetuWishNothing;
    return KitBool(@"images", YES) ? SetuWishAll : SetuWishText;
}

static void SetuShotTaken(NSString *file) {
    if (!KitBool(@"enabled", YES) || !KitBool(@"shots", YES) || gLines.count == 0) return;
    NSData *d = [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:nil];
    if (d.length == 0 || d.length > 35000000) return;
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; df.dateFormat = @"yyyy-MM-dd HH.mm.ss"; }
    NSData *name = [[NSString stringWithFormat:@"iPhone %@.png", [df stringFromDate:[NSDate date]]] dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t len[2] = { (uint8_t)(name.length >> 8), (uint8_t)name.length };
    SetuSend(SetuShot, @[ [NSData dataWithBytes:len length:2], name, d ], nil, @"screenshot");
}

static void SetuCodeFound(void) {                              // Mudra left one in a file that only this user can read
    NSString *file = KitTestDir() ? [KitTestDir() stringByAppendingPathComponent:@"Mudra/code.plist"] : KitPath(@"/var/mobile/Library/Mudra/code.plist");
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:file];
    if (!d) return;
    unlink(file.fileSystemRepresentation);
    if (!KitBool(@"enabled", YES) || !KitBool(@"codes", YES) || gLines.count == 0 || KitNow() - [d[@"at"] doubleValue] > 30) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{ @"code": [d[@"code"] description] ?: @"", @"from": [d[@"from"] description] ?: @"" } options:0 error:nil];
    if (json) SetuSend(SetuCode, @[ json ], nil, @"code");
}

#pragma mark - what comes in

static void SetuCame(SetuLine *line, SetuKind kind, NSData *data) {
    if (kind == SetuHello) {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![d isKindOfClass:NSDictionary.class]) d = nil;
        NSString *name = d[@"name"];
        NSNumber *copied = d[@"copied"];
        if ([name isKindOfClass:NSString.class] && name.length && name.length < 64) line.name = name;
        SetuShow();
        if (line.ready) return;
        line.ready = YES;
        NSData *hello = [NSJSONSerialization dataWithJSONObject:gCopiedAt > 0 ? @{ @"copied": @(KitNow() - gCopiedAt) } : @{} options:0 error:nil];
        dispatch_async(line.sender, ^{ [line send:SetuHello parts:@[ hello ]]; });
        if (gHeld && [copied isKindOfClass:NSNumber.class] && copied.doubleValue < KitNow() - gHeldAt) {
            gHeld = nil;
            KitLog(@"something newer was copied on the PC: ours is not sent");
        }
        SetuSendHeld();
        return;
    }
    if (kind == SetuPing) {                                    // what came before it is in the clipboard by now
        dispatch_async(line.sender, ^{ [line send:SetuPong parts:@[ data ]]; });
        return;
    }
    if (kind == SetuPong) {
        if (data.length == sizeof gHeldNumber && memcmp(data.bytes, &gHeldNumber, sizeof gHeldNumber) == 0) gHeld = nil;      // the PC has it
        return;
    }
    if ((kind != SetuText && kind != SetuImage) || !KitBool(@"clipboard", YES)) return;
    SetuItem *item = [SetuItem new];
    if (kind == SetuText) item.text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    else if (KitBool(@"images", YES)) item.image = data;
    if (item.text.length == 0 && item.image.length == 0) return;
    gHeld = nil;                                               // the PC's is newer
    SetuPastePut(item);
    KitLog(@"%@ from the PC, %lu bytes", item.text ? @"text" : @"picture", (unsigned long)data.length);
    SetuLast(item.text ? @"text from the PC" : @"picture from the PC");
}

static void SetuServe(SetuLine *line) {                        // a thread per connection, ends with it
    BOOL ok = [line greetWithKey:gKey];
    dispatch_sync(dispatch_get_main_queue(), ^{
        gGuests[line.cable ? 1 : 0]--;
        if (!ok) { KitLog(@"a connection without the right key was refused"); return; }
        line.greeted = YES;
        for (SetuLine *old in [gLines copy]) [old hangUp];     // one PC: the new connection replaces the old one
        [gLines removeAllObjects];
        [gLines addObject:line];
        KitLog(@"connected%@", line.cable ? @"" : @" over Wi-Fi");
        SetuShow();
    });
    if (!ok) { [line hangUp]; return; }
    for (;;) {
        @autoreleasepool {
            SetuKind kind = 0;
            NSData *data = [line receive:&kind];
            if (!data) break;
            dispatch_async(dispatch_get_main_queue(), ^{ SetuCame(line, kind, data); });
        }
    }
    [line hangUp];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![gLines containsObject:line]) return;
        [gLines removeObject:line];
        KitLog(@"the PC is gone");
        SetuShow();
    });
}

#pragma mark - the door

static int SetuListen(int type, BOOL wifi) {
    int s = socket(AF_INET, type, 0), on = 1;
    if (s < 0) return -1;
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
    struct sockaddr_in a = { .sin_len = sizeof a, .sin_family = AF_INET, .sin_port = htons((uint16_t)KitNumber(@"port", SETU_PORT)) };
    a.sin_addr.s_addr = htonl(wifi ? INADDR_ANY : INADDR_LOOPBACK);
    if (bind(s, (struct sockaddr *)&a, sizeof a) != 0 || (type == SOCK_STREAM && listen(s, 4) != 0)) {
        KitLog(@"port %d: %s", ntohs(a.sin_port), strerror(errno));
        close(s);
        return -1;
    }
    fcntl(s, F_SETFL, O_NONBLOCK);
    return s;
}

static dispatch_source_t SetuSource(int s, dispatch_block_t event) {
    dispatch_source_t d = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)s, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(d, event);
    dispatch_source_set_cancel_handler(d, ^{ close(s); });
    dispatch_resume(d);
    return d;
}

static void SetuOpenDoor(void) {
    if (gDoor) { dispatch_source_cancel(gDoor); gDoor = nil; }
    if (gFinder) { dispatch_source_cancel(gFinder); gFinder = nil; }
    if (!KitBool(@"enabled", YES)) {
        for (SetuLine *line in gLines) [line hangUp];
        SetuShow();
        return;
    }
    BOOL wifi = KitBool(@"wifi", YES);
    if (!wifi) for (SetuLine *line in gLines) if (!line.cable) [line hangUp];
    // the old sockets are closed a moment later
    KitAfter(0.3, ^{
        int s = SetuListen(SOCK_STREAM, wifi);
        if (s < 0) { KitStatus(@"state", @"The port is taken"); KitAfter(30, ^{ if (!gDoor) SetuOpenDoor(); }); return; }
        gDoor = SetuSource(s, ^{
            struct sockaddr_in from = { 0 };
            socklen_t size = sizeof from;
            int c = accept(s, (struct sockaddr *)&from, &size);
            if (c < 0) return;
            BOOL cable = from.sin_addr.s_addr == htonl(INADDR_LOOPBACK);
            int *guests = &gGuests[cable ? 1 : 0];
            if (*guests >= 4) { close(c); return; }            // strangers do not pile up, and never keep the cable busy
            int on = 1;
            fcntl(c, F_SETFL, 0);
            setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
            ++*guests;
            SetuLine *line = [[SetuLine alloc] initWithSocket:c cable:cable];
            __weak SetuLine *guest = line;
            KitAfter(10, ^{ if (!guest.greeted) [guest hangUp]; });            // one that sends a byte now and then
            NSThread *t = [[NSThread alloc] initWithBlock:^{ SetuServe(line); }];
            t.name = @"line";
            [t start];
        });
        int u = wifi ? SetuListen(SOCK_DGRAM, YES) : -1;
        if (u >= 0) gFinder = SetuSource(u, ^{
            uint8_t b[128];
            struct sockaddr_in from;
            socklen_t len = sizeof from;
            ssize_t n = recvfrom(u, b, sizeof b, 0, (struct sockaddr *)&from, &len);
            NSData *answer = n > 0 ? SetuAnswer(gKey, [NSData dataWithBytes:b length:(NSUInteger)n]) : nil;
            if (answer) sendto(u, answer.bytes, answer.length, 0, (struct sockaddr *)&from, len);
        });
        KitLog(@"waiting on port %d%@", (int)KitNumber(@"port", SETU_PORT), wifi ? @", cable and Wi-Fi" : @", cable only");
        SetuShow();
    });
}

static NSString *SetuDoorSettings(void) { return [NSString stringWithFormat:@"%d %d", KitBool(@"enabled", YES), KitBool(@"wifi", YES)]; }

int main(int argc, char *argv[]) {
    @autoreleasepool {
        gKey = SetuReadKey();
        if (argc > 1 && !strcmp(argv[1], "key")) {
            if (!gKey) SetuNewKey();
            printf("%s", [NSString stringWithContentsOfFile:SetuKeyFile() encoding:NSASCIIStringEncoding error:nil].UTF8String ?: "");
            return gKey ? 0 : 1;
        }
        signal(SIGPIPE, SIG_IGN);
        KitLog(@"Setu %@ (pid %d)", KIT_NSVERSION, getpid());
        KitMemoryLimit(200);                                   // a picture of 12 megapixels is 48 MB in memory
        if (!gKey) SetuNewKey();
        gLines = [NSMutableArray array];
        SetuPasteStart(^{ return SetuWanted(); }, ^(SetuItem *item) { SetuCopied(item); });
        SetuShotsStart(^(NSString *file) { SetuShotTaken(file); });
        KitListen("com.adarsh.mudra/code", ^{ SetuCodeFound(); });
        __block NSString *was = SetuDoorSettings();
        KitListen(KIT_NOTE("prefs"), ^{
            KitAfter(0.7, ^{
                KitPrefsReload();
                if (![was isEqualToString:SetuDoorSettings()]) { was = SetuDoorSettings(); SetuOpenDoor(); }
                SetuShow();
            });
        });
        KitListen(KIT_NOTE("look"), ^{ SetuShow(); });
        KitListen(KIT_NOTE("newkey"), ^{
            SetuNewKey();
            for (SetuLine *line in gLines) [line hangUp];
            KitLog(@"a new key: the PC has to be connected by cable once more");
        });
        SetuOpenDoor();
        CFRunLoopRun();
    }
    return 0;
}
