#pragma once
#include <IOKit/IOService.h>

namespace HdmiB {
constexpr const char *kHdrProperty = "XIFBHDMIHDR10";

// Query the HDMI framebuffer owning the acquired back buffer.
static inline bool shownHdr10(IOService *fb) {
    if (!fb) return false;
    OSObject *value = fb->copyProperty(kHdrProperty);
    bool hdr = value == kOSBooleanTrue;
    if (value) value->release();
    return hdr;
}
}
