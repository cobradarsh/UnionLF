// SPDX-License-Identifier: GPL-3.0-only
// Aura Glass Plus: where the jailbreak's files are, without linking libroothide.
//
// The renderer loads into backboardd. Everything it links there has to be part of iOS, so the
// one thing roothide.h was used for, finding the hooking library when it is not loaded yet, is
// done here from this library's own path instead:
//   RootHide   <folder of this library>/.jbroot   (a link RootHide puts beside every binary)
//   rootless   /var/jb
//   otherwise  nothing in front

#ifndef LG_JBROOT_H
#define LG_JBROOT_H

#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static inline const char *LGJBRootPrefix(void) {
    static char prefix[PATH_MAX];
    static int resolved;
    static char anchor;
    if (resolved) return prefix;
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (dladdr(&anchor, &info) && info.dli_fname) {
        const char *slash = strrchr(info.dli_fname, '/');
        if (slash) {
            char candidate[PATH_MAX];
            int length = snprintf(candidate, sizeof(candidate), "%.*s/.jbroot",
                                  (int)(slash - info.dli_fname), info.dli_fname);
            if (length > 0 && length < (int)sizeof(candidate) &&
                access(candidate, F_OK) == 0) {
                memcpy(prefix, candidate, (size_t)length + 1);
            } else if (strncmp(info.dli_fname, "/var/jb/", 8) == 0 ||
                       strncmp(info.dli_fname, "/private/var/jb/", 16) == 0) {
                memcpy(prefix, "/var/jb", 8);
            }
        }
    }
    resolved = 1;
    return prefix;
}

// Writes the path of a jailbreak file into the caller's buffer and returns it.
static inline const char *LGJBRootPath(const char *path, char *buffer, size_t size) {
    snprintf(buffer, size, "%s%s", LGJBRootPrefix(), path);
    return buffer;
}

#endif
