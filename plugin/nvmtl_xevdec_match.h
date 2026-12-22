/*
 * nvmtl_xevdec_match.h -- Process matching helpers for Intel XeVDec (H.264/HEVC/VP9/AV1/MPEG-2/JPEG) registration.
 * Shared by NVMTLDevice.m and host unit tests.
 */
#ifndef NVMTL_XEVDEC_MATCH_H
#define NVMTL_XEVDEC_MATCH_H

#include <stdbool.h>
#include <string.h>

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
    const bool is_chr = strncmp(me, "Google Chrome Helper", 20) == 0 ||
                        strncmp(me, "Brave Browser Helper", 20) == 0 ||
                        strncmp(me, "Microsoft Edge Helper", 21) == 0 ||
                        strncmp(me, "Chromium Helper", 15) == 0 ||
                        (strstr(me, "Helper") && strstr(me, "GPU"));
    return is_chr && strstr(me, "GPU") != NULL;
}

/* Comma-separated list of exact, case-sensitive process names (spaces inside a
 * name allowed; leading/trailing spaces/tabs trimmed per entry). No wildcards:
 * local decoding froze QuickTime, so opt-in apps are named one at a time. */
static inline bool nvmtl_match_xevdec_app_list(const char *me, const char *list)
{
    if (!me || !*me || !list || !*list) return false;
    const size_t want = strlen(me);
    const char *p = list;
    while (*p) {
        const char *end = strchr(p, ',');
        const char *next = end ? end + 1 : p + strlen(p);
        if (!end) end = next;
        while (p < end && (*p == ' ' || *p == '\t')) p++;
        while (end > p && (end[-1] == ' ' || end[-1] == '\t')) end--;
        const size_t len = (size_t)(end - p);
        if (len == want && len > 0 && !memchr(p, '*', len) && !memchr(p, '?', len) && !memcmp(p, me, want))
            return true;
        p = next;
    }
    return false;
}

static inline bool nvmtl_match_wants_xevdec_ex(const char *me, bool is_dec_svc, bool is_chr_hlp, const char *opt_in_apps)
{
    if (!me) return false;
    if (is_dec_svc || is_chr_hlp) return true;
    if (nvmtl_match_xevdec_app_list(me, opt_in_apps)) return true;
    return !strcmp(me, "firefox") ||
           !strncmp(me, "Nightly", 7) ||
           !strcmp(me, "plugin-container") ||
           !strcmp(me, "VLC") ||
           !strcmp(me, "OBS") ||
           !strcmp(me, "IINA") ||
           !strcmp(me, "mpv") ||
           !strcmp(me, "Discord") ||
           !strcmp(me, "Discord Helper (GPU)") ||
           !strcmp(me, "Telegram") ||
           !strcmp(me, "Zalo") ||
           !strcmp(me, "Zalo Helper (GPU)") ||
           !strcmp(me, "Signal") ||
           !strcmp(me, "Signal Helper (GPU)");
}

static inline bool nvmtl_match_wants_xevdec(const char *me, bool is_dec_svc, bool is_chr_hlp)
{
    return nvmtl_match_wants_xevdec_ex(me, is_dec_svc, is_chr_hlp, NULL);
}

#endif /* NVMTL_XEVDEC_MATCH_H */
