/*  MudraIOS.m — hands a code to iOS the way a code from Messages reaches it, so that the keyboard offers it.

    imagent (the Messages service) keeps the list of codes that are valid now and tells the keyboards about it. Its
    connection has a message for a code from outside, simulateOneTimeCodeArriving:, and SpringBoard may use that
    connection. iOS itself lets the code expire. Nothing is stored and no other process learns of it.                */

#import "Mudra.h"
#import <dlfcn.h>

static id gLine;                                               // IMOneTimeCodeAccelerator: holds the connection open
static NSMutableDictionary<NSString *, void (^)(BOOL)> *gWaiting;   // guid -> who wants to know

static id MudraController(void) {
    Class c = NSClassFromString(@"IMDaemonController");
    if (!c) {
        dlopen("/System/Library/PrivateFrameworks/IMCore.framework/IMCore", RTLD_LAZY);
        c = NSClassFromString(@"IMDaemonController");
    }
    return KitMsg(c, @"sharedInstance");
}

static void MudraAnswer(NSString *guid, BOOL ok) {
    void (^tell)(BOOL) = gWaiting[guid];
    if (!tell) return;
    [gWaiting removeObjectForKey:guid];
    tell(ok);
}

static BOOL MudraOpenLine(void) {
    if (gLine) return YES;
    Class c = NSClassFromString(@"IMOneTimeCodeAccelerator");
    SEL init = NSSelectorFromString(@"initWithBlockForUpdates:");
    if (!c || ![c instancesRespondToSelector:init]) return NO;
    void (^changed)(id) = ^(id codes) {                        // iOS says which codes are valid now
        NSArray *list = [codes isKindOfClass:NSArray.class] ? codes : codes ? @[ codes ] : @[];
        dispatch_async(dispatch_get_main_queue(), ^{
            KitLog(@"keyboard bar: %lu valid codes in iOS", (unsigned long)list.count);
            for (id one in list) {
                NSString *guid = [one isKindOfClass:NSDictionary.class] ? one[@"guid"] : KitStr(one, @"guid");
                if ([guid isKindOfClass:NSString.class]) MudraAnswer(guid, YES);
            }
        });
    };
    id made = ((id (*)(id, SEL))objc_msgSend)((id)c, @selector(alloc));
    gLine = ((id (*)(id, SEL, id))objc_msgSend)(made, init, changed);
    return gLine != nil;
}

static void MudraSend(NSDictionary *what, int triesLeft) {
    id ctl = MudraController();
    SEL s = NSSelectorFromString(@"simulateOneTimeCodeArriving:");
    if (!KitBoolMsg(ctl, @"isConnected", NO) && triesLeft > 0) { KitAfter(0.25, ^{ MudraSend(what, triesLeft - 1); }); return; }
    if (!KitBoolMsg(ctl, @"isConnected", NO)) KitLog(@"keyboard bar: no connection yet, sending all the same");
    id to = KitMsg(ctl, @"remoteDaemon") ?: ctl;
    if (![to methodSignatureForSelector:s]) { KitLog(@"iOS has no way in for codes"); MudraAnswer(what[@"guid"], NO); return; }
    @try { ((void (*)(id, SEL, id))objc_msgSend)(to, s, what); }
    @catch (NSException *e) { KitLog(@"handing over threw %@", e.reason); MudraAnswer(what[@"guid"], NO); }
}

BOOL MudraGiveToIOS(MudraCode *code, NSString *from, void (^accepted)(BOOL)) {
    if (!MudraController() || !MudraOpenLine()) return NO;
    NSString *guid = [@"MUDRA-" stringByAppendingString:NSUUID.UUID.UUIDString];
    NSMutableDictionary *what = [@{ @"code": code.code, @"displayCode": code.shown, @"handle": from, @"guid": guid, @"timeStamp": [NSDate date] } mutableCopy];
    if (code.domain) what[@"domain"] = code.domain;
    if (!gWaiting) gWaiting = [NSMutableDictionary dictionary];
    if (accepted) {
        gWaiting[guid] = accepted;
        KitAfter(8, ^{ MudraAnswer(guid, NO); });
    }
    MudraSend(what, 12);
    return YES;
}
