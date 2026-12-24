#pragma once
#include <stdbool.h>
#include <string.h>

// Validate app and extension executables separately. Application callers exclude extensions.
// Check the path before consulting the bundle or initializing UIKit objects.
static inline bool encore_bundle_executable(const char *path, bool extension) {
    const char prefix[] = "/var/containers/Bundle/Application/";
    if (!path) return false;
    if (!strncmp(path, "/private/", 9)) path += 8;
    if (strncmp(path, prefix, sizeof prefix - 1)) return false;
    path += sizeof prefix - 1;
    const char *slash = strchr(path, '/');
    if (!slash || slash - path != 36) return false;
    for (int i = 0; i < 36; ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (path[i] != '-') return false;
        } else if (!strchr("0123456789abcdefABCDEF", path[i])) return false;
    }
    const char *bundle = slash + 1;
    const char *end = strchr(bundle, '/');
    if (!end || end - bundle <= 4 || memcmp(end - 4, ".app", 4)) return false;
    if (extension) {
        const char plugins[] = "/PlugIns/";
        if (strncmp(end, plugins, sizeof plugins - 1)) return false;
        const char *plugin = end + sizeof plugins - 1;
        end = strchr(plugin, '/');
        if (!end || end - plugin <= 6 || memcmp(end - 6, ".appex", 6)) return false;
    }
    return end[1] && !strchr(end + 1, '/') && strcmp(end + 1, ".") && strcmp(end + 1, "..");
}

static inline bool encore_application_path(const char *path) {
    return encore_bundle_executable(path, false);
}

// A widget may load a framework from its enclosing application. Only
// accept a direct framework executable under that same app's Frameworks.
static inline bool encore_extension_framework(const char *main, const char *image) {
    if (!image || !encore_bundle_executable(main, true)) return false;
    if (!strncmp(main, "/private/", 9)) main += 8;
    if (!strncmp(image, "/private/", 9)) image += 8;
    const char *plugins = strstr(main, ".app/PlugIns/");
    if (!plugins) return false;
    size_t length = plugins + 5 - main;
    if (strncmp(main, image, length) || strncmp(image + length, "Frameworks/", 11)) return false;
    const char *name = image + length + 11;
    const char *slash = strchr(name, '/');
    if (!slash || slash - name <= 10 || memcmp(slash - 10, ".framework", 10)) return false;
    return slash[1] && !strchr(slash + 1, '/') && strcmp(slash + 1, ".") && strcmp(slash + 1, "..");
}
