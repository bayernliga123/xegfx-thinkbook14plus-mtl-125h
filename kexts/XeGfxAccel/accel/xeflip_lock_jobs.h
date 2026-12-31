/*
 * xeflip_lock_jobs.h: the GPU jobs that IOSurfaceLock() has to wait for.
 *
 * On Apple's drivers a CPU lock of a surface waits for the GPU: a lock for reading waits for the jobs that write the
 * surface, a lock for writing for all jobs that use it. Only jobs that were handed to the GPU before the lock count. Work
 * that is only committed, or that waits for an event nobody has signalled, does not (measured on an Intel Mac and on an M1).
 *
 * So the user-space driver announces each job right before it hands it to the GPU, with the surfaces the job uses, and
 * ends it when the GPU is done. This is the list of these jobs. The caller holds the lock of the list.
 *
 * No job may hold the CPU for ever:
 *  - A lock waits XF_JOBS_LIMIT_NS at most. Then the job is overdue: it leaves the list, and no later lock waits for it.
 *  - The same goes for a job older than XF_JOBS_DEAD_NS that nobody waited for.
 *  - The end of a program and the sleep of the machine take their jobs away.
 * An overdue job that ends after all was only slow, and is forgotten. A program with XF_JOBS_MAX_OVERDUE of them at the
 * same time loses its ends, or it is stopped: its jobs leave the list, and it gets no new one in before one of them ends
 * or it closes its client. XF_JOBS_GIVE_UP of them mean that several programs lose ends, so the driver has a fault. The
 * caller then stops waiting altogether.
 */
#ifndef XEFLIP_LOCK_JOBS_H
#define XEFLIP_LOCK_JOBS_H

#include <stddef.h>
#include <stdint.h>

#define XF_JOBS_SLOTS   1024u   /* surfaces of all running jobs */
#define XF_JOBS_BUCKETS 256u

/* i915 sends every engine a heartbeat each DRM_I915_HEARTBEAT_INTERVAL (2.5 s). It raises the priority of an unanswered one
 * three times and then resets the engine. After one interval a healthy GPU has given a sign of life. After five even a
 * job that hung has ended. */
#define XF_JOBS_LIMIT_NS 2500000000ull
#define XF_JOBS_DEAD_NS  (5ull * XF_JOBS_LIMIT_NS)
#define XF_JOBS_MAX_OVERDUE 3u
#define XF_JOBS_GIVE_UP (3u * XF_JOBS_MAX_OVERDUE)

enum { XF_JOB_LISTED, XF_JOB_LEFT, XF_JOB_OVERDUE };

/* one surface of one job */
struct XfJobUse {
    uint64_t owner;     /* the client that announced the job, 0 = free slot */
    uint64_t number;    /* of the job, in the order of announcement */
    uint64_t ns;        /* time of announcement */
    uint32_t sid;
    uint16_t life;      /* of this slot: the handle of an earlier job ends nothing */
    uint16_t next;      /* in its bucket, or in the list of free slots */
    uint16_t first;     /* the slot that stands for the job */
    uint16_t more;      /* next surface of the same job */
    uint8_t  writes;
    uint8_t  state;     /* XF_JOB_... */
    uint8_t  passed;    /* of the first slot: WindowServer has gone on without the end of this job */
};

struct XfJobs {
    struct XfJobUse use[XF_JOBS_SLOTS + 1u];    /* [0] stands for "none" */
    uint16_t bucket[XF_JOBS_BUCKETS];
    uint16_t freeSlot, top, look;               /* top: highest slot used so far, look: last one checked for age */
    uint32_t used, overdue, waiters;
    uint64_t number;
};

static inline uint16_t *xfJobsBucket(struct XfJobs *t, uint32_t sid)
{
    return &t->bucket[(sid * 2654435761u) >> 24];
}

static inline void xfJobsLeave(struct XfJobs *t, uint32_t i)
{
    struct XfJobUse *u = &t->use[i];
    uint16_t *p = xfJobsBucket(t, u->sid);
    if (u->state != XF_JOB_LISTED) return;
    while (*p != i) p = &t->use[*p].next;
    *p = u->next;
    u->state = XF_JOB_LEFT;
}

static inline void xfJobsFree(struct XfJobs *t, uint32_t i)
{
    struct XfJobUse *u = &t->use[i];
    xfJobsLeave(t, i);
    if (u->state == XF_JOB_OVERDUE) t->overdue--;
    u->owner = 0u;
    u->life++;
    u->next = t->freeSlot;
    t->freeSlot = (uint16_t)i;
    t->used--;
}

/* The slot behind a handle, 0 when it is not a running job of this client. */
static inline uint32_t xfJobsFind(const struct XfJobs *t, uint64_t owner, uint32_t handle)
{
    const uint32_t i = handle & 0xffffu;
    return owner && i && i <= t->top && t->use[i].owner == owner && t->use[i].life == handle >> 16 &&
           t->use[i].first == i ? i : 0u;
}

/* How many overdue jobs this client has. */
static inline uint32_t xfJobsLostBy(const struct XfJobs *t, uint64_t owner)
{
    uint32_t i, n = 0u;
    for (i = 1u; i <= t->top; i++) n += t->use[i].owner == owner && t->use[i].state == XF_JOB_OVERDUE;
    return n;
}

/* Announces a job, or adds surfaces to the job `into`. The first `writes` surfaces are written, the others only read.
 * Returns the handle of the job, 0 when there is no room for all of them or nobody waits for this client any more. */
static inline uint32_t xfJobsStart(struct XfJobs *t, uint64_t owner, uint32_t into, uint64_t ns,
                                   const uint32_t *sids, uint32_t count, uint32_t writes)
{
    uint32_t k, first = into ? xfJobsFind(t, owner, into) : 0u;
    if (!owner || !count || count > XF_JOBS_SLOTS - t->used || (into && (!first || t->use[first].state == XF_JOB_OVERDUE)) ||
        (t->overdue >= XF_JOBS_MAX_OVERDUE && xfJobsLostBy(t, owner) >= XF_JOBS_MAX_OVERDUE)) return 0u;
    if (!first) t->number++;
    for (k = 0u; k < count; k++) {
        const uint32_t i = t->freeSlot ? t->freeSlot : ++t->top;
        struct XfJobUse *u = &t->use[i];
        uint16_t *b = xfJobsBucket(t, sids[k]);
        if (t->freeSlot) t->freeSlot = u->next;
        u->owner = owner;
        u->ns = ns;
        u->sid = sids[k];
        u->writes = k < writes;
        u->state = XF_JOB_LISTED;
        u->passed = 0u;
        u->next = *b;
        *b = (uint16_t)i;
        u->more = 0u;
        if (!first) first = i;
        else { u->more = t->use[first].more; t->use[first].more = (uint16_t)i; }
        u->first = (uint16_t)first;
        u->number = first == i ? t->number : t->use[first].number;
    }
    t->used += count;
    return (uint32_t)t->use[first].life << 16 | first;
}

/* Ends a job. Returns the number of its surfaces, 0 for a handle that is not (or no longer) known. */
static inline uint32_t xfJobsEnd(struct XfJobs *t, uint64_t owner, uint32_t handle)
{
    uint32_t n = 0u, more, i = xfJobsFind(t, owner, handle);
    for (; i; i = more, n++) {
        more = t->use[i].more;
        xfJobsFree(t, i);
    }
    return n;
}

/* Takes away all jobs of a client, or everybody's when owner is 0. */
static inline uint32_t xfJobsDrop(struct XfJobs *t, uint64_t owner)
{
    uint32_t i, n = 0u;
    for (i = 1u; i <= t->top; i++)
        if (t->use[i].owner && (!owner || t->use[i].owner == owner)) { xfJobsFree(t, i); n++; }
    return n;
}

/* The oldest job up to `number` that a lock of this surface has to wait for, 0 = none. server: WindowServer locks it. */
static inline uint32_t xfJobsBlocking(struct XfJobs *t, uint32_t sid, uint64_t number, int writing, int server)
{
    uint32_t i, found = 0u;
    for (i = *xfJobsBucket(t, sid); i; i = t->use[i].next)
        if (t->use[i].sid == sid && t->use[i].number <= number && (writing || t->use[i].writes) && !(server && t->use[t->use[i].first].passed) &&
            (!found || t->use[i].number < t->use[found].number)) found = i;
    return found;
}

/* The job of slot i should have ended long ago. Returns how many such jobs its client has now. */
static inline uint32_t xfJobsOverdue(struct XfJobs *t, uint32_t i)
{
    const uint32_t first = t->use[i].first;
    const uint64_t owner = t->use[i].owner;
    uint32_t lost;
    for (i = first; i; i = t->use[i].more) xfJobsLeave(t, i);
    t->use[first].state = XF_JOB_OVERDUE;
    t->overdue++;
    lost = xfJobsLostBy(t, owner);
    for (i = 1u; lost >= XF_JOBS_MAX_OVERDUE && i <= t->top; i++)
        if (t->use[i].owner == owner && t->use[t->use[i].first].state != XF_JOB_OVERDUE) xfJobsFree(t, i);
    return lost;
}

/* Looks at one slot per call, so that a job nobody waits for is found without a search. */
static inline uint32_t xfJobsForgotten(struct XfJobs *t, uint64_t ns)
{
    const struct XfJobUse *u;
    if (!t->top) return 0u;
    t->look = (uint16_t)(t->look % t->top + 1u);
    u = &t->use[t->look];
    return u->owner && t->use[u->first].state != XF_JOB_OVERDUE && ns > u->ns + XF_JOBS_DEAD_NS ? t->look : 0u;
}

#endif /* XEFLIP_LOCK_JOBS_H */
