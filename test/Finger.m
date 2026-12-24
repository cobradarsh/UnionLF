// A touch inside this app that goes the way of a real one, made as KIF makes them (github.com/kif-framework/KIF: UITouch-KIFAdditions and
// IOHIDEvent+KIF): a UITouch with its private setters, an IOHIDEvent that describes the finger, and -[UIApplication sendEvent:].
#import <UIKit/UIKit.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <mach/mach_time.h>

typedef struct __IOHIDEvent *Event;
enum { hand = 3, inRange = 1, touching = 2, moved = 4, onScreen = (11 << 16) + 25 };
static Event (*makeHand)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
static Event (*makeFinger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, double, double, double, double, double, Boolean, Boolean, uint32_t);
static void (*append)(Event, Event, uint32_t);
static void (*setNumber)(Event, uint32_t, long);

static Event eventAt(CGPoint point, UITouchPhase phase) {
    uint64_t now = mach_absolute_time();
    Boolean down = phase != UITouchPhaseEnded;
    Event all = makeHand(kCFAllocatorDefault, now, hand, 0, 0, touching, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    Event one = makeFinger(kCFAllocatorDefault, now, 1, 2, phase == UITouchPhaseMoved ? moved : inRange | touching, point.x, point.y, 0, 0, 0, 5, 5, 1, 1, 1, down, down, 0);
    setNumber(all, onScreen, 1);
    setNumber(one, onScreen, 1);
    append(all, one, 0);
    CFRelease(one);
    return all;
}
static void set(id object, NSString *name, NSInteger value) {
    SEL selector = NSSelectorFromString(name);
    if ([object respondsToSelector:selector]) ((void (*)(id, SEL, NSInteger))objc_msgSend)(object, selector, value);
}
static void give(id object, NSString *name, id value) {
    SEL selector = NSSelectorFromString(name);
    if ([object respondsToSelector:selector]) ((void (*)(id, SEL, id))objc_msgSend)(object, selector, value);
}

/// Phase 0: the finger comes down here, 1: it has moved here, 3: it leaves here. NO if this iOS lacks what it takes.
BOOL fingerAt(UIWindow *window, double x, double y, NSInteger phase) {
    static UITouch *touch;
    if (!makeHand) {
        void *kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        makeFinger = dlsym(kit, "IOHIDEventCreateDigitizerFingerEventWithQuality");
        append = dlsym(kit, "IOHIDEventAppendEvent");
        setNumber = dlsym(kit, "IOHIDEventSetIntegerValue");
        makeHand = dlsym(kit, "IOHIDEventCreateDigitizerEvent");
    }
    UIApplication *app = UIApplication.sharedApplication;
    SEL place = NSSelectorFromString(@"_setLocationInWindow:resetPrevious:"), touches = NSSelectorFromString(@"_touchesEvent");
    if (!makeHand || !makeFinger || !append || !setNumber || ![UITouch instancesRespondToSelector:place] || ![app respondsToSelector:touches]) return NO;
    CGPoint point = CGPointMake(x, y);
    BOOL first = phase == UITouchPhaseBegan;
    if (first) {
        touch = [UITouch new];
        give(touch, @"setWindow:", window);          // first: it wipes other values
        set(touch, @"setTapCount:", 1);
    }
    ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, place, point, first);
    if (first) {
        UIView *view = [window hitTest:point withEvent:nil];
        give(touch, @"setView:", view);
        give(touch, @"setGestureView:", view);
        set(touch, @"_setIsFirstTouchForView:", YES);
        set(touch, @"setIsTap:", NO);
    }
    set(touch, @"setPhase:", phase);
    SEL time = NSSelectorFromString(@"setTimestamp:");
    if ([touch respondsToSelector:time]) ((void (*)(id, SEL, double))objc_msgSend)(touch, time, NSProcessInfo.processInfo.systemUptime);
    Event event = eventAt(point, phase);
    SEL own = NSSelectorFromString(@"_setHidEvent:");
    if ([touch respondsToSelector:own]) ((void (*)(id, SEL, Event))objc_msgSend)(touch, own, event);
    UIEvent *all = ((id (*)(id, SEL))objc_msgSend)(app, touches);
    ((void (*)(id, SEL))objc_msgSend)(all, NSSelectorFromString(@"_clearTouches"));
    ((void (*)(id, SEL, Event))objc_msgSend)(all, NSSelectorFromString(@"_setHIDEvent:"), event);
    ((void (*)(id, SEL, id, BOOL))objc_msgSend)(all, NSSelectorFromString(@"_addTouch:forDelayedDelivery:"), touch, NO);
    [app sendEvent:all];
    CFRelease(event);
    if (phase == UITouchPhaseEnded) touch = nil;
    return YES;
}
