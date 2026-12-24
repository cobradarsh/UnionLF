// Views that have properties of their own (@State, @Environment, ...) and read an @Observable value.
//
// When such a value changes, EncoreApps16 marks the views that read it as outdated (its encoreRefreshReader). For these views that is
// not enough on iOS 16: SwiftUI's DynamicBody runs the body only if one of the view's properties or the view itself changed, or if it
// has no result yet. iOS 17 also asks AttributeGraph whether the view was marked, iOS 16 cannot, so the screen kept its old content.
// Here a view that EncoreApps16 refreshes is told once that it has no result yet. SwiftUI then runs the body and compares the new
// result with the old one, as it does for any other change.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <os/lock.h>
#include <os/log.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include "../common/ElleKit.h"

typedef struct { const void *const *type; const void *body; } AttributeInfo;     // type[0] is the Swift type of the attribute's rule

static uint32_t (*current_attribute)(void);
static uint32_t (*attribute_of_reader)(uint64_t);
static AttributeInfo (*attribute_info)(uint32_t);
static const char *(*type_name)(const void *);
static const void *(*original_output)(const void *);
static void (*original_refresh)(uint64_t);

static os_unfair_lock outdated_lock = OS_UNFAIR_LOCK_INIT;
static CFMutableSetRef outdated;
static _Atomic(CFIndex) outdated_count;

static bool is_dynamic_body(uint32_t attribute) {
    const char *name = type_name(attribute_info(attribute).type[0]);
    return name && !strcmp(name, "DynamicBody");
}

static void refresh_reader(uint64_t reader) {
    uint32_t attribute = reader && pthread_main_np() ? attribute_of_reader(reader) : 0;
    if (attribute && !(attribute & 3) && is_dynamic_body(attribute)) {              // 2 is "none", 1 is an offset into another attribute
        os_unfair_lock_lock(&outdated_lock);
        CFSetAddValue(outdated, (const void *)(uintptr_t)attribute);
        atomic_store(&outdated_count, CFSetGetCount(outdated));
        os_unfair_lock_unlock(&outdated_lock);
    }
    original_refresh(reader);
}

// SwiftUI asks this for every rule that keeps a result, so the usual case has to stay cheap.
static const void *output_value(const void *type) {
    if (atomic_load_explicit(&outdated_count, memory_order_relaxed)) {
        uint32_t attribute = current_attribute();
        const void *key = (const void *)(uintptr_t)attribute;
        os_unfair_lock_lock(&outdated_lock);
        bool found = CFSetContainsValue(outdated, key);
        if (found) { CFSetRemoveValue(outdated, key); atomic_store(&outdated_count, CFSetGetCount(outdated)); }
        os_unfair_lock_unlock(&outdated_lock);
        if (found && is_dynamic_body(attribute)) return NULL;                       // the number may belong to another rule by now
    }
    return original_output(type);
}

static void install_observation(void) {
    void *output = dlsym(RTLD_DEFAULT, "AGGraphGetOutputValue"), *refresh = dlsym(RTLD_DEFAULT, "encoreRefreshReader");
    current_attribute = dlsym(RTLD_DEFAULT, "AGGraphGetCurrentAttribute");
    attribute_of_reader = dlsym(RTLD_DEFAULT, "AGWeakAttributeGetAttribute");
    attribute_info = dlsym(RTLD_DEFAULT, "AGGraphGetAttributeInfo");
    type_name = dlsym(RTLD_DEFAULT, "AGTypeNominalDescriptorName");
    EncoreHookFunction hook = encoreHookFunction();
    if (!output || !refresh || !current_attribute || !attribute_of_reader || !attribute_info || !type_name || !hook) {
        os_log_error(OS_LOG_DEFAULT, "EncoreUIKit16: views do not follow observed values here");
        return;
    }
    outdated = CFSetCreateMutable(NULL, 0, NULL);
    hook(output, (void *)output_value, (void **)&original_output);
    if (original_output) hook(refresh, (void *)refresh_reader, (void **)&original_refresh);
}
