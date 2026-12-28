/* appended to drm_syncobj.c and the glue of test_xg_signal_pending by test_xg_upstream64.sh */
#include <linux/dma-resv.h>
static struct drm_syncobj *u_obj;
static struct dma_fence *u_late;
unsigned long u_max_alloc; int u_allocs, u_frees;

/* signal_pending() of the wait loop: the submit arrives in the same moment as the kill */
int
u_signal_pending(void)
{
	if (u_late == NULL)
		return (0);
	drm_syncobj_replace_fence(u_obj, u_late);
	return (1);
}

void *idr_find(struct idr *idr, int id) { return (id == 1 ? u_obj : NULL); }

/* returns the error; *out is what the caller got */
int
u_find_fence(void *s, unsigned long long flags, void *late, void **out)
{
	static struct drm_file file;
	static int once;
	struct dma_fence *f = NULL;
	int r;

	if (!once++)
		spin_lock_init(&file.syncobj_table_lock);
	u_obj = s;
	u_late = late;
	INIT_LIST_HEAD(&u_obj->ev_fd_list);
	lkpi_nsec2hz_rem = 1;
	lkpi_nsec2hz_div = 1000000;
	lkpi_nsec2hz_max = ~0ull;
	r = drm_syncobj_find_fence(&file, 1, 0, flags, &f);
	u_late = NULL;
	*out = f;
	return (r);
}
int u_refs(void *s) { return (kref_read(&((struct drm_syncobj *)s)->refcount)); }

int
u_array(void *s, unsigned n, int use_stack)
{
	static struct drm_file file;
	static int once;
	struct drm_syncobj *stk[DRM_SYNCOBJ_STACK_MAX], **got;
	static uint32_t handles[64];
	int r;

	if (!once++)
		spin_lock_init(&file.syncobj_table_lock);
	for (int i = 0; i < 64; i++)
		handles[i] = 1;
	u_obj = s;
	r = drm_syncobj_array_find_buf(&file, handles, n, stk, use_stack ? DRM_SYNCOBJ_STACK_MAX : 0, &got);
	if (r == 0)
		drm_syncobj_array_free_buf(got, stk, n);
	return (r);
}

void *
u_resv(void *a, void *b)
{
	struct dma_resv *r = t_calloc(sizeof(*r));

	dma_resv_init(r);
	dma_resv_lock(r, NULL);
	if (dma_resv_reserve_fences(r, 2) != 0)
		return (NULL);
	((struct dma_fence *)b)->context = 2;
	dma_resv_add_fence(r, a, DMA_RESV_USAGE_WRITE);
	dma_resv_add_fence(r, b, DMA_RESV_USAGE_WRITE);
	dma_resv_unlock(r);
	return (r);
}
long u_resv_wait(void *r, long t) { return (dma_resv_wait_timeout(r, DMA_RESV_USAGE_WRITE, false, t)); }
bool dma_fence_is_array(struct dma_fence *f) { return (false); }
bool dma_fence_is_chain(struct dma_fence *f) { return (false); }
void linux_call_rcu(unsigned t, struct rcu_head *h, rcu_callback_t f) { }
