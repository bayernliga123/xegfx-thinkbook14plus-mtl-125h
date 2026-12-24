/*
 * Copyright 2021 - 2023 NVIDIA Corporation.
 * Licensed under the Apache License, Version 2.0.
 */
// XEV: the H.264 parser was rewritten from ITU-T H.264 (frames, fields, MBAFF;
// base view only). Upstream's version had too many unchecked paths to patch.
#ifndef _VULKANH264DECODER_H_
#define _VULKANH264DECODER_H_

#include "VulkanVideoDecoder.h"
#include "vkvideo_parser/StdVideoPictureParametersSet.h"

struct H264Sps : public StdVideoPictureParametersSet, public StdVideoH264SequenceParameterSet {
    static const char* const kClass;
    StdVideoH264ScalingLists lists{};
    StdVideoH264SequenceParameterSetVui vui{};
    StdVideoH264HrdParameters hrd{};
    int32_t offsets[256]{};
    int levelRaw = 0;        // level_idc as coded
    int constraintFlags = 0; // the constraint_setN byte
    H264Sps() : StdVideoPictureParametersSet(TYPE_H264_SPS, SPS_TYPE, kClass, 0), StdVideoH264SequenceParameterSet() {}
    int32_t GetVpsId(bool& is) const override { is = false; return 0; }
    int32_t GetSpsId(bool& is) const override { is = true; return seq_parameter_set_id; }
    int32_t GetPpsId(bool& is) const override { is = false; return -1; }
    const StdVideoH264SequenceParameterSet* GetStdH264Sps() const override { return this; }
    const char* GetRefClassId() const override { return kClass; }
    bool GetClientObject(VkSharedBaseObj<VkVideoRefCountBase>& o) const override { o = nullptr; return false; }
};

struct H264Pps : public StdVideoPictureParametersSet, public StdVideoH264PictureParameterSet {
    static const char* const kClass;
    StdVideoH264ScalingLists lists{};
    H264Pps() : StdVideoPictureParametersSet(TYPE_H264_PPS, PPS_TYPE, kClass, 0), StdVideoH264PictureParameterSet() {}
    int32_t GetVpsId(bool& is) const override { is = false; return 0; }
    int32_t GetSpsId(bool& is) const override { is = false; return seq_parameter_set_id; }
    int32_t GetPpsId(bool& is) const override { is = true; return pic_parameter_set_id; }
    const StdVideoH264PictureParameterSet* GetStdH264Pps() const override { return this; }
    const char* GetRefClassId() const override { return kClass; }
    bool GetClientObject(VkSharedBaseObj<VkVideoRefCountBase>& o) const override { o = nullptr; return false; }
};

class VulkanH264Decoder : public VulkanVideoDecoder {
public:
    explicit VulkanH264Decoder(VkVideoCodecOperationFlagBitsKHR std) : VulkanVideoDecoder(std) {}
    ~VulkanH264Decoder() override { ReleaseAll(); }
    void FlushDisplay() override;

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
    enum { DPB = 17, MAX_MMCO = 72 };
    enum { UNUSED = 0, SHORT_TERM = 1, LONG_TERM = 2 };

    struct Mmco { uint32_t op, diff, idx; };
    struct Slice {
        int nal_ref_idc, idr, first_mb, type, pps_id, frame_num, field, bottom;
        uint32_t idr_pic_id, poc_lsb;
        int32_t delta_bottom, delta_poc[2];
        int redundant;
        int no_output_of_prior, long_term_reference, adaptive, mmco5, numMmco;
        Mmco mmco[MAX_MMCO];
    };
    struct Entry {
        VkPicIf* pic;        // null for a non-existing frame
        bool used;           // the entry holds a frame
        bool output;         // waits for display
        bool nonExisting;
        uint8_t fields;      // bit 0 top, bit 1 bottom: decoded
        bool fieldPic;       // coded as field pictures
        uint8_t ref[2];      // marking of each field
        int frame_num, longIdx;
        int32_t poc[2];
        uint64_t order;      // decoding order
    };

    void sps_rbsp();
    void pps_rbsp();
    void scaling_lists(StdVideoH264ScalingLists& out, int count);
    bool vui_parameters(H264Sps& sps);
    bool hrd_parameters(StdVideoH264HrdParameters& hrd);
    bool slice_header(Slice& s, int nal_ref_idc, int nal_unit_type);
    bool StartPicture(const Slice& s);
    bool StartSequence(const H264Sps& sps, const Slice& s);
    void FrameNumGap(const Slice& s);
    void ComputePoc(const Slice& s, int32_t poc[2], int& frameNumOffset, int& pocMsb) const;
    void Mark(const Slice& s);
    void SlidingWindow();
    void Store();
    bool Bump();
    void BumpAll();
    void Reorder();
    void Free(Entry& e);
    void RemoveUnused();
    void ReleaseAll();
    void DropUnpaired();
    void ResetState();
    int FreeEntry();
    int UsedEntries() const;
    int32_t OutputPoc(const Entry& e) const;
    bool Waiting(int i) const { return i == m_firstField; }

    VkSharedBaseObj<H264Sps> m_spss[32];
    VkSharedBaseObj<H264Pps> m_ppss[256];
    VkSharedBaseObj<H264Sps> m_sps;  // of the picture being decoded
    VkSharedBaseObj<H264Pps> m_pps;

    Entry m_dpb[DPB]{};
    Entry m_cur{};            // the frame being decoded (copied into m_dpb)
    int m_curIdx = -1;        // its place when it is the second field
    int m_firstField = -1;    // entry waiting for its second field
    Slice m_slh{};            // first slice of the current picture
    bool m_picActive = false;
    bool m_secondField = false;
    bool m_intra = true;
    bool m_started = false;   // m_dpbSize etc. are valid
    int m_dpbSize = 1;
    int m_reorder = 0;
    uint64_t m_order = 0;
    int m_maxLongTermFrameIdx = -1;
    int m_prevRefFrameNum = 0;
    int m_prevFrameNum = 0, m_prevFrameNumOffset = 0;
    int m_prevPocMsb = 0, m_prevPocLsb = 0;
    int m_curFrameNumOffset = 0, m_curPocMsb = 0;
};

#endif
