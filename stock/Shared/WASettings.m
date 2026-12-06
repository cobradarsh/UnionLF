/*  WASettings.m — WMSettings for the stock app.

    Same class and the same setting names as the tweak's WMSettings.m, so WMAPIClient, WMPrompts and WMModels
    compile unchanged. The tweak has to hunt for its settings through a jailbreak's file system; here they are
    one dictionary in WAStore (shared with the keyboard when there is an App Group).                        */

#import "WAShared.h"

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

@implementation WMSettings {
    NSDictionary *_prefs;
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
    _prefs = [[WAStore defaults] dictionaryForKey:kWASettingsKey] ?: @{};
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
- (NSString *)claudeKey   { return WAStr(_prefs[@"claudeAPIKey"], @""); }
- (NSString *)deepseekKey { return WAStr(_prefs[@"deepseekAPIKey"], @""); }
- (NSString *)kimiKey     { return WAStr(_prefs[@"kimiAPIKey"], @""); }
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

- (NSString *)modelForProvider:(WMAPIProvider)p {
    NSString *def = @"claude-sonnet-4-5-20250929";
    if (p == WMAPIProviderDeepSeek) def = @"deepseek-chat";
    else if (p == WMAPIProviderKimi) def = @"kimi-latest";
    return WAStr(_prefs[WAModelKey(p)], def);
}
- (BOOL)hasChosenModelForProvider:(WMAPIProvider)p { return WAStr(_prefs[WAModelKey(p)], @"").length > 0; }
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
- (CGFloat)plusBubbleOpacity { return 1.0; }
- (BOOL)plusBubbleThemed { return NO; }
- (BOOL)bubbleOnRight { return YES; }
- (CGFloat)bubbleAlpha { return 1.0; }

@end
