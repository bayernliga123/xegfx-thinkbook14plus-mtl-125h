/*
 * XeGfx: the XNU side of the FreeBSD cdevs in xg_fd.c, one BSD cdevsw whose devfs clone nodes give every open its
 * own minor, so each open has its own FreeBSD struct file (and so its own drm_file).
 * <wtl> project: xegfx | author: watchthelight </wtl>
 */
#include <sys/types.h>
#include <sys/param.h>
#include <sys/errno.h>
#include <sys/fcntl.h>
#include <sys/conf.h>
#include <sys/proc.h>
#include <sys/uio.h>
#include <sys/ioccom.h>
#include <sys/select.h>
#include <sys/kauth.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <kern/clock.h>
#include <sys/vnode.h>
#include <miscfs/devfs/devfs.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOLocks.h>
#include <libkern/OSAtomic.h>
#include "xg_fd.h"

/* XNU's struct selinfo is opaque to kexts; a zeroed one is valid, selrecord sets it up on first use */
#define XG_FD_SELINFO_SIZE 128
struct xg_fd_sel {
	char	si[XG_FD_SELINFO_SIZE] __attribute__((aligned(16)));
	int	active_pos;
	bool	recorded;
};
static xg_fd_sel xg_fd_sels[XG_FD_NINST];
static int xg_fd_sel_active[XG_FD_NINST];
static volatile SInt32 xg_fd_sel_nactive;
static IOLock *xg_fd_sel_lock;

static void
xg_fd_sel_clear_locked(int inst)
{
	if (xg_fd_sels[inst].recorded) {
		int pos = xg_fd_sels[inst].active_pos;
		int last = (int)xg_fd_sel_nactive - 1;

		selthreadclear((struct selinfo *)xg_fd_sels[inst].si);
		if (pos >= 0 && pos <= last) {
			if (pos != last) {
				int moved = xg_fd_sel_active[last];
				xg_fd_sel_active[pos] = moved;
				xg_fd_sels[moved].active_pos = pos;
			}
			__atomic_store_n(&xg_fd_sel_nactive, (SInt32)last, __ATOMIC_RELEASE);
		}
	}
	bzero(&xg_fd_sels[inst], sizeof(xg_fd_sels[inst]));
	xg_fd_sels[inst].active_pos = -1;
}

enum { XS_NONE, XS_BUSY, XS_READY, XS_FAILED };
static volatile UInt32 xg_fd_state;
static int xg_fd_major = -1;

/* minor() and makedev() from sys/types.h, without their sign conversion warnings */
static int
xg_fd_minor(dev_t dev)
{
	return ((int)((uint32_t)dev & 0xffffff));
}

static dev_t
xg_fd_makedev(int major, int minor)
{
	return ((dev_t)(((uint32_t)major << 24) | ((uint32_t)minor & 0xffffff)));
}

static int
xg_fd_inst_of(dev_t dev)
{
	int m = xg_fd_minor(dev);

	if ((m & XG_FD_INST_FLAG) == 0 || XG_FD_MINOR_INST(m) >= XG_FD_NINST)
		return (-1);
	return (XG_FD_MINOR_INST(m));
}

extern "C" int xg_printf(const char *, ...) __attribute__((__format__(__printf__, 1, 2)));
extern "C" void xg_td_user_enter(void);
extern "C" void xg_td_user_leave(void);

struct xg_fd_td_guard {
	xg_fd_td_guard() { xg_td_user_enter(); }
	~xg_fd_td_guard() { xg_td_user_leave(); }
};

/* I-113: ANV turns a failed execbuffer into VK_ERROR_DEVICE_LOST and reports the errno only on WindowServer's
 * stderr; put failing ioctls in the ring instead (every execbuffer failure, the first 64 others per process, so the
 * apps' GETPARAM probes cannot use up WindowServer's lines as they did in N-280) */
#define XG_NOTE_PIDS 16
static volatile SInt32 xg_note_pid[XG_NOTE_PIDS], xg_note_cnt[XG_NOTE_PIDS];

static bool
xg_fd_note_budget(int pid)
{
	for (int i = 0; i < XG_NOTE_PIDS; i++) {
		if (xg_note_pid[i] == 0)
			OSCompareAndSwap(0, (UInt32)pid, (volatile UInt32 *)&xg_note_pid[i]);
		if (xg_note_pid[i] == pid)
			return (OSIncrementAtomic(&xg_note_cnt[i]) < 64);
	}
	return (false);
}

static int
xg_fd_ioctl_note(int inst, unsigned long cmd, int error)
{
	if (error == 0 || error == EINTR || error == EAGAIN || error == ETIME || error == ERESTART)
		return (error);
	if ((cmd & 0xff) == 0x69 || xg_fd_note_budget(proc_selfpid()))
		xg_printf("xegfx: ioctl 0x%lx (nr 0x%lx) inst %d pid %d -> errno %d\n", cmd, cmd & 0xff, inst,
		    proc_selfpid(), error);
	return (error);
}

/* the FreeBSD errnos that XNU numbers differently (sys/errno.h of both); the rest match */
static int
xg_fd_errno(int e)
{
	switch (e) {
	case 82: return (EIDRM);
	case 83: return (ENOMSG);
	case 85: return (ECANCELED);
	case 86: return (EILSEQ);
	case 87: return (ENOATTR);
	case 88: return (EINVAL);	/* EDOOFUS */
	case 89: return (EBADMSG);
	case 90: return (EMULTIHOP);
	case 91: return (ENOLINK);
	case 92: return (EPROTO);
	case 93: return (EPERM);	/* ENOTCAPABLE */
	case 94: return (EPERM);	/* ECAPMODE */
	case 95: return (ENOTRECOVERABLE);
	case 96: return (EOWNERDEAD);
	case 97: return (EIO);		/* EINTEGRITY */
	default: return (e);
	}
}

/* LinuxKPI makes ETIME ETIMEDOUT (60); libdrm and Mesa on Darwin test for ETIME (101), so a timed-out syncobj or
 * GEM wait read as a failure (VK_ERROR_UNKNOWN) instead of VK_TIMEOUT */
static int
xg_fd_ioctl_errno(int e)
{
	return (e == ETIMEDOUT ? ETIME : xg_fd_errno(e));
}

/* syncobj waits take absolute CLOCK_MONOTONIC deadlines; on Darwin that clock is calendar time minus kern.boottime,
 * seconds apart from the shim's ktime (mach_absolute_time) and slewed with the calendar, so rebase each call */
static int64_t
xg_fd_mono_minus_ktime(void)
{
	struct timeval bt;
	size_t len = sizeof(bt);
	clock_sec_t s;
	clock_usec_t us;
	uint64_t abs, abs_ns;

	if (sysctlbyname("kern.boottime", &bt, &len, NULL, 0) != 0)
		return (0);
	clock_get_calendar_absolute_and_microtime(&s, &us, &abs);
	absolutetime_to_nanoseconds(abs, &abs_ns);
	return (((int64_t)s - bt.tv_sec) * 1000000000LL + ((int64_t)us - bt.tv_usec) * 1000LL - (int64_t)abs_ns);
}

static void
xg_fd_rebase_ns(int64_t *v, int64_t off)
{
	if (*v <= 0 || *v == INT64_MAX)	/* poll, or wait forever */
		return;
	*v = (off < 0 && *v > INT64_MAX + off) ? INT64_MAX : *v - off;
}

/* the struct goes back to userspace and libdrm retries EINTR with it, so the caller restores the saved values */
struct xg_fd_wait_save {
	int64_t	*tmo, *dl;
	int64_t	tmo_v, dl_v;
};

static void
xg_fd_rebase_wait(unsigned long cmd, char *buf, xg_fd_wait_save *sv)
{
	size_t tmo, flg, dl, len = IOCPARM_LEN(cmd);
	uint32_t flags;
	int64_t tmo_v, dl_v = 0, off;
	bool need_tmo, need_dl = false;

	sv->tmo = sv->dl = NULL;

	if (IOCGROUP(cmd) != 'd')
		return;
	switch (cmd & 0xff) {
	case 0xc3: tmo = 8; flg = 20; dl = 32; break;	/* drm_syncobj_wait */
	case 0xca: tmo = 16; flg = 28; dl = 40; break;	/* drm_syncobj_timeline_wait */
	default: return;
	}
	if (len < flg + 4)
		return;
	tmo_v = *(int64_t *)(buf + tmo);
	need_tmo = (tmo_v > 0 && tmo_v != INT64_MAX);
	memcpy(&flags, buf + flg, sizeof(flags));
	if ((flags & (1u << 3)) && len >= dl + 8) {	/* DRM_SYNCOBJ_WAIT_FLAGS_WAIT_DEADLINE */
		dl_v = *(int64_t *)(buf + dl);
		need_dl = (dl_v > 0 && dl_v != INT64_MAX);
	}
	/* Non-blocking polls (<= 0) and infinite waits (INT64_MAX) never need sysctlbyname("kern.boottime") */
	if (!need_tmo && !need_dl)
		return;
	off = xg_fd_mono_minus_ktime();
	if (need_tmo) {
		sv->tmo = (int64_t *)(buf + tmo);
		sv->tmo_v = tmo_v;
		xg_fd_rebase_ns(sv->tmo, off);
	}
	if (need_dl) {
		sv->dl = (int64_t *)(buf + dl);
		sv->dl_v = dl_v;
		xg_fd_rebase_ns(sv->dl, off);
	}
}

static void
xg_fd_restore_wait(const xg_fd_wait_save *sv)
{
	if (sv->tmo != NULL)
		*sv->tmo = sv->tmo_v;
	if (sv->dl != NULL)
		*sv->dl = sv->dl_v;
}

static int
xg_fd_d_open(dev_t dev, int flags, int devtype, struct proc *p)
{
	int inst = xg_fd_inst_of(dev);

	if (inst < 0)
		return (ENXIO);
	xg_fd_td_guard tdg;
	return (xg_fd_errno(xg_fd_dev_open(inst, flags)));
}

static int
xg_fd_d_close(dev_t dev, int flags, int devtype, struct proc *p)
{
	int inst = xg_fd_inst_of(dev);

	if (inst < 0)
		return (0);
	xg_fd_td_guard tdg;
	/* before the instance can be reused */
	IOLockLock(xg_fd_sel_lock);
	xg_fd_sel_clear_locked(inst);
	IOLockUnlock(xg_fd_sel_lock);
	return (xg_fd_errno(xg_fd_dev_close(inst)));
}

static int
xg_fd_d_rw(dev_t dev, struct uio *uio, int ioflag, int write)
{
	int inst = xg_fd_inst_of(dev), error;
	unsigned long done = 0;
	long long off;
	user_size_t len;

	if (inst < 0)
		return (ENXIO);
	if (!uio_isuserspace(uio))
		return (EINVAL);
	/* LinuxKPI takes one iovec per call */
	len = uio_curriovlen(uio);
	if (len == 0)
		return (0);
	xg_fd_td_guard tdg;
	off = uio_offset(uio);
	error = xg_fd_dev_rw(inst, write, uio_curriovbase(uio), len, &off, (ioflag & IO_NDELAY) != 0, &done);
	if (done != 0)
		uio_update(uio, done);
	return (xg_fd_errno(error));
}

static int
xg_fd_d_read(dev_t dev, struct uio *uio, int ioflag)
{
	return (xg_fd_d_rw(dev, uio, ioflag, 0));
}

static int
xg_fd_d_write(dev_t dev, struct uio *uio, int ioflag)
{
	return (xg_fd_d_rw(dev, uio, ioflag, 1));
}

static int
xg_fd_d_ioctl(dev_t dev, u_long cmd, caddr_t data, int fflag, struct proc *p)
{
	int inst = xg_fd_inst_of(dev), error;
	xg_fd_wait_save sv;

	if (inst < 0)
		return (ENXIO);
	xg_fd_td_guard tdg;
	xg_fd_rebase_wait(cmd, data, &sv);
	error = xg_fd_ioctl_note(inst, cmd, xg_fd_ioctl_errno(xg_fd_dev_ioctl(inst, cmd, data, fflag)));
	xg_fd_restore_wait(&sv);
	return (error);
}

/* what d_ioctl would get, with the copies ioctl(2) makes around it; only the opener may use an instance */
extern "C" int
xg_fd_remote_ioctl(int minor, unsigned long cmd, unsigned long long uarg)
{
	int inst = xg_fd_inst_of(xg_fd_makedev(0, minor)), error;
	size_t len = IOCPARM_LEN(cmd);
	char small[256] __attribute__((aligned(16)));
	char *buf = small;
	void *fp, *tbl;

	xg_fd_td_guard tdg;
	if (inst < 0 || (fp = xg_fd_inst_acquire(inst, proc_selfpid(), &tbl)) == NULL)
		return (EBADF);
	if (len > IOCPARM_MAX) {
		xg_fd_file_release(fp, tbl);
		return (ENOTTY);
	}
	if (len > sizeof(small) && (buf = (char *)IOMalloc(len)) == NULL) {
		xg_fd_file_release(fp, tbl);
		return (ENOMEM);
	}
	error = 0;
	if ((cmd & IOC_IN) && len != 0)
		error = copyin((user_addr_t)uarg, buf, len);
	else {
		if (len != 0)
			bzero(buf, len);
		else if (cmd & IOC_VOID)
			*(user_addr_t *)buf = (user_addr_t)uarg;
		else
			*(user_addr_t *)buf = 0;
	}
	if (error == 0) {
		xg_fd_wait_save sv;

		xg_fd_rebase_wait(cmd, buf, &sv);
		error = xg_fd_ioctl_note(inst, cmd, xg_fd_ioctl_errno(xg_fd_file_ioctl(fp, tbl, cmd, buf, 0)));
		xg_fd_restore_wait(&sv);
	} else {
		xg_fd_file_release(fp, tbl);
	}
	if (error == 0 && (cmd & IOC_OUT) && len != 0)
		error = copyout(buf, (user_addr_t)uarg, len);
	if (buf != small)
		IOFree(buf, len);
	return (error);
}

extern "C" int
xg_fd_remote_open(int which, int *out_minor)
{
	const char *nm = (which == 128) ? "dri/renderD128" : (which == 0) ? "dri/card0" : NULL;
	int slot, inst, err;

	if (nm == NULL || out_minor == NULL)
		return (EINVAL);
	xg_fd_td_guard tdg;
	slot = xg_fd_slot_by_name(nm);
	if (slot < 0)
		return (ENXIO);
	inst = xg_fd_inst_alloc(slot);
	if (inst < 0)
		return (EMFILE);
	err = xg_fd_errno(xg_fd_dev_open(inst, FREAD | FWRITE));
	if (err != 0)
		return (err);
	*out_minor = XG_FD_INST_MINOR(inst, slot);
	return (0);
}

extern "C" int
xg_fd_remote_close(int minor, int force)
{
	int inst = xg_fd_inst_of(xg_fd_makedev(0, minor));

	if (inst < 0)
		return (EBADF);
	xg_fd_td_guard tdg;
	if (!force && xg_fd_inst_owner(inst) != proc_selfpid())
		return (EBADF);
	if (xg_fd_sel_lock != NULL) {
		IOLockLock(xg_fd_sel_lock);
		xg_fd_sel_clear_locked(inst);
		IOLockUnlock(xg_fd_sel_lock);
	}
	return (xg_fd_errno(xg_fd_dev_close(inst)));
}

static int
xg_fd_d_select(dev_t dev, int which, void *wql, struct proc *p)
{
	int inst = xg_fd_inst_of(dev);

	if (inst < 0)
		return (1);
	xg_fd_td_guard tdg;
	/* record first, then poll: a wakeup between the two is not lost */
	IOLockLock(xg_fd_sel_lock);
	selrecord(p, (struct selinfo *)xg_fd_sels[inst].si, wql);
	if (!xg_fd_sels[inst].recorded) {
		int pos = (int)xg_fd_sel_nactive;
		xg_fd_sels[inst].recorded = true;
		xg_fd_sels[inst].active_pos = pos;
		xg_fd_sel_active[pos] = inst;
		__atomic_store_n(&xg_fd_sel_nactive, (SInt32)(pos + 1), __ATOMIC_SEQ_CST);
	}
	IOLockUnlock(xg_fd_sel_lock);
	return (xg_fd_dev_poll(inst, which));
}

static struct cdevsw xg_fd_cdevsw = {
	xg_fd_d_open, xg_fd_d_close, xg_fd_d_read, xg_fd_d_write, xg_fd_d_ioctl, eno_stop, eno_reset, NULL,
	xg_fd_d_select, eno_mmap, eno_strat, eno_getc, eno_putc, 0
};

/*
 * devfs calls this with its own lock held: ALLOC reserves an instance for the open that follows. Never answer ALLOC
 * with -1: devfs_dntovn() then leaves DN_CREATE set on the node, and every later stat or open of it sleeps for ever,
 * in every process, until the restart (seen 2026-12-27; XNU bsd/miscfs/devfs/devfs_tree.c).
 */
static int
xg_fd_clone(dev_t dev, int action)
{
	int m = xg_fd_minor(dev), inst;

	if (action == DEVFS_CLONE_ALLOC) {
		if ((m & XG_FD_INST_FLAG) != 0)
			return (m | XG_FD_INST_MINOR(XG_FD_INST_NONE, 0));
		inst = xg_fd_inst_alloc(m);
		return (XG_FD_INST_MINOR(inst < 0 ? XG_FD_INST_NONE : inst, m));
	}
	if ((m & XG_FD_INST_FLAG) != 0)
		xg_fd_inst_free(XG_FD_MINOR_INST(m));
	return (0);
}

/* one cdevsw for every XeGfx node, registered on the first make_dev */
static bool
xg_fd_register(void)
{
	for (;;) {
		UInt32 s = xg_fd_state;

		if (s == XS_READY)
			return (true);
		if (s == XS_FAILED)
			return (false);
		if (s == XS_BUSY) {
			IOSleep(1);
			continue;
		}
		if (!OSCompareAndSwap(XS_NONE, XS_BUSY, &xg_fd_state))
			continue;
		xg_fd_sel_lock = IOLockAlloc();
		/* -24: search for a free major from 24 up, as Apple's sample drivers do */
		xg_fd_major = xg_fd_sel_lock != NULL ? cdevsw_add(-24, &xg_fd_cdevsw) : -1;
		if (xg_fd_major < 0) {
			IOLog("XeGfx: no free cdevsw major\n");
			if (xg_fd_sel_lock != NULL)
				IOLockFree(xg_fd_sel_lock);
			xg_fd_sel_lock = NULL;
			OSCompareAndSwap(XS_BUSY, XS_FAILED, &xg_fd_state);
			return (false);
		}
		OSCompareAndSwap(XS_BUSY, XS_READY, &xg_fd_state);
		return (true);
	}
}

extern "C" int
xg_fd_xnu_node_create(int slot, unsigned int uid, unsigned int gid, int mode, const char *name, void **handlep)
{
	void *h;

	if (!xg_fd_register())
		return (ENXIO);
	h = devfs_make_node_clone(xg_fd_makedev(xg_fd_major, slot), DEVFS_CHAR, uid, gid, mode & 07777, xg_fd_clone,
	    "%s", name);
	if (h == NULL)
		return (EEXIST);
	*handlep = h;
	return (0);
}

extern "C" void
xg_fd_xnu_node_remove(void *handle)
{
	devfs_remove(handle);
}

extern "C" unsigned int
xg_fd_xnu_udev(int slot)
{
	return (xg_fd_major < 0 ? 0xffffffffu : (unsigned int)xg_fd_makedev(xg_fd_major, slot));
}

extern "C" int
xg_fd_xnu_pid(void)
{
	return (proc_selfpid());
}

extern "C" int
xg_fd_xnu_issuser(void)
{
	return (kauth_cred_issuser(kauth_cred_get()));
}

extern "C" uint32_t
xg_fd_xnu_uid(void)
{
	return ((uint32_t)kauth_getuid());
}

extern "C" void
xg_fd_xnu_selwakeup_all(void)
{
	if (xg_fd_sel_lock == NULL)
		return;
	__atomic_thread_fence(__ATOMIC_SEQ_CST);
	if (__atomic_load_n(&xg_fd_sel_nactive, __ATOMIC_ACQUIRE) == 0)
		return;
	IOLockLock(xg_fd_sel_lock);
	int n = (int)xg_fd_sel_nactive;
	for (int i = 0; i < n; i++) {
		int inst = xg_fd_sel_active[i];
		if (xg_fd_sels[inst].recorded)
			selwakeup((struct selinfo *)xg_fd_sels[inst].si);
	}
	IOLockUnlock(xg_fd_sel_lock);
}

/* at unload, after every node is destroyed */
extern "C" void
xg_fd_xnu_fini(void)
{
	if (xg_fd_state != XS_READY)
		return;
	cdevsw_remove(xg_fd_major, &xg_fd_cdevsw);
	xg_fd_major = -1;
	xg_fd_sel_nactive = 0;
	IOLockFree(xg_fd_sel_lock);
	xg_fd_sel_lock = NULL;
	xg_fd_state = XS_NONE;
}
