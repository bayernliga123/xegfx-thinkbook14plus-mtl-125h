#include <os/lock.h>
#include <pthread.h>
#include <stdatomic.h>
#include <time.h>

/* Reuse the cap fixture's kernel symbols, replacing its single-threaded stubs. */
#define main cap_main
#define __mtx_lock_flags cap_lock
#define __mtx_unlock_flags cap_unlock
#define xg_vm_x_hold_user cap_hold
#define xg_vm_x_release cap_release
#include "test_xg_vm_cap.c"
#undef main
#undef __mtx_lock_flags
#undef __mtx_unlock_flags
#undef xg_vm_x_hold_user
#undef xg_vm_x_release

enum { BASE = 300000, DROP = 40000, FRAME = 4000, REPS = 9 };
static void *base[BASE], *drop[DROP], *frame[FRAME];
static unsigned long long pa[BASE + DROP + FRAME * REPS];
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static atomic_int ready;
static uint64_t worker_ns;

void __mtx_lock_flags(volatile uintptr_t *c, int o, const char *f, int l)
{
    (void)c; (void)o; (void)f; (void)l;
    os_unfair_lock_lock(&lock);
}

void __mtx_unlock_flags(volatile uintptr_t *c, int o, const char *f, int l)
{
    (void)c; (void)o; (void)f; (void)l;
    os_unfair_lock_unlock(&lock);
}

struct xg_vm_xmem *xg_vm_x_hold_user(unsigned long long u, unsigned n, int w, unsigned long long *out)
{
    static struct xg_vm_xmem token;
    (void)w;
    memcpy(out, pa + u / PAGE_SIZE, n * sizeof(*out));
    return &token;
}

void xg_vm_x_release(struct xg_vm_xmem *xm) { (void)xm; }

static void pin(int first, void **pages, int n)
{
    assert(vm_fault_quick_hold_pages(NULL, first * PAGE_SIZE, n * PAGE_SIZE,
        VM_PROT_READ, pages, n) == n);
}

extern void xg_vm_unpin_user_pages(void **, unsigned long);

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }

static void *release_worker(void *arg)
{
    (void)arg;
    ready = 1;
    while (ready != 2) {}
    uint64_t start = now();
    xg_vm_unpin_user_pages(drop, DROP);
    worker_ns = now() - start;
    return NULL;
}

static int compare(const void *a, const void *b)
{
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

int main(void)
{
    /* An odd multiplier permutes 22-bit page numbers across 16 GiB. */
    for (size_t i = 0; i < sizeof(pa) / sizeof(*pa); i++)
        pa[i] = (((i + 1) * 2654435761u) & 0x3fffff) * PAGE_SIZE;
    xg_vm_init();
    pin(0, base, BASE);
    puts("median ns/page (9 x 4000, 300000 resident)");
    puts("           solo    +drop   worker (40000)");
    const char *names[] = {"new", "held", "free"};
    for (int op = 0; op < 3; op++) {
        printf("%-7s", names[op]);
        for (int busy = 0; busy <= 1; busy++) {
            uint64_t times[REPS], workers[REPS];
            for (int i = 0; i < REPS; i++) {
                pthread_t thread;
                int first = BASE + DROP + i * FRAME;
                if (op == 2)
                    pin(first, frame, FRAME);
                if (busy) {
                    pin(BASE, drop, DROP);
                    ready = 0;
                    assert(pthread_create(&thread, NULL, release_worker, NULL) == 0);
                    while (!ready) {}
                    ready = 2;
                }
                uint64_t start = now();
                if (op == 2)
                    xg_vm_unpin_user_pages(frame, FRAME);
                else
                    pin(op == 0 ? first : i * FRAME, frame, FRAME);
                times[i] = now() - start;
                if (busy) {
                    assert(pthread_join(thread, NULL) == 0);
                    workers[i] = worker_ns;
                }
                if (op == 1)
                    assert(memcmp(frame, base + i * FRAME, sizeof(frame)) == 0);
                if (op != 2)
                    xg_vm_unpin_user_pages(frame, FRAME);
            }
            qsort(times, REPS, sizeof(uint64_t), compare);
            printf(" %7.1f", (double)times[REPS / 2] / FRAME);
            if (busy) {
                qsort(workers, REPS, sizeof(uint64_t), compare);
                printf(" %7.1f", (double)workers[REPS / 2] / DROP);
            }
        }
        puts("");
    }
    xg_vm_unpin_user_pages(base, BASE);
    unsigned long long live;
    xg_vm_get_userptr_diag(&live, NULL);
    assert(live == 0);
    return 0;
}
