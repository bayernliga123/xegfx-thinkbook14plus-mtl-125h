/*
 * Copyright 2021 - 2023 NVIDIA Corporation.
 * Licensed under the Apache License, Version 2.0.
 */
// XEV: the H.265 parser was rewritten from ITU-T H.265 (Main / Main 10, base
// layer only). Upstream's version had too many unchecked paths to patch.
#ifndef _VULKANH265DECODER_H_
#define _VULKANH265DECODER_H_

#include <vector>

#include "VulkanVideoDecoder.h"
#include "vkvideo_parser/StdVideoPictureParametersSet.h"

// A decoded short-term reference picture set: negative entries first.
struct H265Rps {
    int numNeg = 0, numPos = 0;
    int32_t delta[32]{};
    uint8_t used[32]{};
};

#define XEV_PS_COMMON(VPS, SPS, PPS)                                    \
    static const char* const kClass;                                    \
    int32_t GetVpsId(bool& is) const override { VPS }                   \
    int32_t GetSpsId(bool& is) const override { SPS }                   \
    int32_t GetPpsId(bool& is) const override { PPS }                   \
    const char* GetRefClassId() const override { return kClass; }       \
    bool GetClientObject(VkSharedBaseObj<VkVideoRefCountBase>& o) const override { o = nullptr; return false; }

struct H265Vps : public StdVideoPictureParametersSet, public StdVideoH265VideoParameterSet {
    StdVideoH265DecPicBufMgr dpbm{};
    StdVideoH265ProfileTierLevel ptl{};
    H265Vps() : StdVideoPictureParametersSet(TYPE_H265_VPS, VPS_TYPE, kClass, 0), StdVideoH265VideoParameterSet() {
        pDecPicBufMgr = &dpbm;
        pProfileTierLevel = &ptl;
    }
    const StdVideoH265VideoParameterSet* GetStdH265Vps() const override { return this; }
    XEV_PS_COMMON(is = true; return vps_video_parameter_set_id;, is = false; return -1;, is = false; return -1;)
};

struct H265Sps : public StdVideoPictureParametersSet, public StdVideoH265SequenceParameterSet {
    StdVideoH265DecPicBufMgr dpbm{};
    StdVideoH265ProfileTierLevel ptl{};
    StdVideoH265ScalingLists lists{};
    StdVideoH265SequenceParameterSetVui vui{};
    StdVideoH265LongTermRefPicsSps lt{};
    std::vector<StdVideoH265ShortTermRefPicSet> stdRps;
    std::vector<H265Rps> rps;
    int ctbLog2 = 4, widthCtbs = 1, heightCtbs = 1;
    H265Sps() : StdVideoPictureParametersSet(TYPE_H265_SPS, SPS_TYPE, kClass, 0), StdVideoH265SequenceParameterSet() {
        pDecPicBufMgr = &dpbm;
        pProfileTierLevel = &ptl;
        pLongTermRefPicsSps = &lt;
    }
    const StdVideoH265SequenceParameterSet* GetStdH265Sps() const override { return this; }
    XEV_PS_COMMON(is = false; return sps_video_parameter_set_id;, is = true; return sps_seq_parameter_set_id;, is = false; return -1;)
};

struct H265Pps : public StdVideoPictureParametersSet, public StdVideoH265PictureParameterSet {
    StdVideoH265ScalingLists lists{};
    int widthCtbs = 0, heightCtbs = 0;  // of the SPS the tile sizes were checked against
    H265Pps() : StdVideoPictureParametersSet(TYPE_H265_PPS, PPS_TYPE, kClass, 0), StdVideoH265PictureParameterSet() {}
    const StdVideoH265PictureParameterSet* GetStdH265Pps() const override { return this; }
    XEV_PS_COMMON(is = false; return sps_video_parameter_set_id;, is = false; return pps_seq_parameter_set_id;, is = true; return pps_pic_parameter_set_id;)
};
#undef XEV_PS_COMMON

class VulkanH265Decoder : public VulkanVideoDecoder {
public:
    explicit VulkanH265Decoder(VkVideoCodecOperationFlagBitsKHR std) : VulkanVideoDecoder(std) {}
    ~VulkanH265Decoder() override { ReleaseAll(); }
    void FlushDisplay() override { BumpAll(); }

protected:
    void CreatePrivateContext() override {}
    void FreeContext() override {}
    void InitParser() override;
    bool IsPictureBoundary(int32_t rbsp_size) override;
    int32_t ParseNalUnit() override;
    bool BeginPicture(VkParserPictureData* pnvpd) override;
    void EndPicture() override;
    void EndOfStream() override;
    void ResetPictures() override;
    void AbandonPicture() override;

private:
    enum { DPB = 17, MAX_REFS = 16 };
    struct Entry {
        VkPicIf* pic;
        bool output;      // waits for display
        uint8_t ref;      // 0 unused, 1 short-term, 2 long-term
        int32_t poc;
        int latency;
        uint64_t order;
    };
    struct Slice {
        int nalType, temporalId, noOutputOfPrior, ppsId, type, picOutput;
        uint32_t pocLsb;
        int stRpsSpsFlag, numBitsSt, numDeltaPocsRefRps;
        H265Rps st;
        int numLt;
        uint32_t ltPocLsb[32];
        uint8_t ltUsed[32], ltMsbPresent[32];
        uint32_t ltMsbCycle[32];
    };

    void profile_tier_level(StdVideoH265ProfileTierLevel& ptl, int maxSubLayersMinus1);
    void sub_layer_ordering(StdVideoH265DecPicBufMgr& m, bool allPresent, int maxSubLayersMinus1);
    bool short_term_ref_pic_set(const std::vector<H265Rps>& sets, int idx, int num, H265Rps& out,
                                StdVideoH265ShortTermRefPicSet* std, int* numDeltaPocsRef);
    bool scaling_list_data(StdVideoH265ScalingLists& out);
    bool vui_parameters(H265Sps& sps);
    bool hrd_parameters(int maxSubLayersMinus1);
    void vps_rbsp();
    void sps_rbsp();
    void pps_rbsp();
    bool slice_header(Slice& s, int nalType, int temporalId);
    bool StartPicture(const Slice& s);
    bool StartSequence(const H265Sps& sps, const Slice& s);
    bool ApplyRps(const Slice& s);
    bool Bump();
    void BumpAll();
    void Free(Entry& e);
    void RemoveUnused();
    void ReleaseAll();
    void ResetState();
    int Waiting() const;
    int UsedEntries() const;
    bool LatencyDue() const;

    VkSharedBaseObj<H265Vps> m_vpss[16];
    VkSharedBaseObj<H265Sps> m_spss[16];
    VkSharedBaseObj<H265Pps> m_ppss[64];
    VkSharedBaseObj<H265Vps> m_vps;  // of the picture being decoded
    VkSharedBaseObj<H265Sps> m_sps;
    VkSharedBaseObj<H265Pps> m_pps;

    Entry m_dpb[DPB]{};
    Entry m_cur{};
    Slice m_slh{};
    bool m_picActive = false;
    bool m_started = false;
    bool m_newSequence = true;  // at the start and after end_of_seq
    bool m_noRaslOutput = false;
    bool m_skipRasl = false;    // the picture being skipped, for its further slices
    int m_dpbSize = 1, m_reorder = 0, m_maxLatency = 0;
    uint64_t m_order = 0;
    int32_t m_prevTid0Poc = 0;

    // The reference picture set of the current picture.
    VkPicIf* m_refPics[MAX_REFS]{};
    int32_t m_refPoc[MAX_REFS]{};
    uint8_t m_refLong[MAX_REFS]{};
    int m_numRefPics = 0;
    int8_t m_setBefore[8]{}, m_setAfter[8]{}, m_setLt[8]{};
    int m_numBefore = 0, m_numAfter = 0, m_numLt = 0;
};

#endif
