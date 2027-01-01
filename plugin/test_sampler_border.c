#include <assert.h>
#include "nvmtl_sampler_desc.h"

int main(void)
{
    for (uint32_t mode = 4; mode < 6; mode++) {   /* clamp to zero and to the border colour, alone and mixed */
        nvmtl_sampler_desc d = { .address_s = mode, .address_t = 4 };
        for (d.border_color = 0; d.border_color < 3; d.border_color++) assert(nvmtl_sampler_border(&d) == (int)d.border_color);
        assert(nvmtl_sampler_border(&d) == -1);
    }
}
