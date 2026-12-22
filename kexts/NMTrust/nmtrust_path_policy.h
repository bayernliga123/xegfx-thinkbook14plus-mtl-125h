/*
 * NMTrust path policy: restrict allow-listed CDHashes to root-owned driver/plugin folders.
 * Pure C/C++ so host tests verify every allow/deny/traversal case directly.
 */
#pragma once
#include <stdbool.h>
#include <string.h>

static inline bool nmtrust_has_dotdot_segment(const char *path)
{
    for (const char *p = path; *p; p++) {
        if (p[0] == '/' && p[1] == '.' && p[2] == '.' && (p[3] == '/' || p[3] == '\0'))
            return true;
    }
    return false;
}

static inline bool nmtrust_in_driver_folder(const char *path)
{
    static const char kBundles[] = "/Library/GPUBundles/";
    static const char kXeVEnc[]  = "/Library/Video/Plug-Ins/XeVEnc.bundle/";
    static const char kPreboot[] = "/System/Volumes/Preboot/";

    if (!path || path[0] != '/')
        return false;
    if (nmtrust_has_dotdot_segment(path))
        return false;
    if (strncmp(path, kBundles, sizeof(kBundles) - 1) == 0)
        return true;
    if (strncmp(path, kXeVEnc, sizeof(kXeVEnc) - 1) == 0)
        return true;
    if (strncmp(path, kPreboot, sizeof(kPreboot) - 1) != 0)
        return false;
    for (const char *p = path + (sizeof(kPreboot) - 1); *p; p++) {
        if (strncmp(p, kBundles, sizeof(kBundles) - 1) == 0)
            return true;
    }
    return false;
}

/* Pure mmap policy decision (NMTrust 1.0.1 / #9b):
 *  - org_rc MUST come from invoking orgCheckMmap FIRST.
 *  - If org_rc == 0, return 0 unchanged (do not override or inflate counters).
 *  - Only if org_rc != 0 AND (prot & PROT_EXEC) AND !(prot & PROT_WRITE) AND trusted_file:
 *      strip VM_PROT_WRITE from *maxprot and return 0 (sets *allowed_out = true).
 *  - Otherwise return org_rc unchanged.
 */
static inline int nmtrust_decide_mmap(int org_rc, int prot, int *maxprot, bool trusted_file, bool *allowed_out)
{
    enum { kNmProtWrite = 0x2, kNmProtExec = 0x4 };
    if (allowed_out) *allowed_out = false;
    if (org_rc == 0)
        return 0;
    if ((prot & kNmProtExec) != 0 && (prot & kNmProtWrite) == 0 && trusted_file) {
        if (maxprot)
            *maxprot &= ~kNmProtWrite;
        if (allowed_out) *allowed_out = true;
        return 0;
    }
    return org_rc;
}

/* Pure library-validation policy decision (NMTrust 1.0.2):
 *  - org_rc MUST come from invoking orgCheckLV FIRST (avoids csfg_get_cdhash + hash scan on 99.6%+ pass-through).
 *  - If org_rc == 0, return 0 unchanged.
 *  - Only if org_rc != 0 AND trusted_file: allow (return 0, *allowed_out = true).
 *  - Otherwise return org_rc unchanged.
 */
static inline int nmtrust_decide_lv(int org_rc, bool trusted_file, bool *allowed_out)
{
    if (allowed_out) *allowed_out = false;
    if (org_rc == 0)
        return 0;
    if (trusted_file) {
        if (allowed_out) *allowed_out = true;
        return 0;
    }
    return org_rc;
}
