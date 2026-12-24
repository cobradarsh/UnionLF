// Two properties that iOS 17 gave a view's layout guide for the keyboard. EncoreApps16 has them, but there they do nothing.
//
// usesBottomSafeArea: an app that turns it off ties the guide to the view's own bottom while the keyboard is away. Otherwise a box for messages
// that lies on the guide has an empty strip under it, as high as the safe area. In iOS 16 every window has a guide of its own, which is as high
// as the keyboard or, while that is away, as the window's safe area. The guide of a view ends where that one does, but never below the view's
// safe area. These are constraints, which iOS 16 makes anew whenever the view comes into a window.
//
// keyboardDismissPadding: a finger that scrolls takes the keyboard along from that far above the keyboard on. As in iOS 18, it holds for every
// list in the window and comes from the guide that was the last to set it or to come into the window; the window's guide keeps it. iOS 16 waits
// until the finger has reached the keyboard: it gets to see the finger further down. How the drag ends is up to the finger's speed alone.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

@interface UILayoutGuide (Constraints)
- (NSArray<NSLayoutConstraint *> *)_systemConstraints;
- (void)_setSystemConstraints:(NSArray<NSLayoutConstraint *> *)constraints;
@end
@interface UIWindow (Guides)
- (UILayoutGuide *)_keyboardLayoutGuide;
- (NSArray<UILayoutGuide *> *)_currentKeyboardTrackingLayoutGuides;
@end

static char safeArea, padding, keyboard;        // the two properties, and with a window's guide the height of the keyboard

/// Hands the padding of a view's guide on to the window's.
static void hand(UILayoutGuide *guide, UIWindow *window) {
    if ([window._currentKeyboardTrackingLayoutGuides containsObject:guide])
        objc_setAssociatedObject(window._keyboardLayoutGuide, &padding, objc_getAssociatedObject(guide, &padding), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/// How much higher than the keyboard a window's guide is because of the safe area.
static CGFloat extra(UILayoutGuide *guide) {
    const CGFloat height = [objc_getAssociatedObject(guide, &keyboard) doubleValue];
    for (NSLayoutConstraint *one in guide._systemConstraints)
        if (one.active && one.firstItem == guide && one.firstAttribute == NSLayoutAttributeHeight) return one.constant < height ? one.constant : one.constant - height;
    return 0;
}

/// Ties a view's guide to the view or to its safe area, if the app has said which.
static void tie(UILayoutGuide *guide) {
    NSNumber *const uses = objc_getAssociatedObject(guide, &safeArea);
    UIView *const view = guide.owningView;
    if (!uses || !view) return;
    const id edge = uses.boolValue ? (id)view.safeAreaLayoutGuide : (id)view;
    NSArray<NSLayoutConstraint *> *const all = guide._systemConstraints;
    for (NSUInteger place = 0; place < all.count; place++) {
        NSLayoutConstraint *const one = all[place];
        if (!one.active) continue;                                      // what it names may be gone
        if (one.firstItem == guide && one.firstAttribute == NSLayoutAttributeTop) {
            one.constant = uses.boolValue ? 0 : extra(one.secondItem);
        } else if (one.secondItem == guide && one.secondAttribute == NSLayoutAttributeTop && one.firstItem != edge) {
            NSLayoutConstraint *const other = [NSLayoutConstraint constraintWithItem:edge attribute:NSLayoutAttributeBottom relatedBy:one.relation
                                                                              toItem:guide attribute:NSLayoutAttributeTop multiplier:1 constant:0];
            NSMutableArray<NSLayoutConstraint *> *const changed = [guide._systemConstraints mutableCopy];
            other.priority = one.priority;
            other.identifier = one.identifier;
            changed[place] = other;
            one.active = NO;
            other.active = YES;
            [guide _setSystemConstraints:changed];
        }
    }
}

static void (*begin)(UIWindow *, SEL, UILayoutGuide *);
static void begun(UIWindow *window, SEL name, UILayoutGuide *guide) {
    const BOOL known = [window._currentKeyboardTrackingLayoutGuides containsObject:guide];
    begin(window, name, guide);
    if (known) return;
    tie(guide);
    hand(guide, window);
}

static BOOL (*resize)(UILayoutGuide *, SEL, CGSize);
static BOOL resized(UILayoutGuide *guide, SEL name, CGSize size) {
    const BOOL result = resize(guide, name, size);
    UIWindow *const window = (UIWindow *)guide.owningView;
    if ([window isKindOfClass:UIWindow.class]) {
        // For a keyboard that is away, UIKit gives 0 or the height of the safe area.
        const BOOL away = fabs(size.height - window.safeAreaInsets.bottom) < 0.01;
        objc_setAssociatedObject(guide, &keyboard, @(away ? 0 : size.height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (UILayoutGuide *other in window._currentKeyboardTrackingLayoutGuides) tie(other);
    }
    return result;
}

/// A finger that scrolls, further down than it is.
@interface EncoreLowerFinger : NSProxy
@end
@implementation EncoreLowerFinger {
    UIGestureRecognizer *_finger;
    CGFloat _down;
}
+ (id)finger:(UIGestureRecognizer *)finger by:(CGFloat)down {
    EncoreLowerFinger *const lower = [self alloc];
    lower->_finger = finger;
    lower->_down = down;
    return lower;
}
- (CGPoint)locationInView:(UIView *)view {
    const CGPoint place = [_finger locationInView:view];
    return CGPointMake(place.x, place.y + _down);
}
- (CGPoint)locationOfTouch:(NSUInteger)touch inView:(UIView *)view {
    const CGPoint place = [_finger locationOfTouch:touch inView:view];
    return CGPointMake(place.x, place.y + _down);
}
- (id)forwardingTargetForSelector:(SEL)name { return _finger; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)name { return [_finger methodSignatureForSelector:name]; }
- (void)forwardInvocation:(NSInvocation *)call { [call invokeWithTarget:_finger]; }
@end

static void (*move)(id, SEL, UIScrollView *, id);
static void moved(id support, SEL name, UIScrollView *scroll, id finger) {
    UIWindow *const window = scroll.window;
    const CGFloat down = window._currentKeyboardTrackingLayoutGuides.count ? [objc_getAssociatedObject(window._keyboardLayoutGuide, &padding) doubleValue] : 0;
    move(support, name, scroll, down > 0 ? [EncoreLowerFinger finger:finger by:down] : finger);
}

__attribute__((constructor)) static void install(void) {
    const Class guide = objc_getClass("UIKeyboardLayoutGuide");
    const struct { Class class; const char *name; IMP own; void *former; } changes[] = {
        {UIWindow.class, "addKeyboardLayoutGuideIfNeeded:", (IMP)begun, &begin},
        {guide, "changeSizingConstants:", (IMP)resized, &resize},
        {objc_getClass("UIScrollToDismissSupport"), "scrollView:didPanWithGesture:", (IMP)moved, &move},
    };
    const int count = sizeof changes / sizeof *changes;
    if (![UILayoutGuide instancesRespondToSelector:@selector(_setSystemConstraints:)] || ![UILayoutGuide instancesRespondToSelector:@selector(_systemConstraints)]
        || ![UIWindow instancesRespondToSelector:@selector(_currentKeyboardTrackingLayoutGuides)] || ![UIWindow instancesRespondToSelector:@selector(_keyboardLayoutGuide)]) return;
    for (int k = 0; k < count; k++) if (!class_getInstanceMethod(changes[k].class, sel_registerName(changes[k].name))) return;
    for (int k = 0; k < count; k++) {
        Method method = class_getInstanceMethod(changes[k].class, sel_registerName(changes[k].name));
        *(IMP *)changes[k].former = method_getImplementation(method);
        method_setImplementation(method, changes[k].own);
    }
    class_replaceMethod(guide, sel_registerName("usesBottomSafeArea"), imp_implementationWithBlock(^BOOL(id guide) {
        NSNumber *const uses = objc_getAssociatedObject(guide, &safeArea);
        return !uses || uses.boolValue;
    }), "B@:");
    class_replaceMethod(guide, sel_registerName("setUsesBottomSafeArea:"), imp_implementationWithBlock(^(id guide, BOOL uses) {
        objc_setAssociatedObject(guide, &safeArea, @(uses), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        tie(guide);
    }), "v@:B");
    class_replaceMethod(guide, sel_registerName("keyboardDismissPadding"), imp_implementationWithBlock(^CGFloat(id guide) {
        return [objc_getAssociatedObject(guide, &padding) doubleValue];
    }), "d@:");
    class_replaceMethod(guide, sel_registerName("setKeyboardDismissPadding:"), imp_implementationWithBlock(^(id guide, CGFloat points) {
        objc_setAssociatedObject(guide, &padding, @(points), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        hand(guide, ((UILayoutGuide *)guide).owningView.window);
    }), "v@:d");
}
