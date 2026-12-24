/*
 * Copyright 2021 - 2023 NVIDIA Corporation.
 * Licensed under the Apache License, Version 2.0.
 */
// XEV: rewritten from ITU-T H.264. See VulkanH264Decoder.h.
#include <algorithm>
#include <cstring>

#include "VulkanH264Decoder.h"
#include "nvVulkanVideoUtils.h"

const char* const H264Sps::kClass = "h264SpsVideoPictureParametersSet";
const char* const H264Pps::kClass = "h264PpsVideoPictureParametersSet";

namespace {
enum { NAL_SLICE = 1, NAL_IDR = 5, NAL_SPS = 7, NAL_PPS = 8 };
enum { SLICE_P = 0, SLICE_B = 1, SLICE_I = 2, SLICE_SP = 3, SLICE_SI = 4 };
const int kMaxMbs = 1024;  // 16384 pixels

StdVideoH264LevelIdc LevelEnum(int level, bool set3) {
    static const int kLevels[] = {10, 11, 12, 13, 20, 21, 22, 30, 31, 32, 40, 41, 42, 50, 51, 52, 60, 61, 62};
    if (level == 9 || (level == 11 && set3)) return STD_VIDEO_H264_LEVEL_IDC_1_1;
    for (int i = 0; i < 19; i++) {
        if (level <= kLevels[i]) return (StdVideoH264LevelIdc)i;
    }
    return STD_VIDEO_H264_LEVEL_IDC_6_2;
}

// Table A-1, MaxDpbFrames for this picture size.
int MaxDpbFrames(const H264Sps& sps) {
    int mbs;
    const bool set3 = (sps.constraintFlags >> 4) & 1;
    const int profile = sps.profile_idc;
    switch (sps.levelRaw) {
    case 9: case 10: mbs = 396; break;
    case 11: mbs = (set3 && (profile == 66 || profile == 77 || profile == 88)) ? 396 : 900; break;
    case 12: case 13: case 20: mbs = 2376; break;
    case 21: mbs = 4752; break;
    case 22: case 30: mbs = 8100; break;
    case 31: mbs = 18000; break;
    case 32: mbs = 20480; break;
    case 40: case 41: mbs = 32768; break;
    case 42: mbs = 34816; break;
    case 50: mbs = 110400; break;
    case 51: case 52: mbs = 184320; break;
    default: mbs = sps.levelRaw >= 60 ? 696320 : 184320; break;
    }
    const int frame = (int)(sps.pic_width_in_mbs_minus1 + 1) *
                      (int)(sps.pic_height_in_map_units_minus1 + 1) * (2 - sps.flags.frame_mbs_only_flag);
    return std::min(mbs / frame, 16);
}
}  // namespace

// ---------------------------------------------------------------- parameter sets

// 7.3.2.1.1.1; `count` lists, kept in coding (zigzag) order. The driver applies
// the fall-back rules from the two masks.
void VulkanH264Decoder::scaling_lists(StdVideoH264ScalingLists& out, int count) {
    for (int i = 0; i < count; i++) {
        if (!u(1)) continue;  // list not present
        const int size = i < 6 ? 16 : 64;
        uint8_t* list = i < 6 ? out.ScalingList4x4[i] : out.ScalingList8x8[i - 6];
        int last = 8, next = 8;
        out.scaling_list_present_mask |= 1u << i;
        for (int j = 0; j < size; j++) {
            if (next != 0) {
                next = (last + sev(-128, 127) + 256) % 256;
                if (j == 0 && next == 0) out.use_default_scaling_matrix_mask |= 1u << i;
            }
            last = next == 0 ? last : next;
            list[j] = (uint8_t)last;
        }
    }
}

// E.1.2
bool VulkanH264Decoder::hrd_parameters(StdVideoH264HrdParameters& hrd) {
    const uint32_t cnt = uev(31);
    hrd.cpb_cnt_minus1 = (uint8_t)cnt;
    hrd.bit_rate_scale = (uint8_t)u(4);
    hrd.cpb_size_scale = (uint8_t)u(4);
    for (uint32_t i = 0; i <= cnt; i++) {
        hrd.bit_rate_value_minus1[i] = ue();
        hrd.cpb_size_value_minus1[i] = ue();
        hrd.cbr_flag[i] = (uint8_t)u(1);
    }
    hrd.initial_cpb_removal_delay_length_minus1 = u(5);
    hrd.cpb_removal_delay_length_minus1 = u(5);
    hrd.dpb_output_delay_length_minus1 = u(5);
    hrd.time_offset_length = u(5);
    return !overrun();
}

// E.1.1. A broken VUI keeps what was read before the error.
bool VulkanH264Decoder::vui_parameters(H264Sps& sps) {
    StdVideoH264SequenceParameterSetVui& v = sps.vui;
    v.video_format = 5;
    v.colour_primaries = v.transfer_characteristics = v.matrix_coefficients = 2;
    if ((v.flags.aspect_ratio_info_present_flag = u(1))) {
        v.aspect_ratio_idc = (StdVideoH264AspectRatioIdc)u(8);
        if (v.aspect_ratio_idc == 255) {
            v.sar_width = (uint16_t)u(16);
            v.sar_height = (uint16_t)u(16);
        }
    }
    if ((v.flags.overscan_info_present_flag = u(1))) v.flags.overscan_appropriate_flag = u(1);
    if ((v.flags.video_signal_type_present_flag = u(1))) {
        v.video_format = (uint8_t)u(3);
        v.flags.video_full_range_flag = u(1);
        if ((v.flags.color_description_present_flag = u(1))) {
            v.colour_primaries = (uint8_t)u(8);
            v.transfer_characteristics = (uint8_t)u(8);
            v.matrix_coefficients = (uint8_t)u(8);
        }
    }
    if ((v.flags.chroma_loc_info_present_flag = u(1))) {
        v.chroma_sample_loc_type_top_field = (uint8_t)uev(5);
        v.chroma_sample_loc_type_bottom_field = (uint8_t)uev(5);
    }
    if ((v.flags.timing_info_present_flag = u(1))) {
        v.num_units_in_tick = u(32);
        v.time_scale = u(32);
        v.flags.fixed_frame_rate_flag = u(1);
    }
    v.flags.nal_hrd_parameters_present_flag = u(1);
    if (v.flags.nal_hrd_parameters_present_flag && !hrd_parameters(sps.hrd)) return false;
    v.flags.vcl_hrd_parameters_present_flag = u(1);
    if (v.flags.vcl_hrd_parameters_present_flag) {
        StdVideoH264HrdParameters vcl{};
        if (!hrd_parameters(vcl)) return false;
        if (!v.flags.nal_hrd_parameters_present_flag) sps.hrd = vcl;
    }
    if (v.flags.nal_hrd_parameters_present_flag || v.flags.vcl_hrd_parameters_present_flag) {
        v.pHrdParameters = &sps.hrd;
        u(1);  // low_delay_hrd_flag
    }
    u(1);  // pic_struct_present_flag
    if (u(1)) {  // bitstream_restriction_flag
        u(1);    // motion_vectors_over_pic_boundaries_flag
        uev(16); // max_bytes_per_pic_denom
        uev(16); // max_bits_per_mb_denom
        uev(16);
        uev(16);
        const uint32_t reorder = uev(16);
        const uint32_t buffering = uev(16);
        if (!overrun()) {
            v.flags.bitstream_restriction_flag = 1;
            v.max_num_reorder_frames = (uint8_t)reorder;
            v.max_dec_frame_buffering = (uint8_t)buffering;
        }
    }
    return !overrun();
}

// 7.3.2.1.1
void VulkanH264Decoder::sps_rbsp() {
    VkSharedBaseObj<H264Sps> sps(new H264Sps());
    const int profile = u(8);
    const int constraints = u(8);
    const int level = u(8);
    const uint32_t id = uev(31);

    sps->profile_idc = (StdVideoH264ProfileIdc)profile;
    sps->constraintFlags = constraints;
    sps->flags.constraint_set0_flag = (constraints >> 7) & 1;
    sps->flags.constraint_set1_flag = (constraints >> 6) & 1;
    sps->flags.constraint_set2_flag = (constraints >> 5) & 1;
    sps->flags.constraint_set3_flag = (constraints >> 4) & 1;
    sps->flags.constraint_set4_flag = (constraints >> 3) & 1;
    sps->flags.constraint_set5_flag = (constraints >> 2) & 1;
    sps->levelRaw = level;
    sps->level_idc = LevelEnum(level, sps->flags.constraint_set3_flag);
    sps->seq_parameter_set_id = (uint8_t)id;
    sps->chroma_format_idc = STD_VIDEO_H264_CHROMA_FORMAT_IDC_420;
    if (profile == 100 || profile == 110 || profile == 122 || profile == 244 || profile == 44 || profile == 83 ||
        profile == 86 || profile == 118 || profile == 128 || profile == 138 || profile == 139 || profile == 134 ||
        profile == 135) {
        const uint32_t chroma = uev(3);
        sps->chroma_format_idc = (StdVideoH264ChromaFormatIdc)chroma;
        if (chroma == 3) sps->flags.separate_colour_plane_flag = u(1);
        sps->bit_depth_luma_minus8 = (uint8_t)uev(6);
        sps->bit_depth_chroma_minus8 = (uint8_t)uev(6);
        sps->flags.qpprime_y_zero_transform_bypass_flag = u(1);
        if ((sps->flags.seq_scaling_matrix_present_flag = u(1))) {
            scaling_lists(sps->lists, chroma == 3 ? 12 : 8);
            sps->pScalingLists = &sps->lists;
        }
    }
    sps->log2_max_frame_num_minus4 = (uint8_t)uev(12);
    sps->pic_order_cnt_type = (StdVideoH264PocType)uev(2);
    if (sps->pic_order_cnt_type == 0) {
        sps->log2_max_pic_order_cnt_lsb_minus4 = (uint8_t)uev(12);
    } else if (sps->pic_order_cnt_type == 1) {
        sps->flags.delta_pic_order_always_zero_flag = u(1);
        sps->offset_for_non_ref_pic = se();
        sps->offset_for_top_to_bottom_field = se();
        const uint32_t n = uev(255);
        sps->num_ref_frames_in_pic_order_cnt_cycle = (uint8_t)n;
        for (uint32_t i = 0; i < n; i++) sps->offsets[i] = se();
        sps->pOffsetForRefFrame = sps->offsets;
    }
    sps->max_num_ref_frames = (uint8_t)uev(16);
    sps->flags.gaps_in_frame_num_value_allowed_flag = u(1);
    sps->pic_width_in_mbs_minus1 = uev(kMaxMbs - 1);
    sps->pic_height_in_map_units_minus1 = uev(kMaxMbs - 1);
    sps->flags.frame_mbs_only_flag = u(1);
    if (!sps->flags.frame_mbs_only_flag) sps->flags.mb_adaptive_frame_field_flag = u(1);
    sps->flags.direct_8x8_inference_flag = u(1);
    if ((sps->flags.frame_cropping_flag = u(1))) {
        sps->frame_crop_left_offset = uev(16 * kMaxMbs);
        sps->frame_crop_right_offset = uev(16 * kMaxMbs);
        sps->frame_crop_top_offset = uev(16 * kMaxMbs);
        sps->frame_crop_bottom_offset = uev(16 * kMaxMbs);
    }
    if (overrun()) {
        m_bPictureDropped = true;
        return;
    }
    if ((sps->flags.vui_parameters_present_flag = u(1))) {
        vui_parameters(*sps);
        sps->pSequenceParameterSetVui = &sps->vui;
    }
    m_spss[id] = sps;
}

// 7.3.2.2
void VulkanH264Decoder::pps_rbsp() {
    VkSharedBaseObj<H264Pps> pps(new H264Pps());
    const uint32_t id = uev(255);
    const uint32_t sps_id = uev(31);
    if (overrun() || !m_spss[sps_id]) {
        m_bPictureDropped = true;
        return;
    }
    pps->pic_parameter_set_id = (uint8_t)id;
    pps->seq_parameter_set_id = (uint8_t)sps_id;
    pps->flags.entropy_coding_mode_flag = u(1);
    pps->flags.bottom_field_pic_order_in_frame_present_flag = u(1);
    const uint32_t groups = uev(7);  // FMO is not supported by the hardware
    if (groups != 0 || overrun()) {
        m_ppss[id] = nullptr;
        m_bPictureDropped = true;
        return;
    }
    pps->num_ref_idx_l0_default_active_minus1 = (uint8_t)uev(31);
    pps->num_ref_idx_l1_default_active_minus1 = (uint8_t)uev(31);
    pps->flags.weighted_pred_flag = u(1);
    pps->weighted_bipred_idc = (StdVideoH264WeightedBipredIdc)u(2);
    pps->pic_init_qp_minus26 = (int8_t)sev(-62, 25);
    pps->pic_init_qs_minus26 = (int8_t)sev(-26, 25);
    pps->chroma_qp_index_offset = (int8_t)sev(-12, 12);
    pps->second_chroma_qp_index_offset = pps->chroma_qp_index_offset;
    pps->flags.deblocking_filter_control_present_flag = u(1);
    pps->flags.constrained_intra_pred_flag = u(1);
    pps->flags.redundant_pic_cnt_present_flag = u(1);
    if (more_rbsp_data()) {
        pps->flags.transform_8x8_mode_flag = u(1);
        if ((pps->flags.pic_scaling_matrix_present_flag = u(1))) {
            const int extra = m_spss[sps_id]->chroma_format_idc == 3 ? 6 : 2;
            scaling_lists(pps->lists, 6 + extra * (int)pps->flags.transform_8x8_mode_flag);
            pps->pScalingLists = &pps->lists;
        }
        pps->second_chroma_qp_index_offset = (int8_t)sev(-12, 12);
    }
    if (overrun()) {
        m_bPictureDropped = true;
        return;
    }
    m_ppss[id] = pps;
}

// ---------------------------------------------------------------- slice header

// 7.3.3, up to dec_ref_pic_marking().
bool VulkanH264Decoder::slice_header(Slice& s, int nal_ref_idc, int nal_unit_type) {
    memset(&s, 0, sizeof(s));
    s.nal_ref_idc = nal_ref_idc;
    s.idr = nal_unit_type == NAL_IDR;
    s.first_mb = (int)uev(kMaxMbs * kMaxMbs - 1);
    s.type = (int)uev(9) % 5;
    s.pps_id = (int)uev(255);
    if (overrun() || !m_ppss[s.pps_id] || !m_spss[m_ppss[s.pps_id]->seq_parameter_set_id]) return false;
    const H264Pps& pps = *m_ppss[s.pps_id];
    const H264Sps& sps = *m_spss[pps.seq_parameter_set_id];
    if (sps.flags.separate_colour_plane_flag) u(2);
    s.frame_num = (int)u(sps.log2_max_frame_num_minus4 + 4);
    if (!sps.flags.frame_mbs_only_flag) {
        s.field = u(1);
        if (s.field) s.bottom = u(1);
    }
    if (s.idr) s.idr_pic_id = uev(65535);
    if (sps.pic_order_cnt_type == 0) {
        s.poc_lsb = u(sps.log2_max_pic_order_cnt_lsb_minus4 + 4);
        if (pps.flags.bottom_field_pic_order_in_frame_present_flag && !s.field) s.delta_bottom = se();
    } else if (sps.pic_order_cnt_type == 1 && !sps.flags.delta_pic_order_always_zero_flag) {
        s.delta_poc[0] = se();
        if (pps.flags.bottom_field_pic_order_in_frame_present_flag && !s.field) s.delta_poc[1] = se();
    }
    if (pps.flags.redundant_pic_cnt_present_flag) s.redundant = (int)uev(127);

    if (s.type == SLICE_B) u(1);  // direct_spatial_mv_pred_flag
    uint32_t num[2] = {pps.num_ref_idx_l0_default_active_minus1, pps.num_ref_idx_l1_default_active_minus1};
    const int lists = s.type == SLICE_B ? 2 : (s.type == SLICE_P || s.type == SLICE_SP) ? 1 : 0;
    if (lists && u(1)) {  // num_ref_idx_active_override_flag
        num[0] = uev(31);
        if (lists == 2) num[1] = uev(31);
    }
    for (int l = 0; l < lists; l++) {
        if (!u(1)) continue;  // ref_pic_list_modification_flag
        for (int i = 0;; i++) {
            const uint32_t idc = uev(3);
            if (idc == 3) break;
            ue();
            if (i > 64 || overrun()) return false;
        }
    }
    if ((pps.flags.weighted_pred_flag && (s.type == SLICE_P || s.type == SLICE_SP)) ||
        (pps.weighted_bipred_idc == 1 && s.type == SLICE_B)) {
        const bool chroma = sps.chroma_format_idc != 0 && !sps.flags.separate_colour_plane_flag;
        uev(7);
        if (chroma) uev(7);
        for (int l = 0; l < lists; l++) {
            for (uint32_t i = 0; i <= num[l]; i++) {
                if (u(1)) { se(); se(); }
                if (chroma && u(1)) { se(); se(); se(); se(); }
                if (overrun()) return false;
            }
        }
    }
    if (nal_ref_idc != 0) {
        if (s.idr) {
            s.no_output_of_prior = u(1);
            s.long_term_reference = u(1);
        } else if ((s.adaptive = u(1))) {
            for (;;) {
                const uint32_t op = uev(6);
                if (op == 0) break;
                if (s.numMmco >= MAX_MMCO || overrun()) return false;
                Mmco& m = s.mmco[s.numMmco++];
                m.op = op;
                if (op == 1 || op == 3) m.diff = uev(1 << 17);
                if (op == 2) m.idx = uev(64);
                if (op == 3 || op == 6) m.idx = uev(16);
                if (op == 4) m.idx = uev(17);
                if (op == 5) s.mmco5 = 1;
            }
        }
    }
    return !overrun();
}

// 7.4.1.2.4: does this slice start another picture than m_slh?
bool VulkanH264Decoder::IsPictureBoundary(int32_t rbsp_size) {
    if (rbsp_size < 2 || !m_picActive) return false;
    u(1);
    const int nal_ref_idc = u(2);
    const int type = u(5);
    if (type != NAL_SLICE && type != NAL_IDR) return false;
    Slice s;
    if (!slice_header(s, nal_ref_idc, type)) return false;
    return s.pps_id != m_slh.pps_id || s.frame_num != m_slh.frame_num || s.field != m_slh.field ||
           s.bottom != m_slh.bottom || !s.nal_ref_idc != !m_slh.nal_ref_idc || s.idr != m_slh.idr ||
           (s.idr && s.idr_pic_id != m_slh.idr_pic_id) || s.poc_lsb != m_slh.poc_lsb ||
           s.delta_bottom != m_slh.delta_bottom || s.delta_poc[0] != m_slh.delta_poc[0] ||
           s.delta_poc[1] != m_slh.delta_poc[1];
}

int32_t VulkanH264Decoder::ParseNalUnit() {
    if (u(1)) return NALU_DISCARD;  // forbidden_zero_bit
    const int nal_ref_idc = u(2);
    switch (const int type = u(5)) {
    case NAL_SLICE:
    case NAL_IDR: {
        Slice s;
        if (!slice_header(s, nal_ref_idc, type)) {
            m_bPictureDropped = true;
            return NALU_DISCARD;
        }
        if (s.redundant) return NALU_DISCARD;
        if (!m_picActive && !StartPicture(s)) {
            m_bPictureDropped = true;
            return NALU_DISCARD;
        }
        // All slices of a picture use the parameter sets of the first one.
        if (s.pps_id != m_slh.pps_id || s.field != m_slh.field) return NALU_DISCARD;
        if (s.type != SLICE_I && s.type != SLICE_SI) m_intra = false;
        return NALU_SLICE;
    }
    case NAL_SPS:
        sps_rbsp();
        break;
    case NAL_PPS:
        pps_rbsp();
        break;
    default:
        break;  // SEI, AUD, SVC/MVC NAL units (base view only), ...
    }
    return NALU_DISCARD;
}

// ---------------------------------------------------------------- DPB

void VulkanH264Decoder::Free(Entry& e) {
    if (e.pic) {
        if (e.output) forget_picture(e.pic);
        e.pic->Release();
    }
    e = Entry{};
}

void VulkanH264Decoder::RemoveUnused() {
    for (int i = 0; i < DPB; i++) {
        Entry& e = m_dpb[i];
        if (e.used && !e.output && !e.ref[0] && !e.ref[1] && i != m_firstField && i != m_curIdx) Free(e);
    }
}

int VulkanH264Decoder::UsedEntries() const {
    int n = 0;
    for (const Entry& e : m_dpb) n += e.used;
    return n;
}

int32_t VulkanH264Decoder::OutputPoc(const Entry& e) const {
    if (e.fields == 3) return std::min(e.poc[0], e.poc[1]);
    return e.poc[e.fields == 2];
}

// C.4.5.3: show the waiting frame with the smallest POC.
bool VulkanH264Decoder::Bump() {
    int best = -1;
    for (int i = 0; i < DPB; i++) {
        const Entry& e = m_dpb[i];
        if (!e.used || !e.output || Waiting(i)) continue;
        if (best < 0 || OutputPoc(e) < OutputPoc(m_dpb[best]) ||
            (OutputPoc(e) == OutputPoc(m_dpb[best]) && e.order < m_dpb[best].order)) {
            best = i;
        }
    }
    if (best < 0) return false;
    display_picture(m_dpb[best].pic);
    m_dpb[best].output = false;
    RemoveUnused();
    return true;
}

void VulkanH264Decoder::BumpAll() {
    while (Bump()) {
    }
}

void VulkanH264Decoder::Reorder() {
    for (;;) {
        int waiting = 0;
        for (int i = 0; i < DPB; i++) waiting += m_dpb[i].used && m_dpb[i].output && !Waiting(i);
        if (waiting <= m_reorder || !Bump()) return;
    }
}

void VulkanH264Decoder::FlushDisplay() { BumpAll(); }

// An empty entry; drops the oldest reference if a broken stream filled the DPB.
int VulkanH264Decoder::FreeEntry() {
    for (;;) {
        for (int i = 0; i < DPB; i++) {
            if (!m_dpb[i].used) return i;
        }
        if (Bump()) continue;
        int old = -1;
        for (int i = 0; i < DPB; i++) {
            if (i != m_firstField && (old < 0 || m_dpb[i].order < m_dpb[old].order)) old = i;
        }
        Free(m_dpb[old]);
    }
}

void VulkanH264Decoder::ReleaseAll() {
    for (Entry& e : m_dpb) Free(e);
    if (m_cur.pic) m_cur.pic->Release();
    m_cur = Entry{};
    m_curIdx = m_firstField = -1;
    m_picActive = false;
}

void VulkanH264Decoder::ResetState() {
    ReleaseAll();
    m_maxLongTermFrameIdx = -1;
    m_prevRefFrameNum = m_prevFrameNum = m_prevFrameNumOffset = 0;
    m_prevPocMsb = m_prevPocLsb = 0;
    m_started = false;
}

void VulkanH264Decoder::InitParser() {
    m_bEmulBytesPresent = true;
    ResetState();
}

void VulkanH264Decoder::ResetPictures() { ResetState(); }

void VulkanH264Decoder::DropUnpaired() {
    if (m_firstField < 0) return;
    Entry& f = m_dpb[m_firstField];
    if (f.output) forget_picture(f.pic);
    f.output = false;
    m_firstField = -1;
}

void VulkanH264Decoder::EndOfStream() {
    DropUnpaired();
    BumpAll();
    ResetState();
}

void VulkanH264Decoder::AbandonPicture() {
    if (!m_picActive) return;
    if (m_cur.pic) m_cur.pic->Release();
    m_cur = Entry{};
    m_curIdx = -1;
    m_picActive = false;
}

// Activates the SPS: tells the client about the format and sizes the DPB.
bool VulkanH264Decoder::StartSequence(const H264Sps& sps, const Slice& s) {
    const int width = (int)(sps.pic_width_in_mbs_minus1 + 1) * 16;
    const int height = (int)(sps.pic_height_in_map_units_minus1 + 1) * (2 - sps.flags.frame_mbs_only_flag) * 16;
    const int chroma = sps.flags.separate_colour_plane_flag ? 0 : sps.chroma_format_idc;
    const int cropX = (chroma == 1 || chroma == 2) ? 2 : 1;
    const int cropY = (chroma == 1 ? 2 : 1) * (2 - sps.flags.frame_mbs_only_flag);
    int64_t dispW = width - (int64_t)cropX * (sps.frame_crop_left_offset + sps.frame_crop_right_offset);
    int64_t dispH = height - (int64_t)cropY * (sps.frame_crop_top_offset + sps.frame_crop_bottom_offset);
    if (dispW <= 0) dispW = width;
    if (dispH <= 0) dispH = height;

    int dpbSize = std::max(MaxDpbFrames(sps), 1);
    const int profile = sps.profile_idc;
    const bool intraProfile = ((sps.constraintFlags >> 4) & 1) &&
                              (profile == 44 || profile == 86 || profile == 100 || profile == 110 ||
                               profile == 122 || profile == 244);
    int reorder = intraProfile ? 0 : dpbSize;
    if (sps.vui.flags.bitstream_restriction_flag) {
        dpbSize = sps.vui.max_dec_frame_buffering;
        reorder = sps.vui.max_num_reorder_frames;
    }
    dpbSize = std::max({dpbSize, (int)sps.max_num_ref_frames, 1});
    dpbSize = std::min(dpbSize, 16);
    reorder = std::min(reorder, dpbSize);
    if (sps.pic_order_cnt_type == 2) reorder = 0;

    VkParserSequenceInfo nvsi = m_ExtSeqInfo;
    nvsi.eCodec = VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR;
    nvsi.frameRate = NV_FRAME_RATE_UNKNOWN;
    nvsi.bProgSeq = sps.flags.frame_mbs_only_flag;
    nvsi.nCodedWidth = width;
    nvsi.nCodedHeight = height;
    nvsi.nMaxWidth = width;
    nvsi.nMaxHeight = height;
    nvsi.nDisplayWidth = (int)dispW;
    nvsi.nDisplayHeight = (int)dispH;
    nvsi.nChromaFormat = (uint8_t)sps.chroma_format_idc;
    nvsi.uBitDepthLumaMinus8 = sps.bit_depth_luma_minus8;
    nvsi.uBitDepthChromaMinus8 = sps.bit_depth_chroma_minus8;
    nvsi.lDARWidth = (int)dispW;
    nvsi.lDARHeight = (int)dispH;
    nvsi.lVideoFormat = VideoFormatUnspecified;
    nvsi.lColorPrimaries = nvsi.lTransferCharacteristics = nvsi.lMatrixCoefficients = 2;
    if (sps.flags.vui_parameters_present_flag) {
        const StdVideoH264SequenceParameterSetVui& v = sps.vui;
        if (v.flags.video_signal_type_present_flag) {
            nvsi.lVideoFormat = v.video_format;
            nvsi.uVideoFullRange = v.flags.video_full_range_flag;
            nvsi.lColorPrimaries = v.colour_primaries;
            nvsi.lTransferCharacteristics = v.transfer_characteristics;
            nvsi.lMatrixCoefficients = v.matrix_coefficients;
        }
        if (v.flags.timing_info_present_flag && v.num_units_in_tick && v.num_units_in_tick < (1u << 31) &&
            v.time_scale < (1u << 31) && v.time_scale > v.num_units_in_tick) {
            nvsi.frameRate = PackFrameRate((v.time_scale + 1) >> 1, v.num_units_in_tick);
        }
    }
    nvsi.nMinNumDpbSlots = dpbSize + 1;
    nvsi.nMinNumDecodeSurfaces = std::min(dpbSize + 4, 32);
    nvsi.codecProfile = sps.profile_idc;

    // Everything decoded with another format leaves before the client hears of it.
    const bool changed = !m_started || nvsi.nCodedWidth != m_PrevSeqInfo.nCodedWidth ||
                         nvsi.nCodedHeight != m_PrevSeqInfo.nCodedHeight ||
                         nvsi.nChromaFormat != m_PrevSeqInfo.nChromaFormat ||
                         nvsi.uBitDepthLumaMinus8 != m_PrevSeqInfo.uBitDepthLumaMinus8 ||
                         nvsi.codecProfile != m_PrevSeqInfo.codecProfile || nvsi.nMinNumDpbSlots != m_PrevSeqInfo.nMinNumDpbSlots;
    if (changed && m_started) {
        m_firstField = -1;
        BumpAll();
        ReleaseAll();
    }
    if (!init_sequence(&nvsi)) {
        ReleaseAll();
        m_started = false;
        return false;
    }
    m_dpbSize = dpbSize;
    m_reorder = reorder;
    m_started = true;
    return true;
}

// 8.2.5.3
void VulkanH264Decoder::SlidingWindow() {
    const int maxRefs = std::max<int>(m_sps->max_num_ref_frames, 1);
    for (;;) {
        int numShort = 0, numLong = 0, oldest = -1, oldestWrap = 0;
        for (int i = 0; i < DPB; i++) {
            const Entry& e = m_dpb[i];
            if (!e.used || i == m_curIdx) continue;
            if (e.ref[0] == LONG_TERM || e.ref[1] == LONG_TERM) {
                numLong++;
            } else if (e.ref[0] || e.ref[1]) {
                numShort++;
                const int max = 1 << (m_sps->log2_max_frame_num_minus4 + 4);
                const int wrap = e.frame_num > m_slh.frame_num ? e.frame_num - max : e.frame_num;
                if (oldest < 0 || wrap < oldestWrap) {
                    oldest = i;
                    oldestWrap = wrap;
                }
            }
        }
        if (numShort + numLong < maxRefs) return;
        if (oldest < 0) {  // only long-term frames: a broken stream
            for (int i = 0; i < DPB; i++) {
                if (m_dpb[i].used && i != m_curIdx && (m_dpb[i].ref[0] || m_dpb[i].ref[1]) &&
                    (oldest < 0 || m_dpb[i].order < m_dpb[oldest].order)) {
                    oldest = i;
                }
            }
            if (oldest < 0) return;
        }
        m_dpb[oldest].ref[0] = m_dpb[oldest].ref[1] = UNUSED;
    }
}

// 8.2.5.2: the frames a sender has dropped on purpose.
void VulkanH264Decoder::FrameNumGap(const Slice& s) {
    const int max = 1 << (m_sps->log2_max_frame_num_minus4 + 4);
    if (s.frame_num == m_prevRefFrameNum || s.frame_num == (m_prevRefFrameNum + 1) % max) return;
    int num = (m_prevRefFrameNum + 1) % max;
    // Only the last max_num_ref_frames of them can still matter.
    const int keep = std::max<int>(m_sps->max_num_ref_frames, 1);
    if ((s.frame_num - num + max) % max > keep) num = (s.frame_num - keep + max) % max;
    for (int n = 0; num != s.frame_num && n <= keep; n++, num = (num + 1) % max) {
        Slice gap{};
        gap.frame_num = num;
        gap.nal_ref_idc = 1;
        m_slh = gap;
        SlidingWindow();
        RemoveUnused();
        while (UsedEntries() >= m_dpbSize && Bump()) {
        }
        Entry& e = m_dpb[FreeEntry()];
        e.used = true;
        e.nonExisting = true;
        e.fields = 3;
        e.ref[0] = e.ref[1] = SHORT_TERM;
        e.frame_num = num;
        e.order = ++m_order;
        if (m_sps->pic_order_cnt_type != 0) {
            int off, msb;
            ComputePoc(gap, e.poc, off, msb);
            m_prevFrameNumOffset = off;
        }
        m_prevFrameNum = num;
        m_prevRefFrameNum = num;
    }
}

// 8.2.1
void VulkanH264Decoder::ComputePoc(const Slice& s, int32_t poc[2], int& frameNumOffset, int& pocMsb) const {
    const H264Sps& sps = *m_sps;
    const int maxFrameNum = 1 << (sps.log2_max_frame_num_minus4 + 4);
    int64_t top = 0, bottom = 0;
    frameNumOffset = 0;
    pocMsb = 0;
    if (sps.pic_order_cnt_type == 0) {
        const int maxLsb = 1 << (sps.log2_max_pic_order_cnt_lsb_minus4 + 4);
        const int prevMsb = s.idr ? 0 : m_prevPocMsb;
        const int prevLsb = s.idr ? 0 : m_prevPocLsb;
        int64_t msb = prevMsb;
        if ((int)s.poc_lsb < prevLsb && prevLsb - (int)s.poc_lsb >= maxLsb / 2) msb += maxLsb;
        else if ((int)s.poc_lsb > prevLsb && (int)s.poc_lsb - prevLsb > maxLsb / 2) msb -= maxLsb;
        msb = std::clamp<int64_t>(msb, INT32_MIN, INT32_MAX);
        pocMsb = (int)msb;
        top = msb + s.poc_lsb;
        bottom = s.field ? top : top + s.delta_bottom;
    } else {
        if (!s.idr) {
            frameNumOffset = m_prevFrameNum > s.frame_num ? m_prevFrameNumOffset + maxFrameNum : m_prevFrameNumOffset;
            frameNumOffset = std::min(frameNumOffset, 1 << 30);
        }
        if (sps.pic_order_cnt_type == 1) {
            const int cycle = sps.num_ref_frames_in_pic_order_cnt_cycle;
            int64_t abs = cycle ? (int64_t)frameNumOffset + s.frame_num : 0;
            if (!s.nal_ref_idc && abs > 0) abs--;
            int64_t expected = 0;
            if (abs > 0) {
                int64_t perCycle = 0, partial = 0;
                for (int i = 0; i < cycle; i++) perCycle += sps.offsets[i];
                for (int i = 0; i <= (abs - 1) % cycle; i++) partial += sps.offsets[i];
                perCycle = std::clamp<int64_t>(perCycle, -(1ll << 32), 1ll << 32);  // keeps the product in 64 bits
                expected = (abs - 1) / cycle * perCycle + partial;
            }
            if (!s.nal_ref_idc) expected += sps.offset_for_non_ref_pic;
            if (!s.field) {
                top = expected + s.delta_poc[0];
                bottom = top + sps.offset_for_top_to_bottom_field + s.delta_poc[1];
            } else if (!s.bottom) {
                top = bottom = expected + s.delta_poc[0];
            } else {
                top = bottom = expected + sps.offset_for_top_to_bottom_field + s.delta_poc[0];
            }
        } else {
            const int64_t t = s.idr ? 0 : 2 * ((int64_t)frameNumOffset + s.frame_num) - !s.nal_ref_idc;
            top = bottom = t;
        }
    }
    poc[0] = (int32_t)std::clamp<int64_t>(top, INT32_MIN, INT32_MAX);
    poc[1] = (int32_t)std::clamp<int64_t>(bottom, INT32_MIN, INT32_MAX);
}

// First slice of a picture.
bool VulkanH264Decoder::StartPicture(const Slice& s) {
    // Is this the second field of the frame decoded last?
    bool second = m_firstField >= 0 && s.field && !s.idr && !s.mmco5;
    if (second) {
        const Entry& f = m_dpb[m_firstField];
        second = f.fields == (s.bottom ? 1 : 2) && f.frame_num == s.frame_num && m_sps &&
                 m_ppss[s.pps_id]->seq_parameter_set_id == m_sps->seq_parameter_set_id;
    }
    m_pps = m_ppss[s.pps_id];
    if (!second) {
        DropUnpaired();  // an unpaired field is never shown
        m_sps = m_spss[m_pps->seq_parameter_set_id];
        if (!StartSequence(*m_sps, s)) return false;
    }
    m_slh = s;
    m_intra = true;
    m_secondField = second;

    if (!second) {
        if (s.idr) {
            m_prevRefFrameNum = 0;
        } else if (m_sps->flags.gaps_in_frame_num_value_allowed_flag && m_started && UsedEntries()) {
            FrameNumGap(s);
            m_slh = s;
        } else if (!m_sps->flags.gaps_in_frame_num_value_allowed_flag && m_started && s.type % 5 == 2 &&
                   s.frame_num != ((m_prevRefFrameNum + 1) & ((1 << (m_sps->log2_max_frame_num_minus4 + 4)) - 1))) {
            // Entered at an open-GOP I picture: the frames from before the jump must not be referenced.
            // (FFmpeg gets there by filling the frame_num gap until they slide out.)
            for (Entry& e : m_dpb) e.ref[0] = e.ref[1] = UNUSED;
        }
    }

    int32_t poc[2];
    ComputePoc(s, poc, m_curFrameNumOffset, m_curPocMsb);

    m_cur = Entry{};
    if (second) {
        m_curIdx = m_firstField;
        const Entry& f = m_dpb[m_curIdx];
        m_cur = f;
        f.pic->AddRef();
        m_cur.fields = 3;
        m_cur.poc[s.bottom] = poc[s.bottom];
    } else {
        m_curIdx = -1;
        VkPicIf* pic = nullptr;
        if (!m_pClient->AllocPictureBuffer(&pic) || !pic) return false;
        m_cur.pic = pic;
        m_cur.used = true;
        m_cur.fields = s.field ? (s.bottom ? 2 : 1) : 3;
        m_cur.fieldPic = s.field;
        if (!s.field || !s.bottom) m_cur.poc[0] = poc[0];
        if (!s.field || s.bottom) m_cur.poc[1] = poc[1];
        m_cur.frame_num = s.frame_num;
        m_cur.order = ++m_order;
    }
    m_picActive = true;
    return true;
}

bool VulkanH264Decoder::BeginPicture(VkParserPictureData* pd) {
    if (!m_picActive || !m_cur.pic) return false;
    const H264Sps& sps = *m_sps;
    const Slice& s = m_slh;
    VkParserH264PictureData& h = pd->CodecSpecific.h264;

    pd->PicWidthInMbs = sps.pic_width_in_mbs_minus1 + 1;
    pd->FrameHeightInMbs = (2 - sps.flags.frame_mbs_only_flag) * (sps.pic_height_in_map_units_minus1 + 1);
    pd->pCurrPic = m_cur.pic;
    pd->field_pic_flag = s.field;
    pd->bottom_field_flag = s.bottom;
    pd->second_field = m_secondField;
    pd->top_field_first = s.field ? (int)(m_secondField == !!s.bottom) : m_cur.poc[0] <= m_cur.poc[1];
    pd->progressive_frame = !s.field && (sps.flags.frame_mbs_only_flag || m_cur.poc[0] == m_cur.poc[1]);
    pd->ref_pic_flag = s.nal_ref_idc != 0;
    pd->intra_pic_flag = m_intra;
    pd->repeat_first_field = 0;
    pd->picture_order_count = OutputPoc(m_cur);
    pd->chroma_format = sps.chroma_format_idc;

    h.pStdSps = m_sps.Get();
    h.pStdPps = m_pps.Get();
    h.pic_parameter_set_id = m_pps->pic_parameter_set_id;
    h.seq_parameter_set_id = sps.seq_parameter_set_id;
    h.frame_num = s.frame_num;
    h.idr_pic_id = (uint16_t)s.idr_pic_id;
    h.IdrPicFlag = (uint8_t)s.idr;
    h.CurrFieldOrderCnt[0] = m_cur.poc[0];
    h.CurrFieldOrderCnt[1] = m_cur.poc[1];

    int n = 0;
    for (int i = 0; i < DPB && n < 16 + 1; i++) {
        const Entry& e = m_dpb[i];
        // An IDR picture references nothing.
        if (!e.used || (!e.ref[0] && !e.ref[1]) || (s.idr && !m_secondField)) continue;
        VkParserH264DpbEntry& d = h.dpb[n++];
        d.pPicBuf = e.pic;
        d.used_for_reference = (e.ref[0] ? 1 : 0) | (e.ref[1] ? 2 : 0);
        d.is_long_term = e.ref[0] == LONG_TERM || e.ref[1] == LONG_TERM;
        d.not_existing = e.nonExisting;
        d.field_picture = e.fieldPic;
        d.FrameIdx = d.is_long_term ? e.longIdx : e.frame_num;
        d.FieldOrderCnt[0] = e.poc[0];
        d.FieldOrderCnt[1] = e.poc[1];
    }
    return true;
}

// 8.2.5: reference marking after the current picture was decoded. m_cur holds it.
void VulkanH264Decoder::Mark(const Slice& s) {
    const int maxFrameNum = 1 << (m_sps->log2_max_frame_num_minus4 + 4);
    const uint8_t bits = s.field ? (s.bottom ? 2 : 1) : 3;
    auto markCur = [&](int how) {
        if (bits & 1) m_cur.ref[0] = (uint8_t)how;
        if (bits & 2) m_cur.ref[1] = (uint8_t)how;
    };
    if (s.idr) {
        for (Entry& e : m_dpb) e.ref[0] = e.ref[1] = UNUSED;
        m_maxLongTermFrameIdx = s.long_term_reference ? 0 : -1;
        m_cur.longIdx = 0;
        markCur(s.long_term_reference ? LONG_TERM : SHORT_TERM);
        return;
    }
    if (!s.adaptive) {
        // The second field of a short-term first field needs no room.
        if (!(m_secondField && (m_cur.ref[0] == SHORT_TERM || m_cur.ref[1] == SHORT_TERM))) SlidingWindow();
        markCur(SHORT_TERM);
        return;
    }

    // Visits every reference field with its picture number (8.2.4.1).
    const int curPicNum = s.field ? 2 * s.frame_num + 1 : s.frame_num;
    auto find = [&](int how, int num, int& entry, uint8_t& mask) {
        for (int i = 0; i <= DPB; i++) {
            const bool isCur = i == DPB;
            if (!isCur && (!m_dpb[i].used || i == m_curIdx)) continue;
            if (isCur && !m_secondField) continue;
            const Entry& e = isCur ? m_cur : m_dpb[i];
            const int wrap = e.frame_num > s.frame_num ? e.frame_num - maxFrameNum : e.frame_num;
            const int base = how == SHORT_TERM ? wrap : e.longIdx;
            if (!s.field) {
                if (e.ref[0] == how && e.ref[1] == how && base == num) {
                    entry = i;
                    mask = 3;
                    return true;
                }
                continue;
            }
            for (int f = 0; f < 2; f++) {
                if (e.ref[f] == how && 2 * base + (f == s.bottom) == num) {
                    entry = i;
                    mask = (uint8_t)(1 << f);
                    return true;
                }
            }
        }
        return false;
    };
    auto at = [&](int i) -> Entry& { return i == DPB ? m_cur : m_dpb[i]; };
    auto set = [&](Entry& e, uint8_t mask, int how) {
        if (mask & 1) e.ref[0] = (uint8_t)how;
        if (mask & 2) e.ref[1] = (uint8_t)how;
    };
    auto dropLong = [&](auto&& match, int keep) {
        for (int i = 0; i <= DPB; i++) {
            if (i == keep || (i < DPB && (!m_dpb[i].used || i == m_curIdx))) continue;
            Entry& e = at(i);
            if ((e.ref[0] == LONG_TERM || e.ref[1] == LONG_TERM) && match(e.longIdx)) {
                if (e.ref[0] == LONG_TERM) e.ref[0] = UNUSED;
                if (e.ref[1] == LONG_TERM) e.ref[1] = UNUSED;
            }
        }
    };

    bool curLong = false;
    for (int k = 0; k < s.numMmco; k++) {
        const Mmco& m = s.mmco[k];
        int i = -1;
        uint8_t mask = 0;
        switch (m.op) {
        case 1:
            if (find(SHORT_TERM, curPicNum - (int)(m.diff + 1), i, mask)) set(at(i), mask, UNUSED);
            break;
        case 2:
            if (find(LONG_TERM, (int)m.idx, i, mask)) set(at(i), mask, UNUSED);
            break;
        case 3:
            if ((int)m.idx <= m_maxLongTermFrameIdx && find(SHORT_TERM, curPicNum - (int)(m.diff + 1), i, mask)) {
                dropLong([&](int idx) { return idx == (int)m.idx; }, i);
                at(i).longIdx = (int)m.idx;
                set(at(i), mask, LONG_TERM);
            }
            break;
        case 4:
            m_maxLongTermFrameIdx = (int)m.idx - 1;
            dropLong([&](int idx) { return idx > m_maxLongTermFrameIdx; }, -1);
            break;
        case 5:
            for (int j = 0; j < DPB; j++) {
                if (j != m_curIdx) m_dpb[j].ref[0] = m_dpb[j].ref[1] = UNUSED;
            }
            m_maxLongTermFrameIdx = -1;
            break;
        case 6:
            if ((int)m.idx <= m_maxLongTermFrameIdx) {
                dropLong([&](int idx) { return idx == (int)m.idx; }, DPB);
                m_cur.longIdx = (int)m.idx;
                markCur(LONG_TERM);
                curLong = true;
            }
            break;
        }
    }
    if (!curLong) markCur(SHORT_TERM);

    // A conforming stream keeps within max_num_ref_frames; a broken one is cut.
    for (;;) {
        int refs = 0, oldest = -1;
        for (int i = 0; i < DPB; i++) {
            if (!m_dpb[i].used || i == m_curIdx || (!m_dpb[i].ref[0] && !m_dpb[i].ref[1])) continue;
            refs++;
            if (oldest < 0 || m_dpb[i].order < m_dpb[oldest].order) oldest = i;
        }
        if (oldest < 0 || refs < std::max<int>(m_sps->max_num_ref_frames, 1)) break;
        m_dpb[oldest].ref[0] = m_dpb[oldest].ref[1] = UNUSED;
    }
}

// Puts m_cur into the DPB (C.4) and shows what is due.
void VulkanH264Decoder::Store() {
    const Slice& s = m_slh;
    if (m_secondField) {
        Entry& e = m_dpb[m_curIdx];
        const bool output = e.output;
        e.pic->Release();  // m_cur holds its own reference
        e = m_cur;
        e.output = output;
        m_cur = Entry{};
        m_curIdx = m_firstField = -1;
        RemoveUnused();
        while (UsedEntries() > m_dpbSize && Bump()) {
        }
        Reorder();
        return;
    }
    RemoveUnused();
    const bool field = s.field != 0;
    while (UsedEntries() >= m_dpbSize) {
        // A non-reference picture due first is shown without being stored.
        if (!s.nal_ref_idc) {
            bool lowest = true;
            for (const Entry& e : m_dpb) lowest = lowest && !(e.used && e.output && OutputPoc(e) <= OutputPoc(m_cur));
            if (lowest && field) break;  // held over the DPB size until its second field completes the frame
            if (lowest) {
                display_picture(m_cur.pic);
                m_cur.pic->Release();
                m_cur = Entry{};
                return;
            }
        }
        if (!Bump()) break;
    }
    const int i = FreeEntry();
    m_dpb[i] = m_cur;
    m_dpb[i].output = true;
    m_cur = Entry{};
    if (field) m_firstField = i;
    Reorder();
}

void VulkanH264Decoder::EndPicture() {
    if (!m_picActive || !m_cur.pic) return;
    const Slice s = m_slh;
    const bool newSequence = !m_secondField && (s.idr || s.mmco5);
    if (newSequence) {
        // Earlier pictures leave before this one. no_output_of_prior_pics_flag is ignored, as FFmpeg does:
        // the caller expects a picture for every sample.
        BumpAll();
    }
    if (s.nal_ref_idc) Mark(s);

    int frameNumOffset = m_curFrameNumOffset;
    int frameNum = s.frame_num;
    if (s.mmco5) {
        // 8.2.1: the picture counts as frame 0 from here on.
        const int32_t t = s.field ? m_cur.poc[s.bottom] : std::min(m_cur.poc[0], m_cur.poc[1]);
        m_cur.poc[0] = (int32_t)std::clamp<int64_t>((int64_t)m_cur.poc[0] - t, INT32_MIN, INT32_MAX);
        m_cur.poc[1] = (int32_t)std::clamp<int64_t>((int64_t)m_cur.poc[1] - t, INT32_MIN, INT32_MAX);
        m_cur.frame_num = frameNum = 0;
        frameNumOffset = 0;
        m_curPocMsb = 0;
    }
    if (s.nal_ref_idc) {
        m_prevRefFrameNum = frameNum;
        m_prevPocMsb = s.mmco5 ? 0 : m_curPocMsb;
        m_prevPocLsb = s.mmco5 ? (s.bottom ? 0 : m_cur.poc[0]) : (int)s.poc_lsb;
    }
    m_prevFrameNum = frameNum;
    m_prevFrameNumOffset = frameNumOffset;
    Store();
    m_picActive = false;
}
