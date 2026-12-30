#include <assert.h>
#include "nvmtl_logic_op.h"

int main(void)
{
    /* Metal indices in Vulkan's clear, and, and-reverse, copy, ... set order. */
    const uint8_t metal[] = { 0, 6, 12, 2, 13, 4, 10, 8, 9, 11, 5, 14, 3, 15, 7, 1 };
    for (unsigned vk = 0; vk < sizeof metal; vk++)
        assert(nvmtl_vk_logic_operation(metal[vk]) == (int)vk);
    assert(nvmtl_vk_logic_operation(16) == -1);
    assert(nvmtl_vk_logic_operation(UINT64_MAX) == -1);
}
