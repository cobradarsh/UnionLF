/*  ArgalaLocks.m — see ArgalaLocks.h.                                                                               */
#import "ArgalaLocks.h"
#import <unistd.h>

static NSString *ArgalaFolder(void) {
    static NSString *folder;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ folder = KitTestDir() ? [KitTestDir() stringByAppendingPathComponent:@"Argala"] : KitPath(@"/var/mobile/Library/Argala"); });
    return folder;
}

static NSString *ArgalaFile(NSString *name) { return [ArgalaFolder() stringByAppendingPathComponent:name]; }
static BOOL ArgalaThere(NSString *name) { return access(ArgalaFile(name).fileSystemRepresentation, F_OK) == 0; }

static BOOL ArgalaMark(NSString *name, BOOL there) {
    if (there) { (void)KitDataDir(); KitWriteFile(ArgalaFile(name), nil, 0644); }
    else unlink(ArgalaFile(name).fileSystemRepresentation);
    return ArgalaThere(name) == there;
}

static NSString *ArgalaName(NSString *bid) { return [@"lock-" stringByAppendingString:[bid stringByReplacingOccurrencesOfString:@"/" withString:@"_"]]; }

BOOL ArgalaIsOn(void) { return !ArgalaThere(@"off"); }
BOOL ArgalaSetOn(BOOL on) { return ArgalaMark(@"off", !on); }
BOOL ArgalaHasLock(NSString *bid) { return bid.length && ArgalaThere(ArgalaName(bid)); }
BOOL ArgalaLocked(NSString *bid) { return ArgalaHasLock(bid) && ArgalaIsOn(); }
BOOL ArgalaSetLocked(NSString *bid, BOOL locked) { return ArgalaMark(ArgalaName(bid), locked); }

NSInteger ArgalaCount(void) {
    NSInteger n = 0;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:ArgalaFolder() error:nil]) if ([name hasPrefix:@"lock-"]) n++;
    return n;
}

NSArray<NSString *> *ArgalaAllowed(NSArray<NSString *> *asked, NSArray<NSString *> *installed, BOOL (^locked)(NSString *)) {
    NSMutableArray *out = [NSMutableArray array];
    for (id bid in asked.count ? asked : installed) if ([bid isKindOfClass:NSString.class] && !locked(bid)) [out addObject:bid];
    if (out.count == 0) [out addObject:@"com.adarsh.argala.nothing"];         // an app that does not exist: skipped by the App Store
    return out;
}
