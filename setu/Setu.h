/*  Setu.h — the phone's side: the clipboard and the screenshots.                                                    */
#import "../kit/Kit.h"

NS_ASSUME_NONNULL_BEGIN

@interface SetuItem : NSObject                                 // what was copied: a text or a picture
@property (nonatomic, copy, nullable) NSString *text;
@property (nonatomic, copy, nullable) NSData *image;
@end

typedef NS_ENUM(int, SetuWish) { SetuWishNothing, SetuWishText, SetuWishAll };                 // what may be read

// SetuPaste.m. `changed` runs on the main queue when something was copied on the phone: with it, or with nil when it is not
// for the PC. That is what is marked "this device only" (codes from Mudra), what is there for a short time only (a password
// manager), what was copied on another Apple device, and what `wish`, asked before anything is read, does not want.
void SetuPasteStart(SetuWish (^wish)(void), void (^changed)(SetuItem *_Nullable item));
void SetuPastePut(SetuItem *item);

// SetuShots.m. `taken` runs on the main queue for every new screenshot in the photo library's folders.
void SetuShotsStart(void (^taken)(NSString *file));
BOOL SetuIsScreenshot(NSData *start);                          // of the first bytes of a file

NS_ASSUME_NONNULL_END
