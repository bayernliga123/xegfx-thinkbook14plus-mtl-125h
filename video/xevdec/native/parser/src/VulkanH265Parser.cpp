/*
 * Copyright 2021 - 2023 NVIDIA Corporation.
 * Licensed under the Apache License, Version 2.0.
 */
// XEV: rewritten from ITU-T H.265. See VulkanH265Decoder.h.
#include <algorithm>
#include <cstring>

#include "VulkanH265Decoder.h"
#include "nvVulkanVideoUtils.h"

const char* const H265Vps::kClass = "h265VpsVideoPictureParametersSet";
const char* const H265Sps::kClass = "h265SpsVideoPictureParametersSet";
const char* const H265Pps::kClass = "h265PpsVideoPictureParametersSet";

namespace {
enum {
    NAL_RADL_N = 6, NAL_RASL_N = 8, NAL_RASL_R = 9, NAL_BLA_W_LP = 16, NAL_IDR_W_RADL = 19, NAL_IDR_N_LP = 20,
    NAL_CRA = 21, NAL_IRAP_LAST = 23, NAL_VPS = 32, NAL_SPS = 33, NAL_PPS = 34, NAL_EOS = 36,
};
const int kMaxDimension = 16384;

bool IsIrap(int t) { return t >= NAL_BLA_W_LP && t <= NAL_IRAP_LAST; }
bool IsIdr(int t) { return t == NAL_IDR_W_RADL || t == NAL_IDR_N_LP; }
bool IsVcl(int t) { return t <= 9 || (t >= NAL_BLA_W_LP && t <= NAL_CRA); }

int CeilLog2(uint32_t v) {
    int n = 0;
    while (n < 31 && (1u << n) < v) n++;
    return n;
}

StdVideoH265LevelIdc LevelEnum(int level) {
    static const int kLevels[] = {30, 60, 63, 90, 93, 120, 123, 150, 153, 156, 180, 183, 186};
    for (int i = 0; i < 13; i++) {
        if (level <= kLevels[i]) return (StdVideoH265LevelIdc)i;
    }
    return STD_VIDEO_H265_LEVEL_IDC_6_2;
}

// Tables 7-5 and 7-6, in up-right diagonal order.
const uint8_t kDefault8x8[2][64] = {
    {16,16,16,16,16,16,16,16,16,16,17,16,17,16,17,18,17,18,18,17,18,21,19,20,21,20,19,21,24,22,22,24,
     24,22,22,24,25,25,27,30,27,25,25,29,31,35,35,31,29,36,41,44,41,36,47,54,54,47,65,70,65,88,88,115},
    {16,16,16,16,16,16,16,16,16,16,17,17,17,17,17,18,18,18,18,18,18,20,20,20,20,20,20,20,24,24,24,24,
     24,24,24,24,25,25,25,25,25,25,25,28,28,28,28,28,28,33,33,33,33,33,41,41,41,41,54,54,54,71,71,91}};

uint8_t* List(StdVideoH265ScalingLists& s, int sizeId, int m) {
    switch (sizeId) {
    case 0: return s.ScalingList4x4[m];
    case 1: return s.ScalingList8x8[m];
    case 2: return s.ScalingList16x16[m];
    default: return s.ScalingList32x32[m];
    }
}

void DefaultList(StdVideoH265ScalingLists& s, int sizeId, int m) {
    uint8_t* list = List(s, sizeId, m);
    if (sizeId == 0) memset(list, 16, 16);
    else memcpy(list, kDefault8x8[m >= (sizeId == 3 ? 1 : 3)], 64);
    if (sizeId == 2) s.ScalingListDCCoef16x16[m] = 16;
    if (sizeId == 3) s.ScalingListDCCoef32x32[m] = 16;
}

void DefaultLists(StdVideoH265ScalingLists& s) {
    for (int sizeId = 0; sizeId < 4; sizeId++) {
        for (int m = 0; m < (sizeId == 3 ? 2 : 6); m++) DefaultList(s, sizeId, m);
    }
}
}  // namespace

// ---------------------------------------------------------------- parameter sets

// 7.3.3
void VulkanH265Decoder::profile_tier_level(StdVideoH265ProfileTierLevel& ptl, int maxSubLayersMinus1) {
    u(2);  // general_profile_space
    ptl.flags.general_tier_flag = u(1);
    ptl.general_profile_idc = (StdVideoH265ProfileIdc)u(5);
    u(32);  // general_profile_compatibility_flag
    ptl.flags.general_progressive_source_flag = u(1);
    ptl.flags.general_interlaced_source_flag = u(1);
    ptl.flags.general_non_packed_constraint_flag = u(1);
    ptl.flags.general_frame_only_constraint_flag = u(1);
    u(32);
    u(12);
    ptl.general_level_idc = LevelEnum(u(8));
    int profile[8] = {}, level[8] = {};
    for (int i = 0; i < maxSubLayersMinus1; i++) {
        profile[i] = u(1);
        level[i] = u(1);
    }
    if (maxSubLayersMinus1 > 0) {
        for (int i = maxSubLayersMinus1; i < 8; i++) u(2);
    }
    for (int i = 0; i < maxSubLayersMinus1; i++) {
        if (profile[i]) {
            u(32);
            u(32);
            u(24);
        }
        if (level[i]) u(8);
    }
}

void VulkanH265Decoder::sub_layer_ordering(StdVideoH265DecPicBufMgr& m, bool allPresent, int maxSubLayersMinus1) {
    for (int i = allPresent ? 0 : maxSubLayersMinus1; i <= maxSubLayersMinus1; i++) {
        m.max_dec_pic_buffering_minus1[i] = (uint8_t)uev(15);
        m.max_num_reorder_pics[i] = (uint8_t)uev(m.max_dec_pic_buffering_minus1[i]);
        m.max_latency_increase_plus1[i] = ue();
    }
    for (int i = 0; !allPresent && i < maxSubLayersMinus1; i++) {
        m.max_dec_pic_buffering_minus1[i] = m.max_dec_pic_buffering_minus1[maxSubLayersMinus1];
        m.max_num_reorder_pics[i] = m.max_num_reorder_pics[maxSubLayersMinus1];
        m.max_latency_increase_plus1[i] = m.max_latency_increase_plus1[maxSubLayersMinus1];
    }
}

// 7.3.7 and 7.4.8. `sets` holds the sets before this one.
bool VulkanH265Decoder::short_term_ref_pic_set(const std::vector<H265Rps>& sets, int idx, int num, H265Rps& out,
                                               StdVideoH265ShortTermRefPicSet* std, int* numDeltaPocsRef) {
    out = H265Rps();
    StdVideoH265ShortTermRefPicSet s{};
    if (numDeltaPocsRef) *numDeltaPocsRef = 0;
    const bool predicted = idx != 0 && u(1);
    if (predicted) {
        uint32_t deltaIdx = 1;
        if (idx == num) {
            s.delta_idx_minus1 = uev(idx - 1);
            deltaIdx = s.delta_idx_minus1 + 1;
        }
        const int sign = u(1);
        s.abs_delta_rps_minus1 = (uint16_t)uev(32767);
        const int deltaRps = (1 - 2 * sign) * (s.abs_delta_rps_minus1 + 1);
        s.flags.inter_ref_pic_set_prediction_flag = 1;
        s.flags.delta_rps_sign = sign;
        const int refIdx = idx - (int)deltaIdx;
        if (overrun() || refIdx < 0 || refIdx >= (int)sets.size()) return false;
        const H265Rps& ref = sets[refIdx];
        const int refNum = ref.numNeg + ref.numPos;
        if (numDeltaPocsRef) *numDeltaPocsRef = refNum;
        uint8_t used[33], useDelta[33];
        uint32_t codedUsed = 0;    // used_by_curr_pic_flag[j] as coded, in the source set's order
        for (int j = 0; j <= refNum; j++) {
            used[j] = (uint8_t)u(1);
            codedUsed |= (uint32_t)used[j] << j;
            useDelta[j] = used[j] ? 1 : (uint8_t)u(1);
            s.use_delta_flag |= (uint16_t)(useDelta[j] << j);
        }
        int n = 0;
        auto add = [&](int delta, int j) {
            if (n < 16) {
                out.delta[n] = delta;
                out.used[n] = used[j];
                n++;
            }
        };
        // negative pictures, closest first
        for (int j = ref.numPos - 1; j >= 0; j--) {
            const int d = ref.delta[ref.numNeg + j] + deltaRps;
            if (d < 0 && useDelta[ref.numNeg + j]) add(d, ref.numNeg + j);
        }
        if (deltaRps < 0 && useDelta[refNum]) add(deltaRps, refNum);
        for (int j = 0; j < ref.numNeg; j++) {
            const int d = ref.delta[j] + deltaRps;
            if (d < 0 && useDelta[j]) add(d, j);
        }
        out.numNeg = n;
        for (int j = ref.numNeg - 1; j >= 0; j--) {
            const int d = ref.delta[j] + deltaRps;
            if (d > 0 && useDelta[j]) add(d, j);
        }
        if (deltaRps > 0 && useDelta[refNum]) add(deltaRps, refNum);
        for (int j = 0; j < ref.numPos; j++) {
            const int d = ref.delta[ref.numNeg + j] + deltaRps;
            if (d > 0 && useDelta[ref.numNeg + j]) add(d, ref.numNeg + j);
        }
        out.numPos = n - out.numNeg;
        s.used_by_curr_pic_flag = (uint16_t)codedUsed;
    } else {
        out.numNeg = (int)uev(16);
        out.numPos = (int)uev(16 - out.numNeg);
        int poc = 0;
        for (int i = 0; i < out.numNeg; i++) {
            poc -= (int)uev(32767) + 1;
            out.delta[i] = poc;
            out.used[i] = (uint8_t)u(1);
        }
        poc = 0;
        for (int i = out.numNeg; i < out.numNeg + out.numPos; i++) {
            poc += (int)uev(32767) + 1;
            out.delta[i] = poc;
            out.used[i] = (uint8_t)u(1);
        }
    }
    if (overrun()) return false;
    if (std) {
        s.num_negative_pics = (uint8_t)out.numNeg;
        s.num_positive_pics = (uint8_t)out.numPos;
        for (int i = 0; i < out.numNeg; i++) {
            s.delta_poc_s0_minus1[i] = (uint16_t)((i ? out.delta[i - 1] : 0) - out.delta[i] - 1);
            s.used_by_curr_pic_s0_flag |= (uint16_t)(out.used[i] << i);
        }
        for (int i = 0; i < out.numPos; i++) {
            const int k = out.numNeg + i;
            s.delta_poc_s1_minus1[i] = (uint16_t)(out.delta[k] - (i ? out.delta[k - 1] : 0) - 1);
            s.used_by_curr_pic_s1_flag |= (uint16_t)(out.used[k] << i);
        }
        if (!predicted)
            s.used_by_curr_pic_flag = (uint16_t)(s.used_by_curr_pic_s0_flag | (s.used_by_curr_pic_s1_flag << out.numNeg));
        *std = s;
    }
    return true;
}

// 7.3.4; coefficients stay in coding (up-right diagonal) order.
bool VulkanH265Decoder::scaling_list_data(StdVideoH265ScalingLists& out) {
    for (int sizeId = 0; sizeId < 4; sizeId++) {
        const int count = sizeId == 3 ? 2 : 6;
        for (int m = 0; m < count; m++) {
            if (!u(1)) {  // scaling_list_pred_mode_flag
                const int delta = (int)uev(m);
                if (delta == 0) {
                    DefaultList(out, sizeId, m);
                } else {
                    memcpy(List(out, sizeId, m), List(out, sizeId, m - delta), sizeId == 0 ? 16 : 64);
                    if (sizeId == 2) out.ScalingListDCCoef16x16[m] = out.ScalingListDCCoef16x16[m - delta];
                    if (sizeId == 3) out.ScalingListDCCoef32x32[m] = out.ScalingListDCCoef32x32[m - delta];
                }
            } else {
                int next = 8;
                if (sizeId > 1) {
                    next = sev(-7, 247) + 8;
                    if (sizeId == 2) out.ScalingListDCCoef16x16[m] = (uint8_t)next;
                    else out.ScalingListDCCoef32x32[m] = (uint8_t)next;
                }
                uint8_t* list = List(out, sizeId, m);
                for (int i = 0; i < (sizeId == 0 ? 16 : 64); i++) {
                    next = (next + sev(-128, 127) + 256) % 256;
                    list[i] = (uint8_t)next;
                }
            }
            if (overrun()) return false;
        }
    }
    return true;
}

// E.2.2; parsed only to reach what follows.
bool VulkanH265Decoder::hrd_parameters(int maxSubLayersMinus1) {
    const int nal = u(1);
    const int vcl = u(1);
    int subPic = 0;
    if (nal || vcl) {
        subPic = u(1);
        if (subPic) {
            u(8);
            u(5);
            u(1);
            u(5);
        }
        u(4);
        u(4);
        if (subPic) u(4);
        u(5);
        u(5);
        u(5);
    }
    for (int i = 0; i <= maxSubLayersMinus1; i++) {
        int fixedCvs = 1, lowDelay = 0;
        uint32_t cpb = 0;
        if (!u(1)) fixedCvs = u(1);  // fixed_pic_rate_general_flag
        if (fixedCvs) ue();
        else lowDelay = u(1);
        if (!lowDelay) cpb = uev(31);
        for (int t = 0; t < nal + vcl; t++) {
            for (uint32_t c = 0; c <= cpb; c++) {
                ue();
                ue();
                if (subPic) {
                    ue();
                    ue();
                }
                u(1);
            }
        }
        if (overrun()) return false;
    }
    return true;
}

bool VulkanH265Decoder::vui_parameters(H265Sps& sps) {
    StdVideoH265SequenceParameterSetVui& v = sps.vui;
    v.video_format = 5;
    v.colour_primaries = v.transfer_characteristics = v.matrix_coeffs = 2;
    if ((v.flags.aspect_ratio_info_present_flag = u(1))) {
        v.aspect_ratio_idc = (StdVideoH265AspectRatioIdc)u(8);
        if (v.aspect_ratio_idc == 255) {
            v.sar_width = (uint16_t)u(16);
            v.sar_height = (uint16_t)u(16);
        }
    }
    if ((v.flags.overscan_info_present_flag = u(1))) v.flags.overscan_appropriate_flag = u(1);
    if ((v.flags.video_signal_type_present_flag = u(1))) {
        v.video_format = (uint8_t)u(3);
        v.flags.video_full_range_flag = u(1);
        if ((v.flags.colour_description_present_flag = u(1))) {
            v.colour_primaries = (uint8_t)u(8);
            v.transfer_characteristics = (uint8_t)u(8);
            v.matrix_coeffs = (uint8_t)u(8);
        }
    }
    if ((v.flags.chroma_loc_info_present_flag = u(1))) {
        v.chroma_sample_loc_type_top_field = (uint8_t)uev(5);
        v.chroma_sample_loc_type_bottom_field = (uint8_t)uev(5);
    }
    v.flags.neutral_chroma_indication_flag = u(1);
    v.flags.field_seq_flag = u(1);
    v.flags.frame_field_info_present_flag = u(1);
    if ((v.flags.default_display_window_flag = u(1))) {
        v.def_disp_win_left_offset = (uint16_t)uev(kMaxDimension);
        v.def_disp_win_right_offset = (uint16_t)uev(kMaxDimension);
        v.def_disp_win_top_offset = (uint16_t)uev(kMaxDimension);
        v.def_disp_win_bottom_offset = (uint16_t)uev(kMaxDimension);
    }
    if ((v.flags.vui_timing_info_present_flag = u(1))) {
        v.vui_num_units_in_tick = u(32);
        v.vui_time_scale = u(32);
        if ((v.flags.vui_poc_proportional_to_timing_flag = u(1))) v.vui_num_ticks_poc_diff_one_minus1 = ue();
        if (u(1) && !hrd_parameters(sps.sps_max_sub_layers_minus1)) return false;
    }
    if ((v.flags.bitstream_restriction_flag = u(1))) {
        v.flags.tiles_fixed_structure_flag = u(1);
        v.flags.motion_vectors_over_pic_boundaries_flag = u(1);
        v.flags.restricted_ref_pic_lists_flag = u(1);
        v.min_spatial_segmentation_idc = (uint16_t)uev(4095);
        v.max_bytes_per_pic_denom = (uint8_t)uev(16);
        v.max_bits_per_min_cu_denom = (uint8_t)uev(16);
        v.log2_max_mv_length_horizontal = (uint8_t)uev(16);
        v.log2_max_mv_length_vertical = (uint8_t)uev(15);
    }
    return !overrun();
}

// 7.3.2.1; nothing after the ordering information matters to the decoder.
void VulkanH265Decoder::vps_rbsp() {
    VkSharedBaseObj<H265Vps> vps(new H265Vps());
    const int id = u(4);
    u(2);  // base layer flags
    u(6);  // vps_max_layers_minus1
    const int maxSub = u(3);
    vps->vps_video_parameter_set_id = (uint8_t)id;
    vps->flags.vps_temporal_id_nesting_flag = u(1);
    u(16);
    if (maxSub > 6) {
        m_bPictureDropped = true;
        return;
    }
    vps->vps_max_sub_layers_minus1 = (uint8_t)maxSub;
    profile_tier_level(vps->ptl, maxSub);
    vps->flags.vps_sub_layer_ordering_info_present_flag = u(1);
    sub_layer_ordering(vps->dpbm, vps->flags.vps_sub_layer_ordering_info_present_flag, maxSub);
    if (overrun()) {
        m_bPictureDropped = true;
        return;
    }
    m_vpss[id] = vps;
}

// 7.3.2.2
void VulkanH265Decoder::sps_rbsp() {
    VkSharedBaseObj<H265Sps> sps(new H265Sps());
    sps->sps_video_parameter_set_id = (uint8_t)u(4);
    const int maxSub = u(3);
    sps->flags.sps_temporal_id_nesting_flag = u(1);
    if (maxSub > 6) {
        m_bPictureDropped = true;
        return;
    }
    sps->sps_max_sub_layers_minus1 = (uint8_t)maxSub;
    profile_tier_level(sps->ptl, maxSub);
    const uint32_t id = uev(15);
    sps->sps_seq_parameter_set_id = (uint8_t)id;
    const uint32_t chroma = uev(3);
    sps->chroma_format_idc = (StdVideoH265ChromaFormatIdc)chroma;
    if (chroma == 3) sps->flags.separate_colour_plane_flag = u(1);
    const uint32_t width = uev(kMaxDimension);
    const uint32_t height = uev(kMaxDimension);
    sps->pic_width_in_luma_samples = width;
    sps->pic_height_in_luma_samples = height;
    if ((sps->flags.conformance_window_flag = u(1))) {
        sps->conf_win_left_offset = uev(kMaxDimension);
        sps->conf_win_right_offset = uev(kMaxDimension);
        sps->conf_win_top_offset = uev(kMaxDimension);
        sps->conf_win_bottom_offset = uev(kMaxDimension);
    }
    sps->bit_depth_luma_minus8 = (uint8_t)uev(8);
    sps->bit_depth_chroma_minus8 = (uint8_t)uev(8);
    sps->log2_max_pic_order_cnt_lsb_minus4 = (uint8_t)uev(12);
    sps->flags.sps_sub_layer_ordering_info_present_flag = u(1);
    sub_layer_ordering(sps->dpbm, sps->flags.sps_sub_layer_ordering_info_present_flag, maxSub);
    const int minCb = (int)uev(3) + 3;
    const int diffCb = (int)uev(3);
    const int minTb = (int)uev(3) + 2;
    const int diffTb = (int)uev(3);
    sps->log2_min_luma_coding_block_size_minus3 = (uint8_t)(minCb - 3);
    sps->log2_diff_max_min_luma_coding_block_size = (uint8_t)diffCb;
    sps->log2_min_luma_transform_block_size_minus2 = (uint8_t)(minTb - 2);
    sps->log2_diff_max_min_luma_transform_block_size = (uint8_t)diffTb;
    sps->max_transform_hierarchy_depth_inter = (uint8_t)uev(4);
    sps->max_transform_hierarchy_depth_intra = (uint8_t)uev(4);
    sps->ctbLog2 = minCb + diffCb;
    if (overrun() || width == 0 || height == 0 || sps->ctbLog2 < 4 || sps->ctbLog2 > 6 ||
        (width & ((1 << minCb) - 1)) || (height & ((1 << minCb) - 1)) || minTb >= minCb || minTb + diffTb > 5) {
        m_bPictureDropped = true;
        return;
    }
    sps->widthCtbs = (int)((width + (1u << sps->ctbLog2) - 1) >> sps->ctbLog2);
    sps->heightCtbs = (int)((height + (1u << sps->ctbLog2) - 1) >> sps->ctbLog2);
    if ((sps->flags.scaling_list_enabled_flag = u(1))) {
        DefaultLists(sps->lists);
        if (u(1) && !scaling_list_data(sps->lists)) {
            m_bPictureDropped = true;
            return;
        }
        // Without coded lists the defaults apply; hand them over explicitly.
        sps->flags.sps_scaling_list_data_present_flag = 1;
        sps->pScalingLists = &sps->lists;
    }
    sps->flags.amp_enabled_flag = u(1);
    sps->flags.sample_adaptive_offset_enabled_flag = u(1);
    if ((sps->flags.pcm_enabled_flag = u(1))) {
        sps->pcm_sample_bit_depth_luma_minus1 = (uint8_t)u(4);
        sps->pcm_sample_bit_depth_chroma_minus1 = (uint8_t)u(4);
        sps->log2_min_pcm_luma_coding_block_size_minus3 = (uint8_t)uev(2);
        sps->log2_diff_max_min_pcm_luma_coding_block_size = (uint8_t)uev(2);
        sps->flags.pcm_loop_filter_disabled_flag = u(1);
    }
    const int numSets = (int)uev(64);
    sps->num_short_term_ref_pic_sets = (uint8_t)numSets;
    sps->rps.reserve(numSets);
    sps->stdRps.resize(numSets);
    for (int i = 0; i < numSets; i++) {
        H265Rps set;
        if (!short_term_ref_pic_set(sps->rps, i, numSets, set, &sps->stdRps[i], nullptr)) {
            m_bPictureDropped = true;
            return;
        }
        sps->rps.push_back(set);
    }
    if (numSets) sps->pShortTermRefPicSet = sps->stdRps.data();
    if ((sps->flags.long_term_ref_pics_present_flag = u(1))) {
        const int n = (int)uev(32);
        sps->num_long_term_ref_pics_sps = (uint8_t)n;
        for (int i = 0; i < n; i++) {
            sps->lt.lt_ref_pic_poc_lsb_sps[i] = u(sps->log2_max_pic_order_cnt_lsb_minus4 + 4);
            sps->lt.used_by_curr_pic_lt_sps_flag |= u(1) << i;
        }
    }
    sps->flags.sps_temporal_mvp_enabled_flag = u(1);
    sps->flags.strong_intra_smoothing_enabled_flag = u(1);
    if (overrun()) {
        m_bPictureDropped = true;
        return;
    }
    bool vuiOk = true;
    if ((sps->flags.vui_parameters_present_flag = u(1))) {
        vuiOk = vui_parameters(*sps);
        sps->pSequenceParameterSetVui = &sps->vui;
    }
    if (vuiOk && (sps->flags.sps_extension_present_flag = u(1))) {
        const int range = u(1);
        const int multilayer = u(1);
        const int threeD = u(1);
        const int scc = u(1);
        u(4);
        if ((sps->flags.sps_range_extension_flag = range)) {
            sps->flags.transform_skip_rotation_enabled_flag = u(1);
            sps->flags.transform_skip_context_enabled_flag = u(1);
            sps->flags.implicit_rdpcm_enabled_flag = u(1);
            sps->flags.explicit_rdpcm_enabled_flag = u(1);
            sps->flags.extended_precision_processing_flag = u(1);
            sps->flags.intra_smoothing_disabled_flag = u(1);
            sps->flags.high_precision_offsets_enabled_flag = u(1);
            sps->flags.persistent_rice_adaptation_enabled_flag = u(1);
            sps->flags.cabac_bypass_alignment_enabled_flag = u(1);
        }
        if (multilayer) u(1);
        // 3D and screen content extensions are not parsed: decoders of the other profiles ignore them (the SCC
        // and 3D profiles themselves are refused by the caller).
        (void)threeD; (void)scc;
        if (overrun()) {
            m_bPictureDropped = true;
            return;
        }
    }
    m_spss[id] = sps;
}

// 7.3.2.3
void VulkanH265Decoder::pps_rbsp() {
    VkSharedBaseObj<H265Pps> pps(new H265Pps());
    const uint32_t id = uev(63);
    const uint32_t spsId = uev(15);
    if (overrun() || !m_spss[spsId]) {
        m_bPictureDropped = true;
        return;
    }
    const H265Sps& sps = *m_spss[spsId];
    pps->pps_pic_parameter_set_id = (uint8_t)id;
    pps->pps_seq_parameter_set_id = (uint8_t)spsId;
    pps->sps_video_parameter_set_id = sps.sps_video_parameter_set_id;
    pps->flags.dependent_slice_segments_enabled_flag = u(1);
    pps->flags.output_flag_present_flag = u(1);
    pps->num_extra_slice_header_bits = (uint8_t)u(3);
    pps->flags.sign_data_hiding_enabled_flag = u(1);
    pps->flags.cabac_init_present_flag = u(1);
    pps->num_ref_idx_l0_default_active_minus1 = (uint8_t)uev(14);
    pps->num_ref_idx_l1_default_active_minus1 = (uint8_t)uev(14);
    pps->init_qp_minus26 = (int8_t)sev(-74, 25);
    pps->flags.constrained_intra_pred_flag = u(1);
    pps->flags.transform_skip_enabled_flag = u(1);
    if ((pps->flags.cu_qp_delta_enabled_flag = u(1))) pps->diff_cu_qp_delta_depth = (uint8_t)uev(3);
    pps->pps_cb_qp_offset = (int8_t)sev(-12, 12);
    pps->pps_cr_qp_offset = (int8_t)sev(-12, 12);
    pps->flags.pps_slice_chroma_qp_offsets_present_flag = u(1);
    pps->flags.weighted_pred_flag = u(1);
    pps->flags.weighted_bipred_flag = u(1);
    pps->flags.transquant_bypass_enabled_flag = u(1);
    pps->flags.tiles_enabled_flag = u(1);
    pps->flags.entropy_coding_sync_enabled_flag = u(1);
    pps->flags.uniform_spacing_flag = 1;
    pps->flags.loop_filter_across_tiles_enabled_flag = 1;
    pps->widthCtbs = sps.widthCtbs;
    pps->heightCtbs = sps.heightCtbs;
    if (pps->flags.tiles_enabled_flag) {
        const int cols = (int)uev(std::min(sps.widthCtbs, 20) - 1) + 1;
        const int rows = (int)uev(std::min(sps.heightCtbs, 22) - 1) + 1;
        pps->num_tile_columns_minus1 = (uint8_t)(cols - 1);
        pps->num_tile_rows_minus1 = (uint8_t)(rows - 1);
        pps->flags.uniform_spacing_flag = u(1);
        if (pps->flags.uniform_spacing_flag) {
            for (int i = 0; i < cols - 1; i++) {
                pps->column_width_minus1[i] = (uint16_t)((i + 1) * sps.widthCtbs / cols - i * sps.widthCtbs / cols - 1);
            }
            for (int i = 0; i < rows - 1; i++) {
                pps->row_height_minus1[i] = (uint16_t)((i + 1) * sps.heightCtbs / rows - i * sps.heightCtbs / rows - 1);
            }
        } else {
            int sum = 0;
            for (int i = 0; i < cols - 1; i++) {
                pps->column_width_minus1[i] = (uint16_t)uev(sps.widthCtbs - 1);
                sum += pps->column_width_minus1[i] + 1;
            }
            if (sum >= sps.widthCtbs) m_bBitError = true;
            sum = 0;
            for (int i = 0; i < rows - 1; i++) {
                pps->row_height_minus1[i] = (uint16_t)uev(sps.heightCtbs - 1);
                sum += pps->row_height_minus1[i] + 1;
            }
            if (sum >= sps.heightCtbs) m_bBitError = true;
        }
        pps->flags.loop_filter_across_tiles_enabled_flag = u(1);
    }
    pps->flags.pps_loop_filter_across_slices_enabled_flag = u(1);
    if ((pps->flags.deblocking_filter_control_present_flag = u(1))) {
        pps->flags.deblocking_filter_override_enabled_flag = u(1);
        if (!(pps->flags.pps_deblocking_filter_disabled_flag = u(1))) {
            pps->pps_beta_offset_div2 = (int8_t)sev(-6, 6);
            pps->pps_tc_offset_div2 = (int8_t)sev(-6, 6);
        }
    }
    if ((pps->flags.pps_scaling_list_data_present_flag = u(1))) {
        DefaultLists(pps->lists);
        if (!scaling_list_data(pps->lists)) {
            m_bPictureDropped = true;
            return;
        }
        pps->pScalingLists = &pps->lists;
    }
    pps->flags.lists_modification_present_flag = u(1);
    pps->log2_parallel_merge_level_minus2 = (uint8_t)uev(4);
    pps->flags.slice_segment_header_extension_present_flag = u(1);
    if ((pps->flags.pps_extension_present_flag = u(1))) {
        const int range = u(1);
        u(1);  // multilayer: ignored in the base layer
        const int threeD = u(1);
        const int scc = u(1);
        u(4);
        (void)threeD; (void)scc;  // ignored, as in the SPS
        // Only the range extensions profiles define this; old streams carry junk here (as FFmpeg does).
        if ((pps->flags.pps_range_extension_flag = range && sps.ptl.general_profile_idc >= 4)) {
            if (pps->flags.transform_skip_enabled_flag) pps->log2_max_transform_skip_block_size_minus2 = (uint8_t)uev(3);
            pps->flags.cross_component_prediction_enabled_flag = u(1);
            if ((pps->flags.chroma_qp_offset_list_enabled_flag = u(1))) {
                pps->diff_cu_chroma_qp_offset_depth = (uint8_t)uev(3);
                const int len = (int)uev(5);
                pps->chroma_qp_offset_list_len_minus1 = (uint8_t)len;
                for (int i = 0; i <= len; i++) {
                    pps->cb_qp_offset_list[i] = (int8_t)sev(-12, 12);
                    pps->cr_qp_offset_list[i] = (int8_t)sev(-12, 12);
                }
            }
            pps->log2_sao_offset_scale_luma = (uint8_t)uev(6);
            pps->log2_sao_offset_scale_chroma = (uint8_t)uev(6);
        }
    }
    if (overrun()) {
        m_bPictureDropped = true;
        return;
    }
    m_ppss[id] = pps;
}

// ---------------------------------------------------------------- slice header

// 7.3.6.1 of the first slice segment, up to slice_temporal_mvp_enabled_flag.
bool VulkanH265Decoder::slice_header(Slice& s, int nalType, int temporalId) {
    s = Slice();
    s.nalType = nalType;
    s.temporalId = temporalId;
    s.picOutput = 1;
    u(1);  // first_slice_segment_in_pic_flag
    if (IsIrap(nalType)) s.noOutputOfPrior = u(1);
    s.ppsId = (int)uev(63);
    if (overrun() || !m_ppss[s.ppsId] || !m_spss[m_ppss[s.ppsId]->pps_seq_parameter_set_id]) return false;
    const H265Pps& pps = *m_ppss[s.ppsId];
    const H265Sps& sps = *m_spss[pps.pps_seq_parameter_set_id];
    // A newer SPS of another size under the same id: the tiles no longer fit the picture.
    if (pps.flags.tiles_enabled_flag && (pps.widthCtbs != sps.widthCtbs || pps.heightCtbs != sps.heightCtbs)) return false;
    for (int i = 0; i < pps.num_extra_slice_header_bits; i++) u(1);
    s.type = (int)uev(2);
    if (pps.flags.output_flag_present_flag) s.picOutput = u(1);
    if (sps.flags.separate_colour_plane_flag) u(2);
    if (IsIdr(nalType)) return !overrun();

    const int lsbBits = sps.log2_max_pic_order_cnt_lsb_minus4 + 4;
    s.pocLsb = u(lsbBits);
    s.stRpsSpsFlag = u(1);
    const int numSets = sps.num_short_term_ref_pic_sets;
    if (!s.stRpsSpsFlag) {
        const int start = consumed_bits();
        if (!short_term_ref_pic_set(sps.rps, numSets, numSets, s.st, nullptr, &s.numDeltaPocsRefRps)) return false;
        s.numBitsSt = consumed_bits() - start;
    } else {
        const int idx = numSets > 1 ? (int)u(CeilLog2(numSets)) : 0;
        if (idx >= numSets) return false;
        s.st = sps.rps[idx];
    }
    if (sps.flags.long_term_ref_pics_present_flag) {
        const int numSps = sps.num_long_term_ref_pics_sps;
        const int fromSps = numSps > 0 ? (int)uev(numSps) : 0;
        const int own = (int)uev(16);
        if (fromSps + own > 16) return false;
        s.numLt = fromSps + own;
        uint64_t cycle = 0;
        for (int i = 0; i < s.numLt; i++) {
            if (i < fromSps) {
                const int idx = numSps > 1 ? (int)u(CeilLog2(numSps)) : 0;
                if (idx >= numSps) return false;
                s.ltPocLsb[i] = sps.lt.lt_ref_pic_poc_lsb_sps[idx];
                s.ltUsed[i] = (sps.lt.used_by_curr_pic_lt_sps_flag >> idx) & 1;
            } else {
                s.ltPocLsb[i] = u(lsbBits);
                s.ltUsed[i] = (uint8_t)u(1);
            }
            if (i == 0 || i == fromSps) cycle = 0;
            s.ltMsbPresent[i] = (uint8_t)u(1);
            if (s.ltMsbPresent[i]) cycle += uev(1u << (32 - lsbBits));
            s.ltMsbCycle[i] = (uint32_t)std::min<uint64_t>(cycle, UINT32_MAX);
        }
    }
    return !overrun();
}

bool VulkanH265Decoder::IsPictureBoundary(int32_t rbsp_size) {
    if (rbsp_size < 3 || !m_picActive) return false;
    u(1);
    const int type = u(6);
    const int layer = u(6);
    u(3);
    return layer == 0 && IsVcl(type) && u(1);  // first_slice_segment_in_pic_flag
}

int32_t VulkanH265Decoder::ParseNalUnit() {
    if (u(1)) return NALU_DISCARD;
    const int type = u(6);
    const int layer = u(6);
    const int temporalId = (int)u(3) - 1;
    // Only the base layer is decoded.
    if (layer != 0 || temporalId < 0 || overrun()) return NALU_DISCARD;

    if (IsVcl(type)) {
        const bool first = next_bits(1) != 0;
        if (m_picActive) {
            return (!first && type == m_slh.nalType) ? NALU_SLICE : NALU_DISCARD;
        }
        // A RASL picture after a random access point misses its references.
        if ((type == NAL_RASL_N || type == NAL_RASL_R) && (m_noRaslOutput || (!first && m_skipRasl))) return NALU_DISCARD;
        m_skipRasl = false;
        if (!first) {
            m_bPictureDropped = true;
            return NALU_DISCARD;
        }
        Slice s;
        if (!slice_header(s, type, temporalId) || !StartPicture(s)) {
            if (!m_skipRasl) m_bPictureDropped = true;
            return NALU_DISCARD;
        }
        return NALU_SLICE;
    }
    switch (type) {
    case NAL_VPS: vps_rbsp(); break;
    case NAL_SPS: sps_rbsp(); break;
    case NAL_PPS: pps_rbsp(); break;
    case NAL_EOS: m_newSequence = true; break;
    default: break;
    }
    return NALU_DISCARD;
}

// ---------------------------------------------------------------- DPB (C.5)

void VulkanH265Decoder::Free(Entry& e) {
    if (e.pic) {
        if (e.output) forget_picture(e.pic);
        e.pic->Release();
    }
    e = Entry{};
}

void VulkanH265Decoder::RemoveUnused() {
    for (Entry& e : m_dpb) {
        if (e.pic && !e.output && !e.ref) Free(e);
    }
}

int VulkanH265Decoder::UsedEntries() const {
    int n = 0;
    for (const Entry& e : m_dpb) n += e.pic != nullptr;
    return n;
}

int VulkanH265Decoder::Waiting() const {
    int n = 0;
    for (const Entry& e : m_dpb) n += e.pic && e.output;
    return n;
}

bool VulkanH265Decoder::LatencyDue() const {
    for (const Entry& e : m_dpb) {
        if (m_maxLatency && e.pic && e.output && e.latency >= m_maxLatency) return true;
    }
    return false;
}

bool VulkanH265Decoder::Bump() {
    Entry* best = nullptr;
    for (Entry& e : m_dpb) {
        if (e.pic && e.output && (!best || e.poc < best->poc || (e.poc == best->poc && e.order < best->order))) {
            best = &e;
        }
    }
    if (!best) return false;
    display_picture(best->pic);
    best->output = false;
    RemoveUnused();
    return true;
}

void VulkanH265Decoder::BumpAll() {
    while (Bump()) {
    }
}

void VulkanH265Decoder::ReleaseAll() {
    for (Entry& e : m_dpb) Free(e);
    if (m_cur.pic) m_cur.pic->Release();
    m_cur = Entry{};
    m_picActive = false;
    m_numRefPics = 0;
}

void VulkanH265Decoder::ResetState() {
    ReleaseAll();
    m_newSequence = true;
    m_noRaslOutput = false;
    m_prevTid0Poc = 0;
    m_started = false;
}

void VulkanH265Decoder::InitParser() {
    m_bEmulBytesPresent = true;
    ResetState();
}

void VulkanH265Decoder::ResetPictures() { ResetState(); }

void VulkanH265Decoder::EndOfStream() {
    BumpAll();
    ResetState();
}

void VulkanH265Decoder::AbandonPicture() {
    if (!m_picActive) return;
    if (m_cur.pic) m_cur.pic->Release();
    m_cur = Entry{};
    m_picActive = false;
}

bool VulkanH265Decoder::StartSequence(const H265Sps& sps, const Slice& s) {
    const int width = (int)sps.pic_width_in_luma_samples;
    const int height = (int)sps.pic_height_in_luma_samples;
    const int cropX = (sps.chroma_format_idc == 1 || sps.chroma_format_idc == 2) ? 2 : 1;
    const int cropY = sps.chroma_format_idc == 1 ? 2 : 1;
    int dispW = width - cropX * (int)(sps.conf_win_left_offset + sps.conf_win_right_offset);
    int dispH = height - cropY * (int)(sps.conf_win_top_offset + sps.conf_win_bottom_offset);
    if (dispW <= 0) dispW = width;
    if (dispH <= 0) dispH = height;
    const int top = sps.sps_max_sub_layers_minus1;
    const int dpbSize = std::min(sps.dpbm.max_dec_pic_buffering_minus1[top] + 1, 16);

    VkParserSequenceInfo nvsi = m_ExtSeqInfo;
    nvsi.eCodec = VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR;
    nvsi.frameRate = NV_FRAME_RATE_UNKNOWN;
    nvsi.bProgSeq = true;
    nvsi.nCodedWidth = width;
    nvsi.nCodedHeight = height;
    nvsi.nMaxWidth = width;
    nvsi.nMaxHeight = height;
    nvsi.nDisplayWidth = dispW;
    nvsi.nDisplayHeight = dispH;
    nvsi.nChromaFormat = (uint8_t)sps.chroma_format_idc;
    nvsi.uBitDepthLumaMinus8 = sps.bit_depth_luma_minus8;
    nvsi.uBitDepthChromaMinus8 = sps.bit_depth_chroma_minus8;
    nvsi.lDARWidth = dispW;
    nvsi.lDARHeight = dispH;
    nvsi.lVideoFormat = VideoFormatUnspecified;
    nvsi.lColorPrimaries = nvsi.lTransferCharacteristics = nvsi.lMatrixCoefficients = 2;
    if (sps.flags.vui_parameters_present_flag) {
        const StdVideoH265SequenceParameterSetVui& v = sps.vui;
        if (v.flags.video_signal_type_present_flag) {
            nvsi.lVideoFormat = v.video_format;
            nvsi.uVideoFullRange = v.flags.video_full_range_flag;
            nvsi.lColorPrimaries = v.colour_primaries;
            nvsi.lTransferCharacteristics = v.transfer_characteristics;
            nvsi.lMatrixCoefficients = v.matrix_coeffs;
        }
        if (v.flags.vui_timing_info_present_flag && v.vui_num_units_in_tick && v.vui_num_units_in_tick < (1u << 31) &&
            v.vui_time_scale < (1u << 31) && v.vui_time_scale >= v.vui_num_units_in_tick) {
            nvsi.frameRate = PackFrameRate(v.vui_time_scale, v.vui_num_units_in_tick);
        }
    }
    nvsi.nMinNumDpbSlots = dpbSize + 1;
    nvsi.nMinNumDecodeSurfaces = std::min(dpbSize + 4, 32);
    nvsi.codecProfile = sps.ptl.general_profile_idc;

    const bool changed = !m_started || nvsi.nCodedWidth != m_PrevSeqInfo.nCodedWidth ||
                         nvsi.nCodedHeight != m_PrevSeqInfo.nCodedHeight ||
                         nvsi.nChromaFormat != m_PrevSeqInfo.nChromaFormat ||
                         nvsi.uBitDepthLumaMinus8 != m_PrevSeqInfo.uBitDepthLumaMinus8 ||
                         nvsi.codecProfile != m_PrevSeqInfo.codecProfile || nvsi.nMinNumDpbSlots != m_PrevSeqInfo.nMinNumDpbSlots;
    if (changed && m_started) {
        if (!s.noOutputOfPrior) BumpAll();
        ReleaseAll();
    }
    if (!init_sequence(&nvsi)) {
        ReleaseAll();
        m_started = false;
        return false;
    }
    m_dpbSize = dpbSize;
    m_reorder = sps.dpbm.max_num_reorder_pics[top];
    const uint32_t latency = sps.dpbm.max_latency_increase_plus1[top];
    m_maxLatency = latency ? (int)std::min<uint32_t>(m_reorder + latency - 1, 1 << 20) : 0;
    m_started = true;
    return true;
}

// 8.3.2: marks the DPB and builds the lists handed to the client.
bool VulkanH265Decoder::ApplyRps(const Slice& s) {
    const int maxLsb = 1 << (m_sps->log2_max_pic_order_cnt_lsb_minus4 + 4);
    uint8_t mark[DPB] = {};
    m_numRefPics = m_numBefore = m_numAfter = m_numLt = 0;
    memset(m_setBefore, -1, sizeof(m_setBefore));
    memset(m_setAfter, -1, sizeof(m_setAfter));
    memset(m_setLt, -1, sizeof(m_setLt));

    // Adds a set member; a picture we do not have keeps its POC and no buffer.
    auto add = [&](int entry, int32_t poc, bool longTerm, int8_t* set, int* num) {
        if (entry >= 0) mark[entry] = longTerm ? 2 : 1;
        if (entry < 0 && !set) return true;
        if (m_numRefPics >= MAX_REFS) return !set;
        const int i = m_numRefPics++;
        m_refPics[i] = entry >= 0 ? m_dpb[entry].pic : nullptr;
        m_refPoc[i] = poc;
        m_refLong[i] = longTerm;
        if (set) {
            if (*num >= 8) return false;
            set[(*num)++] = (int8_t)i;
        }
        return true;
    };
    // Long-term entries first (8.3.2): matched by POC, or by its low bits.
    for (int i = 0; i < s.numLt; i++) {
        int64_t poc = s.ltPocLsb[i];
        if (s.ltMsbPresent[i]) {
            poc += (int64_t)m_cur.poc - (int64_t)s.ltMsbCycle[i] * maxLsb - (m_cur.poc & (maxLsb - 1));
        }
        int found = -1;
        for (int k = 0; k < DPB && found < 0; k++) {
            if (!m_dpb[k].pic || !m_dpb[k].ref) continue;
            const int64_t have = s.ltMsbPresent[i] ? m_dpb[k].poc : (m_dpb[k].poc & (maxLsb - 1));
            if (have == poc) found = k;
        }
        const int32_t value = found >= 0 ? m_dpb[found].poc : (int32_t)std::clamp<int64_t>(poc, INT32_MIN, INT32_MAX);
        if (!add(found, value, true, s.ltUsed[i] ? m_setLt : nullptr, &m_numLt)) return false;
    }
    for (int i = 0; i < s.st.numNeg + s.st.numPos; i++) {
        const int64_t poc = (int64_t)m_cur.poc + s.st.delta[i];
        int found = -1;
        for (int k = 0; k < DPB && found < 0; k++) {
            if (m_dpb[k].pic && m_dpb[k].ref && !mark[k] && m_dpb[k].poc == poc) found = k;
        }
        // An IRAP picture predicts from nothing, even when its RPS (an SPS set) says otherwise.
        int8_t* set = !s.st.used[i] || IsIrap(s.nalType) ? nullptr : i < s.st.numNeg ? m_setBefore : m_setAfter;
        int* num = i < s.st.numNeg ? &m_numBefore : &m_numAfter;
        if (!add(found, (int32_t)std::clamp<int64_t>(poc, INT32_MIN, INT32_MAX), false, set, num)) return false;
    }
    if (m_numBefore + m_numAfter + m_numLt > 8) return false;  // NumPicTotalCurr
    for (int k = 0; k < DPB; k++) m_dpb[k].ref = mark[k];
    return true;
}

// First slice segment of a picture.
bool VulkanH265Decoder::StartPicture(const Slice& s) {
    m_pps = m_ppss[s.ppsId];
    const VkSharedBaseObj<H265Sps> sps = m_spss[m_pps->pps_seq_parameter_set_id];
    const bool irap = IsIrap(s.nalType);
    const bool noRasl = irap && (s.nalType != NAL_CRA || m_newSequence);
    m_slh = s;

    // A new SPS may only be activated by a random access point.
    const bool sizeChange = m_started && m_sps &&
                            (sps->pic_width_in_luma_samples != m_sps->pic_width_in_luma_samples ||
                             sps->pic_height_in_luma_samples != m_sps->pic_height_in_luma_samples ||
                             sps->bit_depth_luma_minus8 != m_sps->bit_depth_luma_minus8 ||
                             sps->bit_depth_chroma_minus8 != m_sps->bit_depth_chroma_minus8 ||
                             sps->chroma_format_idc != m_sps->chroma_format_idc);
    if (sizeChange && !irap) return false;
    m_sps = sps;
    // C.5.2.2: a CRA that starts a new sequence mid-stream never shows the earlier pictures. Decide before
    // StartSequence(), which shows them when the format changes.
    if (noRasl && s.nalType == NAL_CRA && m_order != 0) m_slh.noOutputOfPrior = 1;
    if ((irap || !m_started) && !StartSequence(*m_sps, m_slh)) return false;

    m_vps = m_vpss[m_sps->sps_video_parameter_set_id];
    if (!m_vps) {  // the client wants one: build it from the SPS
        VkSharedBaseObj<H265Vps> vps(new H265Vps());
        vps->vps_video_parameter_set_id = m_sps->sps_video_parameter_set_id;
        vps->vps_max_sub_layers_minus1 = m_sps->sps_max_sub_layers_minus1;
        vps->ptl = m_sps->ptl;
        vps->dpbm = m_sps->dpbm;
        m_vps = vps;
    }

    // 8.3.1
    const int maxLsb = 1 << (m_sps->log2_max_pic_order_cnt_lsb_minus4 + 4);
    const int lsb = IsIdr(s.nalType) ? 0 : (int)s.pocLsb;
    int64_t msb = 0;
    if (!noRasl && !IsIdr(s.nalType)) {
        const int prevLsb = m_prevTid0Poc & (maxLsb - 1);
        msb = (int64_t)m_prevTid0Poc - prevLsb;
        if (lsb < prevLsb && prevLsb - lsb >= maxLsb / 2) msb += maxLsb;
        else if (lsb > prevLsb && lsb - prevLsb > maxLsb / 2) msb -= maxLsb;
    }
    m_cur = Entry{};
    m_cur.poc = (int32_t)std::clamp<int64_t>(msb + lsb, INT32_MIN, INT32_MAX);

    if (noRasl) {
        // C.5.2.2
        if (m_slh.noOutputOfPrior) {
            for (Entry& e : m_dpb) {
                if (e.output) forget_picture(e.pic);
                e.output = false;
            }
        } else {
            BumpAll();
        }
        for (Entry& e : m_dpb) e.ref = 0;
    }
    if (irap) m_noRaslOutput = noRasl;
    m_newSequence = false;
    if (!ApplyRps(s)) return false;
    // A RASL picture whose references were never decoded: the stream was entered at its CRA picture (a seek
    // without end_of_seq). It is not decodable and not an error (8.1.3, NoRaslOutputFlag).
    if (s.nalType == NAL_RASL_N || s.nalType == NAL_RASL_R) {
        for (const int8_t* set : {m_setBefore, m_setAfter, m_setLt}) {
            for (int i = 0; i < 8; i++) {
                if (set[i] >= 0 && !m_refPics[set[i]]) {
                    m_skipRasl = true;
                    return false;
                }
            }
        }
    }
    RemoveUnused();
    while ((Waiting() > m_reorder || LatencyDue() || UsedEntries() >= m_dpbSize) && Bump()) {
    }

    VkPicIf* pic = nullptr;
    if (!m_pClient->AllocPictureBuffer(&pic) || !pic) return false;
    m_cur.pic = pic;
    m_cur.order = ++m_order;

    // prevTid0Pic: not RASL, RADL or a sub-layer non-reference picture.
    const bool leading = s.nalType >= NAL_RADL_N && s.nalType <= NAL_RASL_R;
    const bool subLayerNonRef = s.nalType < 16 && !(s.nalType & 1);
    if (s.temporalId == 0 && !leading && !subLayerNonRef) m_prevTid0Poc = m_cur.poc;
    m_picActive = true;
    return true;
}

bool VulkanH265Decoder::BeginPicture(VkParserPictureData* pd) {
    if (!m_picActive || !m_cur.pic) return false;
    const H265Sps& sps = *m_sps;
    const Slice& s = m_slh;
    VkParserHevcPictureData& h = pd->CodecSpecific.hevc;

    pd->PicWidthInMbs = (sps.pic_width_in_luma_samples + 15) >> 4;
    pd->FrameHeightInMbs = (sps.pic_height_in_luma_samples + 15) >> 4;
    pd->pCurrPic = m_cur.pic;
    pd->progressive_frame = 1;
    // A "sub-layer non-reference" picture is still a reference for higher temporal layers: it needs its slot.
    pd->ref_pic_flag = s.nalType >= 16 || (s.nalType & 1) || s.temporalId < sps.sps_max_sub_layers_minus1;
    pd->intra_pic_flag = IsIrap(s.nalType);
    pd->picture_order_count = m_cur.poc;
    pd->chroma_format = sps.chroma_format_idc;

    h.pStdVps = m_vps.Get();
    h.pStdSps = m_sps.Get();
    h.pStdPps = m_pps.Get();
    h.pic_parameter_set_id = m_pps->pps_pic_parameter_set_id;
    h.seq_parameter_set_id = sps.sps_seq_parameter_set_id;
    h.vps_video_parameter_set_id = m_vps->vps_video_parameter_set_id;
    h.IrapPicFlag = IsIrap(s.nalType);
    h.IdrPicFlag = IsIdr(s.nalType);
    h.short_term_ref_pic_set_sps_flag = (uint8_t)s.stRpsSpsFlag;
    h.NumBitsForShortTermRPSInSlice = s.numBitsSt;
    h.NumDeltaPocsOfRefRpsIdx = s.numDeltaPocsRefRps;
    h.NumPocTotalCurr = m_numBefore + m_numAfter + m_numLt;
    h.NumPocStCurrBefore = m_numBefore;
    h.NumPocStCurrAfter = m_numAfter;
    h.NumPocLtCurr = m_numLt;
    h.CurrPicOrderCntVal = m_cur.poc;
    for (int i = 0; i < m_numRefPics; i++) {
        h.RefPics[i] = m_refPics[i];
        h.PicOrderCntVal[i] = m_refPoc[i];
        h.IsLongTerm[i] = m_refLong[i];
    }
    memcpy(h.RefPicSetStCurrBefore, m_setBefore, sizeof(m_setBefore));
    memcpy(h.RefPicSetStCurrAfter, m_setAfter, sizeof(m_setAfter));
    memcpy(h.RefPicSetLtCurr, m_setLt, sizeof(m_setLt));
    h.bit_depth_luma_minus8 = sps.bit_depth_luma_minus8;
    h.bit_depth_chroma_minus8 = sps.bit_depth_chroma_minus8;
    return true;
}

// C.5.2.3: stores the decoded picture and shows what is due.
void VulkanH265Decoder::EndPicture() {
    if (!m_picActive || !m_cur.pic) return;
    for (Entry& e : m_dpb) {
        // only pictures that precede e in output order count
        if (e.pic && e.output && m_slh.picOutput && e.poc > m_cur.poc) e.latency++;
    }
    int free = -1;
    while (free < 0) {
        for (int i = 0; i < DPB && free < 0; i++) {
            if (!m_dpb[i].pic) free = i;
        }
        if (free < 0 && !Bump()) {
            Free(m_dpb[0]);  // a broken stream filled the DPB with references
        }
    }
    m_dpb[free] = m_cur;
    m_dpb[free].ref = 1;
    m_dpb[free].output = m_slh.picOutput != 0;
    if (!m_dpb[free].output) forget_picture(m_cur.pic);
    m_cur = Entry{};
    m_picActive = false;
    while ((Waiting() > m_reorder || LatencyDue()) && Bump()) {
    }
}
