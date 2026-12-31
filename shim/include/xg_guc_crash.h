/* SPDX-License-Identifier: MIT */
/*
 * XeGfx: what a developer needs when the GuC has crashed, as text for sysctl debug.xegfx_log: GUC_STATUS in words, the
 * states at the start of the GuC log (struct guc_log_buffer_state), the crash dump section in hex and the last requests.
 * The numbers are those of gt/uc/intel_guc_reg.h and gt/uc/abi/guc_errors_abi.h. Plain C for tools/test_xg_guc_crash.sh.
 */
#ifndef _XG_GUC_CRASH_H_
#define _XG_GUC_CRASH_H_

#define XG_GUC_STATE_DWORDS 9u		/* one state */
#define XG_GUC_STATES 3u		/* debug, crash dump, capture: enum guc_log_buffer_type */
#define XG_GUC_CRASH_LIMIT 8192u	/* bytes of the crash dump that are printed, the size it has without debug options */

static inline const char *
xg_guc_boot_word(unsigned int status)
{
	switch (status >> 1 & 0x7f) {
	case 0x13: return "no key found";
	case 0x1a: return "production key found";
	case 0x2b: return "production key check failed";
	case 0x50: return "RSA failed";
	case 0x73: return "PAVPC failed";
	case 0x74: return "WOPCM failed";
	case 0x75: return "load location failed";
	case 0x76: return "jump passed";
	case 0x77: return "jump failed";
	case 0x79: return "RC6 context config failed";
	case 0x7a: return "MPU map incorrect";
	case 0x7e: return "exception";
	}
	return "other";
}

static inline const char *
xg_guc_ukernel_word(unsigned int status)
{
	switch (status >> 8 & 0xff) {
	case 0x00: return "not started";
	case 0x01: return "started";
	case 0x02: return "device id does not fit the build";
	case 0x03: return "preproduction build mismatch";
	case 0x04: return "device id invalid";
	case 0x05: return "hwconfig started";
	case 0x06: return "hwconfig done";
	case 0x07: return "hwconfig error";
	case 0x10: return "GDT done";
	case 0x20: return "IDT done";
	case 0x30: return "LAPIC done";
	case 0x40: return "interrupts done";
	case 0x50: return "DPC ready";
	case 0x60: return "DPC error";
	case 0x70: return "exception";
	case 0x71: return "init data invalid";
	case 0x72: return "PXP teardown control enabled";
	case 0x73: return "MPU data invalid";
	case 0x74: return "MMIO save/restore list invalid";
	case 0x75: return "KLV workaround error";
	case 0xf0: return "ready";
	}
	return "other";
}

/* the arguments for XG_GUC_STATUS_FMT */
#define XG_GUC_STATUS_FMT "GUC_STATUS=%08x (%sboot ROM %02x %s, ukernel %02x %s, MIA%s%s%s%s, signature %s)"
#define XG_GUC_STATUS_ARGS(s) (s), (s) & 1u ? "in reset, " : "", (s) >> 1 & 0x7f, xg_guc_boot_word(s), \
	(s) >> 8 & 0xff, xg_guc_ukernel_word(s), (s) & 7u << 16 ? "" : " idle", (s) & 1u << 16 ? " core state" : "", \
	(s) & 2u << 16 ? " halt requested" : "", (s) & 4u << 16 ? " in interrupt" : "", \
	(s) >> 30 == 2u ? "good" : (s) >> 30 == 1u ? "bad" : "not checked"

/* Copies what the piece [from, from + n) of the log has of the part [at, at + len). */
static inline void
xg_guc_log_part(void *part, unsigned long at, unsigned long len, const void *piece, unsigned long from, unsigned long n)
{
	const unsigned long first = at > from ? at : from;
	const unsigned long end = at + len < from + n ? at + len : from + n;

	if (first < end)
		memcpy((char *)part + (first - at), (const char *)piece + (first - from), end - first);
}

/* The ukernel reports an exception, or it has written into the crash dump section. */
static inline int
xg_guc_crashed(unsigned int status, const unsigned int *states)
{
	return (status >> 8 & 0xff) == 0x70 || states[XG_GUC_STATE_DWORDS + 3];
}

/* The used part is what is not zero: a crashed GuC need not have moved write_ptr. Lines of zeros are left out. */
static inline void
xg_guc_crash_lines(const unsigned int *states, const unsigned int *crash, unsigned int bytes, unsigned int section,
		   void (*emit)(const char *, int))
{
	static const char *const name[XG_GUC_STATES] = { "debug", "crash", "capture" };
	unsigned int i, k, any, used = 0;
	char line[112];

	for (i = 0; i < XG_GUC_STATES; i++, states += XG_GUC_STATE_DWORDS)
		emit(line, snprintf(line, sizeof(line), "GuC log state %s: %08x %08x %08x %08x %08x %08x %08x %08x %08x", name[i],
				    states[0], states[1], states[2], states[3], states[4], states[5], states[6], states[7],
				    states[8]));
	for (i = 0; i + 8 <= bytes / 4; i += 8) {
		for (any = 0, k = 0; k < 8; k++)
			any |= crash[i + k];
		if (!any)
			continue;
		used = (i + 8) * 4;
		emit(line, snprintf(line, sizeof(line), "GuC crash %04x: %08x %08x %08x %08x %08x %08x %08x %08x", i * 4,
				    crash[i], crash[i + 1], crash[i + 2], crash[i + 3], crash[i + 4], crash[i + 5],
				    crash[i + 6], crash[i + 7]));
	}
	emit(line, snprintf(line, sizeof(line), "GuC crash dump: used up to %u, read %u of %u bytes", used, bytes, section));
}

#define XG_GUC_H2G_DWORDS 64u		/* printed around the request at which the GuC stopped */

/* Where dword i of them is in the ring of size dwords. The requests go on at the start when the ring is at its end. */
static inline unsigned int
xg_guc_h2g_at(unsigned int head, unsigned int size, unsigned int i)
{
	return ((head % size & ~7u) + size - 24 + i) % size;
}

/* The requests to the GuC around the one that it was reading; msg holds the dwords xg_guc_h2g_at(head, size, 0...). */
static inline void
xg_guc_h2g_lines(const unsigned int *msg, unsigned int head, unsigned int tail, unsigned int size,
		 void (*emit)(const char *, int))
{
	char line[112];
	unsigned int i;

	emit(line, snprintf(line, sizeof(line), "GuC H2G: read up to %u, written up to %u of %u", head, tail, size));
	for (i = 0; i < XG_GUC_H2G_DWORDS; i += 8, msg += 8)
		emit(line, snprintf(line, sizeof(line), "GuC H2G %4u: %08x %08x %08x %08x %08x %08x %08x %08x",
				    xg_guc_h2g_at(head, size, i),
				    msg[0], msg[1], msg[2], msg[3], msg[4], msg[5], msg[6], msg[7]));
}

#endif /* _XG_GUC_CRASH_H_ */
