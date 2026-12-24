// Faults of iOS 16.5 that later versions do not have. Apps that need iOS 17 or 18 run into them, because nobody has tried those on iOS 16.
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <libkern/OSCacheControl.h>
#include <mach/mach.h>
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

// MARK: - Texts with attributes

enum { START = 0xd503237f, STOP = 0xd4200020 };     // pacibsp, with which every function begins, and brk #1

extern int csops(pid_t process, unsigned int operation, void *data, size_t size);

/// Whether other code than Apple's may run here. The jailbreak allows it to apps that it loads libraries into.
static bool mayChangeCode(void) {
    uint32_t flags = 0;
    return csops(getpid(), 0, &flags, sizeof flags) == 0 && flags & 0x10000000;       // CS_OPS_STATUS, CS_DEBUGGED
}

/// For this process only: it gets a copy of the page.
static void change(uint32_t *place, uint32_t instruction) {
    const vm_address_t page = (vm_address_t)place & ~(vm_page_size - 1);
    if (vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) return;
    *place = instruction;
    vm_protect(mach_task_self(), page, vm_page_size, false, VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(place, sizeof *place);
}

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
            change(stop, 0x14000000 | ((way - stop) & 0x3ffffff));
            found = true;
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

__attribute__((constructor)) static void install(void) {
    correctPictures();
    correctTexts();
}
