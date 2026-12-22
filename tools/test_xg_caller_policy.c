/*
 * Host unit test for XeGfx unprivileged userptr 3/4-RAM hard wire ceiling.
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include "../shim/include/xg_caller_policy.h"

int main(void)
{
    const uint64_t ram16g = 16ULL << 30;
    const uint64_t limit16g = (12ULL << 30) / 4096ULL; /* 3,145,728 pages */

    assert(xg_uid_privileged(0u) == 1);
    assert(xg_uid_privileged(88u) == 1);
    assert(xg_uid_privileged(501u) == 0);
    assert(xg_uid_privileged(1u) == 0);

    assert(xg_userptr_hard_limit_pages(ram16g) == limit16g);

    /* Unprivileged caller admitted up to exact 3/4 RAM, refused at +1 page. */
    assert(xg_userptr_hard_admit(0u, ram16g, 0) == 1);
    assert(xg_userptr_hard_admit(limit16g - 1u, ram16g, 0) == 1);
    assert(xg_userptr_hard_admit(limit16g, ram16g, 0) == 1);
    assert(xg_userptr_hard_admit(limit16g + 1u, ram16g, 0) == 0);
    assert(xg_userptr_hard_admit(ram16g / 4096ULL, ram16g, 0) == 0);
    assert(xg_userptr_hard_admit(UINT64_MAX, ram16g, 0) == 0);

    /* Privileged callers (root / WindowServer) stay exempt. */
    assert(xg_userptr_hard_admit(limit16g + 1u, ram16g, 1) == 1);
    assert(xg_userptr_hard_admit(ram16g / 4096ULL, ram16g, 1) == 1);

    /* Zero-RAM defensive boundary refuses any positive unprivileged pin. */
    assert(xg_userptr_hard_admit(1u, 0u, 0) == 0);

    /* priv_check() policy: superuser allowed for all privs. */
    const int kPrivSchedSetPriority = 201; /* FreeBSD PRIV_SCHED_SETPRIORITY */
    assert(xg_priv_check_allowed(kPrivSchedSetPriority, 1, 0u, kPrivSchedSetPriority) == 1);
    assert(xg_priv_check_allowed(200, 1, 0u, kPrivSchedSetPriority) == 1);
    assert(xg_priv_check_allowed(202, 1, 0u, kPrivSchedSetPriority) == 1);
    assert(xg_priv_check_allowed(0, 1, 0u, kPrivSchedSetPriority) == 1);
    assert(xg_priv_check_allowed(-1, 1, 0u, kPrivSchedSetPriority) == 1);

    /* WindowServer (uid 88) allowed ONLY for PRIV_SCHED_SETPRIORITY (201). */
    assert(xg_priv_check_allowed(kPrivSchedSetPriority, 0, 88u, kPrivSchedSetPriority) == 1);
    assert(xg_priv_check_allowed(200, 0, 88u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(202, 0, 88u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(0, 0, 88u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(-1, 0, 88u, kPrivSchedSetPriority) == 0);

    /* Unprivileged user (uid 501) and adjacent UIDs denied for 201 and all other privs. */
    assert(xg_priv_check_allowed(kPrivSchedSetPriority, 0, 501u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(200, 0, 501u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(202, 0, 501u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(0, 0, 501u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(-1, 0, 501u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(kPrivSchedSetPriority, 0, 87u, kPrivSchedSetPriority) == 0);
    assert(xg_priv_check_allowed(kPrivSchedSetPriority, 0, 89u, kPrivSchedSetPriority) == 0);

    puts("test_xg_caller_policy: PASS");
    return 0;
}
