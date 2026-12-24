#pragma once
#include <stdbool.h>
#include <string.h>
#include <strings.h>

#include "../common/ApplicationPath.h"

static bool encore_newer_target(const char *version) {
    if (!version || !*version) return false;
    unsigned major = 0;
    for (int part = 0; ; ++part) {
        if (part >= 3 || *version < '0' || *version > '9') return false;
        unsigned n = 0;
        const char *start = version;
        do {
            if (version - start >= (part ? 3 : 5)) return false;
            n = n * 10 + (*version++ - '0');
            if (n > (part ? 255 : 65535)) return false;
        } while (*version >= '0' && *version <= '9');
        if (!part) major = n;
        if (!*version) return major >= 17;
        if (*version++ != '.') return false;
    }
}

static bool encore_eligible(int os, const char *identifier, const char *type,
                            const char *minimum) {
    if (!identifier || !*identifier || *identifier == '.' || strstr(identifier, "..")) return false;
    for (const char *p = identifier; *p; ++p) {
        if (*p == '.' && !p[1]) return false;
        if (!strchr("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-", *p)) return false;
    }
    return os == 16 && type && !strcmp(type, "APPL") &&
           strncasecmp(identifier, "com.apple.", 10) &&
           encore_newer_target(minimum);
}
