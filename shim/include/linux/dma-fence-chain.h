/*
 * XeGfx: a new link of a fence chain starts as zeroes. drm-kmod's dma_fence_chain_init() leaves prev_seqno of the first link as it
 * was in memory; a large value there makes the first wait of a timeline look done. Linux sets the field to 0.
 */
#ifndef _XG_LINUX_DMA_FENCE_CHAIN_H_
#define _XG_LINUX_DMA_FENCE_CHAIN_H_

#include_next <linux/dma-fence-chain.h>
#include <linux/slab.h>

#undef dma_fence_chain_alloc
#define dma_fence_chain_alloc() \
	((struct dma_fence_chain *)kzalloc(sizeof(struct dma_fence_chain), GFP_KERNEL))

#endif
