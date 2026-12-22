/*
 * Host unit test for XeGfxAGDC 0x980 KASLR pointer scrubbing policy.
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include "../kexts/XeGfxAGDC/agdc_policy.h"

int main(void)
{
    assert(nvrmAgdcCallerSeesPointers(0u) == 1);
    assert(nvrmAgdcCallerSeesPointers(88u) == 1);
    assert(nvrmAgdcCallerSeesPointers(501u) == 0);
    assert(nvrmAgdcCallerSeesPointers(1u) == 0);
    assert(nvrmAgdcCallerSeesPointers(87u) == 0);
    assert(nvrmAgdcCallerSeesPointers(89u) == 0);
    assert(nvrmAgdcCallerSeesPointers(0xffffffffu) == 0);

    void *pci = (void *)(uintptr_t)0xffffff8011223344ULL;
    void *fbs[20];
    for (unsigned i = 0; i < 20u; i++)
        fbs[i] = (void *)(uintptr_t)(0xffffff8022330000ULL + (uintptr_t)i * 0x100u);

    /* Root (uid 0) and WindowServer (uid 88) keep pointers intact. */
    nvrmAgdcScrubPointersIfUnprivileged(0u, &pci, fbs, 20u);
    assert(pci == (void *)(uintptr_t)0xffffff8011223344ULL);
    assert(fbs[0] == (void *)(uintptr_t)0xffffff8022330000ULL);
    assert(fbs[19] == (void *)(uintptr_t)(0xffffff8022330000ULL + 19u * 0x100u));

    nvrmAgdcScrubPointersIfUnprivileged(88u, &pci, fbs, 20u);
    assert(pci == (void *)(uintptr_t)0xffffff8011223344ULL);
    assert(fbs[19] != NULL);

    /* Any unprivileged uid gets pciDevice and all 20 framebuffer slots zeroed. */
    nvrmAgdcScrubPointersIfUnprivileged(501u, &pci, fbs, 20u);
    assert(pci == NULL);
    for (unsigned i = 0; i < 20u; i++)
        assert(fbs[i] == NULL);

    puts("test_agdc_pointers: PASS");
    return 0;
}
