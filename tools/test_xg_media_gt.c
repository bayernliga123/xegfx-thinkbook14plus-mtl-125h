// SPDX-License-Identifier: MIT
#include <assert.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

static char xg_env[128];
static const char *xg_env_default = "";
static int boot_arg;
#define PE_parse_boot_argn(key, p, size) (boot_arg && (*(p) = boot_arg))
#include "media_env.inc"

enum { GT_PRIMARY, GT_MEDIA, GT_TILE };
struct intel_engine_cs {
	struct intel_engine_cs *next;
	struct intel_gt *gt;
};
struct llist_head { struct intel_engine_cs *first; };
struct drm_i915_private {
	struct intel_gt *gt[2], *media_gt;
	struct llist_head uabi_engines_llist;
};
struct intel_gt {
	struct drm_i915_private *i915;
	int type, ggtt_link;
	struct { unsigned int id; } info;
	struct { struct { void *wq; } gsc; } uc;
	struct { void *group; } perf;
};

#define llist_node intel_engine_cs
#define uabi_llist next
#define llist_del_all(h) __atomic_exchange_n(&(h)->first, NULL, __ATOMIC_RELAXED)
#define llist_for_each_entry_safe(e, n, head, field) \
	for (e = head; e && ((n = e->field), 1); e = n)
#define llist_add(p, h) (*(p) = (h)->first, (h)->first = (struct intel_engine_cs *)(p))
#define WRITE_ONCE(p, v) ((p) = (v))
#define list_del_rcu(p) (*(p) = 0)
static bool media_stuck;
#define intel_synchronize_irq(i) assert(!(i)->media_gt && !(i)->gt[1])
#define gt_err(...) ((void)0)
#define flush_work(...) ((void)0)
#define intel_gt_fini_requests(...) ((void)0)
#define intel_gt_fini_buffer_pool(...) ((void)0)
#define intel_gt_fini_hwconfig(...) ((void)0)
#define intel_wa_list_free(...) ((void)0)
#define intel_uncore_forcewake_flush(...) ((void)0)
#define destroy_workqueue(...) ((void)0)
static int firmwares, groups;
#define intel_uc_cleanup_firmwares(uc) (firmwares++)
#define kfree(p) (groups += (p) != NULL)
#define drmm_add_action_or_reset(...) ((void)0)
#define BUILD_BUG_ON(...) ((void)0)
#define READ_ONCE(p) (p)
#define I915_NUM_ENGINES 4
static struct intel_gt *xg_init_gt;
struct i915_request { int id; };
static struct i915_request **init_requests;
static int dumps, engines, locked;
#define mutex_lock(p) assert(!locked++)
#define mutex_unlock(p) assert(!--locked)
#define dump_default_gt(gt, err) (dumps++)
#define dump_default_request(rq) (engines++)
static int result;
#define __intel_gt_init(gt) result
#include "media_gt.inc"

int main(void)
{
	struct drm_i915_private dev = {0};
	struct intel_gt root = { .i915 = &dev, .type = GT_PRIMARY };
	struct intel_gt media = { .i915 = &dev, .type = GT_MEDIA, .info.id = 1, .ggtt_link = 1 };
	struct intel_engine_cs rcs = { NULL, &root }, vcs = { &rcs, &media };
	struct intel_engine_cs bcs = { &vcs, &root }, vecs = { &bcs, &media };
	struct i915_request rq = {0};
	struct i915_request *requests[I915_NUM_ENGINES] = { &rq, NULL, &rq };

	xg_init_gt = &media;
	init_requests = requests;
	xg_gt_finish_defaults(&root, -5);
	assert(!dumps && init_requests);
	xg_gt_finish_defaults(&media, -5);
	xg_gt_finish_defaults(&media, -5);
	assert(dumps == 1 && engines == 2 && !init_requests);
	init_requests = requests;
	xg_gt_finish_defaults(&media, 0);
	assert(!init_requests && dumps == 1 && !locked);

	assert(!xegfx_no_media());
	strcpy(xg_env, "other=1 compat.linuxkpi.i915_xegfx_no_media=1");
	assert(xegfx_no_media());
	boot_arg = 1;
	xg_env[0] = 0;
	assert(xegfx_no_media());
	strcpy(xg_env, "compat.linuxkpi.i915_xegfx_no_media=0");
	assert(!xegfx_no_media());

	/* a write to debug.xegfx_env replaces the text: the kext's own settings hold for every name it leaves out */
	int guc = -1;
	xg_env_default = "compat.linuxkpi.i915_disable_display=1 compat.linuxkpi.i915_enable_guc=3";
	strcpy(xg_env, "compat.linuxkpi.i915_xegfx_no_media=1");
	boot_arg = 9;
	assert(getenv_int("compat.linuxkpi.i915_enable_guc", &guc) && guc == 3);
	strcpy(xg_env, "compat.linuxkpi.i915_enable_guc=1");
	assert(getenv_int("compat.linuxkpi.i915_enable_guc", &guc) && guc == 1);
	assert(getenv_int("compat.linuxkpi.i915_disable_display", &guc) && guc == 1);
	assert(getenv_int("compat.linuxkpi.i915_enable_gu", &guc) && guc == 9);
	boot_arg = 0;
	assert(!getenv_int("compat.linuxkpi.i915_enable_gu", &guc));
	xg_env[0] = 0;
	xg_env_default = "";

	dev.gt[0] = &root;
	dev.media_gt = dev.gt[1] = &media;
	dev.uabi_engines_llist.first = &vecs;
	assert(!intel_gt_init(&media));
	result = -5;
	assert(intel_gt_init(&root) == -5);
	media.type = GT_TILE;
	assert(intel_gt_init(&media) == -5);
	assert(dev.media_gt == &media && dev.gt[1] == &media && media.ggtt_link);
	assert(dev.uabi_engines_llist.first == &vecs);
	media.type = GT_MEDIA;
	media.perf.group = &media;
	assert(!firmwares && !groups);
	assert(!intel_gt_init(&media));
	assert(dev.gt[0] == &root && !dev.gt[1] && !dev.media_gt && !media.ggtt_link);
	assert(firmwares == 1 && groups == 1 && !media.perf.group);
	assert(dev.uabi_engines_llist.first == &rcs && rcs.next == &bcs && !bcs.next);
	return 0;
}
