/* XeGfx: after the GuC reset an engine, are the workaround registers still set? The decisions, without i915, so that
 * tools/test_xg_wa.sh can run them. The walk over the lists is in xkpi/src/i915/xg_i915_wa.c. */
#ifndef _XG_WA_H_
#define _XG_WA_H_

/* debug.xegfx_reset_wa */
enum { XG_WA_OFF = 0, XG_WA_LOG = 1, XG_WA_REPAIR = 2 };

/* Every DSS has its own copy of these registers (xelpg_dss_steering_table in intel_gt_mcr.c, without the ranges that
 * belong to a slice), so one DSS that kept its value says nothing about the others: each one is read. */
static inline int xg_wa_per_dss(unsigned int off)
{
	return (off >= 0x8150 && off <= 0x815f) || (off >= 0x9520 && off <= 0x955f) ||
	    (off >= 0x9680 && off <= 0x96ff) || (off >= 0xde80 && off <= 0xe8ff);
}

/* the test of wa_verify(); read == 0 marks a register that cannot be read back, and all ones is no answer: neither is called lost */
static inline int xg_wa_lost(unsigned int have, unsigned int set, unsigned int read)
{
	return have != 0xffffffffu && ((have ^ set) & read) != 0;
}

/* what wa_list_apply() writes; a masked register carries the mask of its bits in the upper half of set */
static inline unsigned int xg_wa_value(unsigned int have, unsigned int clr, unsigned int set, int masked)
{
	return masked ? set : (have & ~clr) | set;
}

/* After a reset a register that cannot be read back is written again as well: nobody can see whether it kept its value. */
static inline int xg_wa_write(int mode, int after_reset, int lost, unsigned int read)
{
	return mode == XG_WA_REPAIR && (lost || (after_reset && read == 0));
}
#endif
