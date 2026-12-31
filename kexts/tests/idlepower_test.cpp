// GT floor policy at light periodic use. Build against either tree:
//   c++ -I<dir with xeflip_autogt.h> [-DFIXED] idlepower_test.cpp && ./a.out
// Models nvXeGtOnFlip / nvXeGtOnExecbuf / nvXeGtIdleFire (600 ms) from xeflip_glue.inc. 20 s, floor share after 2 s.
#include <stdio.h>
#include "xeflip_autogt.h"
typedef unsigned long long u64;
static double run(double flipHz, double execHz, int ac, int readyUs, int *writes) {
    xf_autogt st = {}; xf_autogt_init(&st);
    const u64 MS = 1000000ull, idle = 600*MS;
    u64 kick = 0, nf = MS, ne = 3*MS, lastExec = 0; int mhz = 0, w = 0; u64 up = 0, tot = 0;
    for (u64 t = MS; t < 20000*MS; t += MS) {
        int want = mhz;
        if (execHz > 0 && t >= ne) { ne += (u64)(1e9/execHz); int lone = 0;
#ifdef FIXED
            lone = xf_autogt_lone(lastExec, t, ac);
#endif
            lastExec = t;
            if (!lone) { if (xf_autogt_effective_tier(&st) <= 0) want = xf_autogt_on_execbuf_ex(&st, t, ac, 0, 1950, 0, 0, 600, 1500); kick = t; } }
        if (flipHz > 0 && t >= nf) { nf += (u64)(1e9/flipHz);
            xf_autogt_record_ready_at(&st, readyUs, t, 11111); kick = t;
            want = xf_autogt_on_flip_ex(&st, t, 2560ull*1600, 2560ull * 1600, ac, 0, 1950, 0, 0, 600, 1500); }
        if (mhz && t - kick >= idle) { xf_autogt_on_idle(&st); want = 0; }
        if (want != mhz) { mhz = want; w++; }
        if (t > 2000*MS) { tot++; up += mhz > 0; }
    }
    *writes = w; return 100.0*up/tot;
}
int main() {
    struct { const char *n; double f, e; int us; } c[] = {{"clock, 1 flip/s",1,0,600},{"caret, 2 flips/s",2,0,600},
        {"2 execbufs/s, no flip",0,2,0},{"2 flips/s + 2 execbufs/s",2,2,600},{"1 flip/s + 4 execbufs/s",1,4,600},
        {"scroll, 90 flips/s heavy",90,90,3500}};
    double r[2][6];
    for (int ac = 0; ac < 2; ac++) for (int i = 0; i < 6; i++) { int w; r[ac][i] = run(c[i].f, c[i].e, ac, c[i].us, &w);
        printf("%-8s %-26s floor up %5.1f %% of the time, %d floor changes in 20 s\n", ac ? "AC" : "battery", c[i].n, r[ac][i], w); }
#ifdef FIXED
    for (int i = 0; i < 5; i++) if (r[0][i] > 0) { puts("FAIL"); return 1; }
    if (r[0][5] < 99 || r[1][5] < 99) { puts("FAIL heavy"); return 1; }
    puts("PASS");
#endif
}
