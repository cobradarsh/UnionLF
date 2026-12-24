// Functions of the system and of Swift's runtime that iOS 16 does not have.
#include <errno.h>
#include <limits.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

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

// MARK: - SwiftUI

/// ForEach.init(_:content:) for views, under a name that the compiler does not know from Apple's declarations.
__attribute__((naked, visibility("hidden"))) void encore_for_each(void) {
    __asm__("b _$s7SwiftUI7ForEachVAA7Element_2IDQZRs_AA4ViewR0_s12IdentifiableADRpzrlE_7contentACyxq_q0_Gx_q0_AIctcfC");
}
