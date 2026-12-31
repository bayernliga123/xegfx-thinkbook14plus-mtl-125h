// Sizes of Apple's classes: what this kext was compiled for against what the running system has. A subclass whose base has grown
// writes into Apple's fields, and every fixed offset into such an object points somewhere else.
#pragma once
struct NVLayoutClass { const char *name; unsigned size; bool mayBeMissing = false; };
// sizeOf(name) is the size on this system, 0 for a class that does not exist. -> how many differ; text says which, or "fits"
template <class SizeOf>
static unsigned nvLayoutDiffers(const NVLayoutClass *c, unsigned n, SizeOf sizeOf, char *text, unsigned room) {
    unsigned bad = 0, at = 0;
    for (unsigned i = 0; i < n; i++) {
        const unsigned have = sizeOf(c[i].name);
        if (have == c[i].size || (!have && c[i].mayBeMissing)) continue;
        bad++;
        if (at < room) at += (unsigned)snprintf(text + at, room - at, "%s%s 0x%x, built for 0x%x", at ? "; " : "", c[i].name, have, c[i].size);
    }
    if (!bad) snprintf(text, room, "fits");
    return bad;
}
// whether a string holds another one; the kernel exports no strstr
static bool nvHasText(const char *s, const char *part) {
    for (; *s; s++) {
        unsigned i = 0;
        while (part[i] && s[i] == part[i]) i++;
        if (!part[i]) return true;
    }
    return false;
}
