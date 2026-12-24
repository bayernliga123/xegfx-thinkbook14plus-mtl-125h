/* SPDX-License-Identifier: MIT */
#ifndef XG_NT_WRITE_H
#define XG_NT_WRITE_H

#include <linux/types.h>

/*
 * Publish one dword the media GPU or GuC reads without snooping, when other dwords of the same cache line belong to
 * the device. A cached store plus clflush writes all 64 bytes back, so it can revert what the device wrote meanwhile
 * (a stale CTX_RING_HEAD makes the GPU run the previous request again). movnti writes only these 4 bytes.
 */
static inline void xg_write32_nt(u32 *p, u32 v)
{
	__asm__ volatile("movnti %1, %0\n\tsfence" : "=m" (*p) : "r" (v) : "memory");
}

#endif
