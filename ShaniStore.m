/*  ShaniStore.m — where Shani keeps its files, and how they are read. In both libraries.

    <Library>/Shani/state.plist         which apps are on the list, what is held, until when.
                                        Written by SpringBoard only; Settings reads it.
    <Library>/Shani/log/<app>.jsonl     the notification log of one app: a line per notification,
                                        oldest first, each new one added at the end.
                                        Written by SpringBoard; Settings reads it and may delete it.
    <Library>/Shani/log/<app>.plist     the same log as Shani 1.0.0 kept it; read, never written.
    <Library>/Logs/Shani.log            the debug log (what Shani did, no notification text)

    Nothing in this file writes: ShaniDisk.m does, in SpringBoard.

    On the phone <Library> is /var/mobile/Library. In the simulator it is the folder named by
    SHANI_DIR, so a test can read everything.                                                  */

#import "Shani.h"

static NSString *ShaniBase(BOOL *fromEnv) {
#if TARGET_OS_SIMULATOR
    const char *env = getenv("SHANI_DIR");
    if (env && env[0]) { if (fromEnv) *fromEnv = YES; return @(env); }
    if (fromEnv) *fromEnv = NO;
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library"];
#else
    if (fromEnv) *fromEnv = NO;
    return @"/var/mobile/Library";
#endif
}

NSString *ShaniDataDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dir = [ShaniBase(NULL) stringByAppendingPathComponent:@"Shani"];
        [[NSFileManager defaultManager] createDirectoryAtPath:[dir stringByAppendingPathComponent:@"log"]
                                  withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return dir;
}

NSString *ShaniLogDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        BOOL fromEnv = NO;
        NSString *base = ShaniBase(&fromEnv);
        dir = fromEnv ? base : [base stringByAppendingPathComponent:@"Logs"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return dir;
}

NSString *ShaniStatePath(void) {
    return [ShaniDataDir() stringByAppendingPathComponent:@"state.plist"];
}

static NSString *ShaniFileName(NSString *bundleID) {
    NSMutableString *name = [NSMutableString string];
    for (NSUInteger i = 0; i < bundleID.length && i < 120; i++) {
        unichar c = [bundleID characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
        [name appendFormat:@"%C", (unichar)(ok ? c : '_')];
    }
    if (name.length == 0) [name appendString:@"_"];
    return name;
}

static NSString *ShaniNotePath(NSString *bundleID, NSString *extension) {
    NSString *file = [ShaniFileName(bundleID ?: @"") stringByAppendingPathExtension:extension];
    return [[ShaniDataDir() stringByAppendingPathComponent:@"log"] stringByAppendingPathComponent:file];
}

NSString *ShaniNoteLogPath(NSString *bundleID) { return ShaniNotePath(bundleID, @"jsonl"); }
NSString *ShaniOldNoteLogPath(NSString *bundleID) { return ShaniNotePath(bundleID, @"plist"); }

#pragma mark - an app's notification log

/*  One JSON object per line, added at the end of the file and never changed in place:

      {"t":…,"id":"…","title":"…","sub":"…","msg":"…","st":1,"due":…}     a notification
      {"u":["id",…],"f":{"st":2,"rel":…},"h":true}                        the lines with these ids
                                                                          get these fields ("h": only
                                                                          those still marked as held)

    Reading plays the lines back in order. A line that changes others takes their "due" away
    unless it sets one. The file 1.0.0 kept (a property list, written anew for every
    notification) is read first when it is still there; ShaniDisk.m folds it into the .jsonl the
    next time it shortens the log.                                                              */

// Text and numbers only, so a line can always be written as JSON.
static NSMutableDictionary *ShaniPlainFields(NSDictionary *raw) {
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:raw.count];
    for (id key in raw) {
        id value = raw[key];
        if (![key isKindOfClass:NSString.class]) continue;
        if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) out[key] = value;
    }
    return out;
}

NSData *ShaniNoteLine(NSDictionary *record) {
    @try {
        if (![NSJSONSerialization isValidJSONObject:record]) return nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:record options:0 error:nil];
        if (json.length == 0 || memchr(json.bytes, '\n', json.length)) return nil;
        NSMutableData *line = [json mutableCopy];
        [line appendBytes:"\n" length:1];
        return line;
    } @catch (__unused id e) {}
    return nil;
}

NSMutableArray<NSMutableDictionary *> *ShaniReplayNoteLog(NSString *bundleID, ShaniLogShape *shape) {
    NSMutableArray<NSMutableDictionary *> *all = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSMutableArray<NSMutableDictionary *> *> *byID = [NSMutableDictionary dictionary];
    ShaniLogShape s;
    memset(&s, 0, sizeof(s));
    void (^add)(NSDictionary *) = ^(NSDictionary *raw) {
        NSMutableDictionary *e = ShaniPlainFields(raw);
        [all addObject:e];
        NSString *nid = e[@"id"];
        if (![nid isKindOfClass:NSString.class]) return;
        NSMutableArray *same = byID[nid];
        if (!same) { same = [NSMutableArray array]; byID[nid] = same; }
        [same addObject:e];
    };

    NSString *oldPath = ShaniOldNoteLogPath(bundleID);
    if ([[NSFileManager defaultManager] fileExistsAtPath:oldPath]) {
        s.hasOld = YES;
        NSArray *old = [NSArray arrayWithContentsOfFile:oldPath];
        if ([old isKindOfClass:NSArray.class]) {
            for (id item in old) if ([item isKindOfClass:NSDictionary.class]) { add(item); s.entries++; }
        }
    }

    NSData *data = [NSData dataWithContentsOfFile:ShaniNoteLogPath(bundleID)];
    s.bytes = data.length;
    const char *p = data.bytes, *end = p + data.length;
    while (p && p < end) {
        const char *nl = memchr(p, '\n', (size_t)(end - p));
        if (!nl) { s.tornTail = YES; nl = end; }          // cut off in the middle of a line (power lost): it will not parse
        if (nl > p) {
            id obj = nil;
            @try {
                obj = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytesNoCopy:(void *)p length:(NSUInteger)(nl - p) freeWhenDone:NO]
                                                      options:0 error:nil];
            } @catch (__unused id e) {}
            if ([obj isKindOfClass:NSDictionary.class]) {
                NSDictionary *d = obj;
                if ([d[@"u"] isKindOfClass:NSArray.class]) {
                    NSDictionary *fields = [d[@"f"] isKindOfClass:NSDictionary.class] ? ShaniPlainFields(d[@"f"]) : @{};
                    BOOL onlyHeld = [d[@"h"] respondsToSelector:@selector(boolValue)] && [d[@"h"] boolValue];
                    for (id nid in (NSArray *)d[@"u"]) {
                        if (![nid isKindOfClass:NSString.class]) continue;
                        for (NSMutableDictionary *e in byID[nid]) {
                            if (onlyHeld && [e[@"st"] integerValue] != ShaniFateHeld) continue;
                            [e addEntriesFromDictionary:fields];
                            if (!fields[@"due"]) [e removeObjectForKey:@"due"];
                        }
                    }
                    s.updates++;
                } else if ([d[@"id"] isKindOfClass:NSString.class]) {
                    add(d);
                    s.entries++;
                }
            }
        }
        p = nl + 1;
    }
    if (shape) *shape = s;
    return all;
}

NSArray<NSDictionary *> *ShaniReadNoteLog(NSString *bundleID) {
    NSMutableArray<NSMutableDictionary *> *all = ShaniReplayNoteLog(bundleID, NULL);
    NSUInteger limit = (NSUInteger)[ShaniSettings shared].logLimit;
    if (all.count > limit) [all removeObjectsInRange:NSMakeRange(0, all.count - limit)];
    return all;
}

void ShaniRemoveNoteLog(NSString *bundleID) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:ShaniNoteLogPath(bundleID) error:nil];
    [fm removeItemAtPath:ShaniOldNoteLogPath(bundleID) error:nil];
}

NSArray<NSString *> *ShaniAppsWithNoteLogs(void) {
    NSString *dir = [ShaniDataDir() stringByAppendingPathComponent:@"log"];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSString *file in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil] ?: @[]) {
        NSString *ext = file.pathExtension, *name = file.stringByDeletingPathExtension;
        if (([ext isEqualToString:@"jsonl"] || [ext isEqualToString:@"plist"]) && ![out containsObject:name]) [out addObject:name];
    }
    [out sortUsingSelector:@selector(caseInsensitiveCompare:)];
    return out;
}

NSDictionary *ShaniReadState(void) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:ShaniStatePath()];
    return [d isKindOfClass:NSDictionary.class] ? d : @{};
}

NSString *ShaniClockText(double epoch) {
    if (epoch <= 0) return @"";
    static NSDateFormatter *today, *other;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        today = [NSDateFormatter new];
        today.dateStyle = NSDateFormatterNoStyle;
        today.timeStyle = NSDateFormatterShortStyle;
        other = [NSDateFormatter new];
        [other setLocalizedDateFormatFromTemplate:@"dMMMjmm"];
    });
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:epoch];
    return [([[NSCalendar currentCalendar] isDateInToday:date] ? today : other) stringFromDate:date] ?: @"";
}

NSString *ShaniPeriodText(NSInteger minutes) {
    if (minutes < 1) minutes = 1;
    if (minutes % 1440 == 0) return minutes == 1440 ? @"1 day" : [NSString stringWithFormat:@"%ld days", (long)(minutes / 1440)];
    if (minutes % 60 == 0) return minutes == 60 ? @"1 hour" : [NSString stringWithFormat:@"%ld hours", (long)(minutes / 60)];
    if (minutes < 60) return minutes == 1 ? @"1 minute" : [NSString stringWithFormat:@"%ld minutes", (long)minutes];
    return [NSString stringWithFormat:@"%ld h %ld min", (long)(minutes / 60), (long)(minutes % 60)];
}

NSString *ShaniFateText(NSDictionary *entry) {
    NSInteger fate = [entry[@"st"] respondsToSelector:@selector(integerValue)] ? [entry[@"st"] integerValue] : 0;
    double rel = [entry[@"rel"] respondsToSelector:@selector(doubleValue)] ? [entry[@"rel"] doubleValue] : 0;
    double due = [entry[@"due"] respondsToSelector:@selector(doubleValue)] ? [entry[@"due"] doubleValue] : 0;
    switch (fate) {
        case ShaniFateHeld:      return due > 0 ? [NSString stringWithFormat:@"Held · comes up %@", ShaniClockText(due)] : @"Held";
        case ShaniFateReleased:  return rel > 0 ? [NSString stringWithFormat:@"Held · shown %@", ShaniClockText(rel)] : @"Held · shown";
        case ShaniFateLogOnly:   return @"Held · kept in this log only";
        case ShaniFateWithdrawn: return @"Held · taken back by the app";
        case ShaniFateTapped:    return @"You tapped Shani on this one";
        case ShaniFateCritical:  return @"Critical alert · shown at once";
        default:                 return @"Shown at once";
    }
}

NSArray<NSString *> *ShaniCleanList(id raw) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    if (![raw isKindOfClass:NSArray.class]) return out;
    for (id item in (NSArray *)raw) {
        if (![item isKindOfClass:NSString.class] || [item length] == 0 || [out containsObject:item]) continue;
        [out addObject:item];
    }
    return out;
}
