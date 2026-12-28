/*  SetuPaste.m — reads and writes the phone's clipboard from a service in the background. The entitlements
    com.apple.Pasteboard.background-access and .paste-unchecked make iOS allow that without a question; with
    .originating-bundle-id-query it also says whether something came from another device.

    On the Mac (tests) the clipboard is a file: copy.txt or copy.png is what "the user" copied (UTF-8, or UTF-16 with its
    mark in front), put.txt and put.png are what came from the PC.                                                   */
#import "Setu.h"
#import <TargetConditionals.h>
#import <unistd.h>

@implementation SetuItem
@end

static void (^gChanged)(SetuItem *);
static SetuWish (^gWish)(void);

#if TARGET_OS_OSX

static void SetuTick(void) {
    for (NSString *name in @[ @"copy.txt", @"copy.png" ]) {
        NSString *file = [KitTestDir() stringByAppendingPathComponent:name];
        NSData *d = [NSData dataWithContentsOfFile:file];
        if (!d) continue;
        unlink(file.fileSystemRepresentation);
        SetuItem *item = [SetuItem new];
        BOOL wide = d.length > 1 && ((const uint8_t *)d.bytes)[0] == 0xFF && ((const uint8_t *)d.bytes)[1] == 0xFE;
        if ([name hasSuffix:@"txt"]) item.text = [[NSString alloc] initWithData:d encoding:wide ? NSUTF16StringEncoding : NSUTF8StringEncoding]; else item.image = d;
        gChanged(gWish() >= (item.text ? SetuWishText : SetuWishAll) ? item : nil);
    }
    KitAfter(0.1, ^{ SetuTick(); });
}
void SetuPasteStart(SetuWish (^wish)(void), void (^changed)(SetuItem *)) { gWish = [wish copy]; gChanged = [changed copy]; SetuTick(); }
void SetuPastePut(SetuItem *item) {
    if (item.text) KitWriteFile([KitTestDir() stringByAppendingPathComponent:@"put.txt"], [item.text dataUsingEncoding:NSUTF8StringEncoding], 0600);
    if (item.image) KitWriteFile([KitTestDir() stringByAppendingPathComponent:@"put.png"], item.image, 0600);
}

#else

#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>

static NSInteger gOwn = -1;                                    // the clipboard's number after we wrote something there
static NSString *gSeen;                                        // the entry that was looked at last
static NSDate *gWhole;                                         // when the last entry goes that was given the usual time

// Did an app ask for less than the usual time, as password managers do? The older calls (-setData:forPasteboardType:,
// -setValue:forPasteboardType:, -addItems:) hand on the time of the entry before, so the usual one once more is nobody's wish.
static BOOL SetuShort(NSDate *born, NSDate *end, double usual) {
    if (!end || [end timeIntervalSinceDate:born ?: NSDate.date] > usual - (born ? 10 : 100)) { gWhole = end; return NO; }
    return !gWhole || ![end isEqualToDate:gWhole];
}

// Which entry is there, and why should the PC not have it (nil: it may)? iOS is asked for the entry on this phone and
// gives everything but the content. UIPasteboard would fetch what was just copied on another Apple device nearby.
static void SetuAsk(void (^then)(NSString *uuid, NSString *why)) {
    static double usual;
    if (usual == 0) {                                          // iOS lets every entry go after an hour; an app can ask for less
        double (*most)(void) = (double (*)(void))dlsym(RTLD_DEFAULT, "_PBDefaultMaxGeneralPasteboardAge");
        usual = most ? most() : 0;
        if (usual < 600 || usual > 30 * 86400) usual = 3600;
    }
    id server = KitMsg(NSClassFromString(@"PBServerConnection"), @"defaultConnection");
    SEL ask = NSSelectorFromString(@"localGeneralPasteboardCompletionBlock:");
    if (![server respondsToSelector:ask]) { then(NSUUID.UUID.UUIDString, @"this iOS does not say what kind of copy it is"); return; }
    void (^answer)(id, id) = ^(id entry, __unused id error) {
        id u = KitMsg(entry, @"UUID"), born = KitMsg(entry, @"creationDate"), end = KitMsg(entry, @"expirationDate");
        NSString *uuid = [u isKindOfClass:NSUUID.class] ? [u UUIDString] : @"";
        NSString *why = uuid.length == 0 ? @"nothing is there"
            : KitBoolMsg(entry, @"isLocalOnly", NO) ? @"it is for this phone only"
            : KitBoolMsg(entry, @"isOrWasRemote", NO) || KitBoolMsg(entry, @"isRemote", NO) ? @"it comes from another device" : nil;
        if (![born isKindOfClass:NSDate.class]) born = nil;
        if (![end isKindOfClass:NSDate.class]) end = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL hurry = SetuShort(born, end, usual);          // asked for every entry: the next one may have its time from this one
            then(uuid, why ?: hurry ? @"it is there for a short time only" : nil);
        });
    };
    ((void (*)(id, SEL, id))objc_msgSend)(server, ask, answer);
}

// PNG and JPEG go as they are; a JPEG that lies on its side says so, and the PC turns it. Other kinds, HEIC above all, are
// made into a JPEG of up to 12 megapixels: this service has only so much memory.
static NSData *SetuPicture(UIPasteboard *pb) {
    NSData *d = [pb dataForPasteboardType:@"public.png"] ?: [pb dataForPasteboardType:@"public.jpeg"];
    if (d.length) return d;
    NSSet *kinds = [NSSet setWithArray:CFBridgingRelease(CGImageSourceCopyTypeIdentifiers()) ?: @[]];
    UIImage *im = nil;
    for (NSString *kind in pb.pasteboardTypes) {
        if (im || ![kinds containsObject:kind] || !(d = [pb dataForPasteboardType:kind]).length) continue;
        CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL);
        if (!source) continue;
        CGImageRef upright = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)@{ (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge id)kCGImageSourceCreateThumbnailWithTransform: @YES, (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @4096 });
        CFRelease(source);
        if (upright) { im = [UIImage imageWithCGImage:upright]; CGImageRelease(upright); }
    }
    if (!im) im = pb.image;
    if (!im.CGImage) return nil;
    CGImageAlphaInfo alpha = CGImageGetAlphaInfo(im.CGImage);
    BOOL solid = alpha == kCGImageAlphaNone || alpha == kCGImageAlphaNoneSkipFirst || alpha == kCGImageAlphaNoneSkipLast;
    return solid ? UIImageJPEGRepresentation(im, 0.92) : UIImagePNGRepresentation(im);
}

static SetuItem *SetuRead(SetuWish wish) {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    SetuItem *item = [SetuItem new];
    if (!pb.hasImages || pb.hasStrings) item.text = pb.string ?: pb.URL.absoluteString;
    else if (wish == SetuWishAll) item.image = SetuPicture(pb);
    return item.text.length || item.image.length ? item : nil;
}

static void SetuLook(void) {
    SetuAsk(^(NSString *uuid, NSString *why) {
        if ([uuid isEqualToString:gSeen ?: @""]) return;       // one more signal for the same one, or another device has something
        gSeen = uuid;
        if (why) { KitLog(@"clipboard: not for the PC, %@", why); gChanged(nil); return; }
        if (UIPasteboard.generalPasteboard.changeCount == gOwn) return;
        SetuWish wish = gWish();
        SetuItem *item = nil;
        if (wish != SetuWishNothing) @autoreleasepool { item = SetuRead(wish); }
        SetuAsk(^(NSString *now, __unused NSString *w) {       // was it that one that was read, or already the next one?
            if ([now isEqualToString:uuid]) gChanged(item);
        });
    });
}

void SetuPasteStart(SetuWish (^wish)(void), void (^changed)(SetuItem *)) {
    gWish = [wish copy];
    gChanged = [changed copy];
    SetuAsk(^(NSString *uuid, __unused NSString *why) { gSeen = uuid; });      // what is there already is not news
    KitListen("com.apple.pasteboard.notify.changed", ^{
        static NSUInteger turn;
        NSUInteger mine = ++turn;
        KitAfter(0.25, ^{ if (mine == turn) SetuLook(); });    // several signals for one copy
    });
}

void SetuPastePut(SetuItem *item) {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    if (item.text) pb.string = item.text;
    else if (item.image) {
        const uint8_t *b = item.image.bytes;
        BOOL png = item.image.length > 4 && b[0] == 0x89 && b[1] == 'P';
        [pb setItems:@[ @{ (png ? @"public.png" : @"public.jpeg"): item.image } ] options:@{}];        // with a time of its own, see SetuShort
    }
    gOwn = pb.changeCount;
}

#endif
