#!/bin/bash
# The record of a GuC crash (shim/include/xg_guc_crash.h): GUC_STATUS in words, the crash section taken out of the pages of the log.
set -eu
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/t.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "xg_guc_crash.h"
enum { PAGE = 4096, DEBUG = 65536, CRASH = 8192, CAPTURE = 1 << 20, SIZE = PAGE + DEBUG + CRASH + CAPTURE };
static char out[65536]; static unsigned used, lines;
static void emit(const char *s, int n) { assert(n > 0 && n < 112 && strlen(s) == (size_t)n && used + n + 1 < sizeof out); memcpy(out + used, s, n); used += n; out[used++] = '\n'; out[used] = 0; lines++; }
static void has(const char *s) { if (!strstr(out, s)) { printf("missing: %s\nin: %.1500s\n", s, out); exit(1); } }
static void hasnt(const char *s) { if (strstr(out, s)) { printf("not expected: %s\n", s); exit(1); } }
static void status(unsigned s, const char *want) { char b[256]; assert(snprintf(b, sizeof b, XG_GUC_STATUS_FMT, XG_GUC_STATUS_ARGS(s)) < (int)sizeof b); if (strcmp(b, want)) { printf("%s\nwanted %s\n", b, want); exit(1); } }
int main(void)
{
	static unsigned log[SIZE / 4], states[27], crash[CRASH / 4];
	const unsigned at = PAGE + DEBUG;

	status(0x80027034, "GUC_STATUS=80027034 (boot ROM 1a production key found, ukernel 70 exception, MIA halt requested, signature good)");
	status(0x8002f0ec, "GUC_STATUS=8002f0ec (boot ROM 76 jump passed, ukernel f0 ready, MIA halt requested, signature good)");
	status(0x00000001, "GUC_STATUS=00000001 (in reset, boot ROM 00 other, ukernel 00 not started, MIA idle, signature not checked)");
	status(0x400572e7, "GUC_STATUS=400572e7 (in reset, boot ROM 73 PAVPC failed, ukernel 72 PXP teardown control enabled, MIA core state in interrupt, signature bad)");

	for (unsigned i = 0; i < SIZE / 4; i++) log[i] = 0xdead0000 | (i & 0xffff);	/* what is not asked for */
	for (unsigned i = 0; i < 27; i++) log[i] = 0x100 + i;
	memset((char *)log + at, 0, CRASH);
	log[at / 4] = 0xc0000001; log[at / 4 + 7] = 0xc0000008; log[at / 4 + 1023] = 0xe0000001; log[at / 4 + 1024] = 0xe0000002; log[at / 4 + 1031] = 0xe0000003;
	for (unsigned p = 0; p < SIZE; p += PAGE) {
		xg_guc_log_part(states, 0, sizeof states, (char *)log + p, p, PAGE);
		xg_guc_log_part(crash, at, CRASH, (char *)log + p, p, PAGE);
	}
	assert(!memcmp(states, log, sizeof states) && !memcmp(crash, (char *)log + at, CRASH));

	xg_guc_crash_lines(states, crash, CRASH, CRASH, emit);
	has("GuC log state debug: 00000100 00000101 00000102 00000103 00000104 00000105 00000106 00000107 00000108\n");
	has("GuC log state crash: 00000109 0000010a"); has("GuC log state capture: 00000112"); has(" 0000011a\n");
	has("GuC crash 0000: c0000001 00000000 00000000 00000000 00000000 00000000 00000000 c0000008\n");
	has("GuC crash 0fe0: 00000000 00000000 00000000 00000000 00000000 00000000 00000000 e0000001\n");
	has("GuC crash 1000: e0000002 00000000 00000000 00000000 00000000 00000000 00000000 e0000003\n");
	has("GuC crash dump: used up to 4128, read 8192 of 8192 bytes\n"); hasnt("dead"); assert(lines == 7);

	memset(crash, 0, CRASH); used = lines = 0;
	xg_guc_crash_lines(states, crash, CRASH, 1 << 20, emit);
	has("GuC crash dump: used up to 0, read 8192 of 1048576 bytes\n"); assert(lines == 4);

	memset(crash, 0xff, CRASH); used = lines = 0;			/* a full section: every line, and it fits */
	xg_guc_crash_lines(states, crash, CRASH, CRASH, emit);
	has("GuC crash 1fe0: ffffffff"); assert(lines == 3 + CRASH / 32 + 1);

	memset(states, 0, sizeof states);				/* no crash: a hang, a GuC that is loading, one in reset */
	assert(!xg_guc_crashed(0x8002f0ec, states) && !xg_guc_crashed(0x80025034, states) && !xg_guc_crashed(1, states));
	states[3] = 64; states[21] = 64; assert(!xg_guc_crashed(0x8002f0ec, states));	/* the other sections are in use all the time */
	assert(xg_guc_crashed(0x80027034, states));
	states[12] = 4; assert(xg_guc_crashed(0x8002f0ec, states));

	{ enum { AT = 5000, RING = 1024 }; static unsigned blob[8192], ring[RING]; unsigned h2g[XG_GUC_H2G_DWORDS];	/* the CT buffer: descriptors, H2G ring, G2H ring */
	  const unsigned heads[] = { 125, 0, 3, 24, 1000, 1023 };
	  for (unsigned i = 0; i < 8192; i++) blob[i] = 0xdead0000;
	  for (unsigned i = 0; i < RING; i++) blob[AT / 4 + i] = ring[i] = 0xa0000000 + i;
	  for (unsigned h = 0; h < 6; h++) {
		char want[112];
		memset(h2g, 0, sizeof h2g);
		for (unsigned i = 0; i < XG_GUC_H2G_DWORDS; i += 8)
			for (unsigned p = 0; p < sizeof blob; p += PAGE) xg_guc_log_part(h2g + i, AT + xg_guc_h2g_at(heads[h], RING, i) * 4, 32, (char *)blob + p, p, PAGE);
		used = lines = 0; xg_guc_h2g_lines(h2g, heads[h], 214, RING, emit);
		for (unsigned l = 0; l < XG_GUC_H2G_DWORDS; l += 8) {	/* from 24 dwords before the line of the head */
			const unsigned at = ((heads[h] & ~7u) + RING - 24 + l) & (RING - 1);
			snprintf(want, sizeof want, "GuC H2G %4u: %08x %08x %08x %08x %08x %08x %08x %08x\n", at, ring[at], ring[at + 1], ring[at + 2], ring[at + 3], ring[at + 4], ring[at + 5], ring[at + 6], ring[at + 7]);
			has(want);
		}
		hasnt("dead"); assert(lines == 9);
	  }
	  has("GuC H2G: read up to 1023, written up to 214 of 1024\n"); has("GuC H2G    0: a0000000 a0000001");
	  assert(xg_guc_h2g_at(125, RING, 0) == 96 && xg_guc_h2g_at(0xffffffff, RING, 63) < RING); }	/* also after the GuC has destroyed the descriptor */

	srand(1);							/* any part of any log in pieces of any size */
	for (int r = 0; r < 20000; r++) {
		unsigned char a[300], b[300], c[300]; unsigned n = 1 + rand() % 299, s = rand() % n, l = rand() % (n - s + 1), step = 1 + rand() % 70;
		for (unsigned i = 0; i < n; i++) a[i] = rand();
		memset(b, 7, sizeof b); memset(c, 7, sizeof c); memcpy(c, a + s, l);
		for (unsigned p = 0; p < n; p += step) xg_guc_log_part(b, s, l, a + p, p, p + step < n ? step : n - p);
		assert(!memcmp(b, c, sizeof b));
	}
	puts("TEST_XG_GUC_CRASH_PASSED");
}
C
clang -Wall -Wextra -Werror -Wno-sign-compare -fsanitize=address,undefined -Ishim/include -include string.h -o "$T/t" "$T/t.c"
"$T/t"

# How the pages of the log are read: the real i915_vma_coredump_create(). A page through the aperture asks the GuC to forget a GGTT
# entry, and a GuC that has crashed lets each question wait for 2 s.
sed -n '/^i915_vma_coredump_create(/,/^}/p' xkpi/src/i915/i915_gpu_error.c > "$T/real.inc"; [ -s "$T/real.inc" ]
cat > "$T/c.c" <<'C'
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint64_t u64, dma_addr_t; typedef int mutex_t; struct page { int n; };
#define __iomem
#define __force
enum { PAGE_SIZE = 4096, EINVAL = 22, ALLOW_FAIL = 0, I915_CACHE_NONE = 0, INTEL_MEMORY_SYSTEM = 0, INTEL_MEMORY_STOLEN_SYSTEM = 2 };
struct sg_table { int pages; }; struct sgt_iter { int i; };
struct io { char *base; }; struct resource { u64 start, size; };
struct intel_memory_region { int type; struct resource region, io; struct io iomap; };
struct i915_vma_resource { struct { struct sg_table *pages; bool lmem; } bi; struct intel_memory_region *mr; u64 start, node_size, page_sizes_gtt; };
struct drm_i915_private { bool guc_tlb; };
struct i915_address_space { void (*raw_insert_page)(struct i915_address_space *, dma_addr_t, u64, int, int), (*insert_page)(struct i915_address_space *, dma_addr_t, u64, int, int), (*clear_range)(struct i915_address_space *, u64, u64); };
struct i915_ggtt { struct { bool allocated; u64 start; } error_capture; mutex_t error_mutex; struct i915_address_space vm; struct io iomap; };
struct intel_gt { struct i915_ggtt *ggtt; struct drm_i915_private *i915; };
struct i915_vma_coredump { struct { int n; } page_list; char name[20]; void *next; u64 gtt_offset, gtt_size, gtt_page_sizes; int unused; };
struct i915_vma_compress { int pool; bool deaf; };
static char memory[300][PAGE_SIZE], aperture[PAGE_SIZE], saved[300][PAGE_SIZE]; static struct page pg[300]; static int asked, copied, flushed;
#include <errno.h>
#define might_sleep() ((void)0)
#define HZ 1000
#define time_after(a, b) ((long)((b) - (a)) < 0)
static unsigned long jiffies; static bool dead_guc;
#define mb() ((void)0)
#define HAS_GUC_TLB_INVALIDATION(i) ((i)->guc_tlb)
#define kmalloc(n, f) malloc(n)
#define kfree free
#define strscpy(d, s) snprintf(d, sizeof(d), "%s", s)
#define TAILQ_INIT(l) ((l)->n = 0)
#define TAILQ_FOREACH_REVERSE_SAFE(p, l, h, f, n) for (n = NULL, p = n; p; p = n)
#define TAILQ_REMOVE(l, p, f) ((void)0)
#define pool_free(p, a) ((void)0)
#define page_address(p) memory[(p) - pg]
#define drm_mm_node_allocated(n) ((n)->allocated)
#define mutex_lock(m) ((void)++*(m))
#define mutex_unlock(m) ((void)--*(m))
#define i915_gem_get_pat_index(i, c) 0
#define for_each_sgt_daddr(d, it, s) for ((it).i = 0; (it).i < (s)->pages && ((d) = (u64)(it).i, 1); (it).i++)
#define for_each_sgt_page(p, it, s) for ((it).i = 0; (it).i < (s)->pages && (p = &pg[(it).i], 1); (it).i++)
#define resource_size(r) ((r)->size)
#define io_mapping_map_wc(m, o, n) ((void *)((m)->base + (o)))
#define io_mapping_unmap(p) ((void)(p))
#define drm_clflush_pages(p, n) ((void)++flushed)
static int no_address = -1;
#define kmap_local_page(p) ((p) - pg == no_address ? NULL : page_address(p))
#define kunmap_local(p) ((void)(p))
static bool compress_start(struct i915_vma_compress *c) { return c; }
static int compress_page(struct i915_vma_compress *c, void *s, struct i915_vma_coredump *d, bool wc) { (void)c; (void)d; (void)wc; memcpy(saved[copied++], s, PAGE_SIZE); return 0; }
static int compress_flush(struct i915_vma_compress *c, struct i915_vma_coredump *d) { (void)c; (void)d; return 0; }
static void compress_finish(struct i915_vma_compress *c) { (void)c; }
static void insert(struct i915_address_space *vm, dma_addr_t d, u64 at, int pat, int f) { (void)vm; (void)at; (void)pat; (void)f; asked++; if (dead_guc) { jiffies += 2 * HZ; return; } memcpy(aperture, memory[d], PAGE_SIZE); }
static void clear(struct i915_address_space *vm, u64 at, u64 n) { (void)vm; (void)at; (void)n; }
static struct i915_vma_coredump *
#include "real.inc"
static void one(bool guc_tlb, bool region, int type, int want_asked)
{
	struct drm_i915_private i915 = { guc_tlb }; struct sg_table st = { 273 }; struct intel_memory_region mr = { .type = type };
	struct i915_ggtt ggtt = { .error_capture = { true, 0 }, .vm = { insert, insert, clear }, .iomap = { aperture } }; struct intel_gt gt = { &ggtt, &i915 };
	struct i915_vma_resource res = { .bi = { &st, false }, .mr = region ? &mr : NULL }; struct i915_vma_compress c = { 0 }; struct i915_vma_coredump *d;

	asked = copied = flushed = 0; memset(saved, 0, sizeof saved);
	d = i915_vma_coredump_create(&gt, &res, &c, "GuC log buffer");
	assert(d && copied == 273 && !memcmp(saved, memory, 273 * PAGE_SIZE) && !ggtt.error_mutex);
	if (asked != want_asked || flushed != (asked ? 0 : 2 * 273)) { printf("GuC TLB %d, region %d, type %d: the GuC is asked %d times, not %d\n", guc_tlb, region, type, asked, want_asked); exit(1); }
	free(d);
}
int main(void)
{
	for (int i = 0; i < 300; i++) memset(memory[i], i * 7 + 1, PAGE_SIZE);
	one(true, true, INTEL_MEMORY_SYSTEM, 0);		/* Meteor Lake, the log */
	one(true, true, INTEL_MEMORY_STOLEN_SYSTEM, 273);	/* stolen memory has no struct page */
	one(true, false, 0, 273);				/* nor is it known for a buffer without a region */
	one(false, true, INTEL_MEMORY_SYSTEM, 273);		/* older GPUs do not ask the GuC */
	{	/* a page without an address in the kernel: no record of this buffer, and no fault */
		struct drm_i915_private i915 = { true }; struct sg_table st = { 273 }; struct intel_memory_region mr = { .type = INTEL_MEMORY_SYSTEM };
		struct i915_ggtt ggtt = { .error_capture = { true, 0 }, .vm = { insert, insert, clear }, .iomap = { aperture } }; struct intel_gt gt = { &ggtt, &i915 };
		struct i915_vma_resource res = { .bi = { &st, false }, .mr = &mr }; struct i915_vma_compress c = { 0 };

		no_address = 100; copied = 0;
		assert(!i915_vma_coredump_create(&gt, &res, &c, "GuC log buffer") && copied == 100);
	}
	{	/* the GuC is dead: the first page of the aperture costs its 2 s, and then nothing more; the direct reads go on */
		struct drm_i915_private i915 = { true }; struct sg_table st = { 273 }; struct intel_memory_region mr = { .type = INTEL_MEMORY_SYSTEM };
		struct i915_ggtt ggtt = { .error_capture = { true, 0 }, .vm = { insert, insert, clear }, .iomap = { aperture } }; struct intel_gt gt = { &ggtt, &i915 };
		struct i915_vma_resource ring = { .bi = { &st, false } }, log = { .bi = { &st, false }, .mr = &mr }; struct i915_vma_compress c = { 0 }; struct i915_vma_coredump *d;

		no_address = -1; asked = copied = 0; jiffies = -500; dead_guc = true;
		for (int i = 0; i < 50; i++) assert(!i915_vma_coredump_create(&gt, &ring, &c, "ring") && !ggtt.error_mutex);
		if (asked != 1 || copied) { printf("a dead GuC is asked %d times, %d pages taken\n", asked, copied); return 1; }
		d = i915_vma_coredump_create(&gt, &log, &c, "GuC log buffer"); assert(d && copied == 273 && asked == 1); free(d);
	}
	puts("TEST_XG_CAPTURE_PASSED");
}
C
clang -D__FreeBSD__=15 -w -fsanitize=address,undefined -I"$T" -o "$T/c" "$T/c.c"
"$T/c"
