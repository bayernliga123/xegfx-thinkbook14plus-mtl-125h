static uint32_t nvmtl_xgdr_gpu_mark_rect_bands(uint32_t surfaceID, int pending, uint64_t packedDirty, uint64_t bandMask64)
{
    const io_connect_t conn = nvmtl_xgdr_ensure();
    if (!conn) return 0x80000002u;
    static _Atomic int sNoBands4;
    uint64_t in[6] = { surfaceID, pending ? 1u : 0u, packedDirty, bandMask64, 0, 0 };
    const int useBands = pending && bandMask64 != 0ULL && bandMask64 != ~0ULL &&
                         !atomic_load_explicit(&sNoBands4, memory_order_acquire);
    uint32_t nin = useBands ? 4u : ((pending && packedDirty) ? 3u : 2u);
    uint64_t out = 0x80000002u;
    uint32_t n = 1;
    // PENDING precedes submission. Only the final READY sees all surface-out writes.
    static _Atomic int sNoSeed;
    uint32_t raw = 0, seed = 0;
    if (!pending && surfaceID && !atomic_load_explicit(&sNoSeed, memory_order_acquire) &&
        nvmtl_ws_cpu_seed(surfaceID, &raw, &seed)) {
        in[3] = raw;
        in[4] = seed;
        in[5] = 1;
        nin = 6;
    }
    kern_return_t kr = IOConnectCallScalarMethod(conn, 1, in, nin, &out, &n);
    if (nin == 6 && kr == kIOReturnBadArgument) {
        atomic_store_explicit(&sNoSeed, 1, memory_order_release);
        n = 1;
        kr = IOConnectCallScalarMethod(conn, 1, in, 2, &out, &n);
    }
    if ((kr != KERN_SUCCESS || n != 1) && nin == 4u) {
        if (kr == kIOReturnBadArgument)
            atomic_store_explicit(&sNoBands4, 1, memory_order_release);
        nin = (pending && packedDirty) ? 3u : 2u;
        out = 0x80000002u; n = 1;
        kr = IOConnectCallScalarMethod(conn, 1, in, nin, &out, &n);
    }
    if ((kr != KERN_SUCCESS || n != 1) && nin == 3u) {
        out = 0x80000002u; n = 1;
        kr = IOConnectCallScalarMethod(conn, 1, in, 2, &out, &n);
    }
    if (kr != KERN_SUCCESS || n != 1) {
        static unsigned logged;
        if (logged++ < 4) nvlog("WindowServer marks: selector 1 answered %#x (XeGfxAccel before 0.9.4?)", kr);
        return 0x80000002u;
    }
    return (uint32_t)out;
}
