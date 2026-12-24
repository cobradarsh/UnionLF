// Classes of iOS 17 and 18 that apps name.
#import <UIKit/UIKit.h>

// The tools of a PKToolPicker (gaps/modules/PencilKit).
@interface PKToolPickerItem : NSObject <NSCopying>
@property (nonatomic, copy) NSString *identifier;
@end
@implementation PKToolPickerItem
- (id)copyWithZone:(NSZone *)zone {
    PKToolPickerItem *item = [self.class new];
    item.identifier = _identifier;
    return item;
}
@end
@interface PKToolPickerInkingItem : PKToolPickerItem
@property (nonatomic) BOOL allowsColorSelection;
@end
@implementation PKToolPickerInkingItem
@end
@interface PKToolPickerEraserItem : PKToolPickerItem
@end
@implementation PKToolPickerEraserItem
@end
@interface PKToolPickerLassoItem : PKToolPickerItem
@end
@implementation PKToolPickerLassoItem
- (instancetype)init {
    if ((self = [super init])) self.identifier = @"com.apple.lasso";
    return self;
}
@end

__attribute__((visibility("hidden"))) id encore_tool_item(NSString *kind, NSString *identifier) NS_RETURNS_RETAINED {
    PKToolPickerItem *item = [NSClassFromString(kind) new];
    item.identifier = identifier;
    return item;
}

/// The bar that shows where text is typed, for apps that draw text fields themselves.
@interface UIStandardTextCursorView : UIView
@property (nonatomic, getter=isBlinking) BOOL blinking;
- (void)resetBlinkAnimation;
@end
@implementation UIStandardTextCursorView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = self.tintColor;
    }
    return self;
}
- (void)tintColorDidChange {
    [super tintColorDidChange];
    self.backgroundColor = self.tintColor;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.width / 2;
}
- (void)setBlinking:(BOOL)blinking {
    _blinking = blinking;
    [self resetBlinkAnimation];
}
- (void)resetBlinkAnimation {
    [self.layer removeAnimationForKey:@"blink"];
    if (!_blinking) return;
    CAKeyframeAnimation *blink = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    blink.values = @[@1, @1, @0, @0, @1];
    blink.keyTimes = @[@0, @0.5, @0.6, @0.9, @1];
    blink.duration = 1;
    blink.repeatCount = HUGE_VALF;
    [self.layer addAnimation:blink forKey:@"blink"];
}
@end

/// Part of a crash report since iOS 17: iOS 16's reports have none.
@interface MXSignpostRecord : NSObject
@end
@implementation MXSignpostRecord
@end
