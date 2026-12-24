/*  WIStore.m — WAStore inside WhatsApp: the App Group the Wingman app keeps its settings in.

    The Wingman app and its keyboard share an App Group: the settings are one dictionary in its preferences, the API keys
    one Keychain item (stock/Shared/WASettings.m, which this version compiles too). Everything signed on this PC with the
    same certificate may open the same five groups, WhatsApp included, so the key typed into the Wingman app serves here.

    Which of the five it is, is not written down anywhere: it is the one with Wingman's settings in it. The others belong
    to other apps and only ever get that one question. Without any, the settings stay in this app's own preferences.

    Watusi has its own versions of the calls that open a group's preferences and the Keychain, made for WhatsApp's groups.
    So the preferences are asked for by the plain C calls below them, and the Keychain through its real addresses.      */

#import "WPlus.h"
#import "WAShared.h"
#import <dlfcn.h>

#pragma mark - the Keychain's own calls

typedef OSStatus (*WICopyFn)(CFDictionaryRef, CFTypeRef *);
typedef OSStatus (*WIUpdateFn)(CFDictionaryRef, CFDictionaryRef);

// A hook of Watusi's kind changes the pointer a library calls through; dlsym gives the address behind it.
static void *WIReal(const char *name) {
    static void *security;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY); });
    return dlsym(security ?: RTLD_DEFAULT, name);
}

OSStatus WISecItemCopyMatching(CFDictionaryRef query, CFTypeRef *result) {
    static WICopyFn fn; static dispatch_once_t once;
    dispatch_once(&once, ^{ fn = (WICopyFn)WIReal("SecItemCopyMatching"); });
    return fn ? fn(query, result) : errSecUnimplemented;
}
OSStatus WISecItemUpdate(CFDictionaryRef query, CFDictionaryRef attributes) {
    static WIUpdateFn fn; static dispatch_once_t once;
    dispatch_once(&once, ^{ fn = (WIUpdateFn)WIReal("SecItemUpdate"); });
    return fn ? fn(query, attributes) : errSecUnimplemented;
}
OSStatus WISecItemAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    static WICopyFn fn; static dispatch_once_t once;
    dispatch_once(&once, ^{ fn = (WICopyFn)WIReal("SecItemAdd"); });
    return fn ? fn(attributes, result) : errSecUnimplemented;
}

#pragma mark - a group's preferences

// The few calls of NSUserDefaults that WASettings.m makes, for one App Group.
@interface WIGroupDefaults : NSObject
- (instancetype)initWithGroup:(NSString *)group;
@end

@implementation WIGroupDefaults { NSString *_group; }

- (instancetype)initWithGroup:(NSString *)group {
    if ((self = [super init])) _group = [group copy];
    return self;
}
- (id)objectForKey:(NSString *)key {
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)_group));
}
- (NSDictionary *)dictionaryForKey:(NSString *)key {
    id v = [self objectForKey:key];
    return [v isKindOfClass:[NSDictionary class]] ? v : nil;
}
- (BOOL)boolForKey:(NSString *)key {
    id v = [self objectForKey:key];
    return [v respondsToSelector:@selector(boolValue)] && [v boolValue];
}
- (void)setObject:(id)value forKey:(NSString *)key {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)_group);
    CFPreferencesAppSynchronize((__bridge CFStringRef)_group);
}
- (void)setBool:(BOOL)on forKey:(NSString *)key { [self setObject:@(on) forKey:key]; }

@end

#pragma mark - which group

@implementation WAStore

static NSUserDefaults *gDefaults;                 // the group's (either kind), or nil
static NSString *gGroup, *gHow;
static NSUInteger gTried;
static CFAbsoluteTime gLooked;

// The groups the app was signed with: in the profile next to its program (a plain property list inside a signed file).
static NSArray<NSString *> *WIGroups(void) {
    NSMutableOrderedSet<NSString *> *out = [NSMutableOrderedSet orderedSet];
    NSData *d = [NSData dataWithContentsOfFile:[[NSBundle mainBundle].bundlePath
                                                stringByAppendingPathComponent:@"embedded.mobileprovision"]];
    NSRange all = NSMakeRange(0, d.length);
    NSRange a = d ? [d rangeOfData:[@"<?xml" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:all] : NSMakeRange(NSNotFound, 0);
    if (a.location != NSNotFound) {
        NSRange b = [d rangeOfData:[@"</plist>" dataUsingEncoding:NSASCIIStringEncoding] options:0
                             range:NSMakeRange(a.location, d.length - a.location)];
        if (b.location != NSNotFound) {
            id plist = [NSPropertyListSerialization propertyListWithData:[d subdataWithRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)]
                                                                 options:0 format:NULL error:NULL];
            id ent = [plist isKindOfClass:[NSDictionary class]] ? plist[@"Entitlements"] : nil;
            id groups = [ent isKindOfClass:[NSDictionary class]] ? ent[@"com.apple.security.application-groups"] : nil;
            if ([groups isKindOfClass:[NSArray class]])
                for (id g in groups) if ([g isKindOfClass:[NSString class]] && [g length]) [out addObject:g];
        }
    }
    return out.array;
}

static BOOL WIHasSettings(id defaults) {
    return [[defaults dictionaryForKey:@"wa.settings"] count] > 0 || [defaults boolForKey:@"wa.keysInKeychain"];
}

// Asked again now and then for as long as none is found: the Wingman app may be set up later than this.
+ (void)_look {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (gGroup || (gLooked > 0 && now - gLooked < 5 && now >= gLooked)) return;
    gLooked = now;
    @try {
        NSArray<NSString *> *groups = WIGroups();
        gTried = groups.count;
        for (NSString *g in groups) {
            id plain = [[WIGroupDefaults alloc] initWithGroup:g];
            if (WIHasSettings(plain)) { gDefaults = plain; gGroup = g; gHow = @"preferences"; return; }
        }
        for (NSString *g in groups) {                               // the usual call, should the plain ones say nothing here
            NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:g];
            if (ud && WIHasSettings(ud)) { gDefaults = ud; gGroup = g; gHow = @"defaults"; return; }
        }
    } @catch (__unused id e) {}
}

+ (NSUserDefaults *)defaults { [self _look]; return gDefaults ?: [NSUserDefaults standardUserDefaults]; }
+ (BOOL)isShared { [self _look]; return gGroup != nil; }
+ (NSString *)groupID { [self _look]; return gGroup; }
+ (BOOL)isExtension { return NO; }
+ (NSString *)sharingNote {
    [self _look];
    return gGroup ? [NSString stringWithFormat:@"settings of the Wingman app (group %@, by %@)", gGroup.pathExtension, gHow]
                  : [NSString stringWithFormat:@"settings of its own (%lu groups asked)", (unsigned long)gTried];
}
+ (void)log:(NSString *)line { [WIApp log:line]; }

@end
