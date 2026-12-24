// Methods of iOS 17 and 18 that neither iOS 16 nor EncoreApps16 has. They are added when the library is loaded, and only to classes that
// the app has loaded itself, so that this library needs none of their frameworks.
#import <AVFoundation/AVFoundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

extern int64_t JSValueToInt64(JSContextRef context, JSValueRef value, JSValueRef *error);

static void add(const char *class, const char *method, const char *types, id code) {
    class_addMethod(objc_getClass(class), sel_registerName(method), imp_implementationWithBlock(code), types);
}
/// For one that EncoreApps16 has too, but not as iOS 17 and 18 do it.
static void replace(const char *class, const char *method, const char *types, id code) {
    class_replaceMethod(objc_getClass(class), sel_registerName(method), imp_implementationWithBlock(code), types);
}
@interface UIContextMenuInteraction (Open)
- (void)_presentMenuAtLocation:(CGPoint)place;
@end

/// The part 1 - bounce of a spring's critical damping; above it, 1 / (1 + bounce).
static double dampingRatio(CASpringAnimation *spring) { return spring.damping / (2 * sqrt(spring.stiffness * spring.mass)); }

/// The camera's picture as the sensor sees it is at 0 degrees: with the phone's top to the left in front, to the right at the back.
static BOOL isFront(AVCaptureConnection *connection) { return connection.inputPorts.firstObject.sourceDevicePosition == AVCaptureDevicePositionFront; }
static double angleOf(AVCaptureConnection *connection) {
    switch (connection.videoOrientation) {
    case AVCaptureVideoOrientationPortrait: return 90;
    case AVCaptureVideoOrientationPortraitUpsideDown: return 270;
    case AVCaptureVideoOrientationLandscapeRight: return isFront(connection) ? 180 : 0;
    case AVCaptureVideoOrientationLandscapeLeft: return isFront(connection) ? 0 : 180;
    }
    return 0;
}
static void turn(AVCaptureConnection *connection, double angle) {
    if (!connection.supportsVideoOrientation) return;
    const BOOL front = isFront(connection);
    switch ((int)(fmod(fmod(angle, 360) + 360, 360) / 90 + 0.5) % 4) {
    case 0: connection.videoOrientation = front ? AVCaptureVideoOrientationLandscapeLeft : AVCaptureVideoOrientationLandscapeRight; break;
    case 1: connection.videoOrientation = AVCaptureVideoOrientationPortrait; break;
    case 2: connection.videoOrientation = front ? AVCaptureVideoOrientationLandscapeRight : AVCaptureVideoOrientationLandscapeLeft; break;
    case 3: connection.videoOrientation = AVCaptureVideoOrientationPortraitUpsideDown; break;
    }
}

typedef struct { BOOL advanced; NSInteger level; } Ducking;      // AVAudioVoiceProcessingOtherAudioDuckingConfiguration
#define DUCKING "{AVAudioVoiceProcessingOtherAudioDuckingConfiguration=Bq}"

// What says whether the fingers or faces on the phone have changed (iOS 18). iOS 16 has it as a property of the LAContext.
@interface EncoreDomainStateBiometry : NSObject
@property (nonatomic) LABiometryType biometryType;
@property (nonatomic, copy) NSData *stateHash;
@end
@implementation EncoreDomainStateBiometry
@end
@interface EncoreDomainStateCompanion : NSObject
@end
@implementation EncoreDomainStateCompanion
- (NSSet *)availableCompanionTypes { return NSSet.set; }
- (NSData *)stateHash { return nil; }
- (NSData *)stateHashForCompanionType:(NSInteger)type { return nil; }
@end
@interface EncoreDomainState : NSObject
@property (nonatomic, readonly) EncoreDomainStateBiometry *biometry;
@property (nonatomic, readonly) EncoreDomainStateCompanion *companion;
@end
@implementation EncoreDomainState
- (instancetype)initWithContext:(LAContext *)context {
    if ((self = [super init])) {
        _companion = [EncoreDomainStateCompanion new];
        _biometry = [EncoreDomainStateBiometry new];
        _biometry.biometryType = context.biometryType;
        _biometry.stateHash = context.evaluatedPolicyDomainState;
    }
    return self;
}
- (NSData *)stateHash { return _biometry.stateHash; }
@end

__attribute__((constructor)) static void install(void) {
    add("LAContext", "domainState", "@@:", ^(LAContext *context) { return [[EncoreDomainState alloc] initWithContext:context]; });
    add("JSValue", "toInt64", "q@:", ^(JSValue *value) { return JSValueToInt64(value.context.JSGlobalContextRef, value.JSValueRef, NULL); });
    add("CASpringAnimation", "perceptualDuration", "d@:", ^(CASpringAnimation *spring) { return 2 * M_PI / sqrt(spring.stiffness / spring.mass); });
    add("CASpringAnimation", "bounce", "d@:", ^(CASpringAnimation *spring) {
        double ratio = dampingRatio(spring);
        return (CGFloat)(ratio <= 1 ? 1 - ratio : 1 / ratio - 1);
    });
    add("NSProcessInfo", "isDeviceCertifiedFor:", "B@:@", ^BOOL(id info, id kind) { return NO; });

    // The primary action of a control may be to show its menu.
    replace("UIControl", "performPrimaryAction", "v@:", ^(UIControl *control) {
        UIContextMenuInteraction *const menu = control.showsMenuAsPrimaryAction ? control.contextMenuInteraction : nil;
        const CGRect bounds = control.bounds;
        if (!control.enabled) return;
        if ([menu respondsToSelector:@selector(_presentMenuAtLocation:)]) [menu _presentMenuAtLocation:CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds))];
        else [control sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    });

    // EncoreApps16 adds these when an app makes a rotation coordinator, and some ask without one.
    add("AVCaptureConnection", "isVideoRotationAngleSupported:", "B@:d", ^BOOL(AVCaptureConnection *connection, double angle) {
        return connection.supportsVideoOrientation && fmod(angle, 90) == 0;
    });
    add("AVCaptureConnection", "videoRotationAngle", "d@:", ^(AVCaptureConnection *connection) { return angleOf(connection); });
    add("AVCaptureConnection", "setVideoRotationAngle:", "v@:d", ^(AVCaptureConnection *connection, double angle) { turn(connection, angle); });
    add("AVCaptureDevice", "displayVideoZoomFactorMultiplier", "d@:", ^(id camera) { return 1.0; });

    // While a call is on, iOS 16 always makes other sounds as quiet as it does by default.
    static char ducking, magic;
    add("AVAudioInputNode", "voiceProcessingOtherAudioDuckingConfiguration", DUCKING "@:", ^(id node) {
        Ducking value = {NO, 0};
        [objc_getAssociatedObject(node, &ducking) getValue:&value size:sizeof value];
        return value;
    });
    add("AVAudioInputNode", "setVoiceProcessingOtherAudioDuckingConfiguration:", "v@:" DUCKING, ^(id node, Ducking value) {
        objc_setAssociatedObject(node, &ducking, [NSValue valueWithBytes:&value objCType:DUCKING], OBJC_ASSOCIATION_RETAIN);
    });

    // VoiceOver's two-finger double tap: iOS 16 asks the method accessibilityPerformMagicTap, never a block.
    add("NSObject", "setAccessibilityMagicTapBlock:", "v@:@?", ^(id object, id block) { objc_setAssociatedObject(object, &magic, block, OBJC_ASSOCIATION_COPY); });
    add("NSObject", "accessibilityMagicTapBlock", "@?@:", ^(id object) { return objc_getAssociatedObject(object, &magic); });

    // CarPlay: iOS 16 lets only the driver choose a tab.
    add("CPTabBarTemplate", "selectTemplate:", "v@:@", ^(id bar, id template) {});
    add("CPTabBarTemplate", "selectTemplateAtIndex:", "v@:q", ^(id bar, NSInteger index) {});
}
