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

// What iOS says about the entry that is in the clipboard: everything but the content.
@interface SetuEntry : NSObject {
@public
    NSString *uuid;
    long long saved;                                           // when it was copied. What came while the phone was locked gets into a new entry at unlocking, with the old time
    NSDate *end;                                               // when it goes
    NSString *wish;                                            // why the app that copied it wants it to stay on the phone (nil: no such wish)
    BOOL remote;                                               // from another Apple device
}
@end
@implementation SetuEntry
@end

static SetuEntry *gSeen;                                       // the entry that was looked at or written last

// iOS is asked for the entry on this phone. UIPasteboard would fetch what was just copied on another Apple device nearby.
static void SetuAsk(void (^then)(SetuEntry *e)) {
    static double usual;
    if (usual == 0) {                                          // iOS lets every entry go after an hour; an app can ask for less
        double (*most)(void) = (double (*)(void))dlsym(RTLD_DEFAULT, "_PBDefaultMaxGeneralPasteboardAge");
        usual = most ? most() : 0;
        if (usual < 600 || usual > 30 * 86400) usual = 3600;
    }
    SetuEntry *e = [SetuEntry new];
    id server = KitMsg(NSClassFromString(@"PBServerConnection"), @"defaultConnection");
    SEL ask = NSSelectorFromString(@"localGeneralPasteboardCompletionBlock:");
    if (![server respondsToSelector:ask]) { e->uuid = NSUUID.UUID.UUIDString; e->wish = @"this iOS does not say what kind of copy it is"; then(e); return; }
    void (^answer)(id, id) = ^(id entry, __unused id error) {
        id u = KitMsg(entry, @"UUID"), born = KitMsg(entry, @"creationDate"), end = KitMsg(entry, @"expirationDate");
        e->uuid = [u isKindOfClass:NSUUID.class] ? [u UUIDString] : @"";
        e->saved = KitIntMsg(entry, @"saveTimestamp", 0);
        e->end = [end isKindOfClass:NSDate.class] ? end : nil;
        double given = !e->end ? usual : [e->end timeIntervalSinceDate:[born isKindOfClass:NSDate.class] ? born : NSDate.date];
        e->wish = KitBoolMsg(entry, @"isLocalOnly", NO) ? @"it is for this phone only" : given < usual - 10 ? @"it is there for a short time only" : nil;
        e->remote = KitBoolMsg(entry, @"isOrWasRemote", NO) || KitBoolMsg(entry, @"isRemote", NO);
        dispatch_async(dispatch_get_main_queue(), ^{ then(e); });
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
    SetuAsk(^(SetuEntry *e) {
        if (gSeen && ([e->uuid isEqualToString:gSeen->uuid] || (e->saved && e->saved == gSeen->saved))) return;     // one more signal for the same one, or another device has something
        if (e->uuid.length && !e->saved && !e->end && !e->wish && !e->remote) return;     // nobody copied this one: the empty clipboard that iOS shows while the phone is locked
        // An app that copies with one of the older calls (-setData:forPasteboardType:, -setValue:forPasteboardType:, -addItems:)
        // has no wishes of its own: iOS gives its entry the time and the mark of the one before. The same time tells.
        if (gSeen && gSeen->end && [e->end isEqualToDate:gSeen->end]) e->wish = gSeen->wish;
        gSeen = e;
        NSString *why = e->uuid.length == 0 ? @"nothing is there" : e->wish ?: e->remote ? @"it comes from another device" : nil;
        if (why) { KitLog(@"clipboard: not for the PC, %@", why); gChanged(nil); return; }
        SetuWish wish = gWish();
        SetuItem *item = nil;
        if (wish != SetuWishNothing) @autoreleasepool { item = SetuRead(wish); }
        SetuAsk(^(SetuEntry *now) {                            // was it that one that was read, or already the next one?
            if ([now->uuid isEqualToString:e->uuid]) gChanged(item);
        });
    });
}

void SetuPasteStart(SetuWish (^wish)(void), void (^changed)(SetuItem *)) {
    gWish = [wish copy];
    gChanged = [changed copy];
    dispatch_block_t there = ^{                                // what is there already is not news
        if (!gSeen) SetuAsk(^(SetuEntry *e) { if (!gSeen && (e->saved || e->end)) gSeen = e; });
    };
    there();
    KitListen("com.apple.springboard.lockstate", there);       // in case the phone was locked just now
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
        [pb setItems:@[ @{ (png ? @"public.png" : @"public.jpeg"): item.image } ] options:@{}];        // the older call would give it the time that the last copy has left
    }
    SetuAsk(^(SetuEntry *e) { e->wish = nil; gSeen = e; });    // no news, and no secret, though iOS marks whatever comes while the phone is locked as "this phone only"
}

#endif
