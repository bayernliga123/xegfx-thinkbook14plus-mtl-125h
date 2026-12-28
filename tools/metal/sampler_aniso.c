// Nearest filters stay nearest when the app also asks for anisotropy (SceneKit does on every sampler).
// clang -I$DEPS/Vulkan-Headers/include -Iplugin tests/sampler_aniso.c -o /tmp/x && /tmp/x
#include <vulkan/vulkan_core.h>
#include <assert.h>
#include <stdio.h>
#include "nvmtl_sampler_state.h"
int main(void)
{
    const nvmtl_sampler_caps caps = { 1, 1, 16 }, none = { 0, 1, 1 };
    for (uint32_t min = 0; min < 2; min++) for (uint32_t mag = 0; mag < 2; mag++) for (uint32_t an = 1; an <= 16; an *= 4) {
        nvmtl_sampler_desc d = { .min_filter = min, .mag_filter = mag, .mip_filter = 1, .max_anisotropy = an, .lod_max = 1000 };
        VkSamplerCreateInfo s;
        assert(!nvmtl_sampler_info(&d, &caps, &s));
        assert(s.minFilter == (min ? VK_FILTER_LINEAR : VK_FILTER_NEAREST) && s.magFilter == (mag ? VK_FILTER_LINEAR : VK_FILTER_NEAREST));
        assert(s.anisotropyEnable == (min && mag && an > 1) && s.maxAnisotropy == (min && mag ? (float)an : 1.0f));
        assert(!!nvmtl_sampler_info(&d, &none, &s) == (min && mag && an > 1));   // refused only when it is really needed
    }
    puts("sampler_aniso ok"); return 0;
}
