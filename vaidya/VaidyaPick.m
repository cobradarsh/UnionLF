/*  VaidyaPick.m — see VaidyaPick.h. Tweaks are the libraries in usr/lib/TweakInject with a filter next to them. A
    library is turned off by giving both files the ending ".vaidya": the loader only takes *.dylib. Nothing is deleted.  */

#import "VaidyaPick.h"
#import <sys/stat.h>
#import <unistd.h>

#define OFF @".vaidya"

@implementation VaidyaTweak
@end

@implementation VaidyaPick {
    NSString *_root, *_folder;
}

- (instancetype)initWithRoot:(NSString *)root {
    if (!(self = [super init])) return nil;
    _root = root;
    _folder = [root stringByAppendingPathComponent:@"usr/lib/TweakInject"];
    return self;
}

- (NSString *)file:(NSString *)name { return [_folder stringByAppendingPathComponent:name]; }

static double Changed(NSString *path) {                        // when the file came here (its own date is from the build)
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) return 0;
    return MAX((double)st.st_mtimespec.tv_sec, (double)st.st_birthtimespec.tv_sec);
}

// Does the loader put a library with this filter into SpringBoard?
static BOOL IntoSpringBoard(NSDictionary *plist) {
    NSDictionary *filter = [plist isKindOfClass:NSDictionary.class] ? plist[@"Filter"] : nil;
    if (![filter isKindOfClass:NSDictionary.class]) return NO;
    for (NSString *kind in @[ @"Bundles", @"Executables", @"Classes" ]) {
        id list = filter[kind];
        for (id one in [list isKindOfClass:NSArray.class] ? list : list ? @[ list ] : @[]) {
            if (![one isKindOfClass:NSString.class]) continue;
            NSString *low = [one lowercaseString];
            if ([low isEqualToString:@"com.apple.springboard"] || [low isEqualToString:@"springboard"] || [low isEqualToString:@"sbapplication"]) return YES;
            // frameworks that SpringBoard uses as well: those tweaks load everywhere
            if ([kind isEqualToString:@"Bundles"] && ([low isEqualToString:@"com.apple.uikit"] || [low isEqualToString:@"com.apple.foundation"] || [low isEqualToString:@"com.apple.uikitcore"]
                || [low isEqualToString:@"com.apple.security"] || [low isEqualToString:@"com.apple.corefoundation"])) return YES;
        }
    }
    return NO;
}

// library -> package, and package -> when it was installed. dpkg writes <package>.list at every install.
- (NSDictionary<NSString *, NSString *> *)owners:(NSMutableDictionary<NSString *, NSNumber *> *)installed {
    NSMutableDictionary *owner = [NSMutableDictionary dictionary];
    NSString *info = [_root stringByAppendingPathComponent:@"var/lib/dpkg/info"];
    if (access(info.fileSystemRepresentation, R_OK) != 0) info = [_root stringByAppendingPathComponent:@"Library/dpkg/info"];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:info error:nil]) {
        if (![name hasSuffix:@".list"]) continue;
        @autoreleasepool {
            NSString *path = [info stringByAppendingPathComponent:name], *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
            if (![text containsString:@".dylib"]) continue;
            NSString *package = [name.stringByDeletingPathExtension componentsSeparatedByString:@":"][0];
            for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
                if (![line hasSuffix:@".dylib"]) continue;
                NSString *folder = line.stringByDeletingLastPathComponent;
                if (![folder hasSuffix:@"MobileSubstrate/DynamicLibraries"] && ![folder hasSuffix:@"usr/lib/TweakInject"]) continue;
                owner[line.lastPathComponent.stringByDeletingPathExtension] = package;
                struct stat st;
                if (stat(path.fileSystemRepresentation, &st) == 0) installed[package] = @((double)st.st_mtimespec.tv_sec);
            }
        }
    }
    return owner;
}

- (NSString *)nameOf:(NSString *)package {                      // "Name:" from dpkg's list
    static NSString *status;
    if (!status) {
        status = [NSString stringWithContentsOfFile:[_root stringByAppendingPathComponent:@"var/lib/dpkg/status"] encoding:NSUTF8StringEncoding error:nil]
              ?: [NSString stringWithContentsOfFile:[_root stringByAppendingPathComponent:@"Library/dpkg/status"] encoding:NSUTF8StringEncoding error:nil] ?: @"";
        NSString *mine = status;
        KitAfter(30, ^{ if (status == mine) status = nil; });   // it can be a megabyte
    }
    NSRange at = [status rangeOfString:[NSString stringWithFormat:@"Package: %@\n", package]];
    if (at.location == NSNotFound) return package;
    NSRange end = [status rangeOfString:@"\n\n" options:0 range:NSMakeRange(at.location, status.length - at.location)];
    NSString *block = [status substringWithRange:NSMakeRange(at.location, (end.location == NSNotFound ? status.length : end.location) - at.location)];
    for (NSString *line in [block componentsSeparatedByString:@"\n"]) if ([line hasPrefix:@"Name: "] && line.length > 6) return [line substringFromIndex:6];
    return package;
}

- (NSArray<VaidyaTweak *> *)tweaks {
    // the parts that make tweaks possible are never turned off
    NSSet *never = [NSSet setWithArray:@[ @"ellekit", @"mobilesubstrate", @"preferenceloader", @"com.opa334.altlist", @"com.adarsh.vaidya" ]];
    NSSet *neverFiles = [NSSet setWithArray:@[ @"MobileSafety", @"PreferenceLoader", @"SafeMode" ]];
    NSMutableDictionary<NSString *, NSNumber *> *installed = [NSMutableDictionary dictionary];
    NSDictionary<NSString *, NSString *> *owner = [self owners:installed];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *groups = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *board = [NSMutableSet set];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:_folder error:nil]) {
        if (![name hasSuffix:@".dylib"]) continue;
        NSString *lib = name.stringByDeletingPathExtension, *package = owner[lib], *key = package ?: [@"/" stringByAppendingString:lib];
        if ([neverFiles containsObject:lib] || (package && [never containsObject:package])) continue;
        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:[self file:[lib stringByAppendingString:@".plist"]]];
        if (!plist) continue;                                  // without a filter it is not loaded
        if (!groups[key]) groups[key] = [NSMutableArray array];
        [groups[key] addObject:lib];
        if (IntoSpringBoard(plist)) [board addObject:key];
    }
    NSMutableArray<VaidyaTweak *> *out = [NSMutableArray array];
    for (NSString *key in board) {
        VaidyaTweak *t = [VaidyaTweak new];
        BOOL loose = [key hasPrefix:@"/"];
        t.package = loose ? @"" : key;
        t.libraries = [groups[key] sortedArrayUsingSelector:@selector(compare:)];
        t.name = loose ? [key substringFromIndex:1] : [self nameOf:key];
        double when = loose ? 0 : installed[key].doubleValue;
        // a loose file, or one that was replaced by hand after its package was installed
        for (NSString *lib in t.libraries) {
            double c = Changed([self file:[lib stringByAppendingString:@".dylib"]]);
            if (loose || c > when + 120) when = MAX(when, c);
        }
        t.changed = when;
        [out addObject:t];
    }
    [out sortUsingComparator:^NSComparisonResult(VaidyaTweak *a, VaidyaTweak *b) {
        return a.changed == b.changed ? [a.name compare:b.name] : a.changed > b.changed ? NSOrderedAscending : NSOrderedDescending;
    }];
    return out;
}

- (BOOL)move:(NSString *)from to:(NSString *)to {
    if (access([self file:from].fileSystemRepresentation, F_OK) != 0) return NO;
    if (rename([self file:from].fileSystemRepresentation, [self file:to].fileSystemRepresentation) == 0) return YES;
    KitLog(@"%@ could not be renamed: %s", from, strerror(errno));
    return NO;
}

- (BOOL)turnOff:(VaidyaTweak *)tweak {
    BOOL any = NO;
    for (NSString *lib in tweak.libraries) for (NSString *end in @[ @".dylib", @".plist" ]) {
        NSString *file = [lib stringByAppendingString:end];
        any |= [self move:file to:[file stringByAppendingString:OFF]];
    }
    return any;
}

- (BOOL)turnOn:(NSArray<NSString *> *)libraries {
    BOOL any = NO;
    for (NSString *lib in libraries) for (NSString *end in @[ @".plist", @".dylib" ]) {
        NSString *file = [lib stringByAppendingString:end], *off = [file stringByAppendingString:OFF];
        // installed again in the meantime: the new one stays, the old one goes
        if (access([self file:file].fileSystemRepresentation, F_OK) == 0) { unlink([self file:off].fileSystemRepresentation); continue; }
        any |= [self move:off to:file];
    }
    return any;
}

- (NSArray<NSString *> *)turnedOff {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:_folder error:nil]) {
        if (![name hasSuffix:[@".dylib" stringByAppendingString:OFF]]) continue;
        [out addObject:[name substringToIndex:name.length - 6 - OFF.length]];
    }
    return [out sortedArrayUsingSelector:@selector(compare:)];
}
@end
