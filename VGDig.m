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

static void VGWalkIvars(uintptr_t p, uintptr_t cls, NSString *path, int depth, VGDigState *state) {
    // every stored field of the object, from its own class up; a field's size is the gap to the next one
    NSMutableArray<NSArray *> *fields = [NSMutableArray new];
    for (Class c = (__bridge Class)(void *)cls; c; c = class_getSuperclass(c)) {
        NSString *name = NSStringFromClass(c);
        if ([name isEqualToString:@"NSObject"] || [name hasSuffix:@"SwiftObject"]) break;
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *ivarName = ivar_getName(ivars[i]);
            [fields addObject:@[@(ivar_getOffset(ivars[i])), ivarName ? @(ivarName) : @"?"]];
        }
        free(ivars);
    }
    [fields sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    size_t size = class_getInstanceSize((__bridge Class)(void *)cls);
    size_t block = malloc_size((const void *)p);
    if (block && block < size) size = block;
    for (NSUInteger i = 0; i < fields.count; i++) {
        long offset = [fields[i][0] longValue];
        long end = i + 1 < fields.count ? [fields[i + 1][0] longValue] : (long)size;
        if (offset < (long)sizeof(uintptr_t) || end > (long)size) continue;
        NSString *fieldPath = [NSString stringWithFormat:@"%@.%@", path, fields[i][1]];
        int words = 0;
        for (long at = (offset + 7) & ~7L; at + (long)sizeof(uintptr_t) <= end && words < 16; at += sizeof(uintptr_t), words++) {
            if (state->objects >= state->maxObjects || CACurrentMediaTime() > state->deadline) return;
            VGWalkWord(*(const uintptr_t *)(p + at), fieldPath, depth + 1, state);
        }
    }
}

static void VGWalk(uintptr_t p, uintptr_t cls, NSString *path, int depth, VGDigState *state) {
    if (depth > 6 || state->objects >= state->maxObjects || CACurrentMediaTime() > state->deadline) return;
    if (CFSetContainsValue(state->seen, (const void *)p)) return;
    CFSetAddValue(state->seen, (const void *)p);
    state->objects++;
    NSString *name = VGClassName(cls);
    Class class = (__bridge Class)(void *)cls;
    __unsafe_unretained id object = (__bridge id)(void *)p;     // looked at, never retained
    if (VGInherits(class, NSURL.class)) {
        NSURL *url = object;
        if (VGIsWebURL(url)) VGNote(state, url.absoluteString, path);
        return;
    }
    if (VGInherits(class, NSString.class)) {
        NSString *text = object;
        if (text.length > 10 && text.length < 4096 && [text hasPrefix:@"http"]) {
            NSURL *url = [NSURL URLWithString:text];
            if (VGIsWebURL(url)) VGNote(state, url.absoluteString, path);
        }
        return;
    }
    if (VGSkipClass(name)) return;
    if (VGInherits(class, NSArray.class) || VGInherits(class, NSSet.class) || VGInherits(class, NSOrderedSet.class)) {
        NSUInteger index = 0;
        for (id item in (id<NSFastEnumeration>)object) {
            if (index >= 40) break;
            VGWalkWord((uintptr_t)(__bridge void *)item, [NSString stringWithFormat:@"%@[%lu]", path, (unsigned long)index], depth + 1, state);
            index++;
        }
        return;
    }
    if (VGInherits(class, NSDictionary.class)) {
        NSDictionary *dictionary = object;
        NSUInteger index = 0;
        for (id key in dictionary) {
            if (index++ >= 40) break;
            id value = dictionary[key];
            NSString *keyText = [key isKindOfClass:NSString.class] ? key : @"?";
            VGWalkWord((uintptr_t)(__bridge void *)key, [path stringByAppendingString:@"{key}"], depth + 1, state);
            VGWalkWord((uintptr_t)(__bridge void *)value, [NSString stringWithFormat:@"%@{%@}", path, keyText], depth + 1, state);
        }
        return;
    }
    VGWalkIvars(p, cls, path, depth, state);
}

/// The top fields of an object, each with what its words hold (tests: how does an app keep its video?).
NSArray<NSString *> *VGDescribeFields(id root) {
    NSMutableArray<NSString *> *lines = [NSMutableArray new];
    if (!root || !NSThread.isMainThread) return lines;
    VGLoadClasses();
    uintptr_t p = (uintptr_t)(__bridge void *)root, cls = VGClassAt(p);
    if (!cls) return lines;
    size_t size = class_getInstanceSize((__bridge Class)(void *)cls);
    for (Class c = (__bridge Class)(void *)cls; c; c = class_getSuperclass(c)) {
        NSString *name = NSStringFromClass(c);
        if ([name isEqualToString:@"NSObject"] || [name hasSuffix:@"SwiftObject"]) break;
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            long offset = ivar_getOffset(ivars[i]);
            NSMutableArray<NSString *> *words = [NSMutableArray new];
            for (long at = (offset + 7) & ~7L, n = 0; at + 8 <= (long)size && n < 2; at += 8, n++) {
                uintptr_t word = *(const uintptr_t *)(p + at), held = VGClassAt(word);
                if (!held && (word & 0x0FFFFFFFFFFFFFFFULL) != word) held = VGClassAt(word & 0x0FFFFFFFFFFFFFFFULL);
                [words addObject:held ? VGClassName(held) : (word ? @"value" : @"0")];
            }
            const char *ivarName = ivar_getName(ivars[i]), *type = ivar_getTypeEncoding(ivars[i]);
            [lines addObject:[NSString stringWithFormat:@"%@.%s @%ld (%s): %@", name, ivarName ?: "?", offset, type ?: "",
                              [words componentsJoinedByString:@" | "]]];
        }
        free(ivars);
    }
    return lines;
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
