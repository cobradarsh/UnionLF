/*  SetuShots.m — notices new screenshots. iOS saves them as PNG files in /var/mobile/Media/DCIM/1nnAPPLE. The kernel
    says when a file is added to the newest of these folders; nothing is polled and the photo library is not opened.   */
#import "Setu.h"
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>

static void (^gTaken)(NSString *);
static dispatch_source_t gRoot, gFolder;
static NSString *gWatched;
static double gSince;                                          // files that were changed before this are old
static NSMutableSet<NSString *> *gKnown;

static NSString *SetuDcim(void) {
    const char *test = KitTestDir() ? getenv("SAPTA_DCIM") : NULL;
    return test ? @(test) : @"/var/mobile/Media/DCIM";
}

BOOL SetuIsScreenshot(NSData *d) {
    const uint8_t *b = d.bytes;
    if (d.length < 64 || memcmp(b, "\x89PNG\r\n\x1a\n", 8) != 0) return NO;
    uint32_t w = (uint32_t)b[16] << 24 | (uint32_t)b[17] << 16 | (uint32_t)b[18] << 8 | b[19], h = (uint32_t)b[20] << 24 | (uint32_t)b[21] << 16 | (uint32_t)b[22] << 8 | b[23];
    double ratio = w && h ? (double)MAX(w, h) / MIN(w, h) : 0;
    if (ratio > 2.0 && ratio < 2.3 && MIN(w, h) >= 1000 && MIN(w, h) <= 1400) return YES;      // the whole screen of an iPhone
    return [d rangeOfData:[@"Screenshot" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, d.length)].location != NSNotFound;   // iOS's own note in the file
}

static dispatch_source_t SetuWatch(NSString *path, dispatch_block_t event) {
    int fd = open(path.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) return nil;
    dispatch_source_t s = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME, dispatch_get_main_queue());
    dispatch_source_set_event_handler(s, event);
    dispatch_source_set_cancel_handler(s, ^{ close(fd); });
    dispatch_resume(s);
    return s;
}

static NSString *SetuNewest(void) {
    NSString *best = nil;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:SetuDcim() error:nil]) {
        if (name.length == 8 && [name hasSuffix:@"APPLE"] && (!best || [name compare:best] == NSOrderedDescending)) best = name;
    }
    return best ? [SetuDcim() stringByAppendingPathComponent:best] : nil;
}

static BOOL SetuWhole(NSString *path, off_t size) {            // every PNG ends with the same twelve bytes
    static const uint8_t end[12] = { 0, 0, 0, 0, 'I', 'E', 'N', 'D', 0xAE, 0x42, 0x60, 0x82 };
    uint8_t last[12];
    int fd = open(path.fileSystemRepresentation, O_RDONLY);
    if (fd < 0) return NO;
    BOOL whole = size > 12 && pread(fd, last, 12, size - 12) == 12 && memcmp(last, end, 12) == 0;
    close(fd);
    return whole;
}

static void SetuTake(NSString *path, int looks, off_t was) {   // waits until all of it is written: a size that stands still can be a slow moment
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) return;
    if (st.st_size != was || !SetuWhole(path, st.st_size)) { if (looks < 40) KitAfter(0.4, ^{ SetuTake(path, looks + 1, st.st_size); }); return; }
    NSFileHandle *f = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *start = [f readDataUpToLength:64 * 1024 error:nil];
    [f closeFile];
    if (start && SetuIsScreenshot(start)) gTaken(path);
}

static void SetuLookFor(NSString *folder) {
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
        if (![name.pathExtension.lowercaseString isEqualToString:@"png"] || [name hasPrefix:@"."]) continue;
        NSString *path = [folder stringByAppendingPathComponent:name];
        if ([gKnown containsObject:path]) continue;
        struct stat st;
        if (stat(path.fileSystemRepresentation, &st) != 0) continue;
        if ((double)st.st_ctimespec.tv_sec < gSince) { [gKnown addObject:path]; continue; }
        [gKnown addObject:path];
        SetuTake(path, 0, -1);
    }
}

static void SetuFollow(void) {
    NSString *newest = SetuNewest();
    if (!newest) return;
    if (![newest isEqualToString:gWatched ?: @""]) {
        if (gFolder) dispatch_source_cancel(gFolder);
        gWatched = newest;
        gKnown = [NSMutableSet set];
        gFolder = SetuWatch(newest, ^{ SetuLookFor(newest); });
        KitLog(@"screenshots: watching %@", newest.lastPathComponent);
    }
    SetuLookFor(newest);
}

void SetuShotsStart(void (^taken)(NSString *)) {
    gTaken = [taken copy];
    gSince = KitNow() - 1;
    gRoot = SetuWatch(SetuDcim(), ^{ SetuFollow(); });
    SetuFollow();
    if (!gRoot) KitLog(@"screenshots: no folder to watch");
}
