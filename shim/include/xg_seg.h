/*
 * Physical ranges of a mapping, found by offset with a binary search. Plain C, shared by xg_vm.cpp and tools/test_xg_seg.c.
 */
#ifndef _XG_SEG_H_
#define _XG_SEG_H_

struct xg_seg {
	unsigned long long pa;
	unsigned long long end;		/* offset in the mapping just past this range */
};

/* physical address at off and, in *len, the bytes left in its range; 0 and 0 past the end */
static inline unsigned long long
xg_seg_find(const struct xg_seg *s, unsigned int n, unsigned long long off, unsigned long long *len)
{
	unsigned int lo = 0, hi = n;

	while (lo < hi) {
		unsigned int mid = lo + (hi - lo) / 2;

		if (s[mid].end <= off)
			lo = mid + 1;
		else
			hi = mid;
	}
	if (lo == n) {
		*len = 0;
		return 0;
	}
	*len = s[lo].end - off;
	return s[lo].pa + (off - (lo ? s[lo - 1].end : 0));
}
#endif
