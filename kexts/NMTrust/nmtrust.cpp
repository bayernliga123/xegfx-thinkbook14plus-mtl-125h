/*
 * NullMoth driver for macOS — adapted for Intel Arc Xe-LPG + XeVEnc.bundle
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

// NMTrust: lets macOS keep code signing (AMFI) switched on while the driver's own files load.
// Adapted for Intel Xe-LPG: trusts allow-listed 20-byte CDHashes only inside /Library/GPUBundles/,
// /Library/Video/Plug-Ins/XeVEnc.bundle/, and the Preboot Safari /Library/GPUBundles/ copy.

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wsign-conversion"
#pragma clang diagnostic ignored "-Wshadow"
#include <Headers/plugin_start.hpp>
#include <Headers/kern_api.hpp>
#include <Headers/kern_util.hpp>
#pragma clang diagnostic pop
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <libkern/OSAtomic.h>
#include <sys/sysctl.h>
#include <kern/clock.h>
#include "nmtrust_path_policy.h"

static constexpr size_t kHashLen = 20;            // CS_CDHASH_LEN
static constexpr size_t kMaxHashes = 256;
static uint8_t gHashes[kMaxHashes][kHashLen];
static volatile SInt32 gHashCount = 0;            // set once, after gHashes is filled
static volatile SInt32 gLoadState = 0;            // 0 not tried, 1 loading, 2 done

using csfg_get_cdhash_t = uint8_t *(*)(void *fg, uint64_t offset, size_t *cdhashSize);
static csfg_get_cdhash_t gCdhashOf;
using csfg_get_path_t = int (*)(void *fg, char *path, int *len);
static csfg_get_path_t gPathOf;

static mach_vm_address_t orgCheckLV, orgCheckMmap;

alignas(64) static SInt64 gAllowed = 0;
alignas(64) static SInt64 gPassed = 0;
alignas(64) static SInt64 gElsewhere = 0;
static int gRouted = 0;
SYSCTL_INT (_debug, OID_AUTO, nmtrust_routed, CTLFLAG_RD | CTLFLAG_LOCKED, &gRouted, 0, "library-validation wrappers in place (2 = both)");
SYSCTL_INT (_debug, OID_AUTO, nmtrust_hashes, CTLFLAG_RD | CTLFLAG_LOCKED, (int *)&gHashCount, 0, "cdhashes on the allow-list");
SYSCTL_QUAD(_debug, OID_AUTO, nmtrust_allowed, CTLFLAG_RD | CTLFLAG_LOCKED, &gAllowed, "mappings let through because the file is on the list");
SYSCTL_QUAD(_debug, OID_AUTO, nmtrust_elsewhere, CTLFLAG_RD | CTLFLAG_LOCKED, &gElsewhere, "listed files met outside the driver's folders (left to AMFI)");
SYSCTL_QUAD(_debug, OID_AUTO, nmtrust_passed, CTLFLAG_RD | CTLFLAG_LOCKED, &gPassed, "checks handed to AMFI unchanged");

static uint64_t gNextLook = 0;
static const SInt32 kMaxLooks = 300;
static SInt32 gLooks = 0;
static const OSSymbol *gListKey = nullptr;

static SInt32 addHashes(OSObject *prop, SInt32 n) {
    auto arr = OSDynamicCast(OSArray, prop);
    for (unsigned i = 0; arr && i < arr->getCount() && n < (SInt32)kMaxHashes; i++) {
        auto d = OSDynamicCast(OSData, arr->getObject(i));
        if (!d || d->getLength() != kHashLen) continue;
        const uint8_t *bytes = static_cast<const uint8_t *>(d->getBytesNoCopy());
        bool dup = false;
        for (SInt32 j = 0; j < n; j++) {
            if (memcmp(gHashes[j], bytes, kHashLen) == 0) { dup = true; break; }
        }
        if (dup) continue;
        memcpy(gHashes[n], bytes, kHashLen);
        n++;
    }
    return n;
}

static void loadList() {
    if (__atomic_load_n(&gLoadState, __ATOMIC_ACQUIRE) == 2) return;
    uint64_t now = mach_absolute_time();
    if (now < gNextLook) return;
    if (!OSCompareAndSwap(0, 1, &gLoadState)) return;
    uint64_t second; nanoseconds_to_absolutetime(1000000000ULL, &second);
    gNextLook = now + second;
    /* Append strictly past already-published gHashCount so concurrent trusted() readers never see torn hashes */
    SInt32 n = __atomic_load_n(&gHashCount, __ATOMIC_ACQUIRE);
    if (ADDPR(selfInstance))
        n = addHashes(ADDPR(selfInstance)->getProperty("NMTrustCDHashes"), n);
    IORegistryEntry *list = nullptr;
    if (!gListKey) gListKey = OSSymbol::withCStringNoCopy("NMTrustList");
    IOService *res = IOService::getResourceService();
    OSIterator *it = (res && gListKey) ? res->getChildIterator(gIOServicePlane) : nullptr;
    if (it) {
        while (auto e = OSDynamicCast(IORegistryEntry, it->getNextObject())) {
            if (e->getMetaClass() != IOService::metaClass || e->getProperty(gListKey) != kOSBooleanTrue) continue;
            auto owner = OSDynamicCast(OSString, e->getProperty("IOPersonalityPublisher"));
            if (!owner && !e->getProperty("IOPersonalityPublisher")) owner = OSDynamicCast(OSString, e->getProperty("CFBundleIdentifier"));
            if (owner && owner->isEqualTo("com.nullmoth.NMTrustList")) { list = e; list->retain(); break; }
        }
        it->release();
    }
    if (list) { n = addHashes(list->getProperty("NMTrustCDHashes"), n); list->release(); }
    if (n > __atomic_load_n(&gHashCount, __ATOMIC_RELAXED))
        __atomic_store_n(&gHashCount, n, __ATOMIC_RELEASE);
    if (list) SYSLOG("nmtrust", "%d cdhash(es) on the allow-list", (int)n);
    if (!list && ++gLooks >= kMaxLooks) {
        SYSLOG("nmtrust", "no allow-list kext in the registry; not looking again until the next start");
        __atomic_store_n(&gLoadState, 2, __ATOMIC_RELEASE);
        return;
    }
    __atomic_store_n(&gLoadState, list ? 2 : 0, __ATOMIC_RELEASE);
}

static bool trusted(void *fg, off_t offset) {
    if (__atomic_load_n(&gLoadState, __ATOMIC_ACQUIRE) != 2) loadList();
    const SInt32 n = __atomic_load_n(&gHashCount, __ATOMIC_ACQUIRE);
    if (n <= 0 || !fg || !gCdhashOf || !gPathOf) return false;
    size_t len = 0;
    const uint8_t *h = gCdhashOf(fg, (uint64_t)offset, &len);
    if (!h || len != kHashLen) return false;
    bool listed = false;
    for (SInt32 i = 0; i < n && !listed; i++) listed = memcmp(h, gHashes[i], kHashLen) == 0;
    if (!listed) return false;
    bool here = false;
    int plen = MAXPATHLEN;
    char *path = static_cast<char *>(IOMalloc(MAXPATHLEN));
    if (path) {
        if (gPathOf(fg, path, &plen) == 0) { path[MAXPATHLEN - 1] = 0; here = nmtrust_in_driver_folder(path); }
        IOFree(path, MAXPATHLEN);
    }
    if (!here) OSIncrementAtomic64(&gElsewhere);
    return here;
}

static int wrapCheckLV(void *p, void *fg, off_t sliceOffset, user_long_t msg, size_t msgSize) {
    int rc = FunctionCast(wrapCheckLV, orgCheckLV)(p, fg, sliceOffset, msg, msgSize);
    if (rc == 0) {
        OSIncrementAtomic64(&gPassed);
        return 0;
    }
    bool allowed = false;
    int out = nmtrust_decide_lv(rc, trusted(fg, sliceOffset), &allowed);
    if (allowed) OSIncrementAtomic64(&gAllowed);
    else OSIncrementAtomic64(&gPassed);
    return out;
}

static int wrapCheckMmap(void *cred, void *fg, int prot, int flags, uint64_t filePos, int *maxprot) {
    /* Non-executable mappings are never overridden by NMTrust: fast-pass without atomic counter bounce */
    if ((prot & 0x4 /* PROT_EXEC */) == 0)
        return FunctionCast(wrapCheckMmap, orgCheckMmap)(cred, fg, prot, flags, filePos, maxprot);
    int rc = FunctionCast(wrapCheckMmap, orgCheckMmap)(cred, fg, prot, flags, filePos, maxprot);
    if (rc == 0) {
        OSIncrementAtomic64(&gPassed);
        return 0;
    }
    bool allowed = false;
    bool isTrusted = ((prot & 0x2 /* PROT_WRITE */) == 0)
        ? trusted(fg, (off_t)filePos) : false;
    int out = nmtrust_decide_mmap(rc, prot, maxprot, isTrusted, &allowed);
    if (allowed) OSIncrementAtomic64(&gAllowed);
    else OSIncrementAtomic64(&gPassed);
    return out;
}

static void onPatcherLoad(void *, KernelPatcher &patcher) {
    gCdhashOf = reinterpret_cast<csfg_get_cdhash_t>(patcher.solveSymbol(KernelPatcher::KernelID, "_csfg_get_cdhash"));
    gPathOf = reinterpret_cast<csfg_get_path_t>(patcher.solveSymbol(KernelPatcher::KernelID, "_csfg_get_path"));
    patcher.clearError();
    if (!gCdhashOf || !gPathOf) {
        SYSLOG("nmtrust", "csfg_get_cdhash / csfg_get_path not found (%d %d): not routing", !!gCdhashOf, !!gPathOf);
        return;
    }
    KernelPatcher::RouteRequest lv { "_mac_file_check_library_validation", wrapCheckLV, orgCheckLV };
    if (patcher.routeMultiple(KernelPatcher::KernelID, &lv, 1)) gRouted++;
    else SYSLOG("nmtrust", "could not wrap mac_file_check_library_validation (%d)", patcher.getError());
    patcher.clearError();
    KernelPatcher::RouteRequest mm { "_mac_file_check_mmap", wrapCheckMmap, orgCheckMmap };
    if (patcher.routeMultiple(KernelPatcher::KernelID, &mm, 1)) gRouted++;
    else SYSLOG("nmtrust", "could not wrap mac_file_check_mmap (%d)", patcher.getError());
    patcher.clearError();
    SYSLOG("nmtrust", "%d of 2 library-validation wrappers in place", gRouted);
}

static void pluginStart() {
    sysctl_register_oid(&sysctl__debug_nmtrust_routed);
    sysctl_register_oid(&sysctl__debug_nmtrust_hashes);
    sysctl_register_oid(&sysctl__debug_nmtrust_allowed);
    sysctl_register_oid(&sysctl__debug_nmtrust_passed);
    sysctl_register_oid(&sysctl__debug_nmtrust_elsewhere);
    lilu.onPatcherLoadForce(onPatcherLoad);
}

static const char *bootargOff[] { "-nmtrustoff" };
static const char *bootargDebug[] { "-nmtrustdbg" };
static const char *bootargBeta[] { "-nmtrustbeta" };

PluginConfiguration ADDPR(config) {
    xStringify(PRODUCT_NAME),
    parseModuleVersion(xStringify(MODULE_VERSION)),
    LiluAPI::AllowNormal | LiluAPI::AllowInstallerRecovery | LiluAPI::AllowSafeMode,
    bootargOff, arrsize(bootargOff),
    bootargDebug, arrsize(bootargDebug),
    bootargBeta, arrsize(bootargBeta),
    KernelVersion::Tahoe, KernelVersion::Tahoe,
    pluginStart
};

extern "C" kern_return_t NMTrust_kern_start(kmod_info_t *, void *);
extern "C" kern_return_t NMTrust_kern_stop(kmod_info_t *, void *);
extern "C" { KMOD_EXPLICIT_DECL(com.nullmoth.NMTrust, "1.0.2", NMTrust_kern_start, NMTrust_kern_stop) }
