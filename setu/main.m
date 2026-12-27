/*  main.m — setud, the phone's side of Setu. launchd runs it as `mobile`, outside SpringBoard; it hooks nothing.

    It waits for the PC on one TCP port, over the cable (the PC's Apple driver connects to 127.0.0.1) or on Wi-Fi. Without
    the key, which only the cable hands over, a connection ends after the greeting. While no PC is connected it does
    nothing but wait.

      setud           the service
      setud key       prints the key (for tools/setu-pc.ps1, over SSH on the cable)                                  */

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
static int gGuests;                                            // connections that have not greeted yet

// The last thing that was copied while no PC was there. It is sent if one comes soon.
static SetuItem *gHeld;
static double gHeldAt;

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

static void SetuSendAll(SetuKind kind, NSData *data, NSString *what) {
    for (SetuLine *line in gLines) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ if ([line send:kind data:data]) KitLog(@"%@ to the PC, %lu bytes", what, (unsigned long)data.length); });
    if (gLines.count) SetuLast([what stringByAppendingString:@" to the PC"]);
}

static void SetuSendItem(SetuItem *item) {
    if (item.text) SetuSendAll(SetuText, [item.text dataUsingEncoding:NSUTF8StringEncoding], @"text");
    else if (item.image && KitBool(@"images", YES)) SetuSendAll(SetuImage, item.image, @"picture");
}

static void SetuCopied(SetuItem *item) {
    if (!KitBool(@"enabled", YES) || !KitBool(@"clipboard", YES)) return;
    if (item.text.length > 2000000 || item.image.length > 30000000) { KitLog(@"clipboard: too big, not sent"); return; }
    if (gLines.count) { SetuSendItem(item); return; }
    gHeld = item;
    gHeldAt = KitNow();
    KitAfter(601, ^{ if (gHeld == item) gHeld = nil; });       // ten minutes, in memory only
}

static void SetuShotTaken(NSString *file) {
    if (!KitBool(@"enabled", YES) || !KitBool(@"shots", YES) || gLines.count == 0) return;
    NSData *d = [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:nil];
    if (d.length == 0 || d.length > 35000000) return;
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; df.dateFormat = @"yyyy-MM-dd HH.mm.ss"; }
    NSData *name = [[NSString stringWithFormat:@"iPhone %@.png", [df stringFromDate:[NSDate date]]] dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t len[2] = { (uint8_t)(name.length >> 8), (uint8_t)name.length };
    NSMutableData *all = [NSMutableData dataWithBytes:len length:2];
    [all appendData:name];
    [all appendData:d];
    SetuSendAll(SetuShot, all, @"screenshot");
}

static void SetuCodeFound(void) {                              // Mudra left one in a file that only this user can read
    NSString *file = KitTestDir() ? [KitTestDir() stringByAppendingPathComponent:@"Mudra/code.plist"] : KitPath(@"/var/mobile/Library/Mudra/code.plist");
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:file];
    if (!d) return;
    unlink(file.fileSystemRepresentation);
    if (!KitBool(@"enabled", YES) || !KitBool(@"codes", YES) || gLines.count == 0 || KitNow() - [d[@"at"] doubleValue] > 30) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{ @"code": [d[@"code"] description] ?: @"", @"from": [d[@"from"] description] ?: @"" } options:0 error:nil];
    if (json) SetuSendAll(SetuCode, json, @"code");
}

#pragma mark - what comes in

static void SetuCame(SetuLine *line, SetuKind kind, NSData *data) {
    if (kind == SetuHello) {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSString *name = [d isKindOfClass:NSDictionary.class] ? d[@"name"] : nil;
        if ([name isKindOfClass:NSString.class] && name.length && name.length < 64) line.name = name;
        SetuShow();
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

static void SetuServe(int sock) {                              // a thread per connection, ends with it
    SetuLine *line = [[SetuLine alloc] initWithSocket:sock];
    BOOL ok = [line greetWithKey:gKey];
    dispatch_sync(dispatch_get_main_queue(), ^{
        gGuests--;
        if (!ok) { KitLog(@"a connection without the right key was refused"); return; }
        for (SetuLine *old in [gLines copy]) [old hangUp];     // one PC: the new connection replaces the old one
        [gLines removeAllObjects];
        [gLines addObject:line];
        KitLog(@"connected");
        SetuShow();
        if (gHeld && KitNow() - gHeldAt < 600) SetuSendItem(gHeld);
        gHeld = nil;
    });
    if (!ok) { [line hangUp]; return; }
    for (;;) {
        @autoreleasepool {
            SetuKind kind = 0;
            NSData *data = [line receive:&kind];
            if (!data) break;
            if (kind == SetuPing) [line send:SetuPong data:nil];
            else dispatch_async(dispatch_get_main_queue(), ^{ SetuCame(line, kind, data); });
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
    // the old sockets are closed a moment later
    KitAfter(0.3, ^{
        int s = SetuListen(SOCK_STREAM, wifi);
        if (s < 0) { KitStatus(@"state", @"The port is taken"); KitAfter(30, ^{ if (!gDoor) SetuOpenDoor(); }); return; }
        gDoor = SetuSource(s, ^{
            int c = accept(s, NULL, NULL);
            if (c < 0) return;
            if (gGuests >= 4) { close(c); return; }            // strangers do not pile up
            int on = 1;
            fcntl(c, F_SETFL, 0);
            setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
            gGuests++;
            NSThread *t = [[NSThread alloc] initWithBlock:^{ SetuServe(c); }];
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
        if (!gKey) SetuNewKey();
        gLines = [NSMutableArray array];
        SetuPasteStart(^(SetuItem *item) { SetuCopied(item); });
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
