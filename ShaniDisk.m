/*  ShaniDisk.m — the only place in SpringBoard where Shani's data files are written.

    Shani 1.0.0 wrote state.plist and an app's whole log anew for every notification that
    passed the hook. On the phone it was made for that was about 200 KB a time, and iOS hands
    every held notification out again after a respring: 120 of them, 22 MB, to write down
    what was already written. This file replaces all of that with four rules.

    1. Nothing is written when nothing changed. A held notification handed out again has its
       line (the lines marked as held are kept in memory per app: `held`), and a state that is
       what the file says is not written again.
    2. A notification costs its own line, added at the end of the app's .jsonl (ShaniStore.m).
       What happens to it later (shown, taken back, kept in the log only) is one more short
       line naming it. The log is written anew only to shorten it, once it has half as many
       lines again as the limit.
    3. Things wait a little and go together: lines 2 s, a hold that opened or ended, a tap or
       a change of the list 1 s, a state change that only alters the number of held
       notifications Settings shows 5 minutes. While Settings shows one of Shani's pages
       (SHANI_NOTE_SYNC) everything waiting is written at once, and for two minutes after
       within half a second.
    4. Every write is charged, in whole memory pages, to the allowance in ShaniCore.m. What
       does not fit waits in memory until it does. Only three things are written regardless:
       what Settings or a test asks for, and lines once 256 KB of them are waiting.

    What can be lost if SpringBoard dies: the last seconds of log lines (a held notification
    is handed out again and gets its line then), and up to 5 minutes of the held count.
    Everything here runs on one serial queue.                                                   */

#import "Shani.h"
#import <errno.h>
#import <fcntl.h>
#import <notify.h>
#import <sys/stat.h>
#import <unistd.h>

static const double kLinesWait = 2.0;
static const double kUrgentWait = 1.0;
static const double kLazyWait = 300.0;
static const double kLookingWait = 0.5;
static const double kLookingFor = 120.0;
static const NSUInteger kPendingMost = 256 * 1024;

@interface ShaniNoteFile : NSObject {
@public
    NSString *bid, *path, *oldPath;
    NSMutableDictionary<NSString *, NSNumber *> *held;   // lines marked as held: identifier → when it is due
    NSMutableSet<NSString *> *shown;                     // identifiers with a "shown at once" or "critical" line
    NSMutableData *pending;                              // lines not yet in the file
    NSUInteger entries, updates;                         // lines in the files, the waiting ones included
    unsigned long long bytes;                            // size of the .jsonl as this process knows it
    BOOL hasOld, tornTail;
}
@end

@implementation ShaniNoteFile
@end

static NSMutableDictionary<NSString *, ShaniNoteFile *> *gFiles;
static NSUInteger gPendingBytes;
static double gLinesDue;                  // awake time at which the waiting lines are written; 0: none wait
static BOOL gStateKnown;
static NSDictionary *gStateOnDisk;        // "apps" as the file has it; nil: no file
static NSDictionary *gStateWaiting;       // "apps" to be written; nil: nothing waits
static double gStateDue;
static double gLookingUntil;
static dispatch_source_t gTimer;

static dispatch_queue_t ShaniStoreQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.adarsh.shani.store", DISPATCH_QUEUE_SERIAL); });
    return q;
}

static BOOL ShaniLooking(void) {
    return ShaniUptime() < gLookingUntil;
}

static void ShaniDiskRun(BOOL everything);

// One timer for whatever is due first.
static void ShaniDiskArm(void) {
    double next = gLinesDue;
    if (gStateWaiting && (next == 0 || gStateDue < next)) next = gStateDue;
    if (!gTimer) {
        if (next == 0) return;
        gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, ShaniStoreQueue());
        if (!gTimer) return;
        dispatch_source_set_event_handler(gTimer, ^{ ShaniDiskRun(NO); });
        dispatch_source_set_timer(gTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        dispatch_resume(gTimer);
    }
    if (next == 0) {
        dispatch_source_set_timer(gTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
        return;
    }
    double delay = MAX(0.05, next - ShaniUptime());
    dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), DISPATCH_TIME_FOREVER,
                              (uint64_t)(MIN(30.0, MAX(0.1, delay * 0.1)) * NSEC_PER_SEC));
}

#pragma mark - an app's log

static void ShaniNoteFileIndex(ShaniNoteFile *f, NSArray<NSDictionary *> *all) {
    f->held = [NSMutableDictionary dictionary];
    f->shown = [NSMutableSet set];
    for (NSDictionary *e in all) {
        NSString *nid = e[@"id"];
        if (![nid isKindOfClass:NSString.class] || nid.length == 0) continue;
        NSInteger fate = [e[@"st"] integerValue];
        if (fate == ShaniFateHeld) f->held[nid] = @([e[@"due"] doubleValue]);
        else if (fate == ShaniFateShown || fate == ShaniFateCritical) [f->shown addObject:nid];
    }
}

// The file is read once per app after SpringBoard starts, to know which lines are there.
static ShaniNoteFile *ShaniNoteFileFor(NSString *bid) {
    if (!gFiles) gFiles = [NSMutableDictionary dictionary];
    ShaniNoteFile *f = gFiles[bid];
    if (f) return f;
    f = [ShaniNoteFile new];
    f->bid = [bid copy];
    f->path = ShaniNoteLogPath(bid);
    f->oldPath = ShaniOldNoteLogPath(bid);
    ShaniLogShape shape;
    memset(&shape, 0, sizeof(shape));
    ShaniNoteFileIndex(f, ShaniReplayNoteLog(bid, &shape));
    f->entries = shape.entries;
    f->updates = shape.updates;
    f->bytes = shape.bytes;
    f->hasOld = shape.hasOld;
    f->tornTail = shape.tornTail;
    gFiles[bid] = f;
    return f;
}

// Text that cannot be put into UTF-8 as it is (half of a character pair) loses the part that cannot.
static NSDictionary *ShaniSafeRecord(NSDictionary *record) {
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:record.count];
    for (id key in record) {
        id value = record[key];
        if ([value isKindOfClass:NSString.class]) {
            NSData *utf8 = [(NSString *)value dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
            value = utf8 ? ([[NSString alloc] initWithData:utf8 encoding:NSUTF8StringEncoding] ?: @"") : @"";
        } else if ([value isKindOfClass:NSNumber.class]) {
            double d = [value doubleValue];
            if (isnan(d) || isinf(d)) value = @0;
        }
        if ([key isKindOfClass:NSString.class]) out[key] = value;
    }
    return out;
}

static void ShaniNoteFileAdd(ShaniNoteFile *f, NSDictionary *record, BOOL isEntry) {
    NSData *line = ShaniNoteLine(record) ?: ShaniNoteLine(ShaniSafeRecord(record));
    if (!line) {
        ShaniLog(@"log of %@: a line could not be put into words and is left out", f->bid);
        return;
    }
    if (!f->pending) f->pending = [NSMutableData data];
    [f->pending appendData:line];
    gPendingBytes += line.length;
    if (isEntry) f->entries++; else f->updates++;
    if (gLinesDue == 0) gLinesDue = ShaniUptime() + (ShaniLooking() ? kLookingWait : kLinesWait);
    if (gPendingBytes > kPendingMost) ShaniDiskRun(NO); else ShaniDiskArm();
}

static BOOL ShaniWriteAll(int fd, const void *bytes, size_t length) {
    const char *p = bytes;
    while (length > 0) {
        ssize_t n = write(fd, p, length);
        if (n < 0) { if (errno == EINTR) continue; return NO; }
        p += n;
        length -= (size_t)n;
    }
    return YES;
}

// The log written anew with its newest lines only, once it has grown half as long again as the
// limit: one whole-file write per (limit / 2) notifications instead of one per notification.
static void ShaniNoteFileShorten(ShaniNoteFile *f, BOOL whateverTheAllowance) {
    NSUInteger limit = (NSUInteger)[ShaniSettings shared].logLimit;
    NSUInteger slack = MAX((NSUInteger)50, limit / 2);
    BOOL due = f->entries > limit + slack || f->updates > 2 * limit + 100 || f->bytes > 2 * 1024 * 1024;
    if (!due) return;
    BOOL overdue = f->entries > limit + 2 * slack || f->updates > 4 * limit + 200 || f->bytes > 4 * 1024 * 1024;
    ShaniLogShape shape;
    memset(&shape, 0, sizeof(shape));
    NSMutableArray<NSMutableDictionary *> *all = ShaniReplayNoteLog(f->bid, &shape);
    if (all.count > limit) [all removeObjectsInRange:NSMakeRange(0, all.count - limit)];
    NSMutableData *out = [NSMutableData data];
    NSMutableArray<NSDictionary *> *kept = [NSMutableArray arrayWithCapacity:all.count];
    for (NSMutableDictionary *e in all) {
        NSData *line = ShaniNoteLine(e) ?: ShaniNoteLine(ShaniSafeRecord(e));
        if (!line) continue;
        [out appendData:line];
        [kept addObject:e];
    }
    if (!overdue && !whateverTheAllowance && ShaniBudgetWait(ShaniPageCost(out.length)) > 0) return;      // at a later line, then
    NSError *error = nil;
    if (![out writeToFile:f->path options:NSDataWritingAtomic error:&error]) {
        ShaniLog(@"log of %@ could not be shortened: %@", f->bid, error.localizedDescription);
        return;
    }
    [[NSFileManager defaultManager] removeItemAtPath:f->oldPath error:nil];
    ShaniBudgetSpend(ShaniWriteNoteCompact, out.length, ShaniPageCost(out.length));
    ShaniLog(@"log of %@ shortened to %lu line(s), %lu bytes%@", f->bid, (unsigned long)kept.count, (unsigned long)out.length,
             shape.hasOld ? @" (the file 1.0.0 kept is folded in)" : @"");
    ShaniNoteFileIndex(f, kept);
    f->entries = kept.count;
    f->updates = 0;
    f->bytes = out.length;
    f->hasOld = NO;
    f->tornTail = NO;
}

// The waiting lines go to the end of the file. YES when something was written.
static BOOL ShaniNoteFileWrite(ShaniNoteFile *f, BOOL everything) {
    if (f->pending.length == 0) return NO;
    NSData *out = f->pending;
    f->pending = nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    const char *path = f->path.fileSystemRepresentation;
    struct stat st;
    unsigned long long there = stat(path, &st) == 0 ? (unsigned long long)st.st_size : 0;
    // Settings cleared this log (or something else touched the files): what this process believed about them is void
    BOOL changed = there != f->bytes || (f->hasOld && ![fm fileExistsAtPath:f->oldPath]);
    int fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd < 0 && errno == ENOENT) {
        [fm createDirectoryAtPath:f->path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
    }
    if (fd < 0) {
        ShaniLog(@"log of %@: the file cannot be opened (errno %d), %lu bytes of lines are lost", f->bid, errno, (unsigned long)out.length);
        [gFiles removeObjectForKey:f->bid];
        return NO;
    }
    NSUInteger wrote = 0;
    BOOL ok = YES;
    if (f->tornTail && !changed) { ok = ShaniWriteAll(fd, "\n", 1); wrote += 1; }       // after a line that was cut off
    if (ok) { ok = ShaniWriteAll(fd, out.bytes, out.length); wrote += out.length; }
    close(fd);
    ShaniBudgetSpend(ShaniWriteNoteLines, wrote, ShaniAppendCost(there, wrote));
    if (!ok) ShaniLog(@"log of %@: writing failed (errno %d)", f->bid, errno);
    if (changed || !ok) {
        [gFiles removeObjectForKey:f->bid];               // read anew at its next use
        return YES;
    }
    f->bytes += wrote;
    f->tornTail = NO;
    ShaniNoteFileShorten(f, everything);
    return YES;
}

#pragma mark - writing what is due

static void ShaniDiskRun(BOOL everything) {
    double now = ShaniUptime();
    BOOL wrote = NO;

    if (gLinesDue > 0 && (everything || now >= gLinesDue || gPendingBytes > kPendingMost)) {
        NSUInteger cost = 0;
        for (ShaniNoteFile *f in gFiles.allValues) cost += ShaniAppendCost(f->bytes, f->pending.length);
        double wait = (everything || gPendingBytes > kPendingMost) ? 0 : ShaniBudgetWait(cost);
        if (wait > 0) {
            gLinesDue = now + wait;                       // they stay in memory until the allowance has room
        } else {
            for (ShaniNoteFile *f in gFiles.allValues) if (ShaniNoteFileWrite(f, everything)) wrote = YES;
            gLinesDue = 0;
            gPendingBytes = 0;
        }
    }

    if (gStateWaiting && (everything || now >= gStateDue)) {
        if (!gStateKnown) {
            gStateKnown = YES;
            id apps = [[NSFileManager defaultManager] fileExistsAtPath:ShaniStatePath()] ? ShaniReadState()[@"apps"] : nil;
            gStateOnDisk = [apps isKindOfClass:NSDictionary.class] ? apps : nil;
        }
        if (gStateOnDisk && [gStateWaiting isEqualToDictionary:gStateOnDisk]) {
            gStateWaiting = nil;                          // the file says exactly this already
            gStateDue = 0;
        } else {
            NSDictionary *state = @{ @"v": @1, @"saved": @(ShaniNow()), @"apps": gStateWaiting };
            NSData *data = nil;
            @try { data = [NSPropertyListSerialization dataWithPropertyList:state format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil]; }
            @catch (__unused id e) {}
            double wait = (everything || !data) ? 0 : ShaniBudgetWait(ShaniPageCost(data.length));
            if (wait > 0) {
                gStateDue = now + wait;
            } else {
                if (data && [data writeToFile:ShaniStatePath() options:NSDataWritingAtomic error:nil]) {
                    ShaniBudgetSpend(ShaniWriteState, data.length, ShaniPageCost(data.length));
                    gStateOnDisk = gStateWaiting;
                    wrote = YES;
                } else {
                    ShaniLog(@"state.plist could not be written");
                }
                gStateWaiting = nil;
                gStateDue = 0;
            }
        }
    }

    if (wrote) notify_post(SHANI_NOTE_CHANGED);           // Settings reads the files again
    ShaniDiskArm();
}

#pragma mark - from the engine

void ShaniDiskLog(NSString *bundleID, NSDictionary *entry) {
    if (bundleID.length == 0 || !entry) return;
    dispatch_async(ShaniStoreQueue(), ^{
        ShaniBudgetAsked(ShaniWriteNoteLines);
        ShaniNoteFile *f = ShaniNoteFileFor(bundleID);
        NSString *nid = [entry[@"id"] isKindOfClass:NSString.class] ? entry[@"id"] : @"";
        NSInteger fate = [entry[@"st"] integerValue];
        if (nid.length && fate == ShaniFateHeld) {
            NSNumber *was = f->held[nid];
            double due = [entry[@"due"] doubleValue];
            f->held[nid] = @(due);
            if (was) {
                // iOS handed a held notification out again after a respring: its line is there, with the time it first came
                double moved = was.doubleValue - due;
                if (moved > -1.0 && moved < 1.0) return;
                ShaniNoteFileAdd(f, @{ @"u": @[ nid ], @"f": @{ @"due": @(due) }, @"h": @YES }, NO);
                return;
            }
        } else if (nid.length && (fate == ShaniFateShown || fate == ShaniFateCritical)) {
            if ([f->shown containsObject:nid]) return;    // shown, written down, and handed out again after a respring
            [f->shown addObject:nid];
        }
        ShaniNoteFileAdd(f, entry, YES);
    });
}

// The lines with these identifiers get new fields; with `onlyHeld`, only those still marked as held.
void ShaniDiskUpdate(NSString *bundleID, NSArray<NSString *> *identifiers, NSDictionary *fields, BOOL onlyHeld) {
    if (bundleID.length == 0 || identifiers.count == 0 || fields.count == 0) return;
    dispatch_async(ShaniStoreQueue(), ^{
        ShaniNoteFile *f = ShaniNoteFileFor(bundleID);
        NSMutableArray<NSString *> *hit = [NSMutableArray array];
        for (NSString *nid in identifiers) {
            if (![nid isKindOfClass:NSString.class] || [hit containsObject:nid]) continue;
            if (!onlyHeld || f->held[nid]) [hit addObject:nid];
        }
        if (hit.count == 0) return;                       // none of them has a line that is waiting for this
        ShaniBudgetAsked(ShaniWriteNoteLines);
        if ([fields[@"st"] respondsToSelector:@selector(integerValue)] && [fields[@"st"] integerValue] != ShaniFateHeld) {
            [f->held removeObjectsForKeys:hit];
        }
        ShaniNoteFileAdd(f, @{ @"u": hit, @"f": fields, @"h": @(onlyHeld) }, NO);
    });
}

void ShaniDiskSaveState(NSDictionary *apps, BOOL urgent) {
    if (!apps) return;
    dispatch_async(ShaniStoreQueue(), ^{
        ShaniBudgetAsked(ShaniWriteState);
        gStateWaiting = apps;
        double due = ShaniUptime() + (ShaniLooking() ? kLookingWait : (urgent ? kUrgentWait : kLazyWait));
        if (gStateDue == 0 || due < gStateDue) gStateDue = due;
        ShaniDiskArm();
    });
}

void ShaniDiskReaderLooking(void) {
    dispatch_async(ShaniStoreQueue(), ^{
        gLookingUntil = ShaniUptime() + kLookingFor;
        ShaniDiskRun(YES);
    });
    ShaniLogFlush();
}

void ShaniDiskFlush(void) {
    dispatch_sync(ShaniStoreQueue(), ^{ ShaniDiskRun(YES); });
    ShaniLogFlush();
}

NSString *ShaniDiskReport(void) {
    __block NSString *mine = @"";
    dispatch_sync(ShaniStoreQueue(), ^{
        NSUInteger waiting = 0, heldLines = 0;
        for (ShaniNoteFile *f in gFiles.allValues) { waiting += f->pending.length; heldLines += f->held.count; }
        mine = [NSString stringWithFormat:@"files=%lu waiting=%lu held_lines=%lu state_waiting=%d looking=%d", (unsigned long)gFiles.count,
                (unsigned long)waiting, (unsigned long)heldLines, gStateWaiting != nil, (int)ShaniLooking()];
    });
    return [NSString stringWithFormat:@"%@ %@", ShaniBudgetReport(), mine];
}
