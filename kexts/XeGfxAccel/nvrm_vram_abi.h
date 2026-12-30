/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#pragma once

#define NVRM_VRAM_ABI_VERSION 2u
#define NVRM_VRAM_FN_ALLOC    "nvAllocVram"
#define NVRM_VRAM_FN_FREE     "nvFreeVram"

#define NVRM_VRAM_FN_SCANOUT         "nvScanoutInfo"
#define NVRM_VRAM_FN_HDMI_FLIP       "nvHdmiFlip"
#define NVRM_SCANOUT_FLAG_BACKBUFFER 1u
#define NVRM_SCANOUT_FLAG_HDR10      2u   /* with BACKBUFFER: the frame holds BT.2020 PQ, without it SDR */
#define NVRM_HDMI_FLIP_COMMIT        0u
#define NVRM_HDMI_FLIP_ABORT         1u

#define NVRM_VRAM_BAR1_BUDGET (192ull * 1024ull * 1024ull)

struct NVRMVramRequest {
    unsigned int       version;
    unsigned int       flags;
    unsigned long long size;
    unsigned long long actualSize;
    unsigned long long phys;
    void              *kva;
    void              *handle;
    unsigned long long mappedTotal;
    unsigned int width, height, pitch;
    unsigned long long allocationCookie;
};
