/*
 * nvmtl_xevdec_match.h -- Process policy for VideoToolbox registration and XeVDec prewarm.
 * Shared by NVMTLDevice.m and host unit tests.
 */
#ifndef NVMTL_XEVDEC_MATCH_H
#define NVMTL_XEVDEC_MATCH_H

#include <stdbool.h>
#include <string.h>

enum {
    NVMTL_VIDEO_DECODE = 1,
    NVMTL_VIDEO_ENCODE = 2,
    NVMTL_VIDEO_DELEGATE = 4, /* Advertise the system decoder without a local hardware decoder. */
};

static inline bool nvmtl_is_decode_service(const char *name)
{
    return name && (!strcmp(name, "VTDecoderXPCService") ||
                    !strcmp(name, "com.apple.coremedia.videodecoder"));
}

/* Which codecs a process registers. `apple`: a program of Apple's, by its signature. The two programs that own the screen
 * get none: a codec fault there ends the session. Apple's other programs keep decoding in VTDecoderXPCService, where our
 * decoder is registered: local decoding froze QuickTime (#349), and their sandboxes differ from release to release. */
static inline unsigned nvmtl_video_policy(const char *name, bool apple, bool sandboxed, bool gpu_open)
{
    if (name && (!strcmp(name, "WindowServer") || !strcmp(name, "loginwindow"))) return 0;
    if (nvmtl_is_decode_service(name)) return NVMTL_VIDEO_DECODE;
    if (name && (!strcmp(name, "VTEncoderXPCService") || !strcmp(name, "com.apple.coremedia.videoencoder")))
        return NVMTL_VIDEO_ENCODE;
    const unsigned encode = !sandboxed || gpu_open ? NVMTL_VIDEO_ENCODE : 0;
    if (apple) return NVMTL_VIDEO_DELEGATE | encode;
    return encode ? NVMTL_VIDEO_DECODE | encode : 0;
}

static inline bool nvmtl_match_chromium_gpu_helper(const char *me, int argc, char *const *argv)
{
    if (!me) return false;
    /* Match "--type=gpu-process" for any Chromium or Electron "<App> Helper" (excluding Renderer/Plugin).
     * Utility helpers (NetworkService, StorageService, AudioService) share the same executable name! */
    if (!strstr(me, "Helper")) return false;
    if (strstr(me, "Renderer") || strstr(me, "Plugin")) return false;
    if (argv && argc > 1) {
        for (int i = 1; i < argc; i++) {
            const char *a = argv[i];
            if (!a) continue;
            if (!strcmp(a, "--type=gpu-process")) return true;
            if (!strncmp(a, "--type=", 7)) return false;
        }
    }
    return strstr(me, "GPU") != NULL;
}

#endif /* NVMTL_XEVDEC_MATCH_H */
