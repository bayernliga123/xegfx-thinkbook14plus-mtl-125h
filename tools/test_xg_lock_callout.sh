#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$HOME/src/xe-src"
mkdir -p "$ROOT/shim/fbsd" # links that harness/score.py makes too
ln -sfn "$SRC/freebsd/sys/amd64/include" "$ROOT/shim/fbsd/machine"
ln -sfn "$SRC/freebsd/sys/x86/include" "$ROOT/shim/fbsd/x86"
LKPI="$SRC/freebsd/sys/compat/linuxkpi"
T="${TMPDIR:-/tmp}/xg_lock_callout_test_$$"
mkdir -p "$T"
trap 'rm -rf "$T"' EXIT

FBSD_CFLAGS=(
  -O2 -Wall -Wno-sign-conversion -Wno-shorten-64-to-32 -Wno-macro-redefined -Wno-unused-function
  -fsanitize=address,undefined
  -std=gnu11 -D_KERNEL -DKLD_MODULE -D__FreeBSD__=15
  -U__APPLE__ -U__MACH__ -U__APPLE_CC__ -D__amd64__ -D__x86_64__ -D__XNU_LKPI__
  -ffreestanding -nostdinc -fno-builtin -fno-common
  -include "$LKPI/common/include/linux/compiler_types.h"
  -include "$LKPI/common/include/linux/kconfig.h"
  -include "$ROOT/shim/include/xg_bsdnames.h"
  -I "$ROOT/shim/include"
  -I "$ROOT/xkpi/include"
  -I "$SRC/drm-kmod/linuxkpi/bsd/include"
  -I "$LKPI/common/include"
  -I "$LKPI/dummy/include"
  -I "$ROOT/shim/gen"
  -I "$ROOT/shim/fbsd"
  -I "$SRC/freebsd/sys"
  -I "$SRC/freebsd/sys/contrib/ck/include"
)

# Tiny FreeBSD-header layout bridge so test_xg_lock_callout.c never hardcodes struct offsets
cat > "$T/fbsd_layout.c" <<'EOF'
#include <sys/param.h>
#include <sys/lock.h>
#include <sys/mutex.h>
#include <sys/rwlock.h>
#include <sys/condvar.h>
#include <sys/callout.h>
#include <sys/proc.h>
#include <linux/ww_mutex.h>
const size_t xg_test_sz_thread = sizeof(struct thread);
const size_t xg_test_sz_mtx = sizeof(struct mtx);
const size_t xg_test_sz_rw = sizeof(struct rwlock);
const size_t xg_test_sz_cv = sizeof(struct cv);
const size_t xg_test_sz_callout = sizeof(struct callout);
const size_t xg_test_sz_ww_mutex = sizeof(struct ww_mutex);
int *xg_test_td_critnest(void *td) { return (int *)&((struct thread *)td)->td_critnest; }
int *xg_test_td_pinned(void *td) { return (int *)&((struct thread *)td)->td_pinned; }
uintptr_t *xg_test_mtx_lockp(void *m) { return (uintptr_t *)&((struct mtx *)m)->mtx_lock; }
uintptr_t *xg_test_rw_lockp(void *rw) { return (uintptr_t *)&((struct rwlock *)rw)->rw_lock; }
static struct ww_class xg_test_ww_cls = { .mutex_name = "test_ww" };
void xg_test_ww_ctx_init(void *x) { ww_acquire_init((struct ww_acquire_ctx *)x, &xg_test_ww_cls); }
void xg_test_ww_init(void *ww) { ww_mutex_init((struct ww_mutex *)ww, &xg_test_ww_cls); }
void xg_test_ww_destroy(void *ww) { ww_mutex_destroy((struct ww_mutex *)ww); }
int xg_test_ww_lock(void *ww, void *ctx, int catch_sig) {
  return linux_ww_mutex_lock_sub((struct ww_mutex *)ww, (struct ww_acquire_ctx *)ctx, catch_sig);
}
int xg_test_ww_contended(void *ww) { return (((struct ww_mutex *)ww)->base.sx.sx_lock & SX_LOCK_EXCLUSIVE_WAITERS) != 0; }
void xg_test_ww_unlock(void *ww) { linux_ww_mutex_unlock_sub((struct ww_mutex *)ww); }
extern void linux_ww_init_test_hook(void);
void xg_test_linux_ww_init(void) { linux_ww_init_test_hook(); }
EOF

cat > "$T/linux_lock_wrap.c" <<'EOF'
/* The slow unlock releases with atomic_store_rel_ptr: let the test run another owner right after that store. */
#include <sys/param.h>
#include <machine/atomic.h>
extern void (*xg_test_after_release)(void);
static inline void xg_test_store_rel(volatile u_long *p, u_long v) {
  atomic_store_rel_long(p, v);
  if (xg_test_after_release) xg_test_after_release();
}
#undef atomic_store_rel_ptr
#define atomic_store_rel_ptr(p, v) xg_test_store_rel((volatile u_long *)(p), (u_long)(v))
#include "linux_lock.c"
void linux_ww_init_test_hook(void) { linux_ww_init(NULL); }
EOF

xcrun clang "${FBSD_CFLAGS[@]}" -c "$ROOT/shim/src/fbsd/xg_lock.c" -o "$T/xg_lock.o"
xcrun clang "${FBSD_CFLAGS[@]}" -c "$ROOT/shim/src/fbsd/xg_task.c" -o "$T/xg_task.o"
xcrun clang "${FBSD_CFLAGS[@]}" -Wno-everything -I "$ROOT/xkpi/src/lkpi" -c "$T/linux_lock_wrap.c" -o "$T/linux_lock.o"
xcrun clang "${FBSD_CFLAGS[@]}" -Wno-everything -c "$T/fbsd_layout.c" -o "$T/fbsd_layout.o"

OBJCOPY=${OBJCOPY:-/opt/local/libexec/llvm-20/bin/llvm-objcopy}
"$OBJCOPY" \
  --redefine-sym _panic=_xg_fbsd_panic \
  "$T/xg_lock.o" "$T/xg_lock_renamed.o"

"$OBJCOPY" \
  --redefine-sym _malloc=_xg_fbsd_malloc \
  --redefine-sym _free=_xg_fbsd_free \
  --redefine-sym _panic=_xg_fbsd_panic \
  "$T/xg_task.o" "$T/xg_task_renamed.o"

"$OBJCOPY" \
  --redefine-sym _panic=_xg_fbsd_panic \
  "$T/linux_lock.o" "$T/linux_lock_renamed.o"

xcrun clang -O2 -Wall -Wextra -fsanitize=address,undefined -pthread \
  "$ROOT/tools/test_xg_lock_callout.c" \
  "$T/fbsd_layout.o" "$T/xg_lock_renamed.o" "$T/xg_task_renamed.o" "$T/linux_lock_renamed.o" \
  -o "$T/test_xg_lock_callout"

"$T/test_xg_lock_callout"
