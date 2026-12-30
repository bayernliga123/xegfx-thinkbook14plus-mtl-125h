#include <assert.h>
#include <float.h>
#include "nvmtl_sampler_desc.h"

int main(void)
{
    const float limit = 1000.0f;  /* VK_LOD_CLAMP_NONE */
    float lo, hi;
    assert(!nvmtl_sampler_lod_clamps(-1000.0f, INFINITY, limit, &lo, &hi) && lo == 0 && hi == limit);
    assert(!nvmtl_sampler_lod_clamps(2, FLT_MAX, limit, &lo, &hi) && lo == 2 && hi == limit);
    assert(!nvmtl_sampler_lod_clamps(2, 5, limit, &lo, &hi) && lo == 2 && hi == 5);
    assert(!nvmtl_sampler_lod_clamps(limit + 1, limit + 2, limit, &lo, &hi) && lo == limit && hi == limit);
    assert(!nvmtl_sampler_lod_clamps(-2, -1, limit, &lo, &hi) && lo == 0 && hi == 0);
    assert(nvmtl_sampler_lod_clamps(1, 0, limit, &lo, &hi));
    assert(nvmtl_sampler_lod_clamps(0, -INFINITY, limit, &lo, &hi));
    assert(nvmtl_sampler_lod_clamps(INFINITY, INFINITY, limit, &lo, &hi));
    assert(nvmtl_sampler_lod_clamps(-INFINITY, 1, limit, &lo, &hi));
    assert(nvmtl_sampler_lod_clamps(NAN, 1, limit, &lo, &hi));
    assert(nvmtl_sampler_lod_clamps(0, NAN, limit, &lo, &hi));
}
