// What newer compilers and versions of libc++ use for exceptions: std::make_exception_ptr, and catching an NSException.
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <unwind.h>

typedef void (*Handler)(void);
extern Handler get_unexpected(void) __asm__("__ZSt14get_unexpectedv");
extern Handler get_terminate(void) __asm__("__ZSt13get_terminatev");
extern void __cxa_decrement_exception_refcount(void *thrown);

/// What is in front of a thrown object: __cxa_exception of libc++abi, as in iOS 16.5's __cxa_throw.
typedef struct {
    void *reserve;
    size_t references;
    void *type;
    void (*destroy)(void *);
    Handler unexpected, terminate;
    void *next;
    int handlers, handler;
    const void *action, *data;
    void *caught, *adjusted;
    struct _Unwind_Exception unwind;
} Header;
_Static_assert(sizeof(Header) == 128, "not the layout that iOS uses");

static void clean(_Unwind_Reason_Code reason, struct _Unwind_Exception *exception) {
    void *thrown = exception + 1;
    if (reason != _URC_FOREIGN_EXCEPTION_CAUGHT) {
        ((Header *)thrown - 1)->terminate();
        abort();
    }
    __cxa_decrement_exception_refcount(thrown);
}

void *__cxa_init_primary_exception(void *thrown, void *type, void (*destroy)(void *)) {
    Header *header = (Header *)thrown - 1;
    header->references = 0;
    header->unexpected = get_unexpected();
    header->terminate = get_terminate();
    header->type = type;
    header->destroy = destroy;
    header->unwind.exception_class = 0x434C4E47432B2B00;       // "CLNGC++"
    header->unwind.exception_cleanup = clean;
    return header;
}

/// std::exception_ptr::__from_native_exception_pointer(void *): an exception_ptr is the pointer, counted, and is returned through x8.
__attribute__((naked)) void from_native_exception_pointer(void *thrown) __asm__("__ZNSt13exception_ptr31__from_native_exception_pointerEPv");
void from_native_exception_pointer(void *thrown) { __asm__("str x0, [x8]\n b ___cxa_increment_exception_refcount"); }

/// How code says that it catches NSExceptions. Apps for iOS 16 have this themselves; since iOS 17 Foundation has it for all.
struct objc_typeinfo { const void *const *functions; const char *name; const void *class; };
extern const void *const objc_ehtype_vtable[];
extern const char exception_class[] __asm__("_OBJC_CLASS_$_NSException");
extern const struct objc_typeinfo exception_type __asm__("_OBJC_EHTYPE_$_NSException");
__attribute__((used)) const struct objc_typeinfo exception_type = {objc_ehtype_vtable + 2, "NSException", exception_class};
