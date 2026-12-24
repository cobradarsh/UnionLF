// The people in a picture (gaps/modules/Vision).
#import <CoreImage/CoreImage.h>
#import <Vision/Vision.h>

/// Where people are, in the size of the picture as it is seen: 32-bit numbers from 0 to 1. NULL if that cannot be told.
__attribute__((visibility("hidden"))) CVPixelBufferRef encore_people(CIImage *image, uint32_t orientation) CF_RETURNS_RETAINED {
    VNGeneratePersonSegmentationRequest *request = [VNGeneratePersonSegmentationRequest new];
    request.qualityLevel = VNGeneratePersonSegmentationRequestQualityLevelAccurate;
    request.outputPixelFormat = kCVPixelFormatType_OneComponent8;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCIImage:image orientation:orientation options:@{}];
    if (![handler performRequests:@[request] error:NULL] || !request.results.count) return NULL;
    CIImage *found = [CIImage imageWithCVPixelBuffer:request.results[0].pixelBuffer];
    CGSize size = [image imageByApplyingOrientation:(int)orientation].extent.size;
    CVPixelBufferRef mask = NULL;
    if (found.extent.size.width < 1 || CVPixelBufferCreate(NULL, (size_t)size.width, (size_t)size.height, kCVPixelFormatType_OneComponent32Float,
            (__bridge CFDictionaryRef)@{ (id)kCVPixelBufferIOSurfacePropertiesKey: @{} }, &mask) != kCVReturnSuccess) return NULL;
    found = [found imageByApplyingTransform:CGAffineTransformMakeScale(size.width / found.extent.size.width, size.height / found.extent.size.height)];
    [[CIContext contextWithOptions:@{ kCIContextWorkingColorSpace: NSNull.null }] render:found toCVPixelBuffer:mask bounds:(CGRect){ CGPointZero, size } colorSpace:nil];
    return mask;
}
