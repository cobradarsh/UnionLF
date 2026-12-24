// Functions of the system and of Swift's runtime that iOS 16 does not have.
#include <Accelerate/Accelerate.h>
#include <errno.h>
#include <limits.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>

#define SWIFT __attribute__((swiftcall))

// MARK: - Tasks

typedef struct { void *identity; uintptr_t implementation; } Executor;
SWIFT extern Executor swift_task_getMainExecutor(void);
SWIFT extern void swift_task_enqueue(void *job, Executor executor);
SWIFT extern void swift_job_run(void *job, Executor executor);
SWIFT extern void *swift_task_getCurrent(void);
SWIFT extern bool swift_task_isCurrentExecutor(Executor executor);      // EncoreApps16's: it knows executors that are dispatch queues
extern void *swift_retain(void *object);

/// Runs a new task up to its first wait before returning, as Task.startOnMainActor has to. iOS 16's swift_job_run forgets which task was
/// running: it is in the slot that Swift has among a thread's own values.
enum { TASK = 103 };
__attribute__((visibility("hidden"))) SWIFT void encore_start_on_main_actor(void *task) {
    uintptr_t thread;
    __asm__("mrs %0, TPIDRRO_EL0" : "=r"(thread));
    void **running = (void **)(thread & ~(uintptr_t)7) + TASK, *outer = *running;
    Executor main = swift_task_getMainExecutor();
    swift_retain(task);
    if (outer != swift_task_getCurrent() || !swift_task_isCurrentExecutor(main)) return swift_task_enqueue(task, main);
    *running = NULL;
    swift_job_run(task, main);
    *running = outer;
}

SWIFT bool swift_task_isCurrentExecutorWithFlags(Executor executor, uintptr_t flags) { return swift_task_isCurrentExecutor(executor); }
SWIFT void swift_job_run_on_task_executor(void *job, Executor executor) { swift_job_run(job, (Executor){0}); }

// UnownedJob, Job and ExecutorJob are the same pointer.
#define SAME(function, name) SWIFT void *function(void *) __asm__(name); SWIFT void *function(void *job) { return job; }
SAME(unownedFromJob, "_$sScJyScJs3JobVncfC")
SAME(executorJobFromUnowned, "_$ss11ExecutorJobVyABScJcfC")
SAME(jobFromExecutorJob, "_$ss3JobVyABs08ExecutorA0VncfC")

// MARK: - Types

extern const void *swift_conformsToProtocol(const void *type, const void *protocol);
const void *swift_conformsToProtocolCommon(const void *type, const void *protocol) { return swift_conformsToProtocol(type, protocol); }

extern void *swift_unknownObjectRetain(void *object);
extern void swift_unknownObjectRelease(void *object);
/// AtomicLazyReference.storeIfNil: keeps the first object that it gets, and returns the one that it has.
SWIFT void *storeIfNil(void *, const void *, __attribute__((swift_context)) _Atomic(void *) *) __asm__("_$s15Synchronization19AtomicLazyReferenceV10storeIfNilyxxnF");
SWIFT void *storeIfNil(void *object, const void *type, __attribute__((swift_context)) _Atomic(void *) *storage) {
    void *there = NULL;
    if (atomic_compare_exchange_strong_explicit(storage, &there, object, memory_order_acq_rel, memory_order_acquire)) return swift_unknownObjectRetain(object);
    swift_unknownObjectRelease(object);
    return swift_unknownObjectRetain(there);
}

// MARK: - Waiting on an address

extern int __ulock_wait(uint32_t operation, void *address, uint64_t value, uint32_t microseconds);
extern int __ulock_wake(uint32_t operation, void *address, uint64_t value);
enum { COMPARE_AND_WAIT = 1, COMPARE_AND_WAIT_SHARED = 3, COMPARE_AND_WAIT64 = 5, COMPARE_AND_WAIT64_SHARED = 6, WAKE_ALL = 0x100, SHARED = 1, MACH_CLOCK = 32 };

static uint32_t operation(size_t size, uint32_t flags) {
    if (size == 4) return flags & SHARED ? COMPARE_AND_WAIT_SHARED : COMPARE_AND_WAIT;
    if (size == 8) return flags & SHARED ? COMPARE_AND_WAIT64_SHARED : COMPARE_AND_WAIT64;
    return 0;
}
int os_sync_wait_on_address(void *address, uint64_t value, size_t size, uint32_t flags) {
    uint32_t wait = operation(size, flags);
    if (!wait) return errno = EINVAL, -1;
    return __ulock_wait(wait, address, value, 0);
}
int os_sync_wait_on_address_with_timeout(void *address, uint64_t value, size_t size, uint32_t flags, uint32_t clock, uint64_t nanoseconds) {
    uint32_t wait = operation(size, flags);
    if (!wait || clock != MACH_CLOCK || !nanoseconds) return errno = EINVAL, -1;
    uint64_t microseconds = nanoseconds / 1000 + (nanoseconds % 1000 != 0);
    return __ulock_wait(wait, address, value, microseconds < UINT32_MAX ? (uint32_t)microseconds : UINT32_MAX);
}
int os_sync_wake_by_address_any(void *address, size_t size, uint32_t flags) {
    uint32_t wake = operation(size, flags);
    return wake ? __ulock_wake(wake, address, 0) : (errno = EINVAL, -1);
}
int os_sync_wake_by_address_all(void *address, size_t size, uint32_t flags) {
    uint32_t wake = operation(size, flags);
    return wake ? __ulock_wake(wake | WAKE_ALL, address, 0) : (errno = EINVAL, -1);
}

// MARK: - Pictures

/// Blurs a picture in two steps, first along the rows, then along the columns. iOS 16 can do that with one colour at a time.
vImage_Error vImageSepConvolve_ARGB8888(const vImage_Buffer *source, const vImage_Buffer *result, void *unused, vImagePixelCount left, vImagePixelCount top,
                                        const float *kernelX, uint32_t kernelX_width, const float *kernelY, uint32_t kernelY_width,
                                        float bias, const Pixel_8888 background, vImage_Flags flags) {
    if (flags & kvImageGetTempBufferSize) return 0;
    size_t before = source->width * source->height, after = result->width * result->height;
    uint8_t *memory = malloc(4 * (before + after));
    if (!memory) return kvImageMemoryAllocationError;
    vImage_Buffer in[4], out[4];
    for (int i = 0; i < 4; i++) {
        in[i] = (vImage_Buffer){memory + i * before, source->height, source->width, source->width};
        out[i] = (vImage_Buffer){memory + 4 * before + i * after, result->height, result->width, result->width};
    }
    vImage_Error error = vImageConvert_ARGB8888toPlanar8(source, &in[0], &in[1], &in[2], &in[3], flags & kvImageDoNotTile);
    int first = flags & kvImageLeaveAlphaUnchanged ? 1 : 0;
    if (first) out[0] = (vImage_Buffer){(uint8_t *)in[0].data + top * source->width + left, result->height, result->width, source->width};
    for (int i = first; i < 4 && !error; i++)
        error = vImageSepConvolve_Planar8(&in[i], &out[i], NULL, left, top, kernelX, kernelX_width, kernelY, kernelY_width, bias,
                                          background ? background[i] : 0, flags & ~(vImage_Flags)kvImageLeaveAlphaUnchanged);
    if (!error) error = vImageConvert_Planar8toARGB8888(&out[0], &out[1], &out[2], &out[3], result, flags & kvImageDoNotTile);
    free(memory);
    return error;
}

// MARK: - Functions whose own names make the compiler look for the body in Apple's declarations, and stop

#define UNDER_ANOTHER_NAME(function, name) __attribute__((naked, visibility("hidden"))) void function(void) { __asm__("b " name); }
/// ForEach.init(_:content:) for views.
UNDER_ANOTHER_NAME(encore_for_each, "_$s7SwiftUI7ForEachVAA7Element_2IDQZRs_AA4ViewR0_s12IdentifiableADRpzrlE_7contentACyxq_q0_Gx_q0_AIctcfC")
/// Product.SubscriptionPeriod.init(unit:value:), which iOS 16.4 has for StoreKit itself.
UNDER_ANOTHER_NAME(encore_subscription_period, "_$s8StoreKit7ProductV18SubscriptionPeriodV4unit5valueA2E4UnitO_SitcfC")
