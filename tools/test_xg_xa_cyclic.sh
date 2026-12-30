#!/bin/bash
# xa_alloc_cyclic must not give out an index again at once. An optional argument names another linux_xarray.c to test.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/xa_cyclic.XXXXXX")"; trap 'rm -rf "$T"' EXIT
sed -n '/^__xa_alloc_cyclic(/,/^}/p' "${1:-$ROOT/xkpi/src/lkpi/linux_xarray.c}" > "$T/function.inc"
cat > "$T/t.c" <<'C'
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef unsigned gfp_t;
struct xa_limit { uint32_t max, min; };
struct xarray { char xa_head[64]; unsigned xa_flags; };	/* used or free, by the last six bits of the index */
#define M_WAITOK 2u
#define XA_FLAGS_ALLOC1 1u
#define NULL_VALUE ((void *)1)
#define XA_ASSERT_LOCKED(x)
#define MPASS(x)
#define likely(x) (x)
#define unlikely(x) (x)
#define MAX(a, b) ((a) > (b) ? (a) : (b))
static int no_memory, waits;
static uint32_t *others;	/* set: another thread takes the next number while this one waits */
static void xa_vm_wait_locked(struct xarray *xa) { waits++; if (others) { (*others)++; others = NULL; } }
static int radix_tree_insert(char (*head)[64], uint32_t i, void *p) {
	if (no_memory) { no_memory--; return (-ENOMEM); }
	if ((*head)[i & 63]) return (-EEXIST);
	(*head)[i & 63] = 1; return (0);
}
static int
#include "function.inc"
static int bad;
static void is(const char *what, long got, long want) { if (got != want) { printf("FAIL %s: %ld, not %ld\n", what, got, want); bad = 1; } }
int main(void) {
	struct xarray xa; struct xa_limit all = { UINT32_MAX, 0 }, ten = { 9, 0 }, top = { UINT32_MAX, UINT32_MAX - 2 };
	uint32_t id = 99, next = 0; int i;
	memset(&xa, 0, sizeof(xa));
	is("the serial slot", __xa_alloc_cyclic(&xa, &id, NULL, all, &next, 0), 0); is("its index", id, 0);
	for (i = 1; i < 200; i++) {	/* one request after the other, as the GuC code does it */
		is("request", __xa_alloc_cyclic(&xa, &id, NULL, all, &next, 0), 0); is("a new number", id, i + (i - 1) / 63); xa.xa_head[id & 63] = 0;
	}
	memset(&xa, 0, sizeof(xa)); next = 0; xa.xa_head[3] = 1;
	for (i = 0; i < 25; i++) { is("ten", __xa_alloc_cyclic(&xa, &id, NULL, ten, &next, 0), 0); is("round", id, (int[]){0,1,2,4,5,6,7,8,9}[i % 9]); xa.xa_head[id] = 0; }
	for (i = 0; i < 10; i++) xa.xa_head[i] = 1;
	is("all in use", __xa_alloc_cyclic(&xa, &id, NULL, ten, &next, 0), -EBUSY);
	memset(&xa, 0, sizeof(xa)); next = 0;
	for (i = 0; i < 3; i++) { is("top", __xa_alloc_cyclic(&xa, &id, NULL, top, &next, 0), 0); is("inside the limits", id, UINT32_MAX - 2 + i); }
	is("top in use", __xa_alloc_cyclic(&xa, &id, NULL, top, &next, 0), -EBUSY);
	memset(&xa, 0, sizeof(xa)); next = 7; no_memory = 2;
	is("waits for memory", __xa_alloc_cyclic(&xa, &id, NULL, ten, &next, M_WAITOK), 0); is("waited", waits, 2); is("same index", id, 7);
	no_memory = 1; is("no memory, no wait", __xa_alloc_cyclic(&xa, &id, NULL, ten, &next, 0), -ENOMEM); is("next index kept", next, 8);
	no_memory = 1; others = &next; is("waits while others take numbers", __xa_alloc_cyclic(&xa, &id, NULL, ten, &next, M_WAITOK), 0); is("their number is not taken", id, 9); is("next index", next, 0);
	puts(bad ? "FAILED" : "PASS xa_alloc_cyclic goes on with the next index"); return (bad);
}
C
xcrun clang -std=gnu11 -O1 -g -w -fsanitize=address,undefined -I"$T" -o "$T/t" "$T/t.c"
perl -e 'alarm 20; exec @ARGV' "$T/t"
