/* xg_seg_find against a walk from the start: random lists, every boundary; then 262144 ranges (1 GB) in one pass */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include "../shim/include/xg_seg.h"
static unsigned long long walk(const struct xg_seg *s, unsigned n, unsigned long long off, unsigned long long *len)
{
	unsigned long long at = 0;
	for (unsigned i = 0; i < n; at = s[i++].end)
		if (off < s[i].end) { *len = s[i].end - off; return s[i].pa + off - at; }
	*len = 0; return 0;
}
int main(void)
{
	static struct xg_seg s[262144];
	unsigned long long a, b, la, lb, checks = 0;
	srandom(1);
	for (int t = 0; t < 3000; t++) {
		unsigned n = 1 + random() % 40; unsigned long long end = 0;
		for (unsigned i = 0; i < n; i++) { s[i].pa = 4096ull * (1 + random() % 4000000); end += 4096ull * (1 + random() % 5); s[i].end = end; }
		for (unsigned long long o = 0; o <= end + 4096; o += 1024) for (int d = -1; d <= 1; d++) {
			if (o == 0 && d < 0) continue;
			a = xg_seg_find(s, n, o + d, &la); b = walk(s, n, o + d, &lb); assert(a == b && la == lb); checks++;
		}
	}
	la = 7; assert(xg_seg_find(s, 0, 0, &la) == 0 && la == 0);
	for (unsigned i = 0; i < 262144; i++) { s[i].pa = 8192ull * (i + 1); s[i].end = 4096ull * (i + 1); }
	clock_t c = clock(); unsigned long long off = 0, segs = 0;
	while ((a = xg_seg_find(s, 262144, off, &la)) != 0) { assert(a == 8192ull * (segs + 1)); off += la; segs++; }
	double ms = 1000.0 * (clock() - c) / CLOCKS_PER_SEC;
	assert(segs == 262144 && off == 1ull << 30 && ms < 1000);
	printf("PASS %llu offsets match; 1 GB of single pages in %.1f ms\n", checks, ms);
}
