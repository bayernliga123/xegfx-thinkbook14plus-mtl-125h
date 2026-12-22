/*
 * Host unit test for NMTrust folder allow-list & path traversal rejection.
 */
#include <assert.h>
#include <stdio.h>
#include "../kexts/NMTrust/nmtrust_path_policy.h"

int main(void)
{
    /* Allowed driver and video plug-in folders */
    assert(nmtrust_in_driver_folder("/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"));
    assert(nmtrust_in_driver_folder("/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/air-runtime/libLLVM.dylib"));
    assert(nmtrust_in_driver_folder("/Library/GPUBundles/nvmtl/libvulkan_intel.dylib"));
    assert(nmtrust_in_driver_folder("/Library/GPUBundles/nvmtl/libnvmtl_translate.dylib"));
    assert(nmtrust_in_driver_folder("/Library/Video/Plug-Ins/XeVEnc.bundle/Contents/MacOS/XeVEnc"));
    assert(nmtrust_in_driver_folder("/Library/Video/Plug-Ins/XeVEnc.bundle/Contents/Frameworks/libvulkan_intel_venc.dylib"));
    assert(nmtrust_in_driver_folder("/System/Volumes/Preboot/AAAA-BBBB/Library/GPUBundles/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"));

    /* Denied paths: arbitrary user/tmp/other folders and prefix lookalikes */
    assert(!nmtrust_in_driver_folder(NULL));
    assert(!nmtrust_in_driver_folder(""));
    assert(!nmtrust_in_driver_folder("Library/GPUBundles/NVMTLDriver"));
    assert(!nmtrust_in_driver_folder("/tmp/Library/GPUBundles/NVMTLDriver"));
    assert(!nmtrust_in_driver_folder("/Users/example/Library/GPUBundles/NVMTLDriver"));
    assert(!nmtrust_in_driver_folder("/Library/GPUBundles2/NVMTLDriver"));
    assert(!nmtrust_in_driver_folder("/Library/Video/Plug-Ins/Other.bundle/Contents/MacOS/Other"));
    assert(!nmtrust_in_driver_folder("/Library/Video/Plug-Ins/XeVEnc.bundle.evil/Contents/MacOS/XeVEnc"));
    assert(!nmtrust_in_driver_folder("/System/Volumes/Preboot/foo/bar.dylib"));

    /* Path traversal rejection */
    assert(!nmtrust_in_driver_folder("/Library/GPUBundles/../tmp/evil.dylib"));
    assert(!nmtrust_in_driver_folder("/Library/Video/Plug-Ins/XeVEnc.bundle/../../evil.dylib"));
    assert(!nmtrust_in_driver_folder("/System/Volumes/Preboot/UUID/Library/GPUBundles/.."));
    assert(!nmtrust_in_driver_folder("/Library/GPUBundles/.."));

    /* Benign filenames containing ".." without a dotdot segment stay allowed */
    assert(nmtrust_in_driver_folder("/Library/GPUBundles/nvmtl/lib..ok.dylib"));

    /* NMTrust 1.0.2: nmtrust_decide_lv (orgCheckLV-first semantics) */
    bool allowed = true;
    assert(nmtrust_decide_lv(0, false, &allowed) == 0 && !allowed);
    assert(nmtrust_decide_lv(0, true, &allowed) == 0 && !allowed);
    assert(nmtrust_decide_lv(1 /* EPERM */, true, &allowed) == 0 && allowed);
    assert(nmtrust_decide_lv(1 /* EPERM */, false, &allowed) == 1 && !allowed);
    assert(nmtrust_decide_lv(13 /* EACCES */, false, &allowed) == 13 && !allowed);

    /* NMTrust 1.0.1/1.0.2: nmtrust_decide_mmap (RX-only override + strip VM_PROT_WRITE from maxprot) */
    int maxprot = 0x7; /* R|W|X */
    assert(nmtrust_decide_mmap(0, 0x1, &maxprot, false, &allowed) == 0 && !allowed && maxprot == 0x7);
    assert(nmtrust_decide_mmap(1, 0x1, &maxprot, true, &allowed) == 1 && !allowed && maxprot == 0x7);
    assert(nmtrust_decide_mmap(1, 0x5 /* R|X */, &maxprot, false, &allowed) == 1 && !allowed && maxprot == 0x7);
    assert(nmtrust_decide_mmap(1, 0x7 /* R|W|X */, &maxprot, true, &allowed) == 1 && !allowed && maxprot == 0x7);
    assert(nmtrust_decide_mmap(1, 0x5 /* R|X */, &maxprot, true, &allowed) == 0 && allowed && maxprot == 0x5);

    puts("test_nmtrust_policy: PASS");
    return 0;
}
