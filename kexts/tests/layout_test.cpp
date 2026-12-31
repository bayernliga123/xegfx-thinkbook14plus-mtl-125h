// The comparison of class sizes that keeps XeGfxAccel from starting on a macOS with another layout.
#include <cassert>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include "../XeGfxAccel/accel/layout_check.h"
// a file of the tree without its spaces
static std::string source(const char *name) {
    std::string p = __FILE__, t; p = p.substr(0, p.rfind("tests/")) + name;
    std::ifstream f(p); assert(f); for (char c; f.get(c);) if (!isspace((unsigned char)c)) t += c;
    return t;
}
int main() {
    const NVLayoutClass k[] = {{"A", 0x10}, {"B", 0x318}, {"C", 0xdd8}};
    char t[64];
    assert(nvLayoutDiffers(k, 3, [](const char *n) { return *n == 'A' ? 0x10u : *n == 'B' ? 0x318u : 0xdd8u; }, t, sizeof t) == 0 && !strcmp(t, "fits"));
    assert(nvLayoutDiffers(k, 3, [](const char *n) { return *n == 'A' ? 0x10u : *n == 'B' ? 0x320u : 0xdd8u; }, t, sizeof t) == 1 && !strcmp(t, "B 0x320, built for 0x318"));
    assert(nvLayoutDiffers(k, 3, [](const char *) { return 0u; }, t, sizeof t) == 3 && strlen(t) < sizeof t && !strncmp(t, "A 0x0, built for 0x10; B 0x0", 28));   // no such class, cut text
    // a class that belongs to the other kext: another size counts, a class that is not there does not
    const NVLayoutClass o[] = {{"A", 0x10}, {"D", 0x110, true}};
    static unsigned d;
    const auto have = [](const char *n) { return *n == 'A' ? 0x10u : d; };
    d = 0x110; assert(nvLayoutDiffers(o, 2, have, t, sizeof t) == 0 && !strcmp(t, "fits"));
    d = 0x118; assert(nvLayoutDiffers(o, 2, have, t, sizeof t) == 1 && !strcmp(t, "D 0x118, built for 0x110"));
    d = 0; assert(nvLayoutDiffers(o, 2, have, t, sizeof t) == 0 && !strcmp(t, "fits"));
    // XeGfxAGDC does not start with another size; then XeGfxAccel must not either, and it loads the class to see it
    assert(nvHasText(source("XeGfxAGDC/AppleGraphicsDeviceControl_re.h").c_str(), "static_assert(sizeof(AppleGraphicsDeviceControl)==0x110,"));
    assert(nvHasText(source("XeGfxAccel/accel/nvrm-accel.cpp").c_str(), "{\"AppleGraphicsDeviceControl\",0x110,true}"));
    assert(nvHasText(source("XeGfxAccel/accel/xe/Info.plist").c_str(), "<key>com.apple.AppleGraphicsDeviceControl</key><string>1.0.0</string>"));
    const char *v = "Darwin Kernel Version 25.6.0: Mon Oct 12 00:33:09 PDT 2026; root:xnu-12377.161.15.701.48~2/RELEASE_X86_64";
    assert(nvHasText(v, "xnu-12377.161.15.701.48~2/") && nvHasText("aab", "ab"));
    assert(!nvHasText(v, "xnu-12377.161.15.701.48~20/") && !nvHasText("", "x") && !nvHasText("xnu-1", "xnu-12"));
    puts("PASS layout");
}
