// Faults of iOS 16.5 that later versions do not have. Apps that need iOS 17 or 18 run into them, because nobody has tried those on iOS 16.
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <libkern/OSCacheControl.h>
#include <mach-o/getsect.h>
#include <mach/mach.h>
#include <math.h>
#include <sys/mman.h>
#import <objc/runtime.h>

// MARK: - Pictures

/// SwiftUI looks for the light and the dark version of every picture that it shows. For one with a scale below 1 that stops the app ("scale
/// must be > 0"). Such a picture has no versions; without a list of them SwiftUI takes the picture itself.
static void correctPictures(void) {
    const SEL name = @selector(imageAsset);
    const Method method = class_getInstanceMethod(UIImage.class, name);
    UIImageAsset *(*const original)(UIImage *, SEL) = (void *)method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^UIImageAsset *(UIImage *image) { return image.scale < 1 ? nil : original(image, name); }));
}

// MARK: - Changing Apple's code

enum { START = 0xd503237f, STOP = 0xd4200020 };     // pacibsp, with which every function begins, and brk #1

extern int csops(pid_t process, unsigned int operation, void *data, size_t size);

/// Whether other code than Apple's may run here. The jailbreak allows it to apps that it loads libraries into.
static bool mayChangeCode(void) {
    uint32_t flags = 0;
    return csops(getpid(), 0, &flags, sizeof flags) == 0 && flags & 0x10000000;       // CS_OPS_STATUS, CS_DEBUGGED
}

/// For this process only: it gets a copy of the page.
static bool change(uint32_t *place, const void *instructions, size_t size) {
    if (vm_protect(mach_task_self(), (vm_address_t)place, size, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) return false;
    memcpy(place, instructions, size);
    vm_protect(mach_task_self(), (vm_address_t)place, size, false, VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(place, size);
    return true;
}

// MARK: - Texts with attributes

/// In the search for the end of a paragraph, Foundation asks for the character before a line break, which may belong to it ("\r\n"). It asks
/// also at the start of the text, and stops there: setting an attribute of a line break that a text begins with ends the app. The search is in
/// Foundation twice, one after the other. Where it stops now, it goes on as it does after any other character.
static bool correctSearch(uint32_t *code, int length) {
    bool found = false;
    for (int i = 0; i < length; i++) {
        const uint32_t *at = code + i;
        if (at[0] != 0x7100291f || (at[1] & 0xff00001f) != 0x54000001 ||                // is it a line break?
            at[5] != 0xf140101f || (at[6] & 0xff00001f) != 0x54000003) continue;        // is it at the start?
        uint32_t *const stop = code + i + 6 + ((int32_t)(at[6] << 8) >> 13);
        for (uint32_t *way = code + i + 7; *stop == STOP && way < stop; way++) {
            if (way[0] != 0x52800028 || way[1] != 0x52800039 || way[2] >> 26 != 5) continue;        // a line break of one character
            const uint32_t branch = 0x14000000 | ((way - stop) & 0x3ffffff);
            found |= change(stop, &branch, sizeof branch);
        }
    }
    return found;
}
static void correctTexts(void) {
    uint32_t *const code = dlsym(RTLD_DEFAULT, "$s10Foundation19AttributedSubstringV13setAttributesyyAA18AttributeContainerVF");
    if (!code || !mayChangeCode()) return;
    for (int i = 1; i < 800 && code[i] != START; i++) {
        if (code[i] >> 26 != 0x25) continue;        // a call
        uint32_t *const called = code + i + ((int32_t)(code[i] << 6) >> 6);
        if (*called == START && correctSearch(called, 2200)) return;
    }
}

// MARK: - Fingers

/// SwiftUI takes a finger as up to 61 points. It asks each view which of them lie in it and how much they count there: 16 for a control and for
/// a view of UIKit, 1 for anything else. Two of the answers differ in later versions, for apps built for iOS 18:
/// - For a control with a contentShape(_:) around it the shape answers, and in iOS 16 that is always 1. So a small button with such a shape
///   loses against everything else that the finger covers, and works only in its middle. Later a shape hands on what counts most in it.
/// - For a view of UIKit, iOS 16 goes by its frame alone. One that lies over a button and leaves the touches to it, with a hitTest(_:with:) of
///   its own, keeps them from the button all the same. Later that view is asked.
typedef struct { uint64_t points; double weight; } Cover;
typedef __attribute__((swiftcall)) Cover (*Covers)(const void *points, uint64_t key, __attribute__((swift_context)) void *view);

/// contentShape(_:) and contentShape(_:_:) have a class each, views of UIKit another: its function, where that is found from now on, and which
/// of the class' functions it is.
enum { shape, otherShape, viewOfUIKit, kinds };
static struct { uint32_t *code; Covers original; int64_t place; } changed[kinds];

/// What the class above answers: that goes by the content.
static Cover ofContent(int kind, const void *points, uint64_t key, void *view) {
    const uintptr_t *const parent = (__bridge const void *)class_getSuperclass(object_getClass((__bridge id)view));
    return ((Covers)(parent[changed[kind].place] & 0x7fffffffff))(points, key, view);
}
static Cover coverShape(int kind, const void *points, uint64_t key, void *view) {
    const double content = ofContent(kind, points, key, view).weight;
    Cover result = changed[kind].original(points, key, view);
    result.weight = fmax(result.weight, content);
    return result;
}

/// Whether the app says with code of its own which touches the view takes.
static bool decidesItself(UIView *view) {
    const Class class = object_getClass(view);
    Class apple = class;
    for (const char *file; apple && (!(file = class_getImageName(apple)) || strncmp(file, "/System/", 8)); ) apple = class_getSuperclass(apple);
    const SEL whom = @selector(hitTest:withEvent:), whether = @selector(pointInside:withEvent:);
    return class_getMethodImplementation(class, whom) != class_getMethodImplementation(apple, whom)
        || class_getMethodImplementation(class, whether) != class_getMethodImplementation(apple, whether);
}
extern id swift_unknownObjectWeakLoadStrong(void *place) __attribute__((ns_returns_retained));
@interface UIApplication (Touches)
- (UIEvent *)_touchesEvent;
@end

static Cover coverView(const void *points, uint64_t key, void *view) {
    Cover result = changed[viewOfUIKit].original(points, key, view);
    const Ivar place = class_getInstanceVariable(object_getClass((__bridge id)view), "representedView");
    UIView *const own = result.points && place ? swift_unknownObjectWeakLoadStrong((char *)view + ivar_getOffset(place)) : nil;
    if (!own.window || !own.userInteractionEnabled || !decidesItself(own)) return result;
    const Cover content = ofContent(viewOfUIKit, points, key, view);
    const CGPoint *const places = (const CGPoint *)points + 2;      // in an array of Swift, after 32 bytes about it
    UIApplication *const app = UIApplication.sharedApplication;
    UIEvent *const event = [app respondsToSelector:@selector(_touchesEvent)] ? app._touchesEvent : nil;
    uint64_t taken = content.points;
    for (uint64_t left = result.points & ~taken; left; left &= left - 1) {
        if ([own hitTest:[own convertPoint:places[__builtin_ctzll(left)] fromView:nil] withEvent:event]) taken |= left & -left;
    }
    return taken == content.points ? content : (Cover){taken, result.weight};
}
static __attribute__((swiftcall)) Cover cover0(const void *points, uint64_t key, __attribute__((swift_context)) void *view) { return coverShape(shape, points, key, view); }
static __attribute__((swiftcall)) Cover cover1(const void *points, uint64_t key, __attribute__((swift_context)) void *view) { return coverShape(otherShape, points, key, view); }
static __attribute__((swiftcall)) Cover cover2(const void *points, uint64_t key, __attribute__((swift_context)) void *view) { return coverView(points, key, view); }

/// Whether its first four instructions work at any place: pacibsp, sub sp, sp, #…, and twice stp …, [sp, #…].
static bool canMove(const uint32_t *code) {
    return code[0] == START && (code[1] & 0xffc003ff) == 0xd10003ff && (code[2] & 0x3bc003e0) == 0x290003e0 && (code[3] & 0x3bc003e0) == 0x290003e0;
}
typedef struct { uint32_t code[2]; const void *to; } Jump;
static Jump jump(const void *to) { return (Jump){{0x58000050, 0xd61f0200}, to}; }        // ldr x16, #8; br x16

/// Has the functions begin with a jump to `others`. Their first four instructions move to a page of their own, with a jump to the fifth.
static void replace(const void *const *others) {
    struct { uint32_t code[4]; Jump back; } *const moved = mmap(NULL, vm_page_size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (moved == MAP_FAILED) return;
    for (int i = 0; i < kinds; i++) {
        if (!changed[i].code) continue;
        memcpy(moved[i].code, changed[i].code, sizeof moved[i].code);
        moved[i].back = jump(changed[i].code + 4);
        changed[i].original = (Covers)(void *)(moved + i);
    }
    if (mprotect(moved, vm_page_size, PROT_READ | PROT_EXEC)) return;
    sys_icache_invalidate(moved, vm_page_size);
    for (int i = 0; i < kinds; i++) {
        const Jump away = jump(others[i]);
        if (changed[i].code) change(changed[i].code, &away, sizeof away);
    }
}

/// Swift's descriptions of types refer to others by distance; an odd one leads to an address.
static const int32_t *target(const int32_t *at) {
    const char *const place = (const char *)at + (*at & ~3);
    return *at & 1 ? *(const int32_t **)place : (const int32_t *)place;
}
/// The functions that a class adds: {number of entries before them, their number, {kind, function} …}. The functions of other classes that it
/// replaces: {their number, {class, its entry there, function} …}
static void functions(const int32_t *class, const int32_t **added, const int32_t **replaced) {
    const uint32_t flags = class[0];
    const int32_t *at = class + 11;
    if (flags & 0x80) {
        const uint16_t *const counts = (const uint16_t *)(at + 2);      // of the class' type parameters, and of what they must fulfil
        at += 4 + (counts[0] + 3) / 4 + 3 * counts[1];
    }
    at += (flags >> 29 & 1) + (const int[]){0, 3, 1, 0}[flags >> 16 & 3];
    *added = flags >> 31 ? at : NULL;
    if (*added) at += 2 + 2 * at[1];
    *replaced = flags >> 30 & 1 ? at : NULL;
}
/// Whether it answers with a number as well: it keeps that while it calls another function (fmov d8, d0; then fmov d0, d8 or fcsel d0, d0, d8, ls).
static bool answersNumber(const uint32_t *code) {
    bool kept = false;
    for (int i = 1; i < 200 && code[i] != START; i++) {
        if (code[i] == 0x1e604008) kept = true;
        if ((code[i] == 0x1e604100 || code[i] == 0x1e689c00) && kept) return true;
    }
    return false;
}
static void correctTouches(void) {
    Dl_info library;
    unsigned long size = 0;
    const void *const known = dlsym(RTLD_DEFAULT, "$s7SwiftUI21_ContentShapeModifierVMa");
    if (!known || !mayChangeCode() || !dladdr(known, &library)) return;
    const int32_t *const types = (const int32_t *)getsectiondata(library.dli_fbase, "__TEXT", "__swift5_types", &size), *added, *replaced;
    for (unsigned long i = 0; types && i < size / 4; i++) {
        const int32_t *const class = target(types + i);
        if ((class[0] & 31) != 16) continue;
        const char *const name = (const char *)(class + 2) + class[2];
        const bool ofUIKit = !strcmp(name, "UIViewResponder");
        if (!ofUIKit && strcmp(name, "ShapeResponder")) continue;
        functions(class, &added, &replaced);
        for (int j = 0; replaced && j < replaced[0]; j++) {
            const int32_t *const entry = replaced + 1 + 3 * j;
            uint32_t *const code = (uint32_t *)((char *)(entry + 2) + entry[2]);
            const int kind = ofUIKit ? viewOfUIKit : changed[shape].code ? otherShape : shape;
            if (changed[kind].code || !entry[2] || !canMove(code) || !answersNumber(code)) continue;
            functions(target(entry), &added, &(const int32_t *){0});
            changed[kind].place = added[0] + (target(entry + 1) - (added + 2)) / 2;
            changed[kind].code = code;
        }
    }
    replace((const void *const[]){cover0, cover1, cover2});
}

__attribute__((constructor)) static void install(void) {
    correctPictures();
    correctTexts();
    correctTouches();
}
