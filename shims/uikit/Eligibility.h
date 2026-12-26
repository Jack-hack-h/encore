#pragma once
#include <stdbool.h>
#include <string.h>

#include "../common/ApplicationPath.h"
#include "../common/SystemVersion.h"

// Call only after encore_application_path has identified a user app.
// This includes Apple apps distributed through the App Store.
static bool encore_eligible(uint32_t host, const char *identifier, const char *type,
                            const char *minimum) {
    if (!identifier || !*identifier || *identifier == '.' || strstr(identifier, "..")) return false;
    for (const char *p = identifier; *p; ++p) {
        if (*p == '.' && !p[1]) return false;
        if (!strchr("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-", *p)) return false;
    }
    return (host >> 16) == 16 && type && !strcmp(type, "APPL") &&
           encore_target_version(minimum) > host;
}
