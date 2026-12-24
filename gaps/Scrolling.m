// Where a scroll view comes to rest after the user lets it go (gaps/modules/SwiftUI/Rows.swift). SwiftUI's scroll view of iOS 16 is its own
// delegate, so it gets UIKit's question where to stop. Its answer goes through a block here, if the scroll view has got one.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

typedef void (^Stop)(UIScrollView *scroll, CGPoint speed, CGPoint *place);
static char key;

/// The block gets the speed in points per millisecond and the place where the scroll view would stop, which it may change. nil: as before.
__attribute__((visibility("hidden"))) void encore_set_stop(UIScrollView *scroll, Stop stop) {
    objc_setAssociatedObject(scroll, &key, stop, OBJC_ASSOCIATION_COPY_NONATOMIC);
    Class type = [scroll.delegate class];
    SEL question = @selector(scrollViewWillEndDragging:withVelocity:targetContentOffset:);
    Method method = stop && type ? class_getInstanceMethod(type, question) : NULL;
    if (!method || objc_getAssociatedObject(type, &key)) return;
    objc_setAssociatedObject(type, &key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    void (*own)(id, SEL, UIScrollView *, CGPoint, CGPoint *) = (void *)method_getImplementation(method);
    class_replaceMethod(type, question, imp_implementationWithBlock(^(id delegate, UIScrollView *moving, CGPoint speed, CGPoint *place) {
        own(delegate, question, moving, speed, place);
        Stop other = place ? objc_getAssociatedObject(moving, &key) : nil;
        if (other) other(moving, speed, place);
    }), method_getTypeEncoding(method));
}
