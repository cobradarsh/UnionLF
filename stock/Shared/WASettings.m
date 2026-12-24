/*  WASettings.m — WMSettings for the stock app.

    Same class and the same setting names as the tweak's WMSettings.m, so WMAPIClient, WMPrompts and WMModels
    compile unchanged. The tweak has to hunt for its settings through a jailbreak's file system; here they are
    one dictionary in WAStore (shared with the keyboard when there is an App Group), and the API keys are in
    the Keychain.                                                                                           */

#import "WAShared.h"
#import <Security/Security.h>
#if WM_IN_APP
// The version inside WhatsApp (inapp/) reads and writes the settings and keys of the Wingman app with this same file.
// Watusi puts its own calls in the place of the Keychain's in there: these are iOS's.
#import "WIApp.h"
#define SecItemCopyMatching WISecItemCopyMatching
#define SecItemUpdate       WISecItemUpdate
#define SecItemAdd          WISecItemAdd
#endif

static NSString *const kWASettingsKey = @"wa.settings";

static NSString *WAStr(id v, NSString *fallback) {
    if ([v isKindOfClass:[NSString class]]) {
        NSString *t = [(NSString *)v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) return t;
    }
    return fallback;
}

// base URL with no path and no trailing slash
static NSString *WABase(id v, NSString *fallback) {
    NSString *b = WAStr(v, fallback);
    if (![b hasPrefix:@"http://"] && ![b hasPrefix:@"https://"]) b = [@"https://" stringByAppendingString:b];
    while ([b hasSuffix:@"/"]) b = [b substringToIndex:b.length - 1];
    if ([b hasSuffix:@"/chat/completions"]) b = [b substringToIndex:b.length - @"/chat/completions".length];
    while ([b hasSuffix:@"/"]) b = [b substringToIndex:b.length - 1];
    return b;
}

static NSString *WAModelKey(WMAPIProvider p) {
    if (p == WMAPIProviderDeepSeek) return @"deepseekModel";
    if (p == WMAPIProviderKimi)     return @"kimiModel";
    return @"claudeModel";
}

// The built-in Claude model up to 1.0.19. Anthropic retired it on 30 November 2026, so every request to it fails:
// where it was saved, the default stands in for it.
static NSString *const kWARetiredClaude = @"claude-sonnet-4-5-20250929";

// ── the API keys ──
// Up to 1.0.19 they sat in the settings file as plain text, and a backup of the phone that is not encrypted holds that
// file. iOS counts an App Group as a Keychain group too, so the app and the keyboard can both open an item there, and
// such a backup cannot. The keyboard goes first: it moves the keys once it has read back what it wrote, and notes that
// it can. Until then, and in a copy without an App Group, they stay in the settings: a key only the app can open would
// leave the keyboard without one. (iOS leaves the item there when the app is deleted: installed again, it has them back.)
static NSString *const kWAMovedKey = @"wa.keysInKeychain";

static NSArray<NSString *> *WAKeyNames(void) { return @[ @"claudeAPIKey", @"deepseekAPIKey", @"kimiAPIKey" ]; }

static NSMutableDictionary *WAVaultItem(void) {
    return [@{ (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
               (__bridge id)kSecAttrService: @"com.adarsh.wingmanapp",
               (__bridge id)kSecAttrAccount: @"api-keys",
               (__bridge id)kSecAttrAccessGroup: [WAStore groupID] ?: @"" } mutableCopy];
}

// nil: the Keychain did not say. No keys in it yet: an empty dictionary.
static NSDictionary *WAVaultRead(void) {
    NSMutableDictionary *q = WAVaultItem();
    q[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef out = NULL;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &out);
    NSData *d = CFBridgingRelease(out);
    if (st == errSecItemNotFound) return @{};
    id keys = st == errSecSuccess && d.length ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    return [keys isKindOfClass:[NSDictionary class]] ? keys : nil;
}

// YES once it is read back as it was written.
static BOOL WAVaultWrite(NSDictionary *keys) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:keys options:0 error:NULL];
    if (!d) return NO;
    NSDictionary *what = @{ (__bridge id)kSecValueData: d,
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly };
    OSStatus st = SecItemUpdate((__bridge CFDictionaryRef)WAVaultItem(), (__bridge CFDictionaryRef)what);
    if (st == errSecItemNotFound) {
        NSMutableDictionary *q = WAVaultItem();
        [q addEntriesFromDictionary:what];
        st = SecItemAdd((__bridge CFDictionaryRef)q, NULL);
    }
    return st == errSecSuccess && [WAVaultRead() isEqualToDictionary:keys];
}

@implementation WMSettings {
    NSDictionary *_prefs;
    NSDictionary *_keys;                          // the API keys in the Keychain; nil: they are in _prefs
}
@synthesize photoStyleExtra = _photoStyleExtra;   // transient, not stored

+ (instancetype)shared {
    static WMSettings *s;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ s = [WMSettings new]; });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) [self reload];
    return self;
}

- (void)reload {
    NSUserDefaults *ud = [WAStore defaults];
    BOOL kb = [WAStore isExtension], moved = [ud boolForKey:kWAMovedKey];
    _prefs = [ud dictionaryForKey:kWASettingsKey] ?: @{};
    _keys = nil;
    if (![WAStore isShared]) return;
    if (!kb && !moved) return;
    _keys = WAVaultRead();
    if (!_keys) return;
    NSMutableDictionary *rest = [_prefs mutableCopy], *keys = [_keys mutableCopy];
    for (NSString *name in WAKeyNames()) {
        if (!rest[name]) continue;
        keys[name] = WAStr(rest[name], nil);      // ("" in the settings: that key was taken away)
        [rest removeObjectForKey:name];
    }
    BOOL plain = rest.count != _prefs.count;
    if (!plain && moved) return;                  // as it is nearly every time
    if (!WAVaultWrite(keys)) { if (!moved) _keys = nil; return; }        // the ones in the settings are used
    _keys = keys;
    if (!moved) [ud setBool:YES forKey:kWAMovedKey];
    if (plain) { _prefs = rest; [ud setObject:rest forKey:kWASettingsKey]; }     // last: from here on they are only there
}

- (NSString *)diagnostics {
    return [NSString stringWithFormat:@"%@\nClaude key: %@\nDeepSeek key: %@\nKimi key: %@",
            [WAStore sharingNote],
            self.claudeKey.length ? @"found" : @"missing",
            self.deepseekKey.length ? @"found" : @"missing",
            self.kimiKey.length ? @"found" : @"missing"];
}

- (void)clearLocalOverrides {}

// YES when the keyboard sees the value too.
- (BOOL)setValue:(id)value forSettingKey:(NSString *)key {
    if (!key.length) return NO;
#if WM_IN_APP
    [self reload];                                // WhatsApp stays open for days: the app may have changed something since
#endif
    if (_keys && [WAKeyNames() containsObject:key]) {                   // an API key does not go through the settings file
        NSMutableDictionary *keys = [_keys mutableCopy];
        keys[key] = WAStr(value, nil);
        if (WAVaultWrite(keys)) value = nil;
    }
    NSMutableDictionary *d = [_prefs mutableCopy] ?: [NSMutableDictionary dictionary];
    if (value) d[key] = value; else [d removeObjectForKey:key];
    [[WAStore defaults] setObject:d forKey:kWASettingsKey];
    [self reload];
    return [WAStore isShared];
}

#pragma mark - values (same names and defaults as the tweak)

- (WMAPIProvider)provider {
    NSInteger v = [_prefs[@"apiProvider"] integerValue];
    return (v == WMAPIProviderDeepSeek || v == WMAPIProviderKimi) ? (WMAPIProvider)v : WMAPIProviderClaude;
}
- (NSString *)_key:(NSString *)name { return WAStr(_prefs[name] ?: _keys[name], @""); }
- (NSString *)claudeKey   { return [self _key:@"claudeAPIKey"]; }
- (NSString *)deepseekKey { return [self _key:@"deepseekAPIKey"]; }
- (NSString *)kimiKey     { return [self _key:@"kimiAPIKey"]; }
- (BOOL)wa_keysInKeychain { return _keys != nil; }
- (NSString *)soundLikeMe { return WAStr(_prefs[@"soundLikeMe"], @""); }
- (NSString *)myCity      { return WAStr(_prefs[@"myCity"], @""); }
- (BOOL)claudeSendsScreenshot { return YES; }      // a screenshot is all this build ever has

- (NSString *)keyForProvider:(WMAPIProvider)p {
    if (p == WMAPIProviderDeepSeek) return self.deepseekKey;
    if (p == WMAPIProviderKimi)     return self.kimiKey;
    return self.claudeKey;
}
- (NSString *)_keyNameForProvider:(WMAPIProvider)p {
    if (p == WMAPIProviderDeepSeek) return @"deepseekAPIKey";
    if (p == WMAPIProviderKimi)     return @"kimiAPIKey";
    return @"claudeAPIKey";
}

- (NSString *)deepseekBaseURL  { return WABase(_prefs[@"deepseekBaseURL"], @"https://api.deepseek.com"); }
- (NSString *)deepseekEndpoint { return [self.deepseekBaseURL stringByAppendingString:@"/chat/completions"]; }
- (NSString *)kimiBaseURL      { return WABase(_prefs[@"kimiBaseURL"], @"https://api.moonshot.ai/v1"); }
- (NSString *)kimiEndpoint     { return [self.kimiBaseURL stringByAppendingString:@"/chat/completions"]; }

- (NSString *)_chosenModelForProvider:(WMAPIProvider)p {
    NSString *m = WAStr(_prefs[WAModelKey(p)], @"");
    return (p == WMAPIProviderClaude && [m isEqualToString:kWARetiredClaude]) ? @"" : m;
}
- (NSString *)modelForProvider:(WMAPIProvider)p {
    NSString *def = @"claude-haiku-5-5";
    if (p == WMAPIProviderDeepSeek) def = @"deepseek-chat";
    else if (p == WMAPIProviderKimi) def = @"kimi-latest";
    return WAStr([self _chosenModelForProvider:p], def);
}
- (BOOL)hasChosenModelForProvider:(WMAPIProvider)p { return [self _chosenModelForProvider:p].length > 0; }
#if WM_IN_APP
+ (NSString *)keyPlace { return @"in Settings (tap the provider's name at the top)"; }
#else
+ (NSString *)keyPlace { return @"in the Wingman app, under AI"; }
#endif
- (NSString *)claudeModel   { return [self modelForProvider:WMAPIProviderClaude]; }
- (NSString *)deepseekModel { return [self modelForProvider:WMAPIProviderDeepSeek]; }
- (NSString *)kimiModel     { return [self modelForProvider:WMAPIProviderKimi]; }

- (BOOL)saveModel:(NSString *)modelID forProvider:(WMAPIProvider)p {
    if (modelID.length == 0) return NO;
    return [self setValue:modelID forSettingKey:WAModelKey(p)];
}
- (BOOL)saveProvider:(WMAPIProvider)p { return [self setValue:@((NSInteger)p) forSettingKey:@"apiProvider"]; }
- (BOOL)saveKey:(NSString *)key forProvider:(WMAPIProvider)p {
    NSString *t = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [self setValue:(t ?: @"") forSettingKey:[self _keyNameForProvider:p]];
}

#pragma mark - tweak-only settings (nothing here uses them)

+ (NSString *)jailbreakRoot { return nil; }
- (BOOL)autoDetectApps { return YES; }
- (BOOL)autoScroll { return NO; }
- (NSArray<NSString *> *)manualApps { return @[]; }
- (NSArray<NSString *> *)hiddenApps { return @[]; }
#if WM_IN_APP                                     // the bubble and the sheet are the tweak's: so are their settings
- (CGFloat)plusBubbleOpacity {
    id v = _prefs[@"plusBubbleOpacity"];
    return MAX(0.15, MIN(1.0, [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 1.0));
}
- (id)plusValueForKey:(NSString *)key { return key.length ? _prefs[key] : nil; }
#else
- (CGFloat)plusBubbleOpacity { return 1.0; }
#endif
- (BOOL)plusBubbleThemed { return NO; }
- (BOOL)bubbleOnRight { return YES; }
- (CGFloat)bubbleAlpha { return 1.0; }

@end
