#include <assert.h>
#include "nvmtl_sampler_desc.h"

int main(void)
{
    nvmtl_sampler_desc d = { .address_s = 5 };
    for (uint32_t color = 0; color < 3; color++) {
        d.border_color = color;
        assert(nvmtl_sampler_border(&d) == (int)color);
        d.address_t = 4;
        assert(nvmtl_sampler_border(&d) == (color ? -1 : 0));
        d.address_t = 0;
    }
    d.address_s = 4;
    assert(nvmtl_sampler_border(&d) == 0);
    d.border_color = 3;
    assert(nvmtl_sampler_border(&d) == -1);
}
