#pragma once
#include <IOKit/IOService.h>

namespace HdmiB {
constexpr const char *kHdrProperty = "XIFBHDMIHDR10";

// Whether the HDMI framebuffer shows HDR10 now. The accelerator reads it when a frame comes in: the frame was made for that.
static inline bool shownHdr10(IOService *fb) {
    if (!fb) return false;
    OSObject *value = fb->copyProperty(kHdrProperty);
    bool hdr = value == kOSBooleanTrue;
    if (value) value->release();
    return hdr;
}
}
