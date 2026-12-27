/*  KitSettings.m — the package's page in Settings. The rows are in settings/Root.plist; a row with a value has `key`
    and `default`, and tools/pack.py adds get, set and the rest. Settings loads this only when the page is opened.

    Two more kinds of rows:
      cell PSTitleValueCell, get kitStatus:, kitStatus = <key>      a line from <data>/status.plist
      cell PSButtonCell, action kitPress:, kitPost = <word>         posts com.adarsh.<name>/<word>;
                                      kitAsk = <question>           ...after a yes                                  */

#import "Kit.h"
#import <UIKit/UIKit.h>
#import <notify.h>

@interface PSSpecifier : NSObject
@property (nonatomic, retain) NSString *identifier;
- (id)propertyForKey:(NSString *)key;
@end

@interface PSListController : UIViewController {
    NSArray *_specifiers;
}
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifiers;
- (void)reloadSpecifier:(PSSpecifier *)specifier animated:(BOOL)animated;
- (NSArray *)specifiers;
@end

@interface KIT_CLASS(SettingsController) : PSListController
@end

// A package that keeps something elsewhere brings its own versions of these two.
__attribute__((weak)) void KitSettingChanged(__unused NSString *key, __unused id value) {}
__attribute__((weak)) NSDictionary *KitStatusLive(void) { return nil; }

@implementation KIT_CLASS(SettingsController) {
    int _token;
    NSDictionary *_status;
}

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    __weak typeof(self) me = self;
    if (!_token) notify_register_dispatch(KIT_NOTE("status"), &_token, dispatch_get_main_queue(), ^(__unused int t) { [me kitRefresh]; });
    notify_post(KIT_NOTE("look"));                             // the tweak writes what it has now
    [self kitRefresh];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (_token) { notify_cancel(_token); _token = 0; }
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    CFStringRef key = (__bridge CFStringRef)[specifier propertyForKey:@"key"], domain = (__bridge CFStringRef)KIT_DOMAIN;
    id value = key ? CFBridgingRelease(CFPreferencesCopyAppValue(key, domain)) : nil;
    return value ?: [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    CFStringRef key = (__bridge CFStringRef)[specifier propertyForKey:@"key"], domain = (__bridge CFStringRef)KIT_DOMAIN;
    if (!key) return;
    CFPreferencesSetAppValue(key, (__bridge CFPropertyListRef)value, domain);
    CFPreferencesAppSynchronize(domain);
    KitSettingChanged((__bridge NSString *)key, value);
    notify_post(KIT_NOTE("prefs"));
}

- (void)kitRefresh {
    _status = KitStatusLive() ?: [NSDictionary dictionaryWithContentsOfFile:KitDataFile(@"status.plist")];
    for (PSSpecifier *s in [self specifiers]) if ([s propertyForKey:@"kitStatus"]) [self reloadSpecifier:s animated:NO];
}

- (id)kitStatus:(PSSpecifier *)specifier {
    id value = _status[[specifier propertyForKey:@"kitStatus"]];
    return value ? [value description] : ([specifier propertyForKey:@"kitNone"] ?: @"–");
}

- (void)kitPress:(PSSpecifier *)specifier {
    NSString *word = [specifier propertyForKey:@"kitPost"], *ask = [specifier propertyForKey:@"kitAsk"];
    if (word.length == 0) return;
    dispatch_block_t go = ^{ notify_post([NSString stringWithFormat:@"%s%@", KIT_NOTE(""), word].UTF8String); };
    if (ask.length == 0) { go(); return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[specifier propertyForKey:@"label"] message:ask preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Yes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { go(); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
