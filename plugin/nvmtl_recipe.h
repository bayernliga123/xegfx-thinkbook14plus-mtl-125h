/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
/* The file pair recipes.list / recipes.data beside the shader store: how each pipeline this program needed was asked for (names,
 * constants, formats; no code). Unlike the store it is not bound to the build of the driver, so after an update NVMTLRecipe.m
 * can compile them again before the program asks. One lock (flock on the list) per write, never longer: macOS kills a suspended
 * process that holds a file lock. The data is written before its entry, so a process killed in between leaves unused bytes only. */
#ifndef NVMTL_RECIPE_H
#define NVMTL_RECIPE_H
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "nvmtl_fscache.h"

#define RCP_MAGIC      0x5052564Eu   /* 'NVRP' */
#define RCP_FORMAT     1u
#ifndef RCP_MAX
#define RCP_MAX        4096u
#define RCP_MAX_BYTES  (4u << 20)
#endif
#define RCP_ONE_MAX    (16u << 10)
#define RCP_TRIES      2u            /* a recipe that failed this often is left alone; one whose process crashed or was killed, at once */
#define RCP_CRASHES    2u            /* so many of those in one store, and nothing is compiled ahead with that driver any more */
#define RCP_CLAIM_S    300u          /* another process's claim counts this long */

typedef struct { uint32_t magic, format; uint8_t pair[16]; uint8_t zero[40]; } rcp_hdr;
typedef struct {
    uint8_t  key[32];                /* SHA-256 of the recipe */
    uint32_t off, len, crc;
    uint32_t store;                  /* the shader store that the fields below speak of; another store = to be done */
    uint32_t tries;                  /* 0 = in that store, else tries so far without a result */
    uint32_t pid, started;           /* who works on it since when (wall clock seconds); pid 0 = nobody */
    uint32_t zero;
} rcp_entry;
_Static_assert(sizeof(rcp_hdr) == 64 && sizeof(rcp_entry) == 64, "both 64 B on disk");
typedef struct { char dir[1024]; int lfd, dfd; uint8_t pair[16]; } rcp_file;   /* lfd < 0 = not open */

static bool rcp_path(const rcp_file *f, const char *name, char out[1100]) {
    return snprintf(out, 1100, "%s/%s", f->dir, name) < 1100;
}
static void rcp_close(rcp_file *f) {
    if (f->lfd >= 0) close(f->lfd);
    if (f->dfd >= 0) close(f->dfd);
    f->lfd = f->dfd = -1;
}
static bool rcp_all(int fd, const void *b, size_t n, off_t at) {
    for (size_t k = 0; k < n; ) {
        ssize_t r = pwrite(fd, (const uint8_t *)b + k, n - k, at + (off_t)k);
        if (r < 0 && errno == EINTR) continue;
        if (r <= 0) return false;
        k += (size_t)r;
    }
    return true;
}
static bool rcp_lock(int fd) {
    const uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 200000000u;   /* the holder may be stopped: do not block */
    while (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        if (errno != EINTR && errno != EWOULDBLOCK) return false;
        if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= end) return false;
        usleep(250);
    }
    return true;
}
/* Both headers are ours and of the same pair. */
static bool rcp_valid(rcp_file *f) {
    rcp_hdr l, d;
    if (pread(f->lfd, &l, sizeof l, 0) != sizeof l || pread(f->dfd, &d, sizeof d, 0) != sizeof d || memcmp(&l, &d, sizeof l) != 0 ||
        l.magic != RCP_MAGIC || l.format != RCP_FORMAT) return false;
    memcpy(f->pair, l.pair, 16);
    return true;
}
/* Puts a new pair with these entries (their data still in the old file) in the place of the old one. The caller holds the lock. */
static bool rcp_replace(rcp_file *f, const rcp_entry *e, uint32_t n) {
    char lp[1100], dp[1100], lt[1100], dt[1100];
    if (!rcp_path(f, "recipes.list", lp) || !rcp_path(f, "recipes.data", dp) || !rcp_path(f, "recipes.list.tmp", lt) || !rcp_path(f, "recipes.data.tmp", dt)) return false;
    (void)unlink(lt); (void)unlink(dt);
    int l = open(lt, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644), d = open(dt, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0644);
    rcp_hdr h = { RCP_MAGIC, RCP_FORMAT, {0}, {0} };
    arc4random_buf(h.pair, sizeof h.pair);
    bool ok = l >= 0 && d >= 0 && flock(l, LOCK_EX | LOCK_NB) == 0 && rcp_all(d, &h, sizeof h, 0) && rcp_all(l, &h, sizeof h, 0);
    uint8_t *b = ok && n ? malloc(RCP_ONE_MAX) : NULL;
    uint32_t at = sizeof h, k = 0;
    if (n && !b) ok = false;
    for (uint32_t i = 0; ok && i < n; i++) {
        if (e[i].len > RCP_ONE_MAX || pread(f->dfd, b, e[i].len, e[i].off) != (ssize_t)e[i].len || nvmtl_fsc_crc32c(0, b, e[i].len) != e[i].crc) continue;
        rcp_entry x = e[i]; x.off = at;
        ok = rcp_all(d, b, x.len, at) && rcp_all(l, &x, sizeof x, (off_t)(sizeof h + (size_t)k * sizeof x));
        at += x.len; k++;
    }
    free(b);
    ok = ok && rename(dt, dp) == 0 && rename(lt, lp) == 0;   /* killed between the two: the pair numbers differ, the next one starts anew */
    if (!ok) { if (l >= 0) close(l); if (d >= 0) close(d); (void)unlink(lt); (void)unlink(dt); return false; }
    rcp_close(f);                                            /* lets go of the lock on the old list; the new one is ours already */
    f->lfd = l; f->dfd = d; memcpy(f->pair, h.pair, 16);
    return true;
}
/* Opens or reopens the pair and takes the lock; `make` creates it. False = nothing is locked or open. */
static bool rcp_begin(rcp_file *f, bool make) {
    char lp[1100], dp[1100];
    if (!rcp_path(f, "recipes.list", lp) || !rcp_path(f, "recipes.data", dp)) return false;
    for (int go = 0; go < 4; go++) {
        if (f->lfd < 0) {
            f->lfd = open(lp, O_RDWR | (make ? O_CREAT : 0) | O_NOFOLLOW | O_CLOEXEC, 0644);
            if (f->lfd < 0) return false;
        }
        if (!rcp_lock(f->lfd)) { rcp_close(f); return false; }
        struct stat a, b;
        if (fstat(f->lfd, &a) == 0 && stat(lp, &b) == 0 && a.st_ino == b.st_ino && a.st_dev == b.st_dev) {
            /* the data file only under the lock: a new pair may just have been put in place */
            if (f->dfd < 0) f->dfd = open(dp, O_RDWR | (make ? O_CREAT : 0) | O_NOFOLLOW | O_CLOEXEC, 0644);
            if (f->dfd >= 0 && (rcp_valid(f) || (make && rcp_replace(f, NULL, 0)))) return true;
            rcp_close(f);
            return false;
        }
        rcp_close(f);                                        /* replaced meanwhile */
    }
    return false;
}
static void rcp_end(rcp_file *f) { if (f->lfd >= 0) (void)flock(f->lfd, LOCK_UN); }

/* All entries; the caller frees. The file is only appended to or replaced as a whole, so a copy of the list stays right. */
static rcp_entry *rcp_list(const rcp_file *f, uint32_t *n) {
    struct stat st;
    *n = 0;
    if (f->lfd < 0 || fstat(f->lfd, &st) != 0 || st.st_size < (off_t)(sizeof(rcp_hdr) + sizeof(rcp_entry))) return NULL;
    uint32_t want = (uint32_t)((st.st_size - (off_t)sizeof(rcp_hdr)) / (off_t)sizeof(rcp_entry));
    if (want > RCP_MAX) want = RCP_MAX;
    rcp_entry *e = malloc((size_t)want * sizeof *e);
    if (!e) return NULL;
    ssize_t r = pread(f->lfd, e, (size_t)want * sizeof *e, sizeof(rcp_hdr));
    if (r < (ssize_t)sizeof *e) { free(e); return NULL; }
    *n = (uint32_t)((size_t)r / sizeof *e);
    return e;
}
/* The recipe's bytes, or NULL when they are not what the entry says. */
static void *rcp_read(const rcp_file *f, const rcp_entry *e) {
    if (!e->len || e->len > RCP_ONE_MAX || e->off < sizeof(rcp_hdr)) return NULL;
    void *b = malloc(e->len);
    if (b && (pread(f->dfd, b, e->len, e->off) != (ssize_t)e->len || nvmtl_fsc_crc32c(0, b, e->len) != e->crc)) { free(b); b = NULL; }
    return b;
}
static off_t rcp_at(uint32_t i) { return (off_t)(sizeof(rcp_hdr) + (size_t)i * sizeof(rcp_entry)); }

/* The program compiled this pipeline itself: it is in `store` now. False = the disk did not take it. */
static bool rcp_add(rcp_file *f, const void *data, uint32_t len, uint32_t store) {
    if (!len || len > RCP_ONE_MAX || !rcp_begin(f, true)) return false;
    rcp_entry x = {0};
    CC_SHA256(data, len, x.key);
    x.len = len; x.crc = nvmtl_fsc_crc32c(0, data, len); x.store = store;
    uint32_t n = 0, i = 0;
    rcp_entry *e = rcp_list(f, &n);
    while (i < n && memcmp(e[i].key, x.key, 32) != 0) i++;
    struct stat st;
    bool ok = fstat(f->dfd, &st) == 0;
    if (ok && i < n && e[i].len == len && (uint64_t)e[i].off + len <= (uint64_t)st.st_size) {
        x.off = e[i].off;
        ok = !memcmp(&x, &e[i], sizeof x) || rcp_all(f->lfd, &x, sizeof x, rcp_at(i));
    } else if (ok) {
        if (n >= RCP_MAX || (uint64_t)st.st_size + len > RCP_MAX_BYTES) {
            /* full: first those that never worked go, then the oldest, down to three quarters of both limits */
            uint32_t from = n, keep = 0; uint64_t bytes = 0;
            while (from > 0) {
                const rcp_entry *q = &e[from - 1];
                if (q->tries < RCP_TRIES) {
                    if (keep >= RCP_MAX / 4 * 3 || bytes + q->len > RCP_MAX_BYTES / 4 * 3) break;
                    keep++; bytes += q->len;
                }
                from--;
            }
            uint32_t k = 0;
            for (uint32_t j = from; j < n; j++) if (e[j].tries < RCP_TRIES) e[k++] = e[j];
            ok = rcp_replace(f, e, k) && fstat(f->dfd, &st) == 0;
        }
        if (ok && fstat(f->dfd, &st) == 0) {
            struct stat ls;
            x.off = (uint32_t)st.st_size;
            ok = fstat(f->lfd, &ls) == 0 && rcp_all(f->dfd, data, len, st.st_size);
            const uint32_t slot = (uint32_t)((ls.st_size - (off_t)sizeof(rcp_hdr)) / (off_t)sizeof(rcp_entry));   /* half an entry at the end is written over */
            if (ok && !rcp_all(f->lfd, &x, sizeof x, rcp_at(slot))) { (void)ftruncate(f->lfd, rcp_at(slot)); ok = false; }
            if (!ok) (void)ftruncate(f->dfd, st.st_size);
        }
    }
    free(e);
    rcp_end(f);
    return ok;
}
static bool rcp_alive(uint32_t pid) { return pid && (kill((pid_t)pid, 0) == 0 || errno == EPERM); }

/* Entry i of a list read before; false when the file is another one now or the entry is not the same any more. */
static bool rcp_same(rcp_file *f, uint32_t i, const rcp_entry *was, rcp_entry *now) {
    return pread(f->lfd, now, sizeof *now, rcp_at(i)) == sizeof *now && !memcmp(now->key, was->key, 32) && now->off == was->off;
}
/* Before the compile: notes the try, so that a crash counts. False = somebody else works on it, it is done, or it has had its tries. */
static bool rcp_claim(rcp_file *f, uint32_t i, const rcp_entry *was, uint32_t store) {
    rcp_entry e;
    bool ok = false;
    if (!rcp_begin(f, false)) return false;
    if (rcp_same(f, i, was, &e)) {
        const uint32_t now = (uint32_t)time(NULL);
        if (e.store != store) e.tries = 0;
        else if (!e.tries) goto out;
        if (e.tries >= RCP_TRIES) goto out;
        if (e.tries && e.pid) goto out;                      /* in work, or it took its process down */
        e.store = store; e.tries++; e.pid = (uint32_t)getpid(); e.started = now;
        ok = rcp_all(f->lfd, &e, sizeof e, rcp_at(i));
    }
out:
    rcp_end(f);
    return ok;
}
/* After it. how: 1 = it is in the store, 0 = it failed, -1 = stopped, the try does not count */
static void rcp_done(rcp_file *f, uint32_t i, const rcp_entry *was, int how) {
    rcp_entry e;
    if (!rcp_begin(f, false)) return;
    if (rcp_same(f, i, was, &e) && e.pid == (uint32_t)getpid()) {
        e.pid = 0;
        if (how > 0) e.tries = 0;
        else if (how < 0) { e.tries -= e.tries > 0; if (!e.tries) e.store = 0; }
        (void)rcp_all(f->lfd, &e, sizeof e, rcp_at(i));
    }
    rcp_end(f);
}
/* Tries for this store whose process is gone without a word: it crashed or was killed in the middle. */
static uint32_t rcp_unfinished(const rcp_entry *e, uint32_t n, uint32_t store) {
    const uint32_t now = (uint32_t)time(NULL);
    uint32_t k = 0;
    for (uint32_t i = 0; i < n; i++) k += e[i].store == store && e[i].tries && e[i].pid && (now - e[i].started >= RCP_CLAIM_S || !rcp_alive(e[i].pid));
    return k;
}
#endif
