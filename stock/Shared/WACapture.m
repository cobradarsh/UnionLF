/*  WACapture.m — see WACapture.h.  */

#import "WACapture.h"
#import <UIKit/UIKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreImage/CoreImage.h>

static NSArray<NSString *> *WACaptureGroupsIn(NSString *bundlePath) {
    NSData *d = [NSData dataWithContentsOfFile:[bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"]];
    if (!d.length) return @[];
    NSRange a = [d rangeOfData:[@"<?xml" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, d.length)];
    if (a.location == NSNotFound) return @[];
    NSRange b = [d rangeOfData:[@"</plist>" dataUsingEncoding:NSASCIIStringEncoding] options:0
                         range:NSMakeRange(a.location, d.length - a.location)];
    if (b.location == NSNotFound) return @[];
    id plist = [NSPropertyListSerialization propertyListWithData:[d subdataWithRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)]
                                                         options:0 format:NULL error:NULL];
    id ent = [plist isKindOfClass:[NSDictionary class]] ? plist[@"Entitlements"] : nil;
    id groups = [ent isKindOfClass:[NSDictionary class]] ? ent[@"com.apple.security.application-groups"] : nil;
    NSMutableArray *out = [NSMutableArray array];
    if ([groups isKindOfClass:[NSArray class]])
        for (id g in groups) if ([g isKindOfClass:[NSString class]] && [g length]) [out addObject:g];
    return out;
}

// The same search as WAStore: the name in Info.plist, AltStore's key, then whatever the signing profile grants.
NSURL *WACaptureDir(void) {
    static NSURL *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSBundle *me = [NSBundle mainBundle];
        NSMutableOrderedSet<NSString *> *cand = [NSMutableOrderedSet orderedSet];
        id named = me.infoDictionary[@"WAAppGroup"];
        if ([named isKindOfClass:[NSString class]] && [named length]) [cand addObject:named];
        id alt = me.infoDictionary[@"ALTAppGroups"];
        if ([alt isKindOfClass:[NSArray class]])
            for (id g in alt) if ([g isKindOfClass:[NSString class]]) [cand addObject:g];
        [cand addObjectsFromArray:WACaptureGroupsIn(me.bundlePath)];
        if ([me.bundlePath hasSuffix:@".appex"])
            [cand addObjectsFromArray:WACaptureGroupsIn(
                [[me.bundlePath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent])];
        for (NSString *g in cand) {
            NSURL *u = nil;
            @try { u = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:g]; }
            @catch (__unused id e) {}
            if (u) { dir = u; break; }
        }
    });
    return dir;
}

NSURL *WACaptureFile(void) { return [WACaptureDir() URLByAppendingPathComponent:@"wa-capture.jpg"]; }

static NSURL *WACaptureMark(void) { return [WACaptureDir() URLByAppendingPathComponent:@"wa-capture.on"]; }

BOOL WACaptureRunning(void) {
    NSURL *m = WACaptureMark();
    if (!m) return NO;
    NSDate *at = [[NSFileManager defaultManager] attributesOfItemAtPath:m.path error:NULL][NSFileModificationDate];
    return at && -[at timeIntervalSinceNow] < 8;
}

void WACaptureBeat(BOOL running) {
    NSURL *m = WACaptureMark();
    if (!m) return;
    if (running) [[NSData data] writeToURL:m atomically:NO];
    else {
        [[NSFileManager defaultManager] removeItemAtURL:m error:NULL];
        NSURL *f = WACaptureFile();
        if (f) [[NSFileManager defaultManager] removeItemAtURL:f error:NULL];
    }
}

NSData *WACaptureJPEG(CVPixelBufferRef frame, uint32_t orientation) {
    if (!frame) return nil;
    CGImageRef cg = NULL;
    if (VTCreateCGImageFromCVPixelBuffer(frame, NULL, &cg) != noErr || !cg) {
        cg = NULL;
        static CIContext *ctx;
        static dispatch_once_t once;
        dispatch_once(&once, ^{ ctx = [CIContext contextWithOptions:@{ kCIContextCacheIntermediates: @NO }]; });
        CIImage *ci = [CIImage imageWithCVPixelBuffer:frame];
        if (ci) cg = [ctx createCGImage:ci fromRect:ci.extent];
    }
    if (!cg) return nil;
    UIImageOrientation o = UIImageOrientationUp;                 // CGImagePropertyOrientation -> UIImageOrientation
    switch (orientation) {
        case 3: o = UIImageOrientationDown; break;
        case 6: o = UIImageOrientationRight; break;
        case 8: o = UIImageOrientationLeft; break;
        default: break;
    }
    UIImage *img = [UIImage imageWithCGImage:cg scale:1 orientation:o];
    CGImageRelease(cg);
    if (o != UIImageOrientationUp) {                             // turned upright, so a plain crop works later
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
        f.scale = 1; f.opaque = YES;
        CGSize s = img.size;
        img = [[[UIGraphicsImageRenderer alloc] initWithSize:s format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [img drawInRect:CGRectMake(0, 0, s.width, s.height)];
        }];
    }
    return UIImageJPEGRepresentation(img, 0.9);
}
