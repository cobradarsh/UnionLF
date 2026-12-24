// ElleKit's function hook. The jailbreak has loaded ElleKit before it loads any tweak, from wherever it keeps it.
#pragma once
#include <dlfcn.h>
#include <stddef.h>

typedef void (*EncoreHookFunction)(void *target, void *replacement, void **original);

static inline EncoreHookFunction encoreHookFunction(void) { return (EncoreHookFunction)dlsym(RTLD_DEFAULT, "MSHookFunction"); }
