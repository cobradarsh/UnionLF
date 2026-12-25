// The switch "Encore Lite" in Settings (settings/EncoreSettings.m) for the App Store part (installer/EncoreInstaller.m).
//
// It is off while one of two files exists. The switch makes the first, which stays. The second is the official package's, in a folder that
// every restart empties. Files, because the sandbox of the App Store's processes lets them ask whether a file exists, wherever it is, but not
// read settings; and they are looked for on every request, so a change works at once.
#pragma once
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <limits.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static const char *const kOffUntilRestart = "/private/var/tmp/encore-installer.off";

// RootHide keeps the jailbreak in a folder with a random name, and system processes see the real file system: so it is found from where this
// library is.
static inline const char *encore_off_file(void) {
    static char path[PATH_MAX]; static dispatch_once_t once;
    dispatch_once(&once, ^{
        Dl_info me; if (!dladdr(&once, &me) || !me.dli_fname) return;
        const char *folder = strstr(me.dli_fname, "/.jbroot-"), *end = folder ? strchr(folder + 1, '/') : NULL;
        if (end) snprintf(path, sizeof path, "%.*s/var/mobile/Library/Preferences/com.adarsh.encorelite-roothide.off", (int)(end - me.dli_fname), me.dli_fname);
    });
    return path;
}

static inline bool encore_switched_off(void) { return !access(kOffUntilRestart, F_OK) || !access(encore_off_file(), F_OK); }
