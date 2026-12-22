/*
 * XeGfx caller policy helpers (pure C/C++ for kext + host unit tests).
 * Enforces an unprivileged 3/4-RAM global hard ceiling on userptr kernel wiring
 * while keeping root (uid 0) and WindowServer (uid 88) exempt, and gates
 * priv_check() so WindowServer gets CAP_SYS_NICE without other root privileges.
 */
#pragma once
#if defined(__FreeBSD__) && defined(_KERNEL)
#include <sys/stdint.h>
#else
#include <stdint.h>
#endif

enum {
    kXgWindowServerUid = 88u,
    kXgPinPageSize     = 4096u,
};

static inline int xg_uid_privileged(uint32_t uid)
{
    return uid == 0u || uid == kXgWindowServerUid;
}

static inline int xg_priv_check_allowed(int priv, int is_suser, uint32_t uid, int sched_setpriority_priv)
{
    if (is_suser)
        return 1;
    if (priv == sched_setpriority_priv && xg_uid_privileged(uid))
        return 1;
    return 0;
}

static inline uint64_t xg_userptr_hard_limit_pages(uint64_t ram_bytes)
{
    const uint64_t ram_pages = ram_bytes / kXgPinPageSize;
    return ram_pages - (ram_pages / 4u);
}

static inline int xg_userptr_hard_admit(uint64_t live_after_pages, uint64_t ram_bytes, int privileged)
{
    if (privileged)
        return 1;
    return live_after_pages <= xg_userptr_hard_limit_pages(ram_bytes);
}
