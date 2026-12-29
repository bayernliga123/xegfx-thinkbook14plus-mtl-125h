#include <assert.h>

#include "xevenc_size.h"

int main(void) {
    /* width, height, H.264, AV1 */
    assert(!xevenc_size_allowed(64, 480, false, false));
    assert(!xevenc_size_allowed(854, 64, false, false));
    assert(xevenc_size_allowed(65, 65, false, false));
    assert(xevenc_size_allowed(64, 64, true, false));
    assert(!xevenc_size_allowed(15, 64, true, false));
    assert(!xevenc_size_allowed(4097, 480, true, false));
    assert(xevenc_size_allowed(4096, 4096, false, true));
    assert(!xevenc_size_allowed(333, 251, false, true));
    assert(xevenc_size_allowed(336, 256, false, true));
    assert(xevenc_size_allowed(853, 479, false, false));
    assert(xevenc_image_edge(853, false) == 854);
    assert(xevenc_image_edge(853, true) == 856);
    assert(!xevenc_edge_fits(251, 256, 256, 4096));
    assert(xevenc_edge_fits(251, 256, 128, 4096));
    assert(!xevenc_edge_fits(251, 256, 128, 254));
}
