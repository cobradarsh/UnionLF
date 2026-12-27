/*  MudraIOS.m — hands a code to iOS the way a code from Messages reaches it, so that the keyboard offers it.

    imagent (the Messages service) keeps the list of codes that are valid now and tells the keyboards about it. Its
    connection has a message for a code from outside, simulateOneTimeCodeArriving:, and SpringBoard may use that
    connection. iOS itself lets the code expire. Nothing is stored and no other process learns of it.

    While iOS connects, even the question "are you connected?" waits. So everything here runs on a queue of its own:
    SpringBoard's main thread never waits for imagent.                                                               */

#import "Mudra.h"
#import <dlfcn.h>

static id gLine;                                               // IMOneTimeCodeAccelerator: holds the connection open
static NSMutableSet<NSString *> *gWaiting;                     // guids of codes that iOS has not answered yet

static dispatch_queue_t MudraQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.adarsh.mudra.keyboard", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
    return q;
}

static void MudraLater(double seconds, dispatch_block_t block) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), MudraQueue(), block); }

static void MudraAnswer(NSString *guid, NSString *how) {       // the first answer counts
    if (![gWaiting containsObject:guid]) return;
    [gWaiting removeObject:guid];
    KitLog(@"keyboard bar: %@", how);
}

static id MudraController(void) {
    Class c = NSClassFromString(@"IMDaemonController");
    if (!c) {
        dlopen("/System/Library/PrivateFrameworks/IMCore.framework/IMCore", RTLD_LAZY);
        c = NSClassFromString(@"IMDaemonController");
    }
    return KitMsg(c, @"sharedInstance");
}

static BOOL MudraOpenLine(void) {
    if (gLine) return YES;
    Class c = NSClassFromString(@"IMOneTimeCodeAccelerator");
    SEL init = NSSelectorFromString(@"initWithBlockForUpdates:");
    if (!c || ![c instancesRespondToSelector:init]) return NO;
    void (^changed)(id) = ^(id codes) {                        // iOS says which codes are valid now
        NSArray *list = [codes isKindOfClass:NSArray.class] ? codes : codes ? @[ codes ] : @[];
        dispatch_async(MudraQueue(), ^{
            KitLog(@"keyboard bar: %lu valid codes in iOS", (unsigned long)list.count);
            for (id one in list) {
                NSString *guid = [one isKindOfClass:NSDictionary.class] ? one[@"guid"] : KitStr(one, @"guid");
                if ([guid isKindOfClass:NSString.class]) MudraAnswer(guid, @"iOS has it");
            }
        });
    };
    id made = ((id (*)(id, SEL))objc_msgSend)((id)c, @selector(alloc));
    gLine = ((id (*)(id, SEL, id))objc_msgSend)(made, init, changed);
    return gLine != nil;
}

static void MudraSend(NSDictionary *what, int triesLeft) {
    NSString *guid = what[@"guid"];
    id ctl = MudraController();
    BOOL there = KitBoolMsg(ctl, @"isConnected", NO);
    if (!there && triesLeft > 0) { MudraLater(0.25, ^{ MudraSend(what, triesLeft - 1); }); return; }
    if ([what[@"timeStamp"] timeIntervalSinceNow] < -60) { MudraAnswer(guid, @"iOS was not there for a minute, not sent"); return; }
    if (!there) KitLog(@"keyboard bar: no connection yet, sending all the same");
    id to = KitMsg(ctl, @"remoteDaemon") ?: ctl;
    SEL s = NSSelectorFromString(@"simulateOneTimeCodeArriving:");
    if (![to methodSignatureForSelector:s]) { MudraAnswer(guid, @"not possible here"); return; }
    @try { ((void (*)(id, SEL, id))objc_msgSend)(to, s, what); }
    @catch (NSException *e) { MudraAnswer(guid, [@"sending threw " stringByAppendingString:e.reason ?: @"?"]); return; }
    MudraLater(5, ^{ MudraAnswer(guid, @"no answer from iOS"); });
}

void MudraGiveToIOS(MudraCode *code, NSString *from) {
    NSString *guid = [@"MUDRA-" stringByAppendingString:NSUUID.UUID.UUIDString];
    NSMutableDictionary *what = [@{ @"code": code.code, @"displayCode": code.shown, @"handle": from, @"guid": guid, @"timeStamp": [NSDate date] } mutableCopy];
    if (code.domain) {                                         // with both of these the keyboard offers it for that site only
        what[@"domain"] = code.domain;
        what[@"machineReadableCode"] = code.code;
    }
    dispatch_async(MudraQueue(), ^{
        if (!gWaiting) gWaiting = [NSMutableSet set];
        [gWaiting addObject:guid];
        if (!MudraController() || !MudraOpenLine()) { MudraAnswer(guid, @"not possible here"); return; }
        MudraSend(what, 12);
    });
}
