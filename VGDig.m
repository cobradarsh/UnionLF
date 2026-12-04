// Finding the real web address of a video that an app feeds its player through an address only it answers
// (Reddit: vdr://load, served by Video_Core_Core.VideoDataRepositoryResourceLoaderDelegate). The app keeps
// that address somewhere in its loader's objects; this walks them and lists every http(s) address met, with
// the path of property names that led there.
//
// Nothing is touched before it is known to be an object: a value is taken as one only when it is the start of
// a live malloc block whose first word names a class the Objective-C runtime knows (Swift objects included),
// and only the memory inside such an object is read. Swift strings are looked into the same way (their
// storage is an NSString subclass). Bounded in depth, objects and time.
//
// Also, for the tests only: a watch on the app's own network requests that notes video addresses.
#import "VidGrabUI.h"
#import <objc/runtime.h>
#import <objc/message.h>
#include <malloc/malloc.h>
#include <stdlib.h>

#if defined(__x86_64__)
#define VG_ISA_MASK 0x00007ffffffffff8ULL
#elif __has_feature(ptrauth_calls) || TARGET_OS_SIMULATOR
#define VG_ISA_MASK 0x007ffffffffffff8ULL
#else
#define VG_ISA_MASK 0x0000000ffffffff8ULL
#endif

@implementation VGDigFind
@end

#pragma mark - is it an object?

static uintptr_t *gClasses;
static size_t gClassCount;

static int VGComparePointers(const void *a, const void *b) {
    uintptr_t x = *(const uintptr_t *)a, y = *(const uintptr_t *)b;
    return x < y ? -1 : (x > y ? 1 : 0);
}

/// Every class the runtime knows now (Swift's appear as they are made), sorted, for looking up isa words.
static void VGLoadClasses(void) {
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    free(gClasses);
    gClasses = malloc(sizeof(uintptr_t) * (count ? count : 1));
    for (unsigned int i = 0; i < count; i++) gClasses[i] = (uintptr_t)(__bridge void *)classes[i];
    free(classes);
    qsort(gClasses, count, sizeof(uintptr_t), VGComparePointers);
    gClassCount = count;
}

static BOOL VGKnownClass(uintptr_t candidate) {
    if (!candidate || !gClasses) return NO;
    return bsearch(&candidate, gClasses, gClassCount, sizeof(uintptr_t), VGComparePointers) != NULL;
}

/// The class of the object at p, or 0 when p is not the start of a live object of a known class.
static uintptr_t VGClassAt(uintptr_t p) {
    if (!p || (p & 7) || p < 0x100000000ULL || p > 0x0000fffffffffff8ULL) return 0;     // aligned, in the heap's range
    if (!malloc_zone_from_ptr((const void *)p)) return 0;                                   // the start of a live block
    if (malloc_size((const void *)p) < sizeof(uintptr_t)) return 0;
    uintptr_t isa = *(const uintptr_t *)p & VG_ISA_MASK;
    return VGKnownClass(isa) ? isa : 0;
}

static BOOL VGInherits(Class c, Class base) {
    for (; c; c = class_getSuperclass(c)) if (c == base) return YES;
    return NO;
}

static NSString *VGClassName(uintptr_t cls) {
    return NSStringFromClass((__bridge Class)(void *)cls) ?: @"?";
}

#pragma mark - the walk

typedef struct {
    CFMutableSetRef seen;
    NSMutableArray<VGDigFind *> *finds;
    NSUInteger objects, maxObjects;
    CFTimeInterval deadline;
} VGDigState;

static BOOL VGSkipClass(NSString *name) {
    // things that hold no address of the video, or are too big to walk: views, layers, players, pictures, data
    for (NSString *prefix in @[@"UI", @"_UI", @"CA", @"AV", @"NSData", @"__NSCFData", @"NSNumber", @"__NSCFNumber", @"NSDate",
                               @"__NSDate", @"OS_", @"NSOperation", @"NSThread", @"NSRunLoop", @"NSNotification", @"NSURLSession",
                               @"__NSURLSession", @"NSURLRequest", @"NSURLResponse", @"NSHTTPURLResponse", @"NSBundle", @"NSUserDefaults",
                               @"NSFileManager", @"NSCache", @"NSLock", @"NSRecursiveLock", @"NSCondition", @"NSTimer", @"__NSCFTimer",
                               @"NSProgress", @"NSUUID", @"__NSConcreteUUID", @"NSError", @"_SwiftValue", @"__SwiftValue"]) {
        if ([name hasPrefix:prefix]) return YES;
    }
    return NO;
}

static void VGNote(VGDigState *state, NSString *address, NSString *path) {
    for (VGDigFind *find in state->finds) if ([find.address isEqualToString:address]) return;
    VGDigFind *find = [VGDigFind new];
    find.address = address;
    find.path = path;
    [state->finds addObject:find];
}

static void VGWalk(uintptr_t p, uintptr_t cls, NSString *path, int depth, VGDigState *state);

/// A word read from an object: the object it points to, if it is one (also the storage of a Swift string,
/// whose word carries flags in its top bits).
static void VGWalkWord(uintptr_t word, NSString *path, int depth, VGDigState *state) {
    if (!word) return;
    uintptr_t cls = VGClassAt(word);
    if (cls) {
        VGWalk(word, cls, path, depth, state);
        return;
    }
    uintptr_t stripped = word & 0x0FFFFFFFFFFFFFFFULL;
    if (stripped != word && (cls = VGClassAt(stripped))) VGWalk(stripped, cls, path, depth, state);
}

/// The names of an object's stored fields by where they start (its own class and those above it).
static NSDictionary<NSNumber *, NSString *> *VGFieldNames(uintptr_t cls) {
    NSMutableDictionary<NSNumber *, NSString *> *names = [NSMutableDictionary new];
    for (Class c = (__bridge Class)(void *)cls; c; c = class_getSuperclass(c)) {
        NSString *name = NSStringFromClass(c);
        if ([name isEqualToString:@"NSObject"] || [name hasSuffix:@"SwiftObject"]) break;
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *ivarName = ivar_getName(ivars[i]);
            names[@(ivar_getOffset(ivars[i]))] = ivarName ? @(ivarName) : @"?";
        }
        free(ivars);
    }
    return names;
}

/// Every word of the object's memory block after its class word (its fields, and what a Swift array or
/// dictionary keeps right behind its header): read as memory only, nothing is asked of the object.
static void VGWalkMemory(uintptr_t p, uintptr_t cls, NSString *path, int depth, VGDigState *state) {
    size_t size = malloc_size((const void *)p);
    if (size > 4096) size = 4096;
    NSDictionary<NSNumber *, NSString *> *names = VGFieldNames(cls);
    NSString *field = @"?";
    for (size_t at = sizeof(uintptr_t); at + sizeof(uintptr_t) <= size; at += sizeof(uintptr_t)) {
        if (state->objects >= state->maxObjects || CACurrentMediaTime() > state->deadline) return;
        NSString *named = names[@(at)];
        if (named) field = named;
        NSString *wordPath = named || [field isEqualToString:@"?"] ? [NSString stringWithFormat:@"%@.%@", path, named ?: [NSString stringWithFormat:@"+%zu", at]]
                                                                   : [NSString stringWithFormat:@"%@.%@+%zu", path, field, at];
        VGWalkWord(*(const uintptr_t *)(p + at), wordPath, depth + 1, state);
    }
}

static void VGWalk(uintptr_t p, uintptr_t cls, NSString *path, int depth, VGDigState *state) {
    if (depth > 6 || state->objects >= state->maxObjects || CACurrentMediaTime() > state->deadline) return;
    if (CFSetContainsValue(state->seen, (const void *)p)) return;
    CFSetAddValue(state->seen, (const void *)p);
    state->objects++;
    Class class = (__bridge Class)(void *)cls;
    // Only two kinds of object are ever asked anything: addresses and text. Everything else, collections
    // included (asking a Swift dictionary for a value runs Swift code on what it holds), is only read.
    if (VGInherits(class, NSURL.class)) {
        __unsafe_unretained NSURL *url = (__bridge NSURL *)(void *)p;
        if (VGIsWebURL(url)) VGNote(state, url.absoluteString, path);
        return;
    }
    if (VGInherits(class, NSString.class)) {
        __unsafe_unretained NSString *text = (__bridge NSString *)(void *)p;
        NSUInteger length = text.length;
        if (length > 10 && length < 4096 && [text hasPrefix:@"http"]) {
            NSURL *url = [NSURL URLWithString:text];
            if (VGIsWebURL(url)) VGNote(state, url.absoluteString, path);
        }
        return;
    }
    if (VGSkipClass(VGClassName(cls))) return;
    VGWalkMemory(p, cls, path, depth, state);
}

/// The object at a dotted path of field names from the root (tests), or 0.
static uintptr_t VGFollowPath(uintptr_t p, NSString *dotted) {
    for (NSString *step in [dotted componentsSeparatedByString:@"."]) {
        if (!step.length) continue;
        uintptr_t cls = VGClassAt(p);
        if (!cls) return 0;
        NSDictionary<NSNumber *, NSString *> *names = VGFieldNames(cls);
        NSNumber *offset = [names allKeysForObject:step].firstObject;
        if (!offset) return 0;
        size_t size = malloc_size((const void *)p);
        if (offset.unsignedLongValue + sizeof(uintptr_t) > size) return 0;
        uintptr_t word = *(const uintptr_t *)(p + offset.unsignedLongValue);
        uintptr_t next = VGClassAt(word) ? word : (VGClassAt(word & 0x0FFFFFFFFFFFFFFFULL) ? (word & 0x0FFFFFFFFFFFFFFFULL) : 0);
        if (!next) return 0;
        p = next;
    }
    return p;
}

/// The fields of the object at a path from the root, each with what its words hold (tests: where does an
/// app keep its video's address?). Addresses and text are shown; nothing else is asked anything.
NSArray<NSString *> *VGDescribeFields(id root, NSString *dotted) {
    NSMutableArray<NSString *> *lines = [NSMutableArray new];
    if (!root || !NSThread.isMainThread) return lines;
    VGLoadClasses();
    uintptr_t p = VGFollowPath((uintptr_t)(__bridge void *)root, dotted ?: @"");
    uintptr_t cls = p ? VGClassAt(p) : 0;
    if (!cls) {
        [lines addObject:[NSString stringWithFormat:@"no object at %@", dotted.length ? dotted : @"(root)"]];
        return lines;
    }
    [lines addObject:[NSString stringWithFormat:@"%@ (%zu bytes):", VGClassName(cls), malloc_size((const void *)p)]];
    NSDictionary<NSNumber *, NSString *> *names = VGFieldNames(cls);
    size_t size = MIN(malloc_size((const void *)p), (size_t)1024);
    for (size_t at = sizeof(uintptr_t); at + sizeof(uintptr_t) <= size; at += sizeof(uintptr_t)) {
        uintptr_t word = *(const uintptr_t *)(p + at), held = VGClassAt(word);
        if (!held && (word & 0x0FFFFFFFFFFFFFFFULL) != word && (held = VGClassAt(word & 0x0FFFFFFFFFFFFFFFULL))) word &= 0x0FFFFFFFFFFFFFFFULL;
        NSString *what = word ? @"value" : @"0";
        if (held) {
            Class class = (__bridge Class)(void *)held;
            what = VGClassName(held);
            if (VGInherits(class, NSURL.class)) {
                what = [what stringByAppendingFormat:@" %@", ((__bridge NSURL *)(void *)word).absoluteString];
            } else if (VGInherits(class, NSString.class)) {
                __unsafe_unretained NSString *text = (__bridge NSString *)(void *)word;
                if (text.length < 300) what = [what stringByAppendingFormat:@" \"%@\"", text];
            }
        }
        NSString *named = names[@(at)];
        if (!named && !held) continue;                         // plain values between named fields: not worth a line
        [lines addObject:[NSString stringWithFormat:@"  +%zu %@: %@", at, named ?: @"", what]];
    }
    return lines;
}

#pragma mark - where an app's own loader serves from

static CFTimeInterval gClassesLoadedAt;

/// The class table for VGClassAt: made once, and again when asked to (a class missing from it may be one the
/// app has made since: Swift makes generic classes as they are first used).
static void VGEnsureClasses(BOOL again) {
    if (gClasses && !again) return;
    VGLoadClasses();
    gClassesLoadedAt = CACurrentMediaTime();
}

/// The web address at the end of a path of field names, or nil. Memory read only; the last object is asked for
/// its text only once it is known to be an NSURL.
static NSURL *VGURLAtPath(id root, NSString *dotted) {
    uintptr_t p = VGFollowPath((uintptr_t)(__bridge void *)root, dotted);
    uintptr_t cls = p ? VGClassAt(p) : 0;
    if (!cls || !VGInherits((__bridge Class)(void *)cls, NSURL.class)) return nil;
    __unsafe_unretained NSURL *found = (__bridge NSURL *)(void *)p;
    NSURL *url = [NSURL URLWithString:found.absoluteString ?: @""];       // a copy of our own
    return VGIsWebURL(url) ? url : nil;
}

NSURL *VGLoaderSourceURL(id delegate) {
    if (!delegate || !NSThread.isMainThread) return nil;
    // Reddit (Video_Core_Core.VideoDataRepositoryResourceLoaderDelegate): engine → io → resourceKey, the address
    // of the copy it keeps in its cache (packaged-media.redd.it/<id>/pb/m2-res_854p.mp4?…)
    NSArray<NSString *> *paths = @[@"engine.io.resourceKey", @"io.resourceKey", @"resourceKey"];
    for (int round = 0; round < 2; round++) {
        VGEnsureClasses(round == 1);
        for (NSString *path in paths) {
            NSURL *url = VGURLAtPath(delegate, path);
            if (url) return url;
        }
        if (CACurrentMediaTime() - gClassesLoadedAt < 1) break;   // the table is fresh: a second look finds nothing new
    }
    return nil;
}

NSArray<VGDigFind *> *VGDigURLs(id root, NSUInteger maxObjects, NSTimeInterval seconds) {
    if (!root || !NSThread.isMainThread) return @[];
    VGLoadClasses();
    VGDigState state;
    state.seen = CFSetCreateMutable(NULL, 0, NULL);
    state.finds = [NSMutableArray new];
    state.objects = 0;
    state.maxObjects = maxObjects;
    state.deadline = CACurrentMediaTime() + seconds;
    uintptr_t p = (uintptr_t)(__bridge void *)root;
    uintptr_t cls = VGClassAt(p);
    if (cls) VGWalk(p, cls, VGClassName(cls), 0, &state);
    CFRelease(state.seen);
    VGLog(@"dig: %lu objects looked at, %lu addresses found", (unsigned long)state.objects, (unsigned long)state.finds.count);
    return state.finds;
}

#pragma mark - tests: the app's own requests

static NSMutableArray<NSString *> *gNetSeen;
static IMP gOriginalResume[8];
static Class gResumeClasses[8];
static int gResumeCount;

static void VGNoteRequest(NSURLSessionTask *task) {
    NSURL *url = task.currentRequest.URL ?: task.originalRequest.URL;
    if (!url) return;
    NSString *host = url.host.lowercaseString ?: @"", *extension = url.pathExtension.lowercaseString ?: @"";
    BOOL video = [host containsString:@"redd.it"] || [host containsString:@"redgifs"] || [host hasPrefix:@"video"]
                 || [@[@"mp4", @"m3u8", @"mpd", @"m4s", @"ts", @"mov", @"m4v", @"webm"] containsObject:extension];
    if (!video || [host hasPrefix:@"preview."] || [host hasPrefix:@"external-preview."] || [host hasPrefix:@"i.redd.it"]) return;
    NSString *range = [task.currentRequest valueForHTTPHeaderField:@"Range"];
    NSString *line = [NSString stringWithFormat:@"%@%@", url.absoluteString, range ? [@" range " stringByAppendingString:range] : @""];
    @synchronized (gNetSeen) {
        [gNetSeen addObject:line];
        if (gNetSeen.count > 200) [gNetSeen removeObjectAtIndex:0];
    }
    VGLog(@"net: %@ (%@)", line, NSStringFromClass(task.class));
}

static void VGResume0(id self, SEL _cmd) { VGNoteRequest(self); ((void (*)(id, SEL))gOriginalResume[0])(self, _cmd); }
static void VGResume1(id self, SEL _cmd) { VGNoteRequest(self); ((void (*)(id, SEL))gOriginalResume[1])(self, _cmd); }
static void VGResume2(id self, SEL _cmd) { VGNoteRequest(self); ((void (*)(id, SEL))gOriginalResume[2])(self, _cmd); }
static void VGResume3(id self, SEL _cmd) { VGNoteRequest(self); ((void (*)(id, SEL))gOriginalResume[3])(self, _cmd); }

/// Notes the video addresses the app asks for from now on (tests: what does the app's own loader fetch?).
void VGWatchRequests(void) {
    if (gNetSeen) return;
    gNetSeen = [NSMutableArray new];
    IMP replacements[4] = {(IMP)VGResume0, (IMP)VGResume1, (IMP)VGResume2, (IMP)VGResume3};
    // the classes of real tasks, each one that has its own -resume (as AFNetworking finds them)
    NSURLSession *session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    NSURLSessionDataTask *probe = [session dataTaskWithURL:[NSURL URLWithString:@"https://localhost/"]];
    for (Class c = probe.class; c && gResumeCount < 4; c = class_getSuperclass(c)) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(c, &count);
        BOOL own = NO;
        for (unsigned int i = 0; i < count; i++) if (method_getName(methods[i]) == @selector(resume)) own = YES;
        free(methods);
        if (!own) continue;
        Method method = class_getInstanceMethod(c, @selector(resume));
        gResumeClasses[gResumeCount] = c;
        gOriginalResume[gResumeCount] = method_setImplementation(method, replacements[gResumeCount]);
        gResumeCount++;
    }
    [probe cancel];
    [session invalidateAndCancel];
    VGLog(@"net: watching requests (%d task classes)", gResumeCount);
}

NSArray<NSString *> *VGWatchedRequests(void) {
    if (!gNetSeen) return @[];
    @synchronized (gNetSeen) { return [gNetSeen copy]; }
}
