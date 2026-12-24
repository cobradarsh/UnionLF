/*  WICapture.m — WPCapture inside an app: the screen, drawn from the app's own windows.

    The tweak asks iOS for a picture of the whole screen, which only SpringBoard gets. An app can draw its own windows,
    and that is all a chat needs: no status bar, and the place of the keyboard stays empty. Wingman's own windows are
    left out while drawing, so the bubble need not vanish for a moment first, as it has to in the tweak.

    Everything else (the fingerprints, the judge that says when a scrolled page is worth a frame) is WPCapture.m's.   */

#import "WPlus.h"

static CGFloat const kWIFrameLongEdge = 1900;     // as kWPFrameMaxLongEdge: what the reader and the models get from the tweak
static CGFloat const kWIProbeLongEdge = 240;      // a fingerprint is 24 x 48: five pixels of the picture for each of its cells

// WPCapture.m leaves these four out when WM_IN_APP is set: they are in here only.
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"

@implementation WPCapture (InApp)

// Where the chat ends, for the reader: the top of the message box when there is one, so words I have typed but not
// sent are never taken for a message. (In the tweak it is the keyboard's top, and the box has to be guessed from it.)
+ (CGFloat)keyboardTop { return [NSThread isMainThread] ? [WIApp chatEnd] : -1; }

+ (UIImage *)captureNow {
    if (![NSThread isMainThread]) return nil;
    CGFloat end = [self keyboardTop];
    UIImage *shot = nil;
    @autoreleasepool { shot = [WIApp pictureOfLongEdge:kWIFrameLongEdge]; }
    [WMOCR noteKeyboardTop:end forFrame:shot];
    if (shot && [WIApp leftOutOf:@[ shot ]]) [WIApp log:@"picture: the app keeps a part of this page out of pictures; left out"];
    return shot;
}

// Nothing has to be hidden: neither block is needed.
+ (UIImage *)captureScreenHiding:(__unused void(^)(void))hide restore:(__unused void(^)(void))show { return [self captureNow]; }

+ (NSData *)probeSignature {
    if (![NSThread isMainThread]) return nil;
    NSData *sig = nil;
    @autoreleasepool { sig = [self signatureOf:[WIApp pictureOfLongEdge:kWIProbeLongEdge]]; }
    return sig;
}

@end
