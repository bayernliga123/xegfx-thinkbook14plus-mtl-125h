// One shader store used by many processes at once, and no file lock left when nothing is written: macOS kills a suspended widget that holds one (0xdead10cc).
// clang -O1 -g -fsanitize=address,undefined -Iplugin tests/fscache_share.c plugin/nvmtl_fscache.c -framework CoreFoundation -o /tmp/fscache_share && /tmp/fscache_share
#include "nvmtl_fscache.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
extern char **environ;
enum { KIDS = 6, OWN = 250, SHARED = 40 };
static int fails;
#define CHECK(x, ...) do { if (!(x)) { fails++; printf("FAIL %d: ", __LINE__); printf(__VA_ARGS__); puts(""); } } while (0)

static void key_of(uint8_t k[32], int who, int i) { memset(k, 0, 32); memcpy(k, &who, 4); memcpy(k + 4, &i, 4); k[31] = 7; }
static size_t body(uint8_t *b, int who, int i) {   // the content follows from the key, so every process can check every record
    unsigned x = (unsigned)who * 7919u + (unsigned)i * 104729u + 1u; size_t n = 1 + x % 40000u;
    for (size_t j = 0; j < n; j++) { x = x * 1664525u + 1013904223u; b[j] = (uint8_t)(x >> 24); }
    return n;
}
static nvmtl_fsc_t *op(const char *dir) {
    nvmtl_fsc_config_t c; memset(&c, 0, sizeof c); memset(c.version_key, 3, 32); c.rw_dir = dir; c.flags = NVMTL_FSC_OPEN_NO_SYSTEM_RO;
    nvmtl_fsc_t *s = nvmtl_fsc_open(&c); assert(s); return s;
}
static int good(nvmtl_fsc_t *s, int who, int i) {
    static uint8_t want[40001]; uint8_t k[32]; key_of(k, who, i); nvmtl_fsc_slice_t sl;
    if (!nvmtl_fsc_get(s, NVMTL_FSC_REC_PSO_BINARY, k, &sl)) return 0;
    size_t n = body(want, who, i); int r = sl.size == n && !memcmp(sl.data, want, n); nvmtl_fsc_release(&sl); return r ? 1 : -1;
}
static void put(nvmtl_fsc_t *s, int who, int i) {
    static uint8_t b[40001]; uint8_t k[32]; key_of(k, who, i); nvmtl_fsc_put(s, NVMTL_FSC_REC_PSO_BINARY, k, b, body(b, who, i), 0);
}
static int kid(const char *dir, int who) {
    nvmtl_fsc_t *s = op(dir); int bad = 0;
    for (int i = 0; i < OWN; i++) {
        put(s, who, i); if (i < SHARED) put(s, 99, i);                     // the same keys from everybody
        if (good(s, who, i / 2) != 1) bad++;                                // old records stay readable while others make the file longer
        if (i % 50 == 49) nvmtl_fsc_flush(s);
        if (who == 1 && i == OWN / 2) { nvmtl_fsc_flush(s); kill(getpid(), SIGKILL); }   // one dies in the middle
    }
    nvmtl_fsc_flush(s); for (int i = 0; i < OWN; i++) if (good(s, who, i) != 1) bad++;
    if (who == 2) nvmtl_fsc_close(s);                                      // one closes, the others just exit, as apps do
    return bad ? 3 : 0;
}
static int unlocked(const char *path) {
    int fd = open(path, O_RDWR); if (fd < 0) return -1;
    int r = flock(fd, LOCK_EX | LOCK_NB) == 0; close(fd); return r;
}
int main(int c, char **v) {
    if (c == 3) return kid(v[1], atoi(v[2]));
    char dir[] = "/private/tmp/fscshare.XXXXXX", path[128], other[128]; assert(mkdtemp(dir));
    snprintf(path, sizeof path, "%s/functions.list", dir); snprintf(other, sizeof other, "%s/functions1.list", dir);
    nvmtl_fsc_t *first = op(dir); for (int i = 0; i < 20; i++) put(first, 50, i);
    nvmtl_fsc_flush(first);
    CHECK(unlocked(path) == 1, "the store holds its lock while nothing is written");
    pid_t p[KIDS];
    for (int k = 0; k < KIDS; k++) { char n[8]; snprintf(n, sizeof n, "%d", k); char *a[] = {v[0], dir, n, 0}; assert(!posix_spawn(&p[k], v[0], 0, 0, a, environ)); }
    for (int k = 0; k < KIDS; k++) { int st; waitpid(p[k], &st, 0); CHECK(k == 1 ? WIFSIGNALED(st) && WTERMSIG(st) == SIGKILL : WIFEXITED(st) && !WEXITSTATUS(st), "process %d ended with %x", k, st); }
    CHECK(access(other, F_OK) != 0, "a second pair of files was made");
    CHECK(unlocked(path) == 1, "a lock is left after the writers ended");
    for (int i = 0; i < 20; i++) CHECK(good(first, 50, i) == 1, "record %d of the first process is lost to it", i);
    put(first, 50, 20); nvmtl_fsc_flush(first);                          // its next write reads what the others added
    CHECK(good(first, 0, OWN - 1) == 1, "the first process does not see the records of the others");
    nvmtl_fsc_t *late = op(dir); int lost = 0, wrong = 0;
    for (int k = 0; k < KIDS; k++) for (int i = 0; i < (k == 1 ? OWN / 2 + 1 : OWN); i++) { int g = good(late, k, i); lost += g == 0; wrong += g < 0; }
    for (int i = 0; i < SHARED; i++) { int g = good(late, 99, i); lost += g == 0; wrong += g < 0; }
    for (int i = 0; i < 21; i++) { int g = good(late, 50, i); lost += g == 0; wrong += g < 0; }
    CHECK(!lost && !wrong, "a new process misses %d records and reads %d wrong", lost, wrong);
    nvmtl_fsc_close(late); CHECK(good(first, 5, OWN - 1) == 1, "closing in one process hurt another");
    nvmtl_fsc_close(first);
    const char *f[] = {"functions.list", "functions.data"}; for (int i = 0; i < 2; i++) { snprintf(path, sizeof path, "%s/%s", dir, f[i]); unlink(path); }
    for (int i = 1; i < 16; i++) for (int j = 0; j < 2; j++) { snprintf(path, sizeof path, "%s/functions%d.%s", dir, i, j ? "data" : "list"); unlink(path); }
    rmdir(dir); printf("%s\n", fails ? "FAILED" : "PASS"); return fails != 0;
}
