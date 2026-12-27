/*  SetuPaste.m — reads and writes the phone's clipboard from a service in the background. The entitlements
    com.apple.Pasteboard.background-access and .paste-unchecked make iOS allow that without a question.

    On the Mac (tests) the clipboard is a file: copy.txt or copy.png is what "the user" copied, put.txt and put.png
    are what came from the PC.                                                                                       */
#import "Setu.h"
#import <TargetConditionals.h>
#import <unistd.h>

@implementation SetuItem
@end

static void (^gChanged)(SetuItem *);

#if TARGET_OS_OSX

static void SetuTick(void) {
    for (NSString *name in @[ @"copy.txt", @"copy.png" ]) {
        NSString *file = [KitTestDir() stringByAppendingPathComponent:name];
        NSData *d = [NSData dataWithContentsOfFile:file];
        if (!d) continue;
        unlink(file.fileSystemRepresentation);
        SetuItem *item = [SetuItem new];
        if ([name hasSuffix:@"txt"]) item.text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]; else item.image = d;
        gChanged(item);
    }
    KitAfter(0.1, ^{ SetuTick(); });
}
void SetuPasteStart(void (^changed)(SetuItem *)) { gChanged = [changed copy]; SetuTick(); }
void SetuPastePut(SetuItem *item) {
    if (item.text) KitWriteFile([KitTestDir() stringByAppendingPathComponent:@"put.txt"], [item.text dataUsingEncoding:NSUTF8StringEncoding], 0600);
    if (item.image) KitWriteFile([KitTestDir() stringByAppendingPathComponent:@"put.png"], item.image, 0600);
}

#else

#import <UIKit/UIKit.h>

static NSInteger gCount = -1;                                  // the clipboard as we know it

static void SetuRead(void) {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    NSInteger count = pb.changeCount;
    if (count == gCount) return;                               // our own
    gCount = count;
    SetuItem *item = [SetuItem new];
    if (pb.hasImages && !pb.hasStrings) {
        item.image = [pb dataForPasteboardType:@"public.png"] ?: [pb dataForPasteboardType:@"public.jpeg"];
        if (!item.image) { UIImage *im = pb.image; item.image = im ? UIImagePNGRepresentation(im) : nil; }
    } else {
        item.text = pb.string ?: pb.URL.absoluteString;
    }
    if (item.text.length || item.image.length) gChanged(item);
}

static void SetuLook(void) {
    // Is it for this device only? The answer has no content, and asking does not wait for other devices.
    id line = KitMsg(NSClassFromString(@"PBServerConnection"), @"defaultConnection");
    SEL ask = NSSelectorFromString(@"localGeneralPasteboardCompletionBlock:");
    if (![line respondsToSelector:ask]) { SetuRead(); return; }
    void (^answer)(id, id) = ^(id collection, __unused id error) {
        BOOL only = KitBoolMsg(collection, @"isLocalOnly", NO);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!only) { SetuRead(); return; }
            gCount = UIPasteboard.generalPasteboard.changeCount;
            KitLog(@"clipboard: for this phone only, not sent");
        });
    };
    ((void (*)(id, SEL, id))objc_msgSend)(line, ask, answer);
}

void SetuPasteStart(void (^changed)(SetuItem *)) {
    gChanged = [changed copy];
    gCount = UIPasteboard.generalPasteboard.changeCount;       // what is there already is not news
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
        [pb setData:item.image forPasteboardType:png ? @"public.png" : @"public.jpeg"];
    }
    gCount = pb.changeCount;
}

#endif
