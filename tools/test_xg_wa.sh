#!/bin/bash
# Workaround registers after a reset by the GuC (xkpi/src/i915/xg_i915_wa.c): the real walk over the lists against a model of 7 subslices.
set -eu
cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
sed -n '/^struct xg_wa_scan {/,/^\/\* -EBUSY/p' xkpi/src/i915/xg_i915_wa.c | sed '$d' > "$T/walk.inc"; grep -q xg_wa_list "$T/walk.inc"
cat > "$T/t.c" <<'C'
#include <assert.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include "xg_wa.h"
typedef unsigned int u32;
#define ARRAY_SIZE(a) (sizeof(a) / sizeof(*(a)))
#define BIT(n) (1u << (n))
#define min(a, b) ((a) < (b) ? (a) : (b))
typedef struct { u32 reg; } i915_reg_t;
struct i915_wa { union { i915_reg_t reg, mcr_reg; }; u32 clr, set, read; u32 masked_reg : 1, is_mcr : 1; };
struct intel_gt { void *uncore; };
struct i915_wa_list { const char *name, *engine_name; struct i915_wa *list; unsigned count; };
static u32 xg_wa_told[64], hw[8][0x20000 / 4], writes; static int logs; static char last[512];
static u32 i915_mmio_reg_offset(i915_reg_t r) { return r.reg; }
/* subslice 0 is fused off and answers 0, as on this machine */
static u32 intel_gt_mcr_read(struct intel_gt *g, i915_reg_t r, int group, int inst) { int d = group * 4 + inst; assert(d >= 1 && d < 8); return hw[d][r.reg / 4]; }
static u32 intel_gt_mcr_read_any(struct intel_gt *g, i915_reg_t r) { assert(!xg_wa_per_dss(r.reg)); return hw[1][r.reg / 4]; }
static u32 intel_uncore_read(void *u, i915_reg_t r) { return hw[1][r.reg / 4]; }
static int masked(u32 o) { return o == 0xe49c || o == 0xe5f0 || o == 0x20c4; }
static void wr(int d, u32 o, u32 v) { u32 *p = &hw[d][o / 4]; *p = masked(o) ? (*p & ~(v >> 16)) | (v & (v >> 16)) : v; }
static void intel_gt_mcr_multicast_write(struct intel_gt *g, i915_reg_t r, u32 v) { writes++; for (int d = 1; d < 8; d++) wr(d, r.reg, v); }
static void intel_uncore_write(void *u, i915_reg_t r, u32 v) { writes++; for (int d = 1; d < 8; d++) wr(d, r.reg, v); }
#define for_each_ss_steering(d, g, gr, in) for (d = 1; d < 8 && (gr = d / 4, in = d % 4, 1); d++)
static int scnprintf(char *b, size_t n, const char *f, ...) { va_list a; va_start(a, f); int r = n ? vsnprintf(b, n, f, a) : 0; va_end(a); return r >= (int)n ? (n ? (int)n - 1 : 0) : r; }
#define gt_warn(g, ...) (logs++, snprintf(last, sizeof last, __VA_ARGS__))
#include "walk.inc"
int main(void)
{
	struct i915_wa l[] = {
		{ { { 0x20c4 } }, 0, 0x3fff0912, 0x3fff, 1, 0 }, { { { 0xb188 } }, 8, 8, 8, 0, 1 }, { { { 0xe49c } }, 0, 0x02000200, 0x200, 1, 1 },
		{ { { 0xe530 } }, 0x60, 0x40, 0x60, 0, 1 }, { { { 0xe5f0 } }, 0, 0x00080008, 0, 1, 1 } };
	struct i915_wa_list wal = { "rcs0", "engine", l, 5 }; struct intel_gt gt = { 0 }; char buf[2048], tiny[40];
#define SCAN(m, b, n) ({ struct xg_wa_scan s = { .gt = &gt, .mode = m, .buf = b, .len = n }; xg_wa_list(&s, &wal); s; })
	for (int i = 0; i < 5; i++) for (int d = 1; d < 8; d++) wr(d, l[i].reg.reg, l[i].set);
	struct xg_wa_scan s = SCAN(XG_WA_REPAIR, buf, sizeof buf);		/* all good: nothing is written on demand */
	assert(s.read == 2 + 7 + 7 && !s.lost && s.unreadable == 1 && !writes && !s.used);
	for (int d = 2; d < 8; d++) hw[d][0xe49c / 4] = 0;			/* only subslice 1, the one the GuC was told to use, kept the value */
	hw[5][0xe530 / 4] = 0x12345620;
	s = SCAN(XG_WA_LOG, NULL, 0); assert(s.lost == 7 && !writes && logs == 2);
	s = SCAN(XG_WA_LOG, NULL, 0); assert(s.lost == 7 && logs == 2);	/* each register once */
	s = SCAN(XG_WA_LOG, buf, sizeof buf); assert(s.lost == 7 && !writes && strstr(buf, "0e49c: have 00000000, want 00000200 of 00000200, subslices fc") && strstr(buf, "0e530: have 12345620"));
	s = SCAN(XG_WA_LOG, tiny, sizeof tiny); assert(s.used < sizeof tiny && strlen(tiny) < sizeof tiny);
	s = SCAN(XG_WA_REPAIR, NULL, 0); assert(s.lost == 7 && s.written == 3 && writes == 3);	/* the two lost ones and the one that cannot be read */
	for (int d = 1; d < 8; d++) assert(hw[d][0xe49c / 4] == 0x200 && (hw[d][0xe530 / 4] & 0x60) == 0x40 && hw[d][0xe5f0 / 4] == 8);
	assert(hw[5][0xe530 / 4] == 0x12345640);				/* other bits stay */
	s = SCAN(XG_WA_LOG, NULL, 0); assert(!s.lost && writes == 3);
	hw[1][0x20c4 / 4] = 0; s = SCAN(XG_WA_REPAIR, NULL, 0); assert(s.lost == 1 && hw[1][0x20c4 / 4] == 0x912);
	assert(xg_wa_lost(0, 1, 3) && !xg_wa_lost(0xffffffffu, 1, 3) && !xg_wa_lost(0, 1, 0));	/* all ones: the register did not answer */
	assert(xg_wa_per_dss(0xe8ff) && !xg_wa_per_dss(0xe900) && !xg_wa_per_dss(0xb188) && !xg_wa_per_dss(0x7304));
	puts("ok"); return 0;
}
C
clang -O1 -Wall -Wno-unused-function -Wno-missing-braces -fsanitize=address,undefined -Ishim/include -I"$T" -o "$T/t" "$T/t.c"; "$T/t"
