// SPDX-License-Identifier: GPL-3.0-only
// Aura Glass Plus: where the jailbreak's files are, without linking libroothide.
//
// The renderer loads into backboardd. Everything it links there has to be part of iOS, so the
// one thing roothide.h was used for, finding the hooking library when it is not loaded yet, is
// done here from this library's own path instead:
//   RootHide   the part of the path up to its ".jbroot-<random>" folder
//              (/var/containers/Bundle/Application/.jbroot-XXXX/usr/lib/TweakInject/this.dylib)
//   otherwise  a ".jbroot" link beside this library if there is one, else nothing in front,
//              which is what the build without roothide.h did.

#ifndef LG_JBROOT_H
#define LG_JBROOT_H

#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

// Copies the jailbreak root that `libraryPath` lies in to `prefix` ("" when it is in none).
static inline void LGJBRootFromLibraryPath(const char *libraryPath, char *prefix, size_t size) {
    if (!size) return;
    prefix[0] = '\0';
    if (!libraryPath) return;
    const char *marker = strstr(libraryPath, "/.jbroot-");
    if (marker) {
        const char *end = strchr(marker + 1, '/');
        size_t length = end ? (size_t)(end - libraryPath) : strlen(libraryPath);
        if (length < size) {
            memcpy(prefix, libraryPath, length);
            prefix[length] = '\0';
        }
        return;
    }
    const char *slash = strrchr(libraryPath, '/');
    if (!slash) return;
    char candidate[PATH_MAX];
    int length = snprintf(candidate, sizeof(candidate), "%.*s/.jbroot",
                          (int)(slash - libraryPath), libraryPath);
    if (length > 0 && length < (int)sizeof(candidate) && (size_t)length < size &&
        access(candidate, F_OK) == 0) {
        memcpy(prefix, candidate, (size_t)length + 1);
    }
}

static inline const char *LGJBRootPrefix(void) {
    static char prefix[PATH_MAX];
    static int resolved;
    static char anchor;
    if (resolved) return prefix;
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (dladdr(&anchor, &info)) LGJBRootFromLibraryPath(info.dli_fname, prefix, sizeof(prefix));
    resolved = 1;
    return prefix;
}

// Writes the path of a jailbreak file into the caller's buffer and returns it.
static inline const char *LGJBRootPath(const char *path, char *buffer, size_t size) {
    snprintf(buffer, size, "%s%s", LGJBRootPrefix(), path);
    return buffer;
}

#endif
