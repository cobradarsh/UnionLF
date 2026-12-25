// The page "Encore Lite" in Settings: one switch for the App Store part. common/Switch.h says what the switch is.
#import <UIKit/UIKit.h>
#include <fcntl.h>
#include "../common/Switch.h"

// From the private framework Preferences: the SDK has it without headers.
@interface PSSpecifier : NSObject
@end
@interface PSListController : UIViewController {
    NSArray *_specifiers;
}
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (void)reloadSpecifier:(PSSpecifier *)specifier animated:(BOOL)animated;
@end

@interface EncoreSettingsController : PSListController
@end

@implementation EncoreSettingsController

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

// The page has one row with a value.
- (id)readPreferenceValue:(PSSpecifier *)specifier { return @(!encore_switched_off()); }

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    const bool on = [value boolValue];
    if (on) {
        unlink(encore_off_file()); unlink(kOffUntilRestart);
    } else {
        int file = open(encore_off_file(), O_WRONLY | O_CREAT | O_CLOEXEC, 0644);
        if (file >= 0) close(file);
    }
    if (encore_switched_off() != on) return;
    // In the folder of the second file only a file's owner can delete it, and that is root if it was made over SSH.
    NSString *why = on ? [NSString stringWithFormat:@"The file %s keeps it off, and Settings may not delete it. Delete it in Filza or restart the iPhone.", kOffUntilRestart]
                       : [NSString stringWithFormat:@"Settings could not create the file %s.", encore_off_file()];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"The switch did not change" message:why preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
    [self reloadSpecifier:specifier animated:YES];
}

@end
