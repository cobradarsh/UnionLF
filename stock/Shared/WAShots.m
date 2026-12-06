/*  WAShots.m — your newest screenshots, read from Photos.

    A keyboard extension uses the Photos permission of its app, and it needs "Full Access" there: with
    "Limited" access iOS only shows the pictures you picked by hand, never the screenshot you just took.
    The permission question itself can only be asked by the app, not by the keyboard.                      */

#import "WAShared.h"

@implementation WAShot
@end

@implementation WAShots

+ (PHAuthorizationStatus)status {
    return [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
}

+ (BOOL)canRead {
    PHAuthorizationStatus s = [self status];
    return s == PHAuthorizationStatusAuthorized || s == PHAuthorizationStatusLimited;
}

+ (NSString *)statusText {
    switch ([self status]) {
        case PHAuthorizationStatusAuthorized:    return @"full access";
        case PHAuthorizationStatusLimited:       return @"limited (new screenshots are hidden)";
        case PHAuthorizationStatusNotDetermined: return @"not asked yet";
        case PHAuthorizationStatusRestricted:    return @"restricted on this iPhone";
        default:                                 return @"off";
    }
}

+ (void)requestAccess:(void(^)(PHAuthorizationStatus))done {
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(status); });
    }];
}

// Newest first. Screenshots when the latest pictures hold any, otherwise the latest pictures themselves
// (an image saved from elsewhere is not marked as a screenshot).
+ (NSArray<WAShot *> *)latest:(NSInteger)count {
    if (count < 1 || ![self canRead]) return @[];
    NSMutableArray<WAShot *> *shots = [NSMutableArray array], *any = [NSMutableArray array];
    @try {
        PHFetchOptions *o = [PHFetchOptions new];
        o.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"creationDate" ascending:NO] ];
        o.fetchLimit = 40;
        PHFetchResult<PHAsset *> *r = [PHAsset fetchAssetsWithMediaType:PHAssetMediaTypeImage options:o];
        for (NSUInteger i = 0; i < r.count; i++) {
            PHAsset *a = r[i];
            WAShot *s = [WAShot new];
            s.asset = a;
            s.date = a.creationDate ?: [NSDate distantPast];
            s.isScreenshot = (a.mediaSubtypes & PHAssetMediaSubtypePhotoScreenshot) != 0;
            if (s.isScreenshot && (NSInteger)shots.count < count) [shots addObject:s];
            if ((NSInteger)any.count < count) [any addObject:s];
        }
    } @catch (__unused id e) {}
    return shots.count ? shots : any;
}

+ (void)thumbnailFor:(WAShot *)shot side:(CGFloat)side completion:(void(^)(UIImage *))done {
    if (!shot.asset) { if (done) done(nil); return; }
    PHImageRequestOptions *o = [PHImageRequestOptions new];
    o.deliveryMode = PHImageRequestOptionsDeliveryModeHighQualityFormat;   // one callback, not two
    o.resizeMode = PHImageRequestOptionsResizeModeFast;
    o.networkAccessAllowed = NO;
    CGFloat px = side * [UIScreen mainScreen].scale;
    [[PHImageManager defaultManager] requestImageForAsset:shot.asset targetSize:CGSizeMake(px, px * 2.2)
                                              contentMode:PHImageContentModeAspectFill options:o
                                            resultHandler:^(UIImage *image, NSDictionary *info) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(image); });
    }];
}

// Full-size pictures, oldest first (the order WMOCR merges frames in).
+ (void)loadImagesFor:(NSArray<WAShot *> *)shots completion:(void(^)(NSArray<WAShot *> *))done {
    NSArray<WAShot *> *ordered = [shots sortedArrayUsingComparator:^NSComparisonResult(WAShot *a, WAShot *b) {
        return [a.date compare:b.date];
    }];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<WAShot *> *loaded = [NSMutableArray array];
        for (WAShot *s in ordered) {
            if (!s.asset) continue;
            @autoreleasepool {
                PHImageRequestOptions *o = [PHImageRequestOptions new];
                o.synchronous = YES;
                o.deliveryMode = PHImageRequestOptionsDeliveryModeHighQualityFormat;
                o.resizeMode = PHImageRequestOptionsResizeModeNone;
                o.networkAccessAllowed = YES;
                __block UIImage *got = nil;
                [[PHImageManager defaultManager] requestImageForAsset:s.asset targetSize:PHImageManagerMaximumSize
                                                          contentMode:PHImageContentModeDefault options:o
                                                        resultHandler:^(UIImage *image, NSDictionary *info) { got = image; }];
                if (got) { s.image = got; [loaded addObject:s]; }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (done) done(loaded); });
    });
}

// A screenshot taken while the Wingman keyboard was up shows the keyboard itself (its vibe names and the
// replies it wrote last time). That part is cut off so it is never read as part of the chat.
+ (UIImage *)image:(UIImage *)image withoutBottom:(CGFloat)fraction {
    CGImageRef cg = image.CGImage;
    if (!cg || fraction <= 0.01 || fraction >= 0.9) return image;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    size_t keep = (size_t)((1.0 - fraction) * (CGFloat)h);
    if (keep < 64 || keep >= h) return image;
    CGImageRef cut = CGImageCreateWithImageInRect(cg, CGRectMake(0, 0, w, keep));
    if (!cut) return image;
    UIImage *out = [UIImage imageWithCGImage:cut scale:image.scale orientation:image.imageOrientation];
    CGImageRelease(cut);
    return out;
}

@end
