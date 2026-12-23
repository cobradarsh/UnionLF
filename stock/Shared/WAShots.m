/*  WAShots.m — your newest screenshots, read from Photos.

    A keyboard extension uses the Photos permission of its app, and it needs "Full Access" there: with
    "Limited" access iOS only shows the pictures you picked by hand, never the screenshot you just took.
    The permission question itself can only be asked by the app, not by the keyboard.

    Only screenshots are ever taken by themselves, and a second or third one only when it was taken within three
    minutes of the newest: an older one shows another chat. Any other picture is used only after a tap for it. */

#import "WAShared.h"
#import <string.h>

static NSTimeInterval const kTogether = 180;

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

// The newest pictures of any kind, newest first.
+ (NSArray<WAShot *> *)_newest:(NSUInteger)limit {
    if (![self canRead]) return @[];
    NSMutableArray<WAShot *> *found = [NSMutableArray array];
    @try {
        PHFetchOptions *o = [PHFetchOptions new];
        o.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:@"creationDate" ascending:NO] ];
        o.fetchLimit = limit;
        PHFetchResult<PHAsset *> *r = [PHAsset fetchAssetsWithMediaType:PHAssetMediaTypeImage options:o];
        for (NSUInteger i = 0; i < r.count; i++) {
            PHAsset *a = r[i];
            WAShot *s = [WAShot new];
            s.asset = a;
            s.date = a.creationDate ?: [NSDate distantPast];
            s.isScreenshot = (a.mediaSubtypes & PHAssetMediaSubtypePhotoScreenshot) != 0;
            [found addObject:s];
        }
    } @catch (__unused id e) {}
    return found;
}

// How many of the newest screenshots go together: the newest one, and the ones before it that were taken within
// three minutes of it. dates: newest first.
+ (NSInteger)countTogether:(NSArray<NSDate *> *)dates wanted:(NSInteger)wanted {
    NSInteger n = 0;
    for (NSDate *d in dates) {
        if (n >= wanted || [dates.firstObject timeIntervalSinceDate:d] > kTogether) break;
        n++;
    }
    return n;
}

// Newest first, screenshots only. Up to 1.0.19 the second and third were taken however old they were, and with no
// screenshot among the last 40 pictures, ordinary photos were sent in their place.
+ (NSArray<WAShot *> *)latest:(NSInteger)count {
    if (count < 1) return @[];
    NSMutableArray<WAShot *> *shots = [NSMutableArray array];
    NSMutableArray<NSDate *> *dates = [NSMutableArray array];
    for (WAShot *s in [self _newest:40]) {
        if (!s.isScreenshot) continue;
        [shots addObject:s];
        [dates addObject:s.date];
    }
    return [shots subarrayWithRange:NSMakeRange(0, (NSUInteger)[self countTogether:dates wanted:count])];
}

// The newest picture whatever it is (one saved from elsewhere is not marked as a screenshot). Only after a tap.
+ (WAShot *)latestPicture { return [self _newest:1].firstObject; }

+ (void)thumbnailFor:(WAShot *)shot side:(CGFloat)side completion:(void(^)(UIImage *))done {
    if (!shot.asset) { if (done) done(nil); return; }
    PHImageRequestOptions *o = [PHImageRequestOptions new];
    o.deliveryMode = PHImageRequestOptionsDeliveryModeHighQualityFormat;   // one callback, not two
    o.resizeMode = PHImageRequestOptionsResizeModeFast;
    o.networkAccessAllowed = NO;
    o.version = PHImageRequestOptionsVersionCurrent;
    CGFloat px = side * [UIScreen mainScreen].scale;
    [[PHImageManager defaultManager] requestImageForAsset:shot.asset targetSize:CGSizeMake(px, px * 2.2)
                                              contentMode:PHImageContentModeAspectFill options:o
                                            resultHandler:^(UIImage *image, NSDictionary *info) {
        BOOL degraded = [info[PHImageResultIsDegradedKey] boolValue];
        BOOL cancelled = [info[PHImageCancelledKey] boolValue];
        NSError *error = info[PHImageErrorKey];
        UIImage *usable = nil;
        NSString *problem = nil;
        if (image && !degraded && !cancelled && !error) {
            problem = [self validationProblemForImage:image];
            if (!problem) usable = image;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (problem) shot.loadProblem = problem;
            else if (usable) shot.loadProblem = nil;
            if (done) done(usable);
        });
    }];
}

+ (NSString *)validationProblemForImage:(UIImage *)image {
    CGImageRef cg = image.CGImage;
    if (!cg) return @"The screenshot could not be opened. Take it again, or use Typed.";
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (w < 64 || h < 64) return @"The screenshot is too small to read. Take it again, or use Typed.";

    // A fixed 48 x 48 sample is enough to reject a solid/near-solid protected capture and costs only a few KB.
    enum { side = 48, count = side * side };
    uint8_t px[count * 4];
    memset(px, 0, sizeof(px));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = space ? CGBitmapContextCreate(px, side, side, 8, side * 4, space,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big) : NULL;
    if (space) CGColorSpaceRelease(space);
    if (!c) return @"The screenshot could not be checked. Try opening it in the Wingman app first.";
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    CGContextDrawImage(c, CGRectMake(0, 0, side, side), cg);
    CGContextRelease(c);

    NSUInteger buckets[512] = {0};
    double sum = 0, sumSq = 0, edgeTotal = 0, low = 255, high = 0;
    NSUInteger edgeCount = 0;
    for (NSUInteger y = 0; y < side; y++) {
        for (NSUInteger x = 0; x < side; x++) {
            NSUInteger i = y * side + x, p = i * 4;
            uint8_t r = px[p], g = px[p + 1], b = px[p + 2];
            double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            sum += lum; sumSq += lum * lum;
            low = MIN(low, lum); high = MAX(high, lum);
            buckets[((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)]++;
            if (x + 1 < side) {
                uint8_t *q = px + p + 4;
                edgeTotal += fabs(lum - (0.2126 * q[0] + 0.7152 * q[1] + 0.0722 * q[2])); edgeCount++;
            }
            if (y + 1 < side) {
                uint8_t *q = px + p + side * 4;
                edgeTotal += fabs(lum - (0.2126 * q[0] + 0.7152 * q[1] + 0.0722 * q[2])); edgeCount++;
            }
        }
    }
    double mean = sum / count;
    double variance = MAX(0, sumSq / count - mean * mean);
    double edgeMean = edgeCount ? edgeTotal / edgeCount : 0;
    NSUInteger dominant = 0;
    for (NSUInteger i = 0; i < 512; i++) dominant = MAX(dominant, buckets[i]);
    BOOL solid = high - low < 18 && variance < 40 && edgeMean < 1.5;
    BOOL nearlySolid = (double)dominant / count > 0.985 && edgeMean < 1.0;
    if (solid || nearlySolid)
        return @"This screenshot looks blank. Check it in Photos; if it is blank there too, the app did not allow its contents to be captured. Use Typed instead.";
    return nil;
}

// Full-size pictures, oldest first (the order WMOCR merges frames in). Blank and failed loads stay out of the result.
// Two or three in the keyboard, which iOS ends when it takes too much memory, are asked for at the size the model is
// sent (1568 px on the long side): some 4 MB each once opened in place of 14.
+ (void)loadImagesFor:(NSArray<WAShot *> *)shots completion:(void(^)(NSArray<WAShot *> *))done {
    BOOL small = shots.count > 1 && [WAStore isExtension];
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
                o.resizeMode = small ? PHImageRequestOptionsResizeModeExact : PHImageRequestOptionsResizeModeNone;
                o.networkAccessAllowed = YES;
                o.version = PHImageRequestOptionsVersionCurrent;
                __block UIImage *got = nil;
                __block NSString *problem = nil;
                [[PHImageManager defaultManager] requestImageForAsset:s.asset
                                                           targetSize:(small ? CGSizeMake(1568, 1568) : PHImageManagerMaximumSize)
                                                          contentMode:(small ? PHImageContentModeAspectFit : PHImageContentModeDefault)
                                                              options:o
                                                        resultHandler:^(UIImage *image, NSDictionary *info) {
                    BOOL degraded = [info[PHImageResultIsDegradedKey] boolValue];
                    BOOL cancelled = [info[PHImageCancelledKey] boolValue];
                    NSError *error = info[PHImageErrorKey];
                    if (degraded || cancelled) return;
                    if (image && !error) got = image;
                    else if (error) problem = @"Photos could not open the original screenshot. Make sure it is downloaded to this iPhone, then try again.";
                }];
                if (got) problem = [self validationProblemForImage:got];
                if (got && !problem) {
                    s.image = got;
                    s.loadProblem = nil;
                    [loaded addObject:s];
                } else {
                    s.image = nil;
                    s.loadProblem = problem ?: @"The screenshot could not be opened. Take it again, or use Typed.";
                }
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
