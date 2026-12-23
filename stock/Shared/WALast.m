/*  WALast.m — the last replies, kept for ten minutes.

    Replies cost money, and up to 1.0.19 they were gone once the keyboard closed: iOS ends a keyboard's process
    whenever it likes, and replies that came in after it had closed were thrown away. So the last set is kept in
    memory and in one small file in this process's own Caches folder: never backed up, and no one can read it while
    the phone is locked. The next set replaces it. After ten minutes it is deleted, the first time Wingman looks at
    it again.

    The app's "Try it here" and the keyboard are two processes, so each keeps its own. Nothing of it is logged. */

#import "WAShared.h"

static NSTimeInterval const kWALastFor = 600;

static WALast *gLast;
static BOOL gRead;                       // the file has been looked at since this process started

@implementation WALast

+ (NSString *)path {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
                    ?: NSTemporaryDirectory();
    return [dir stringByAppendingPathComponent:@"wa-last-replies"];
}

+ (WALast *)_from:(NSData *)d {
    if (!d.length) return nil;
    id p = [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:NULL];
    if (![p isKindOfClass:[NSDictionary class]]) return nil;
    NSMutableArray<NSString *> *replies = [NSMutableArray array];
    id list = p[@"replies"], at = p[@"at"], typed = p[@"typed"];
    if ([list isKindOfClass:[NSArray class]])
        for (id r in list) if ([r isKindOfClass:[NSString class]] && [r length]) [replies addObject:r];
    NSInteger mode = [p[@"mode"] integerValue], style = [p[@"style"] integerValue];
    if (!replies.count || ![at isKindOfClass:[NSDate class]] || mode < 0 || mode >= (NSInteger)WMReplyModeCount) return nil;
    WALast *l = [WALast new];
    l.replies = replies;
    l.mode = (WMReplyMode)mode;
    l.longer = [p[@"longer"] boolValue];
    l.photoStyle = (style < 0 || style >= (NSInteger)[WAVibes photoStyleLabels].count) ? 0 : style;
    l.at = at;
    l.typed = [typed isKindOfClass:[NSString class]] ? typed : nil;
    return l;
}

+ (WALast *)current {
    if (!gRead) {
        NSData *d = [NSData dataWithContentsOfFile:[self path]];
        // A file that is there and cannot be read: the phone is locked. It is tried again the next time.
        gRead = d != nil || ![[NSFileManager defaultManager] fileExistsAtPath:[self path]];
        if (gRead) gLast = [self _from:d];
        if (d && !gLast) [self forget];                         // not one of ours: no use to anyone
    }
    NSTimeInterval age = gLast ? -[gLast.at timeIntervalSinceNow] : 0;
    if (age < -60 || age > kWALastFor) [self forget];           // (below 0: the phone's clock was set back)
    return gLast;
}

- (void)keep {
    if (!self.replies.count) { [WALast forget]; return; }
    gRead = YES;
    gLast = self;
    NSMutableDictionary *p = [NSMutableDictionary dictionary];
    p[@"replies"] = self.replies;
    p[@"mode"] = @((NSInteger)self.mode);
    p[@"longer"] = @(self.longer);
    p[@"style"] = @(self.photoStyle);
    p[@"at"] = self.at ?: [NSDate date];
    p[@"typed"] = self.typed;
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:p format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    // "unless open": replies that come in just after the phone was locked can still be written
    [d writeToFile:[WALast path] options:(NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUnlessOpen) error:NULL];
}

+ (void)forget {
    gRead = YES;
    gLast = nil;
    [[NSFileManager defaultManager] removeItemAtPath:[self path] error:NULL];
}

+ (void)selfTestStartAnew { gRead = NO; gLast = nil; }

@end
