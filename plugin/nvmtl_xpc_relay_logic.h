/*
 * nvmtl_xpc_relay_logic.h — Pure-C codec mapping & policy helpers for NVMTLDriver's
 * delegated VideoToolbox XPC relay (Round 50 / r50).
 *
 * Why this exists:
 *   Processes carrying Apple's `com.apple.developer.videotoolbox.client-sandboxed-decoder`
 *   entitlement (notably Safari's `com.apple.WebKit.GPU`) bypass out-of-process XPC routing
 *   for 10 H.264/VP9 FourCCs ('avc1', 'avc3', 'vp09', 'qvp9', ...) and invoke the registered
 *   FigRegistry factory in-process instead. Because `com.apple.WebKit.GPUProcess.sb` denies
 *   `dlopen(/Library/GPUBundles/nvmtl/libxevdec.dylib)` while explicitly allowing XPC to
 *   `com.apple.coremedia.videodecoder` (`VTDecoderXPCService`), our in-process relay factory
 *   clones the format/sample buffers onto internal non-bypassed relay FourCCs ('xea1'/'xev9')
 *   so Apple's own VideoToolbox routes decode out-of-process to VTDecoderXPCService (XeVDec
 *   Intel Arc GT1 Vulkan Video ZeroCopyDMA) via 100% public VideoToolbox APIs.
 */
#ifndef NVMTL_XPC_RELAY_LOGIC_H
#define NVMTL_XPC_RELAY_LOGIC_H

#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#define NVMTL_XPC_RELAY_FOURCC_H264 ((uint32_t)0x78656131u) /* 'xea1' */
#define NVMTL_XPC_RELAY_FOURCC_VP9  ((uint32_t)0x78657639u) /* 'xev9' */

#define NVMTL_XPC_RELAY_ID_H264        "com.xegfx.videodecoder.xpc.h264"
#define NVMTL_XPC_RELAY_ID_VP9         "com.xegfx.videodecoder.xpc.vp9"
#define NVMTL_XPC_RELAY_H264_PUBLIC_ID "com.xegfx.videodecoder.h264.hw"
#define NVMTL_XPC_RELAY_HEVC_PUBLIC_ID "com.xegfx.videodecoder.hevc.hw"
#define NVMTL_XPC_RELAY_VP9_PUBLIC_ID  "com.xegfx.videodecoder.vp9.hw"

static inline bool nvmtl_xpc_relay_is_h264_source(uint32_t fourcc)
{
    return fourcc == 0x61766331u /* 'avc1' */ ||
           fourcc == 0x61766333u /* 'avc3' */;
}

static inline bool nvmtl_xpc_relay_is_vp9_source(uint32_t fourcc)
{
    return fourcc == 0x76703039u /* 'vp09' */ ||
           fourcc == 0x71767039u /* 'qvp9' */;
}

static inline uint32_t nvmtl_xpc_relay_codec_for_source(uint32_t srcFourcc)
{
    if (nvmtl_xpc_relay_is_h264_source(srcFourcc))
        return NVMTL_XPC_RELAY_FOURCC_H264;
    if (nvmtl_xpc_relay_is_vp9_source(srcFourcc))
        return NVMTL_XPC_RELAY_FOURCC_VP9;
    return 0u;
}

static inline const char *nvmtl_xpc_relay_decoder_id_for_codec(uint32_t relayFourcc)
{
    if (relayFourcc == NVMTL_XPC_RELAY_FOURCC_H264)
        return NVMTL_XPC_RELAY_ID_H264;
    if (relayFourcc == NVMTL_XPC_RELAY_FOURCC_VP9)
        return NVMTL_XPC_RELAY_ID_VP9;
    return NULL;
}

static inline bool nvmtl_xpc_relay_source_matches_relay(uint32_t srcFourcc, uint32_t relayFourcc)
{
    return relayFourcc != 0u && nvmtl_xpc_relay_codec_for_source(srcFourcc) == relayFourcc;
}

/* Guard against recursion inside VTDecoderXPCService / in-process mode or explicit disable env. */
static inline bool nvmtl_xpc_relay_should_enable(const char *progName, bool inProc, const char *noRelayEnv)
{
    if (inProc) return false;
    if (noRelayEnv && noRelayEnv[0] && noRelayEnv[0] != '0') return false;
    if (progName && (strcmp(progName, "VTDecoderXPCService") == 0 ||
                     strcmp(progName, "com.apple.coremedia.videodecoder") == 0))
        return false;
    return true;
}

/* Saturating decrement for local O(1) NumberOfFramesBeingDecoded tracking (r55). */
static inline int32_t nvmtl_xpc_relay_inflight_sub_clamped(int32_t cur)
{
    return (cur > 0) ? (cur - 1) : 0;
}

/* Preserve kVTDecodeInfo_Asynchronous (bit 0) when marking a frame dropped (bit 1) (r55). */
static inline uint32_t nvmtl_xpc_relay_drop_info_flags(uint32_t infoFlags)
{
    return (infoFlags & 1u) | 2u;
}

#endif /* NVMTL_XPC_RELAY_LOGIC_H */
