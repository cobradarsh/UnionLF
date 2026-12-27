/*  ArgalaLocks.h — which apps are locked. One empty file per app: the App Store's service may ask whether a file exists,
    wherever it is, but its sandbox does not let it read a tweak's settings.                                          */
#import "../kit/Kit.h"

BOOL ArgalaLocked(NSString *bundleID);                         // NO while Argala is switched off
BOOL ArgalaHasLock(NSString *bundleID);                        // also while Argala is switched off
BOOL ArgalaIsOn(void);
BOOL ArgalaSetLocked(NSString *bundleID, BOOL locked);         // from Settings
BOOL ArgalaSetOn(BOOL on);
NSInteger ArgalaCount(void);                                   // Settings only

// What Update All may update: `asked` (or, when that is empty, `installed`) without the locked ones. An empty list would mean
// "everything" to the App Store, so it is never empty.
NSArray<NSString *> *ArgalaAllowed(NSArray<NSString *> *asked, NSArray<NSString *> *installed, BOOL (^locked)(NSString *));
