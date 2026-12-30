#include <cassert>
#include <cstdio>
#include "../XeGfxAccel/accel/nv_iop_pixel.h"

// Independent nearest-integer reference, including alpha noise.
static unsigned ref(unsigned v) {
    return static_cast<unsigned>(v * (1023.0 / 255.0) + 0.5);
}
int main() {
    for (unsigned a = 0; a < 256; ++a) {
        for (unsigned b = 0; b < 256; ++b) {
            unsigned c = (a + b) & 255;
            unsigned v = ((a ^ b) << 24) | (a << 16) | (b << 8) | c;
            unsigned packed = nv_iop_pq_bgra_to_l10r(v);
            assert(packed == ((ref(a) << 20) | (ref(b) << 10) | ref(c)));
            assert(nv_iop_pq_expand(a) == ref(a));
            assert((nv_iop_pq_expand(a) < nv_iop_pq_expand(b)) == (a < b));
        }
    }
    puts("65536 ordered channel pairs, all three lanes and alpha");
}
