// ElleKit's function hook, from wherever the jailbreak keeps it: /usr/lib when rootful, below /var/jb when rootless.
#pragma once
#include <dlfcn.h>
#include <stddef.h>

typedef void (*EncoreHookFunction)(void *target, void *replacement, void **original);

static inline EncoreHookFunction encoreHookFunction(void) {
    void *kit = dlopen("/usr/lib/libellekit.dylib", RTLD_LAZY);
    if (!kit) kit = dlopen("/var/jb/usr/lib/libellekit.dylib", RTLD_LAZY);
    return kit ? (EncoreHookFunction)dlsym(kit, "MSHookFunction") : NULL;
}
