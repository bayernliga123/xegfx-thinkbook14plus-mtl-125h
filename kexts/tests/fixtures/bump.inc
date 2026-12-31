        if (bumpSeed && !nvmtl_noseed()) {
            NVMTLSurfaceSeed *state = objc_getAssociatedObject((__bridge id)r->_surf, &nvmtl_seed_key);
            @synchronized (state) {
                const uint32_t before = IOSurfaceGetSeed(r->_surf);
                if (IOSurfaceLock(r->_surf, kIOSurfaceLockAvoidSync, NULL) == kIOReturnSuccess) {
                    if (IOSurfaceUnlock(r->_surf, kIOSurfaceLockAvoidSync, &seed) == kIOReturnSuccess && state) {
                        const uint32_t delta = IOSurfaceGetSeed(r->_surf) - before;
                        if (delta == 1u) ++state->gpuLocks;
                        // A stalled count cannot distinguish writes for this surface lifetime.
                        if (!delta) state->stalled = YES;
                    }
                }
            }
        }
