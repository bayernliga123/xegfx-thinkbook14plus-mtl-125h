// test_intelfb_scale.cpp -- Host C++17 ASan+UBSan unit tests for XeGfxIntelFB 0.9.42 DisplayScaleLogic.hpp:
//   1. Exact 12-bit EDID DTD physical mm extraction (312 x 195 mm on live ThinkBook 14+ 51a1:07e7) + fallback.
//   2. Unified detailed-timing & scaler validator (evaluateDetailedTimingRequest: wire timing locked at 2560x1600,
//      even 640..4096 x 480..4096 bounds, rejecting malformed scaled/wire requests before superclass).
//   3. Overflow-safe 64B-aligned pitch & surface byte math up to 8192x8192 and UINT32_MAX.
//   4. Strict CoreDisplay programmable mode ID domain (0x80000000 | (seed & 0x7000) | idx, idx < 256;
//      rejecting >=0, 0x80008000+, 0x90001000, 0x800003e8, 0xc0000000, 0xfffffff0+).
//   5. ModeTableState isolation across failed/updated setDetailedTimings (Codex P1-01), console scanout
//      readiness gate before non-native scaled modes (Codex P1-02), and committed aperture hiding across
//      IOP disarm until native mode restore (Codex P2-03).
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../kexts/XeGfxIntelFB/DisplayScaleLogic.hpp"

static char *read_file_all(const char *path)
{
    FILE *f = fopen(path, "rb");
    assert(f != nullptr);
    assert(fseek(f, 0, SEEK_END) == 0);
    long sz = ftell(f);
    assert(sz > 0);
    rewind(f);
    char *buf = (char *)malloc((size_t)sz + 1u);
    assert(buf != nullptr);
    assert(fread(buf, 1u, (size_t)sz, f) == (size_t)sz);
    buf[sz] = '\0';
    fclose(f);
    return buf;
}

static void test_edid_dtd_physical_mm(void)
{
    static const uint8_t kLiveEdid[128] = {
        0x00,0xff,0xff,0xff,0xff,0xff,0xff,0x00, 0x51,0xa1,0xe7,0x07,0x00,0x00,0x00,0x00,
        0x14,0x21,0x01,0x04,0xb5,0x1f,0x14,0x78, 0x07,0xee,0x95,0xa3,0x54,0x4c,0x99,0x26,
        0x0f,0x50,0x54,0x00,0x00,0x00,0x01,0x01, 0x01,0x01,0x01,0x01,0x01,0x01,0x01,0x01,
        0x01,0x01,0x01,0x01,0x01,0x01,0x98,0x6a, 0x00,0xa0,0xa0,0x40,0x48,0x60,0x30,0x20,
        0x36,0x00,0x38,0xc3,0x10,0x00,0x00,0x1a, 0xe3,0x9f,0x00,0xa0,0xa0,0x40,0x48,0x60,
        0x30,0x20,0x36,0x00,0x38,0xc3,0x10,0x00, 0x00,0x1a,0x00,0x00,0x00,0xfd,0x00,0x28,
        0x5a,0x96,0x96,0x29,0x01,0x0a,0x20,0x20, 0x20,0x20,0x20,0x20,0x00,0x00,0x00,0xfe,
        0x00,0x54,0x4c,0x31,0x34,0x35,0x41,0x44, 0x4d,0x50,0x30,0x31,0x30,0x0a,0x00,0x7f
    };

    uint16_t mmW = 0u, mmH = 0u;
    assert(XifbScale::extractEdidImageMm(kLiveEdid, sizeof(kLiveEdid), XifbScale::kNativeHz16, &mmW, &mmH));
    assert(mmW == 312u && mmH == 195u);

    uint32_t clk = 0u, ha = 0u, va = 0u, hTot = 0u, vTot = 0u;
    assert(XifbScale::parseEdidDtd(kLiveEdid + 72u, &clk, &ha, &va, &hTot, &vTot, &mmW, &mmH));
    assert(clk == 409310000u && ha == 2560u && va == 1600u && hTot == 2720u && vTot == 1672u);
    assert(mmW == 312u && mmH == 195u);

    uint8_t noDtdMm[128];
    memcpy(noDtdMm, kLiveEdid, sizeof(noDtdMm));
    noDtdMm[54 + 12] = noDtdMm[54 + 13] = noDtdMm[54 + 14] = 0u;
    noDtdMm[72 + 12] = noDtdMm[72 + 13] = noDtdMm[72 + 14] = 0u;
    assert(XifbScale::extractEdidImageMm(noDtdMm, sizeof(noDtdMm), XifbScale::kNativeHz16, &mmW, &mmH));
    assert(mmW == 310u && mmH == 200u);

    assert(!XifbScale::extractEdidImageMm(nullptr, 128u, 0u, &mmW, &mmH));
    assert(!XifbScale::extractEdidImageMm(kLiveEdid, 64u, 0u, &mmW, &mmH));

    printf("PASS: test_edid_dtd_physical_mm\n");
}

static void test_timing_and_pitch_validation(void)
{
    assert(XifbScale::kScalerFeatures == 0x0eu);

    // Pure native wire request (hScaled==0, vScaled==0)
    assert(XifbScale::evaluateDetailedTimingRequest(2560u, 1600u, 0u, 0u, 2560u, 1600u) ==
           XifbScale::TimingCheckResult::AcceptNativeWire);
    assert(XifbScale::evaluateDetailedTimingRequest(1920u, 1200u, 0u, 0u, 2560u, 1600u) ==
           XifbScale::TimingCheckResult::RejectInvalidWire);
    assert(XifbScale::evaluateDetailedTimingRequest(2560u, 1600u, 3072u, 0u, 2560u, 1600u) ==
           XifbScale::TimingCheckResult::RejectInvalidScaled);
    assert(XifbScale::evaluateDetailedTimingRequest(2560u, 1600u, 0u, 1920u, 2560u, 1600u) ==
           XifbScale::TimingCheckResult::RejectInvalidScaled);

    const uint32_t r77Backings[][2] = {
        {2304u, 1440u}, {2560u, 1600u}, {2880u, 1800u}, {3072u, 1920u},
        {3200u, 2000u}, {3360u, 2100u}, {3840u, 2400u}
    };
    for (size_t i = 0u; i < sizeof(r77Backings) / sizeof(r77Backings[0]); ++i) {
        const uint32_t w = r77Backings[i][0], h = r77Backings[i][1];
        assert(XifbScale::validateScaledTiming(2560u, 1600u, w, h, 2560u, 1600u));
        assert(XifbScale::evaluateDetailedTimingRequest(2560u, 1600u, w, h, 2560u, 1600u) ==
               XifbScale::TimingCheckResult::AcceptScaled);
        assert(!XifbScale::validateScaledTiming(1920u, 1200u, w, h, 2560u, 1600u));

        uint32_t pitch = 0u;
        uint64_t bytes = 0ull;
        assert(XifbScale::computeSurfaceBytes(w, h, &pitch, &bytes));
        assert(pitch == ((w * 4u + 63u) & ~63u));
        assert((pitch & 63u) == 0u);
        assert(bytes == (uint64_t)pitch * (uint64_t)h);
    }

    assert(!XifbScale::validateScaledTiming(2560u, 1600u, 3071u, 1920u, 2560u, 1600u));
    assert(!XifbScale::validateScaledTiming(2560u, 1600u, 3072u, 1921u, 2560u, 1600u));
    assert(!XifbScale::validateScaledTiming(2560u, 1600u, 638u,  480u,  2560u, 1600u));
    assert(!XifbScale::validateScaledTiming(2560u, 1600u, 640u,  478u,  2560u, 1600u));
    assert(!XifbScale::validateScaledTiming(2560u, 1600u, 4098u, 2400u, 2560u, 1600u));
    assert(!XifbScale::validateScaledTiming(2560u, 1600u, 3840u, 4098u, 2560u, 1600u));

    uint32_t p8k = 0u; uint64_t b8k = 0ull;
    assert(XifbScale::computeSurfaceBytes(8192u, 8192u, &p8k, &b8k));
    assert(p8k == 32768u && b8k == 268435456ull);
    assert(!XifbScale::computeAlignedPitch(0u, &p8k));
    assert(!XifbScale::computeAlignedPitch(0x40000000u, &p8k));
    assert(!XifbScale::computeAlignedPitch(0xffffffffu, &p8k));
    assert(!XifbScale::computeSurfaceBytes(3072u, 0u, &p8k, &b8k));

    printf("PASS: test_timing_and_pitch_validation\n");
}

static void test_mode_id_domain_and_seed_generations(void)
{
    uint16_t sw[XifbScale::kMaxScaledModes] = {};
    uint16_t sh[XifbScale::kMaxScaledModes] = {};
    sw[0] = 3840u; sh[0] = 2400u;
    sw[3] = 3072u; sh[3] = 1920u;

    // All 8 CoreDisplay rebuild seeds (0x0000..0x7000 at 0x7ff805360b5f) MUST resolve cleanly
    for (uint32_t seed = 0u; seed < 8u; ++seed) {
        const int32_t mid = XifbScale::encodeScaledModeId(3u, seed << 12);
        uint32_t w = 0u, h = 0u;
        assert(XifbScale::lookupScaledMode(mid, sw, sh, 8u, &w, &h));
        assert(w == 3072u && h == 1920u);
    }

    // Out-of-domain IDs MUST be rejected (Codex P2-01)
    uint32_t w = 0u, h = 0u;
    assert(!XifbScale::lookupScaledMode(100, sw, sh, 8u, &w, &h));
    assert(!XifbScale::lookupScaledMode((int32_t)0x80008000u, sw, sh, 8u, &w, &h)); // bit 15 set
    assert(!XifbScale::lookupScaledMode((int32_t)0x90001000u, sw, sh, 8u, &w, &h)); // bit 28 set
    assert(!XifbScale::lookupScaledMode((int32_t)0x80001100u, sw, sh, 8u, &w, &h)); // idx 256 >= 256
    assert(!XifbScale::lookupScaledMode((int32_t)0x800003e8u, sw, sh, 8u, &w, &h)); // idx 1000 >= 256
    assert(!XifbScale::lookupScaledMode((int32_t)0xc0000000u, sw, sh, 8u, &w, &h)); // startup-timing
    assert(!XifbScale::lookupScaledMode((int32_t)0xfffffffbu, sw, sh, 8u, &w, &h)); // -5 boot prog
    assert(!XifbScale::lookupScaledMode(XifbScale::encodeScaledModeId(9u), sw, sh, 8u, &w, &h));

    printf("PASS: test_mode_id_domain_and_seed_generations\n");
}

static void test_codex_p1_01_p1_02_p2_03_state_machine(void)
{
    XifbScale::ModeTableState st = {};
    uint16_t gen1W[4] = {3840u, 3360u, 3072u, 2560u};
    uint16_t gen1H[4] = {2400u, 2100u, 1920u, 1600u};
    st.installTable(gen1W, gen1H, 4u);

    // P1-02: Console scanout mapping failure MUST block non-native scaled mode entry even when accelArmed==true!
    const bool badScanout = XifbScale::isConsoleScanoutReady(false, false, false, 0ull, 0ull, 2560u, 1600u, 10240u);
    assert(!badScanout);
    assert(!XifbScale::canEnterNonNativeScaledMode(true, badScanout));

    // Stopping or truncated scanout buffer also rejected
    assert(!XifbScale::isConsoleScanoutReady(true, true, true, 0x76800000ull, 16384000ull, 2560u, 1600u, 10240u));
    assert(!XifbScale::isConsoleScanoutReady(false, true, true, 0x76800000ull, 10240ull, 2560u, 1600u, 10240u));

    // Valid console scanout + accelArmed -> allowed
    const bool goodScanout = XifbScale::isConsoleScanoutReady(false, true, true, 0x76800000ull, 16384000ull, 2560u, 1600u, 10240u);
    assert(goodScanout);
    assert(!XifbScale::canEnterNonNativeScaledMode(false, goodScanout)); // Start #1 pre-IOP blocked
    assert(XifbScale::canEnterNonNativeScaledMode(true, goodScanout));   // Start #2 allowed

    // Commit active mode 0x80001000 = 3840x2400
    const int32_t m0 = XifbScale::encodeScaledModeId(0u, 0x1000u);
    uint32_t w = 0u, h = 0u;
    assert(st.lookupEnumerated(m0, &w, &h) && w == 3840u && h == 2400u);
    st.commitMode(m0, 0, true, w, h);

    // P1-01 Scenario A: IONDRVFramebuffer::setDetailedTimings fails -> installTable is NEVER called;
    // both enumeration table AND active mode remain 3840x2400!
    assert(st.getActiveScaledDims(&w, &h) && w == 3840u && h == 2400u);
    assert(st.lookupEnumerated(m0, &w, &h) && w == 3840u && h == 2400u);

    // P1-01 Scenario B: Subsequent setDetailedTimings SUCCEEDS and replaces slot 0 with 2880x1800 (seed 0x2000),
    // BEFORE setDisplayMode switches modes. Committed active dims AND queryScaledDims(curMode) MUST stay 3840x2400,
    // while querying the newly enumerated 0x80002000 returns 2880x1800!
    uint16_t gen2W[2] = {2880u, 2560u};
    uint16_t gen2H[2] = {1800u, 1600u};
    st.installTable(gen2W, gen2H, 2u);
    const int32_t mGen2_0 = XifbScale::encodeScaledModeId(0u, 0x2000u);
    uint32_t enumW = 0u, enumH = 0u;
    assert(st.lookupEnumerated(mGen2_0, &enumW, &enumH) && enumW == 2880u && enumH == 1800u);
    assert(st.queryScaledDims(mGen2_0, &enumW, &enumH) && enumW == 2880u && enumH == 1800u);
    uint32_t actW = 0u, actH = 0u;
    assert(st.getActiveScaledDims(&actW, &actH) && actW == 3840u && actH == 2400u);
    uint32_t qW = 0u, qH = 0u;
    assert(st.queryScaledDims(m0, &qW, &qH) && qW == 3840u && qH == 2400u);

    // Even clearing the enumeration table completely (setDetailedTimings(nullptr)) keeps BOTH getActiveScaledDims
    // AND queryScaledDims(curMode) returning 3840x2400 (never falls through to superclass with 0x80001000)!
    st.installTable(nullptr, nullptr, 0u);
    assert(st.getActiveScaledDims(&actW, &actH) && actW == 3840u && actH == 2400u);
    assert(st.queryScaledDims(m0, &qW, &qH) && qW == 3840u && qH == 2400u);
    assert(!st.lookupEnumerated(m0, &enumW, &enumH)); // Not a valid new target for setDisplayMode after clear

    // P2-03: Committed non-native mode keeps system aperture hidden even if XIFBAccelArmed is disarmed,
    // until native mode 100 is explicitly committed!
    assert(XifbScale::shouldHideCommittedAperture(true, st.activeIsScaled, actW, actH, 2560u, 1600u));
    st.commitMode(100, 0, false, 0u, 0u);
    assert(!st.getActiveScaledDims(&actW, &actH));
    assert(!st.queryScaledDims(m0, &qW, &qH)); // Stale scaled ID rejected once native mode committed
    assert(!XifbScale::shouldHideCommittedAperture(true, st.activeIsScaled, 0u, 0u, 2560u, 1600u));

    // Also verify native-sized programmable mode (2560x1600) does NOT hide system aperture
    st.commitMode(XifbScale::encodeScaledModeId(1u, 0x2000u), 0, true, 2560u, 1600u);
    assert(st.getActiveScaledDims(&actW, &actH) && actW == 2560u && actH == 1600u);
    assert(!XifbScale::shouldHideCommittedAperture(true, st.activeIsScaled, actW, actH, 2560u, 1600u));

    char *src = read_file_all("kexts/XeGfxIntelFB/intelfb.cpp");
    assert(strstr(src, "getApertureRange(IOPixelAperture aperture) override") != nullptr);
    assert(strstr(src, "fn->isEqualTo(NVRM_VRAM_FN_SCANOUT)") != nullptr);
    assert(strstr(src, "XifbScale::canEnterNonNativeScaledMode") != nullptr);
    assert(strstr(src, "XifbScale::shouldHideCommittedAperture") != nullptr);
    assert(strstr(src, "XifbScale::evaluateDetailedTimingRequest") != nullptr);
    assert(strstr(src, "queryScaledDimsLocked") != nullptr);
    assert(strstr(src, "lookupEnumeratedScaledDimsLocked") != nullptr);
    assert(strstr(src, "commitModeAndSyncCursor") != nullptr);
    assert(strstr(src, "IOSimpleLockFree(fCurLock)") != nullptr);
    assert(strstr(src, "fModeState.installTable") != nullptr);
    assert(strstr(src, "fModeState.commitMode") != nullptr);
    free(src);

    printf("PASS: test_codex_p1_01_p1_02_p2_03_state_machine\n");
}

int main(void)
{
    test_edid_dtd_physical_mm();
    test_timing_and_pitch_validation();
    test_mode_id_domain_and_seed_generations();
    test_codex_p1_01_p1_02_p2_03_state_machine();
    printf("ALL XeGfxIntelFB 0.9.42 DISPLAY SCALE TESTS PASSED\n");
    return 0;
}
