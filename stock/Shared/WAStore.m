/*  WAStore.m — one store for the app and its keyboard.

    An app and its keyboard extension are two sandboxes. They share data through an App Group, which only
    exists if whatever signed the app (Sideloadly, AltStore, Xcode, TestFlight) registered one. Signers that
    use a free Apple ID rename the group, so the name is not hard-coded: every group the signature could hold
    is tried (Info.plist, AltStore's key, and the provisioning profile embedded next to the binary).

    When no group works, each side keeps its own store and the settings travel once over the clipboard:
    "Copy settings to the keyboard" in the app, "Import settings" in the keyboard.                          */

#import "WAShared.h"
#import <os/proc.h>

static NSString *const kWALogKey      = @"wa.log";
static NSString *const kWASettingsKey = @"wa.settings";
static NSString *const kWAClipPrefix  = @"WINGMAN-SETTINGS:";

UIColor *WAHex(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0 alpha:1];
}
UIColor *WADyn(uint32_t dark, uint32_t light) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return WAHex(tc.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light);
    }];
}

// The provisioning profile a signing tool put inside a bundle: a signed blob with a plain XML plist inside.
static NSDictionary *WAProfile(NSString *bundlePath) {
    if (!bundlePath.length) return nil;
    NSData *d = [NSData dataWithContentsOfFile:[bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"]];
    if (!d.length) return nil;
    NSRange a = [d rangeOfData:[@"<?xml" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, d.length)];
    if (a.location == NSNotFound) return nil;
    NSData *endTag = [@"</plist>" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange b = [d rangeOfData:endTag options:0 range:NSMakeRange(a.location, d.length - a.location)];
    if (b.location == NSNotFound) return nil;
    NSData *xml = [d subdataWithRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)];
    id plist = [NSPropertyListSerialization propertyListWithData:xml options:0 format:NULL error:NULL];
    return [plist isKindOfClass:[NSDictionary class]] ? plist : nil;
}

// The App Groups that profile grants.
static NSArray<NSString *> *WAGroupsInProfile(NSString *bundlePath) {
    NSDictionary *plist = WAProfile(bundlePath);
    if (!plist) return @[];
    id ent = plist[@"Entitlements"];
    if (![ent isKindOfClass:[NSDictionary class]]) return @[];
    id groups = ent[@"com.apple.security.application-groups"];
    NSMutableArray *out = [NSMutableArray array];
    if ([groups isKindOfClass:[NSArray class]])
        for (id g in groups) if ([g isKindOfClass:[NSString class]] && [g length]) [out addObject:g];
    return out;
}

@implementation WAStore

static NSUserDefaults *gDefaults;
static NSString *gGroup;
static NSString *gTried;

+ (BOOL)isExtension { return [[NSBundle mainBundle].bundlePath hasSuffix:@".appex"]; }

+ (void)_resolve {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSBundle *me = [NSBundle mainBundle];
        NSMutableOrderedSet<NSString *> *cand = [NSMutableOrderedSet orderedSet];
        id named = me.infoDictionary[@"WAAppGroup"];
        if ([named isKindOfClass:[NSString class]] && [named length]) [cand addObject:named];
        id alt = me.infoDictionary[@"ALTAppGroups"];                      // AltStore / SideStore write this
        if ([alt isKindOfClass:[NSArray class]])
            for (id g in alt) if ([g isKindOfClass:[NSString class]]) [cand addObject:g];
        [cand addObjectsFromArray:WAGroupsInProfile(me.bundlePath)];
        if ([self isExtension])                                           // …/Wingman.app/PlugIns/X.appex
            [cand addObjectsFromArray:WAGroupsInProfile(
                [[me.bundlePath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent])];
        for (NSString *g in cand) {
            NSURL *u = nil;
            @try { u = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:g]; }
            @catch (__unused id e) {}
            if (!u) continue;
            NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:g];
            if (ud) { gDefaults = ud; gGroup = g; break; }
        }
        gTried = [NSString stringWithFormat:@"%lu group name%@ tried", (unsigned long)cand.count, cand.count == 1 ? @"" : @"s"];
        if (!gDefaults) gDefaults = [NSUserDefaults standardUserDefaults];
    });
}

+ (NSUserDefaults *)defaults { [self _resolve]; return gDefaults; }
+ (BOOL)isShared { [self _resolve]; return gGroup != nil; }
+ (NSString *)groupID { [self _resolve]; return gGroup; }

+ (NSString *)sharingNote {
    [self _resolve];
    if (gGroup) return @"Shared with the keyboard";
    return [NSString stringWithFormat:@"Not shared (%@): settings go over with Copy and Import", gTried];
}

#pragma mark - what the signing tool left

// The keyboard is an app extension inside the app. A signing tool that removes extensions leaves an app that
// opens and still works under "Try it here", but iOS then has no Wingman keyboard to list in Settings.
+ (NSBundle *)keyboardBundle {
    NSBundle *me = [NSBundle mainBundle];
    if ([self isExtension]) return me;
    NSURL *dir = me.builtInPlugInsURL;
    if (!dir) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSURL *u in [fm contentsOfDirectoryAtURL:dir includingPropertiesForKeys:nil options:0 error:NULL] ?: @[]) {
        if (![u.pathExtension isEqualToString:@"appex"]) continue;
        NSBundle *b = [NSBundle bundleWithURL:u];
        id point = [b.infoDictionary valueForKeyPath:@"NSExtension.NSExtensionPointIdentifier"];
        NSString *exe = b.executablePath;
        if ([point isEqual:@"com.apple.keyboard-service"] && exe.length && [fm fileExistsAtPath:exe]) return b;
    }
    return nil;
}

+ (NSBundle *)broadcastBundle {
    NSURL *dir = [self isExtension] ? nil : [NSBundle mainBundle].builtInPlugInsURL;
    if (!dir) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSURL *u in [fm contentsOfDirectoryAtURL:dir includingPropertiesForKeys:nil options:0 error:NULL] ?: @[]) {
        if (![u.pathExtension isEqualToString:@"appex"]) continue;
        NSBundle *b = [NSBundle bundleWithURL:u];
        id point = [b.infoDictionary valueForKeyPath:@"NSExtension.NSExtensionPointIdentifier"];
        NSString *exe = b.executablePath;
        if ([point isEqual:@"com.apple.broadcast-services-upload"] && exe.length && [fm fileExistsAtPath:exe]) return b;
    }
    return nil;
}

+ (NSString *)signingNoteForBundle:(NSBundle *)bundle {
    if (!bundle) return @"not there";
    NSDictionary *p = WAProfile(bundle.bundlePath);
    if (!p) return @"no profile inside (Simulator, App Store or TestFlight)";
    NSDictionary *ent = [p[@"Entitlements"] isKindOfClass:[NSDictionary class]] ? p[@"Entitlements"] : @{};
    NSString *kind = [p[@"ProvisionsAllDevices"] boolValue] ? @"enterprise"
                   : [ent[@"get-task-allow"] boolValue] ? @"development"
                   : [p[@"ProvisionedDevices"] isKindOfClass:[NSArray class]] ? @"ad hoc" : @"distribution";
    id appID = ent[@"application-identifier"];
    NSString *until = @"?";
    if ([p[@"ExpirationDate"] isKindOfClass:[NSDate class]]) {
        NSDateFormatter *df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.dateFormat = @"d MMM yyyy";
        until = [df stringFromDate:p[@"ExpirationDate"]];
    }
    return [NSString stringWithFormat:@"%@ profile for %@, good until %@", kind,
            [appID isKindOfClass:[NSString class]] ? appID : @"?", until];
}

#pragma mark - log

+ (void)log:(NSString *)line {
    if (!line.length) return;
    static NSDateFormatter *df;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        df = [NSDateFormatter new];
        df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        df.dateFormat = @"dd MMM HH:mm:ss";
    });
    NSString *full = [NSString stringWithFormat:@"%@ %@ %@", [df stringFromDate:[NSDate date]],
                      [self isExtension] ? @"kb " : @"app", line];
    @synchronized (self) {
        NSUserDefaults *ud = [self defaults];
        NSMutableArray *a = [([ud arrayForKey:kWALogKey] ?: @[]) mutableCopy];
        [a addObject:full];
        while (a.count > 60) [a removeObjectAtIndex:0];
        [ud setObject:a forKey:kWALogKey];
    }
}

+ (NSString *)logText {
    NSArray *a = [[self defaults] arrayForKey:kWALogKey];
    return a.count ? [a componentsJoinedByString:@"\n"] : @"(nothing logged yet)";
}

#pragma mark - settings over the clipboard

+ (void)copySettingsForKeyboard {
    NSDictionary *d = [[self defaults] dictionaryForKey:kWASettingsKey] ?: @{};
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:0 error:NULL];
    if (!j) return;
    NSString *blob = [kWAClipPrefix stringByAppendingString:[j base64EncodedStringWithOptions:0]];
    [[UIPasteboard generalPasteboard] setItems:@[ @{ @"public.utf8-plain-text": blob } ]
                                       options:@{ UIPasteboardOptionLocalOnly: @YES,
                                                  UIPasteboardOptionExpirationDate: [NSDate dateWithTimeIntervalSinceNow:300] }];
    [self log:[NSString stringWithFormat:@"settings copied for the keyboard (%lu values)", (unsigned long)d.count]];
}

+ (BOOL)importSettingsFromClipboard {
    NSString *s = nil;
    @try { s = [UIPasteboard generalPasteboard].string; } @catch (__unused id e) {}
    if (![s hasPrefix:kWAClipPrefix]) return NO;
    NSData *j = [[NSData alloc] initWithBase64EncodedString:[s substringFromIndex:kWAClipPrefix.length] options:0];
    id d = j ? [NSJSONSerialization JSONObjectWithData:j options:0 error:NULL] : nil;
    if (![d isKindOfClass:[NSDictionary class]] || [d count] == 0) return NO;
    [[self defaults] setObject:d forKey:kWASettingsKey];
    [UIPasteboard generalPasteboard].items = @[];                  // the key does not stay on the clipboard
    [[WMSettings shared] reload];
    [self log:[NSString stringWithFormat:@"settings imported (%lu values)", (unsigned long)[d count]]];
    return YES;
}

#pragma mark - memory

// What this process may still allocate before iOS ends it. A keyboard gets far less than an app, and the
// figure is not published, so it is measured: the OCR level is chosen from it (WAEngine).
+ (NSUInteger)freeMemoryMB {
    if (@available(iOS 13.0, *)) return (NSUInteger)(os_proc_available_memory() / (1024 * 1024));
    return 0;
}

@end
