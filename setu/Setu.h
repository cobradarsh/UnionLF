/*  Setu.h — the phone's side: the clipboard and the screenshots.                                                    */
#import "../kit/Kit.h"

NS_ASSUME_NONNULL_BEGIN

@interface SetuItem : NSObject                                 // what was copied: a text or a picture
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, copy, nullable) NSData *image;
@end

// SetuPaste.m. `changed` runs on the main queue when someone else copied something. Items marked "this device only"
// (codes from Mudra, passwords from a password manager) are not reported.
void SetuPasteStart(void (^changed)(SetuItem *item));
void SetuPastePut(SetuItem *item);

// SetuShots.m. `taken` runs on the main queue for every new screenshot in the photo library's folders.
void SetuShotsStart(void (^taken)(NSString *file));
BOOL SetuIsScreenshot(NSData *start);                          // of the first bytes of a file

NS_ASSUME_NONNULL_END
