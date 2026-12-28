// A store that is a little more than half full keeps its records when the next program opens it, and a really full one starts again.
// clang -O1 -g -fsanitize=address,undefined -Iplugin tests/fscache_halffull.c plugin/nvmtl_fscache.c -framework CoreFoundation -o /tmp/fscache_halffull && /tmp/fscache_halffull
#include "nvmtl_fscache.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
enum { MB = 1024 * 1024, REC = 10000 };
static nvmtl_fsc_t *op(const char *dir) {
    nvmtl_fsc_config_t c; memset(&c, 0, sizeof c); memset(c.version_key, 3, 32); c.rw_dir = dir; c.flags = NVMTL_FSC_OPEN_NO_SYSTEM_RO; c.max_rw_bytes = 8 * MB;
    nvmtl_fsc_t *s = nvmtl_fsc_open(&c); assert(s); return s;
}
int main(void) {
    static uint8_t b[REC]; int fails = 0;
    for (int percent = 40; percent <= 100; percent += 10) {
        char dir[] = "/private/tmp/fschalf.XXXXXX", p[128]; assert(mkdtemp(dir));
        const int n = (int)(8LL * MB * percent / 100 / (REC + 64 + 48)); uint8_t k[32] = {0};
        nvmtl_fsc_t *s = op(dir); for (int i = 0; i < n; i++) { memcpy(k, &i, 4); nvmtl_fsc_put(s, NVMTL_FSC_REC_PSO_BINARY, k, b, REC, 0); }
        nvmtl_fsc_flush(s); nvmtl_fsc_close(s);
        snprintf(p, sizeof p, "%s/functions.data", dir); struct stat st; assert(!stat(p, &st));
        s = op(dir); int have = 0; for (int i = 0; i < n; i++) { memcpy(k, &i, 4); have += nvmtl_fsc_contains(s, NVMTL_FSC_REC_PSO_BINARY, k); }
        nvmtl_fsc_close(s); const int want = percent < 95 ? n : 0, bad = have != want; fails += bad;
        printf("%s %3d %% used, file %.1f of 8 MB: %d of %d records left (want %d)\n", bad ? "FAIL" : "ok  ", percent, st.st_size / (double)MB, have, n, want);
        unlink(p); snprintf(p, sizeof p, "%s/functions.list", dir); unlink(p); rmdir(dir);
    }
    printf("%s\n", fails ? "FAILED" : "PASS"); return fails != 0;
}
