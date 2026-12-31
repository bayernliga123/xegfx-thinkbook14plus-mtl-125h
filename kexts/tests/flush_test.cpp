// Adapted from lead/kexts/tests/flush_test.cpp. Each row is one 64-byte cache line.
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <initializer_list>
#include <stdatomic.h>
#include "sync.h"
#include "pipe.h"
#include "plugin.h"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "FAIL %d %s\n", __LINE__, #x); exit(1); } } while (0)
#define NMX_XEGFX 1
#define ALOG(...) ((void)0)
using SInt64 = int64_t;
using SInt32 = int32_t;
using event_t = void *;
static constexpr uint64_t valid = 1ull << 32;
static constexpr unsigned W = 16, H = 64, XF_SLOTS = 8;
static SInt64 gCntSurfMarks, gCntSurfPend, gCntSurfReadyLate, gCntSurfReady;
static SInt64 gCntXfClwbSkipped, gCntXfClwbUnknown, gCntXfClwbSeed;
static SInt32 gSurfLateLogged;
static uint32_t gDisplayModeEpoch, gXfSleeping, gDisplayModeChanging;
static uint32_t gSurfEnableEpoch;
static void OSAddAtomic64(SInt64 n, SInt64 *p) { *p += n; }
static uint64_t mach_absolute_time() { return 1; }
static void absolutetime_to_nanoseconds(uint64_t t, uint64_t *n) { *n = t; }
struct IOLock { bool held; };
static IOLock flipLock, pendLock;
static IOLock *IOLockAlloc() { return &pendLock; }
static IOLock *xfLock() { return &flipLock; }
static void IOLockFree(IOLock *) {}
static void IOLockWakeup(IOLock *, event_t, bool) {}
static bool OSCompareAndSwapPtr(void *o, void *n, void *volatile *p) { return __sync_bool_compare_and_swap(p,o,n); }
static void IOLockLock(IOLock *l) {
    CHECK(!l->held && (l != &flipLock || !pendLock.held));
    l->held = true;
}
static void IOLockUnlock(IOLock *l) { CHECK(l->held); l->held = false; }

using IOByteCount = unsigned long long;
using addr64_t = uint64_t;
static void (*onStore)();
static bool shortCopy, wireFailure, allocationFailure;
struct IOMemoryDescriptor {
    void complete(int = 0) {}
    void release() {}
    int prepare(int) { return wireFailure; }
    IOByteCount getLength() { return 4096; }
    addr64_t getPhysicalSegment(IOByteCount, IOByteCount *len, int) { *len = 4096; return 4096; }
    void *getBytesNoCopy() { return this; }
    IOByteCount writeBytes(unsigned, void *, IOByteCount len) {
        if (onStore) onStore();
        return shortCopy ? 1 : len;
    }
};
struct IOSurface {
    uint32_t id, raw, unlocked, own;
    unsigned race;
    uint64_t dirty;
    IOMemoryDescriptor md;
    unsigned getSurfaceID() { return id; }
    IOMemoryDescriptor *getMemoryDescriptor() { return &md; }
    void countRead() {
        CHECK(flipLock.held && pendLock.held);
        if (race && !--race) { ++raw; dirty |= 1ull << 7; } // writer starts between samples
    }
    uint32_t getLockSeed() { countRead(); return raw; }
    uint32_t getUnlockSeed() { countRead(); return unlocked; }
    void cpu(unsigned line) { ++raw; dirty |= 1ull << line; ++unlocked; }
} surfaces[XF_SLOTS];
static XfClwbSlot gXfClwbSlot[XF_SLOTS];
static uint64_t gXfCpuWrites[XF_SLOTS];
static uint32_t gXfSlotDstSid[XF_SLOTS], gXfSlotOrigSid[XF_SLOTS];
static IOMemoryDescriptor *gXfMd[XF_SLOTS], *gXfMap[XF_SLOTS];
static struct { struct { uint64_t key; } s[XF_SLOTS]; } gXf;
static unsigned gXfGeo[XF_SLOTS][3];
static int xfNo(int reason) { return reason; }
static int geometry(int i, unsigned W, unsigned H, unsigned P) {
    auto l = xfLock();
    IOLockLock(l);
#include "geometry.inc"
    IOLockUnlock(l);
    return 0;
}
#include "marks.inc"

static int gXeFlipClwb = 3;
struct Request { int value; bool newptr = true; };
#define SYSCTL_HANDLER_ARGS (int oidp, Request *req)
static int sysctl_handle_int(int, int *v, int, Request *r) { *v = r->value; return 0; }
static constexpr uintptr_t base = 4096;
static IOSurface *target;
static size_t xfClwbRange(uintptr_t start, uintptr_t end) {
    CHECK(start >= base && start < end && end <= base + H * 64);
    size_t lines = 0;
    for (; start < end; start += 64, ++lines)
        target->dirty &= ~(1ull << ((start - base) / 64));
    return lines;
}
#define xfClflushoptRange xfClwbRange
#include "plan.inc"
using IOReturn = int;
using kern_return_t = int;
using io_connect_t = int;
#define NVRM_SS_KERNEL_ABI
#include "../XeGfxAccel/nvrm_surfshare_abi.h"
enum { KERN_SUCCESS = 0, kIOReturnSuccess = 0, kIOReturnBadArgument = 1 };
struct IOExternalMethodArguments {
    const uint64_t *scalarInput;
    unsigned scalarInputCount;
    uint64_t *scalarOutput;
    unsigned scalarOutputCount;
    unsigned structureInputSize, structureOutputSize, structureInputDescriptor, structureOutputDescriptor;
};
static void xfScanoutHoldClear() {}
static void xfHdmiCopyHoldWake() {}
static unsigned kauth_getuid() { return 0; }
static bool nvrm_uid_privileged(unsigned) { return true; }
static void proc_selfname(char *name, size_t n) { snprintf(name, n, "WindowServer"); }
static void xfPanelSurfaceLeave(unsigned) { CHECK(!pendLock.held); }
static void nvXeWsDirtyRecordBandsAndRect(unsigned, uint64_t, uint64_t) {}
static void nvXeWsDirtyRecordBands(unsigned, uint64_t) {}
static void nvXeWsDirtyRecord(unsigned, uint64_t) {}
static void nvXeWsDirtyMarkNoArgIfRelevant(unsigned) {}
#include "selector.inc"

namespace transfer {
using IOBufferMemoryDescriptor = IOMemoryDescriptor;
enum { kIODirectionNone, kIOMemoryMapperNone };
static unsigned gNVSVPageoff, gNVSVPageoffFail, gNVSVStaged;
static IOLock staging;
static IOBufferMemoryDescriptor buffer, *gNVSVStageBuf = &buffer;
static IOLock *nvSVStageLock() { return &staging; }
static IOBufferMemoryDescriptor *nvSVStage(IOByteCount) { return gNVSVStageBuf; }
static void *IOMalloc(size_t n) { return allocationFailure ? nullptr : malloc(n); }
static void IOFree(void *p, size_t) { free(p); }
static void nvSVZero(void *p, size_t n) { memset(p, 0, n); }
static bool nvSVDiag() { return false; }
static void nvSurfWaitReady(unsigned) {}
static void nvSVPend(unsigned, int) {}
static unsigned _ZNK9IOSurface12getSurfaceIDEv(void *s) { return ((IOSurface *)s)->id; }
static void *_ZNK9IOSurface19getMemoryDescriptorEv(void *s) { return &((IOSurface *)s)->md; }
struct NVRMRmHandles { void *kapiDevice; };
static bool nvAccelRmHandles(NVRMRmHandles *) { return true; }
struct NVVidMemory { void *fRmHandle = &buffer; bool fScanout = false; unsigned fBytes = 4096; } vm;
static NVVidMemory *nvres_vidmem(void *) { return &vm; }
struct OSSymbol {
    static const OSSymbol *withCStringNoCopy(const char *) { static OSSymbol sym; return &sym; }
    void release() const {}
};
struct IOService {
    void callPlatformFunction(const OSSymbol *, bool, NVRMSurfPageoff *q, void *, void *, void *) {
        if (!staging.held && onStore) onStore();
        q->status = 0;
    }
};
static IOService *nvAccelNVRM() { static IOService service; return &service; }
struct IOAccelEvent {};
struct IOAccelResource2 {
    void pageoff(IOAccelEvent *, bool, bool *, unsigned long long) { if (onStore) onStore(); }
};
struct Cache { char pad[16]; IOSurface *surface; };
struct NVResource : IOAccelResource2 {
    char pad[0x14];
    unsigned char type = 0xc0, gap[27];
    unsigned short *valid = nullptr;
    char rest[0xe0 - 0x38];
    Cache *cache;
    void pageoff(IOAccelEvent *, bool, bool *, unsigned long long);
};
static_assert(offsetof(NVResource, cache) == 0xe0 && offsetof(NVResource, valid) == 0x30);
#include "pageoff.inc"
}
static void pageoff(IOMemoryDescriptor *md, unsigned w) {
    for (auto &s : surfaces) if (md == &s.md) {
        transfer::Cache cache{{}, &s};
        transfer::NVResource res{};
        res.cache = &cache;
        allocationFailure = !w;
        transfer::vm.fBytes = w ? w : 4096;
        res.pageoff(nullptr, false, nullptr, 0);
        return;
    }
    CHECK(false);
}
static bool newKernel = true;
static unsigned retries, samples;
static int nvmtl_xgdr_ensure() { return 7; }
int nvmtl_ws_cpu_seed(uint32_t sid, uint32_t *raw, uint32_t *out) {
    ++samples;
    auto &s = surfaces[sid - 1]; *raw = s.raw;
    *out = nvmtl_cpu_write_number(*raw, s.own);
    return 1;
}
static int IOConnectCallScalarMethod(int conn, int sel, uint64_t *in, unsigned n, uint64_t *out, unsigned *nout) {
    CHECK(sel == 1 && *nout == 1);
    if (!newKernel && n > 4) { ++retries; return kIOReturnBadArgument; }
    IOExternalMethodArguments a = {in, n, out, *nout};
    return nvXeWsMark(&a, conn);
}
#define nvlog(...) ((void)0)
#include "send.inc"

static void remap(unsigned i) {
    IOLockLock(&flipLock);
    xfRelease(i);
    auto &s = surfaces[i];
    s.id = i + 1;
    s.dirty = ~0ull;
    gXfMd[i] = &s.md;
    gXfSlotDstSid[i] = gXfSlotOrigSid[i] = s.id;
    xfClwbSlotOnMap(&gXfClwbSlot[i], W, H);
    IOLockUnlock(&flipLock);
}
static void draw(unsigned i = 0, uint64_t owner = 7) {
    auto &s = surfaces[i];
    CHECK(nvSurfMark(s.id, true, owner));
    ++s.raw; ++s.unlocked; ++s.own;
    CHECK(nvSurfMark(s.id, false, owner, valid | nvmtl_cpu_write_number(s.raw, s.own), s.raw));
}
static bool take(unsigned i, XfClwbRect &r, unsigned waitSid = 0) {
    IOLockLock(&flipLock);
    bool need = xfTakeFlushLocked(i, W, H, gXeFlipClwb, &surfaces[i], waitSid ? waitSid : i + 1, &r);
    IOLockUnlock(&flipLock);
    return need;
}
static bool flip(unsigned i = 0, unsigned waitSid = 0) {
    XfClwbRect r = {};
    bool need = take(i, r, waitSid);
    target = &surfaces[i];
    if (need) {
        CHECK(r.valid && (gXeFlipClwb == 2 || r.isFull));
        CHECK(xfFlushRegion(base, H * 64, W, H, 64, r, gXeFlipClwb));
        xfClwbSlotCompleteFlush(&gXfClwbSlot[i], r, W, H, 1);
    }
    CHECK(!target->dirty);
    return need;
}
static void mode(int v) {
    Request req = {v};
    CHECK(!nvxeflip_clwb_sysctl(0, &req));
}
static void protocol() {
    uint64_t in[6] = {1, 0, 0, 0, 0, 1}, out = 0;
    IOExternalMethodArguments a = {in, 6, &out, 1};
    for (unsigned n : {0, 1, 5, 7, 99}) {
        a.scalarInputCount = n;
        CHECK(nvXeWsMark(&a, 7) == kIOReturnBadArgument);
    }
    a.scalarInputCount = 6;
    for (int k : {0, 1, 3, 4, 5}) {
        auto saved = in[k];
        in[k] = (k == 1 || k == 5) ? 2 : valid;
        CHECK(nvXeWsMark(&a, 7) == kIOReturnBadArgument);
        in[k] = saved;
    }
    a.structureInputSize = 8;
    CHECK(nvXeWsMark(&a, 7) == kIOReturnBadArgument);
    a.structureInputSize = 0;
    a.scalarOutputCount = 0;
    CHECK(nvXeWsMark(&a, 7) == kIOReturnBadArgument);
    a.scalarOutputCount = 1;
    a.scalarInput = nullptr;
    CHECK(nvXeWsMark(&a, 7) == kIOReturnBadArgument);
    uint64_t tag;
    in[5] = 0;
    CHECK(xfWsMarkDecode(in, 6, &tag) && !tag);
    for (int n : {2, 3, 4}) CHECK(xfWsMarkDecode(in, n, &tag) && !tag);
    auto &s = surfaces[0];
    for (bool kernel : {true, false}) for (bool plugin : {false, true}) {
        newKernel = kernel;
        remap(0);
        for (int frame = 0; frame < 3; ++frame) {
            unsigned before = samples;
            if (plugin) CHECK(!nvmtl_xgdr_gpu_mark_rect_bands(1, 1, 17, 8));
            else CHECK(nvSurfMark(1, true, 7));
            CHECK(samples == before);
            ++s.raw; ++s.unlocked; ++s.own;
            if (frame == 2) s.cpu(3);
            if (plugin) CHECK(!nvmtl_xgdr_gpu_mark_rect_bands(1, 0, 0, 0));
            else CHECK(nvSurfMark(1, false, 7));
            CHECK(flip() == !(kernel && plugin && frame == 1));
        }
    }
    CHECK(retries == 1);
}
static void model() {
    uint32_t rng = 0xc155f1u;
    unsigned flips = 0, skips = 0;
    for (unsigned step = 0; step < 200000; ++step) {
        rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
        unsigned i = rng & 7, line = (rng >> 3) & 63, op = (rng >> 9) & 31;
        auto &s = surfaces[i];
        if (op == 0) remap(i);
        else if (op == 1) ++gDisplayModeEpoch;
        else if (op == 2) { pageoff(&s.md, 1); s.dirty |= 1ull << line; }
        else if (op == 3) { ++s.raw; s.dirty |= 1ull << line; }
        else if (op == 4) s.unlocked = s.raw;
        else if (op == 5 && s.raw != s.unlocked) s.dirty |= 1ull << line;
        else if (op <= 9) s.cpu(line);
        else if (op <= 15) draw(i, 7 + (rng >> 31)); // READY can outlive a replaced frame
        else {
            if (op >= 20) draw(i);
            if (op == 16) nvSurfPurgeOwner(7);
            xfClwbSlotAccumulate(&gXfClwbSlot[i], rng >> 31, 0, 0, 4, 4, W, H);
            if (!flip(i)) ++skips;
            ++flips;
        }
    }
    CHECK(flips > 95000 && skips > 5000);
    printf("200000 steps, %u flips, %u skips, zero dirty lines\n", flips, skips);
}

static void scenario(const char *name) {
    for (unsigned i = 0; i < XF_SLOTS; ++i) remap(i);
    auto &s = surfaces[0];
    auto &sl = gXfClwbSlot[0];
#define CASE(key) if (!strcmp(name, key))
    CASE("geometry") {
        for (int dim : {0, 1, 2}) {
            gXf.s[0].key = 77;
            auto geo = gXfGeo[0];
            geo[0] = W; geo[1] = H; geo[2] = 128;
            CHECK(!geometry(0, W, H, 128) && gXf.s[0].key == 77);
            geo[dim] += 64;
            CHECK(geometry(0, W, H, 128) == -10);
            CHECK(!gXf.s[0].key && gXfMd[0] == &s.md);
        }
        return;
    }
    CASE("model") return model();
    CASE("protocol") return protocol();
    CASE("wrap") {
        s.raw = s.unlocked = UINT32_MAX - 1;
        draw(); CHECK(flip());
        draw(); CHECK(s.raw == 0 && !flip());
        s.cpu(2); s.cpu(3); draw(); CHECK(flip() && sl.clean.tag == valid);
        return;
    }
    CASE("first") {
        s.cpu(8); draw(); CHECK(flip() && sl.clean.tag == (valid | 1));
        remap(0); ++s.raw; draw();
        CHECK(flip() && !sl.clean.tag);
        s.dirty = 1; ++s.unlocked;
        draw(); CHECK(flip());
        return;
    }
    draw(); CHECK(flip());
    if (!strcmp(name, "staged") || !strcmp(name, "short") || !strcmp(name, "pages") ||
        !strcmp(name, "family") || !strcmp(name, "unwired") || !strcmp(name, "alias")) {
        if (!strcmp(name, "pages")) transfer::gNVSVStageBuf = nullptr;
        if (!strcmp(name, "family")) transfer::vm.fRmHandle = nullptr;
        wireFailure = !strcmp(name, "unwired");
        if (!strcmp(name, "alias")) {
            auto &alias = surfaces[1];
            gXfMd[1] = nullptr;
            alias.id = s.id;
            onStore = [] { CHECK(gXfCpuWrites[0] == 1); };
            pageoff(&alias.md, 4096);
            CHECK(gXfCpuWrites[0] == 2);
            return;
        }
        shortCopy = !strcmp(name, "short");
        onStore = [] {
            surfaces[0].dirty = 1;
            draw(); CHECK(flip());
            surfaces[0].dirty = 2;
        };
        pageoff(&s.md, 4096);
        draw(); CHECK(flip());
        CHECK(gXfCpuWrites[0] == 2 && !gXfCpuWrites[1]);
        return;
    }
    CASE("gpu") { draw(); CHECK(!flip()); }
    else CASE("before") {
        CHECK(nvSurfMark(1, true, 7)); s.cpu(5);
        CHECK(nvSurfMark(1, false, 7, valid | 1, s.raw));
        CHECK(flip()); draw(); CHECK(!flip());
    }
    else CASE("after") { draw(); s.cpu(6); CHECK(flip() && !sl.clean.tag); }
    else CASE("race") { draw(); s.race = 2; CHECK(flip() && !sl.clean.tag); }
    else CASE("held") {
        ++s.raw; s.dirty = 1; draw();
        CHECK(flip() && !sl.clean.tag);
        s.dirty = 2; ++s.unlocked;
        draw(); CHECK(flip());
    }
    else CASE("processes") {
        ++s.raw; ++s.raw; s.dirty = 3; ++s.unlocked;
        draw(); CHECK(flip() && !sl.clean.tag);
        ++s.unlocked; draw(); CHECK(flip());
        draw(0, 8); CHECK(flip()); // equal number, different process
        CHECK(nvSurfMark(1, true, 7) && !nvSurfMark(1, true, 8));
        CHECK(nvSurfMark(1, false, 8, valid, s.raw) && gSurfPendActive == 1);
    }
    else CASE("replaced") {
        draw(); draw(1); CHECK(flip(1));
        s.cpu(4); CHECK(flip() && !sl.clean.tag);
    }
    else CASE("replay") { draw(); CHECK(!flip()); CHECK(flip() && !sl.clean.tag); }
    else CASE("disabled") {
        draw();
        Request off = {0}, on = {1};
        CHECK(!nvsurfgpu_on_sysctl(0, &off));
        CHECK(nvmtl_xgdr_gpu_mark_rect_bands(1, 1, 0, 0) == NVRM_SS_OFF);
        CHECK(!nvsurfgpu_on_sysctl(0, &on));
        CHECK(flip() && !sl.clean.tag);
    }
    else CASE("refused") {
        draw();
        for (unsigned id = 2; id <= 33; ++id) CHECK(nvSurfMark(id, true, 8));
        CHECK(!nvSurfMark(1, true, 7)); CHECK(flip() && !sl.clean.tag);
    }
    else CASE("exit") { draw(); nvSurfPurgeOwner(7); CHECK(flip() && !sl.clean.tag); }
    else CASE("evict") {
        draw();
        for (unsigned id = 2; id <= 65; ++id)
            CHECK(nvSurfMark(id, true, 7) && nvSurfMark(id, false, 7, valid));
        CHECK(flip() && !sl.clean.tag);
    }
    else CASE("sleep") {
        draw(); gXfSleeping = 1; ++gDisplayModeEpoch; gXfSleeping = 0;
        CHECK(flip() && !sl.clean.tag);
    }
    else CASE("mode") {
        draw(); gDisplayModeChanging = 1; ++gDisplayModeEpoch; gDisplayModeChanging = 0;
        CHECK(flip() && !sl.clean.tag);
        draw(); mode(2); mode(3); CHECK(flip() && !sl.clean.tag);
    }
    else CASE("remap") {
        draw(); remap(0); CHECK(flip() && !sl.clean.tag);
        draw(); CHECK(flip()); draw(); CHECK(!flip());
    }
    else CASE("legacy") {
        mode(1); draw(); CHECK(flip()); draw(); CHECK(flip());
        mode(3); draw(); CHECK(flip());
        CHECK(nvSurfMark(1, true, 7) && nvSurfMark(1, false, 7));
        CHECK(flip() && !sl.clean.tag);
    }
    else CASE("partial") {
        mode(2); CHECK(flip());
        s.cpu(2); xfClwbSlotAccumulate(&sl, 1, 1, 2, 8, 5, W, H);
        XfClwbRect r = {};
        CHECK(take(0, r) && !r.isFull && r.y0 == 2);
        CHECK(xfFlushRegion(base, H * 64, W, H, 64, r, 2) == 3 && !s.dirty);
        xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
        CHECK(!sl.clean.tag);
        mode(3); draw(); CHECK(flip()); draw(); CHECK(!flip());
    }
    else CASE("companion") {
        draw(); draw(1);
        CHECK(flip(0, 2) && !sl.clean.tag);
        CHECK(flip(1) && !gXfClwbSlot[1].clean.tag);
    }
    else CASE("kernel") {
        pageoff(&s.md, 0); pageoff(&surfaces[1].md, 1); draw(); CHECK(!flip());
        pageoff(&s.md, 1); s.dirty = 1; draw(); CHECK(flip());
    }
    else CASE("completion") {
        XfClwbRect r = {};
        s.cpu(2); draw(); CHECK(take(0, r));
        xfClwbSlotCompleteFlush(&sl, r, W, H, 0);
        CHECK(sl.needFull); draw(); CHECK(take(0, r));
        remap(0); xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
        CHECK(sl.needFull && !sl.fullFlushed);
        draw(); CHECK(take(0, r)); s.cpu(1);
        xfClwbSlotCompleteFlush(&sl, r, W, H, 1);
        draw(); CHECK(flip());
    }
    else CHECK(false);
}
int main(int argc, char **argv) {
    CHECK(argc == 2);
    scenario(argv[1]);
    CHECK(!flipLock.held && !pendLock.held);
}
