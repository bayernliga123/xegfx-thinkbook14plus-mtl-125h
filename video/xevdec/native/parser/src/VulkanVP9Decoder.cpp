/*
* Copyright 2023 NVIDIA Corporation.
*
* Licensed under the Apache License, Version 2.0 (the "License");
* you may not use this file except in compliance with the License.
* You may obtain a copy of the License at
*
*    http://www.apache.org/licenses/LICENSE-2.0
*
* Unless required by applicable law or agreed to in writing, software
* distributed under the License is distributed on an "AS IS" BASIS,
* WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
* See the License for the specific language governing permissions and
* limitations under the License.
*/

#include <string.h>
#include <algorithm>

#include "VulkanVideoParserIf.h"
#include "vkvideo_parser/PictureBufferBase.h"
#include "VulkanVP9Decoder.h"

// Larger than any VP9 hardware limit; bounds everything derived from the size.
static const uint32_t VP9_MAX_DIMENSION = 16384;

void VulkanVP9Decoder::InitParser()
{
    m_bNoStartCodes = true;
    m_bEmulBytesPresent = false;
    EndOfStream();
}

void VulkanVP9Decoder::EndOfStream()
{
    if (m_pCurrPic) {
        m_pCurrPic->Release();
        m_pCurrPic = nullptr;
    }
    for (auto& ref : m_pBuffers) {
        if (ref.buffer) {
            ref.buffer->Release();
            ref.buffer = nullptr;
        }
    }
    m_lastFrameWidth = m_lastFrameHeight = 0;
    m_lastShowFrame = m_lastIntra = false;
}

// One packet is one frame or one superframe.
bool VulkanVP9Decoder::ParseByteStream(const VkParserBitstreamPacket* pck, size_t* pParsedBytes)
{
    if (pParsedBytes) {
        *pParsedBytes = 0;
    }
    if (pck->bDiscontinuity) {
        EndOfStream();
    }
    m_bPictureDropped = false;
    m_llCurrentPTS = pck->bPTSValid ? pck->llPTS : 0;

    const uint8_t* data = pck->pByteStream;
    const size_t size = data ? pck->nDataLength : 0;
    if (size > 0) {
        // Superframe index (Annex B of the specification).
        uint32_t sizes[8];
        uint32_t frames = 0;
        const uint8_t marker = data[size - 1];
        if ((marker & 0xe0) == 0xc0) {
            const uint32_t n = (marker & 0x7) + 1;
            const uint32_t mag = ((marker >> 3) & 0x3) + 1;
            const size_t indexSize = 2 + (size_t)mag * n;
            if (size >= indexSize && data[size - indexSize] == marker) {
                const uint8_t* x = data + size - indexSize + 1;
                size_t left = size - indexSize;
                for (uint32_t i = 0; i < n; i++) {
                    uint32_t sz = 0;
                    for (uint32_t j = 0; j < mag; j++) sz |= (uint32_t)(*x++) << (j * 8);
                    if (sz == 0 || sz > left) {
                        return false;
                    }
                    sizes[i] = sz;
                    left -= sz;
                }
                frames = n;
            }
        }
        if (frames == 0) {
            if (size > UINT32_MAX) return false;
            m_bPictureDropped |= !ParseFrame(data, (uint32_t)size);
        } else {
            for (uint32_t i = 0; i < frames; i++) {
                m_bPictureDropped |= !ParseFrame(data, sizes[i]);
                data += sizes[i];
            }
        }
        if (pParsedBytes) {
            *pParsedBytes = size;
        }
    }
    if (pck->bEOS) {
        end_of_stream();
    }
    return !m_bPictureDropped;
}

bool VulkanVP9Decoder::ParseFrame(const uint8_t* data, uint32_t size)
{
    // Its own buffer: the previous one may still be in use by the hardware.
    const VkDeviceSize align = std::max<VkDeviceSize>(m_bufferSizeAlignment, 1);
    const VkDeviceSize alignedSize = (size + align - 1) / align * align;
    if (!new_bitstream_buffer(alignedSize)) {
        return false;
    }
    memcpy(m_bitstreamData.GetBitstreamPtr(), data, size);
    memset(m_bitstreamData.GetBitstreamPtr() + size, 0, (size_t)(alignedSize - size));
    m_nalu = NvVkNalUnit();
    m_nalu.end_offset = size;
    init_dbits();

    if (!ParseUncompressedHeader()) {
        return false;
    }
    if (m_PicData.show_existing_frame) {
        VkPicIf* pic = m_pBuffers[m_PicData.frame_to_show_map_idx].buffer;
        if (!pic) {
            return false;
        }
        output_picture(pic);
        return true;
    }

    *m_pVkPictureData = VkParserPictureData();
    m_pVkPictureData->CodecSpecific.vp9 = m_PicData;
    m_pVkPictureData->numSlices = m_PicData.numTiles;
    m_pVkPictureData->bitstreamDataLen = (size_t)alignedSize;
    m_pVkPictureData->bitstreamData = m_bitstreamData.GetBitstreamBuffer();
    m_pVkPictureData->bitstreamDataOffset = 0;

    const bool begun = BeginPicture(m_pVkPictureData);
    const bool decoded = begun && m_pClient->DecodePicture(m_pVkPictureData);

    // Refresh even if decoding failed: the client knows the picture is unusable,
    // and keeping the old reference would silently predict from the wrong one.
    for (uint32_t i = 0; i < STD_VIDEO_VP9_NUM_REF_FRAMES; i++) {
        if (!((m_PicData.stdPictureInfo.refresh_frame_flags >> i) & 1)) {
            continue;
        }
        if (m_pBuffers[i].buffer) {
            m_pBuffers[i].buffer->Release();
        }
        m_pBuffers[i].buffer = m_pCurrPic;
        if (m_pCurrPic) {
            m_pCurrPic->AddRef();
        }
        m_pBuffers[i].color = m_PicData.stdColorConfig;
    }

    if (decoded && m_PicData.stdPictureInfo.flags.show_frame) {
        output_picture(m_pCurrPic);
    }
    if (m_pCurrPic) {
        m_pCurrPic->Release();
        m_pCurrPic = nullptr;
    }
    return decoded;
}

bool VulkanVP9Decoder::ParseUncompressedHeader()
{
    VkParserVp9PictureData *pPicData = &m_PicData;
    StdVideoDecodeVP9PictureInfo* pStdPicInfo = &m_PicData.stdPictureInfo;
    StdVideoVP9ColorConfig* pStdColorConfig = &m_PicData.stdColorConfig;

    if (u(2) != VP9_FRAME_MARKER) {
        return false;
    }
    uint32_t profile = u(1);
    profile |= u(1) << 1;
    if (profile == 3 && u(1) != 0) {
        return false;
    }

    pPicData->show_existing_frame = u(1);
    if (pPicData->show_existing_frame) {
        pPicData->frame_to_show_map_idx = u(3);
        return !overrun();
    }

    pStdPicInfo->profile = (StdVideoVP9Profile)profile;
    pStdPicInfo->frame_type = (StdVideoVP9FrameType)u(1);
    // Nothing below may leak from the previous frame.
    pStdPicInfo->flags = StdVideoDecodeVP9PictureInfoFlags();
    pStdPicInfo->reset_frame_context = 0;
    pStdPicInfo->ref_frame_sign_bias_mask = 0;
    pStdPicInfo->interpolation_filter = STD_VIDEO_VP9_INTERPOLATION_FILTER_EIGHTTAP;
    pStdPicInfo->flags.show_frame = u(1);
    pStdPicInfo->flags.error_resilient_mode = u(1);
    for (uint32_t i = 0; i < STD_VIDEO_VP9_REFS_PER_FRAME; ++i) {
        pPicData->ref_frame_idx[i] = 0;
    }

    if (pStdPicInfo->frame_type == STD_VIDEO_VP9_FRAME_TYPE_KEY) {
        if (u(24) != VP9_FRAME_SYNC_CODE || !ParseColorConfig()) {
            return false;
        }
        pStdPicInfo->refresh_frame_flags = (1 << STD_VIDEO_VP9_NUM_REF_FRAMES) - 1;
        pPicData->FrameIsIntra = true;
        if (!ParseFrameAndRenderSize()) {
            return false;
        }
    } else { // non key frame
        pStdPicInfo->flags.intra_only = pStdPicInfo->flags.show_frame ? 0 : u(1);
        pPicData->FrameIsIntra = pStdPicInfo->flags.intra_only;
        pStdPicInfo->reset_frame_context = pStdPicInfo->flags.error_resilient_mode ? 0 : u(2);

        if (pStdPicInfo->flags.intra_only) {
            if (u(24) != VP9_FRAME_SYNC_CODE) {
                return false;
            }
            if (pStdPicInfo->profile > STD_VIDEO_VP9_PROFILE_0) {
                if (!ParseColorConfig()) {
                    return false;
                }
            } else {
                *pStdColorConfig = StdVideoVP9ColorConfig();
                pStdColorConfig->color_space = STD_VIDEO_VP9_COLOR_SPACE_BT_601;
                pStdColorConfig->subsampling_x = 1;
                pStdColorConfig->subsampling_y = 1;
                pStdColorConfig->BitDepth = 8;
            }
            pStdPicInfo->refresh_frame_flags = u(STD_VIDEO_VP9_NUM_REF_FRAMES);
            if (!ParseFrameAndRenderSize()) {
                return false;
            }
        } else { // inter frame
            pStdPicInfo->refresh_frame_flags = u(STD_VIDEO_VP9_NUM_REF_FRAMES);
            for (uint32_t i = 0; i < STD_VIDEO_VP9_REFS_PER_FRAME; i++) {
                pPicData->ref_frame_idx[i] = u(3);
                pStdPicInfo->ref_frame_sign_bias_mask |= (u(1) << (STD_VIDEO_VP9_REFERENCE_NAME_LAST_FRAME + i));
            }
            // Colour configuration comes from an earlier key or intra-only frame.
            if (pStdColorConfig->BitDepth == 0) {
                return false;
            }
            if (!ParseFrameAndRenderSizeWithRefs()) {
                return false;
            }
            pStdPicInfo->flags.allow_high_precision_mv = u(1);
            if (u(1)) { // is_filter_switchable
                pStdPicInfo->interpolation_filter = STD_VIDEO_VP9_INTERPOLATION_FILTER_SWITCHABLE;
            } else {
                const StdVideoVP9InterpolationFilter literal_to_filter[] = {
                    STD_VIDEO_VP9_INTERPOLATION_FILTER_EIGHTTAP_SMOOTH,
                    STD_VIDEO_VP9_INTERPOLATION_FILTER_EIGHTTAP,
                    STD_VIDEO_VP9_INTERPOLATION_FILTER_EIGHTTAP_SHARP,
                    STD_VIDEO_VP9_INTERPOLATION_FILTER_BILINEAR };
                pStdPicInfo->interpolation_filter = literal_to_filter[u(2)];
            }
        }
    }

    if (!pStdPicInfo->flags.error_resilient_mode) {
        pStdPicInfo->flags.refresh_frame_context = u(1);
        pStdPicInfo->flags.frame_parallel_decoding_mode = u(1);
    } else {
        pStdPicInfo->flags.frame_parallel_decoding_mode = 1;
    }
    pStdPicInfo->frame_context_idx = u(2);

    if (pPicData->FrameIsIntra || pStdPicInfo->flags.error_resilient_mode) {
        StdVideoVP9Segmentation* pStdSegment = &pPicData->stdSegmentation;
        // setup_past_independence()
        memset(pStdSegment->FeatureEnabled, 0, sizeof(pStdSegment->FeatureEnabled));
        memset(pStdSegment->FeatureData, 0, sizeof(pStdSegment->FeatureData));
        pStdSegment->flags.segmentation_abs_or_delta_update = 0;
        memset(pStdSegment->segmentation_tree_probs, 255, sizeof(pStdSegment->segmentation_tree_probs));
        memset(pStdSegment->segmentation_pred_prob, 255, sizeof(pStdSegment->segmentation_pred_prob));
        pStdPicInfo->ref_frame_sign_bias_mask = 0;
        // XEV: frame_context_idx stays as signalled; the driver needs it
        // for reset_frame_context == 2.
    }

    ParseLoopFilterParams();
    ParseQuantizationParams();
    ParseSegmentationParams();
    ParseTileInfo();

    pPicData->compressedHeaderSize = u(16);
    pPicData->uncompressedHeaderOffset = 0;
    pPicData->compressedHeaderOffset = (consumed_bits() + 7) >> 3;
    pPicData->tilesOffset = pPicData->compressedHeaderOffset + pPicData->compressedHeaderSize;
    if (overrun() || pPicData->compressedHeaderSize == 0 || pPicData->tilesOffset >= m_nalu.end_offset) {
        return false;
    }

    // Prediction from the previous frame's motion vectors.
    pStdPicInfo->flags.UsePrevFrameMvs = !pPicData->FrameIsIntra && !pStdPicInfo->flags.error_resilient_mode &&
                                         m_lastShowFrame && !m_lastIntra &&
                                         m_lastFrameWidth == pPicData->FrameWidth &&
                                         m_lastFrameHeight == pPicData->FrameHeight;
    m_lastFrameWidth = pPicData->FrameWidth;
    m_lastFrameHeight = pPicData->FrameHeight;
    m_lastShowFrame = pStdPicInfo->flags.show_frame;
    m_lastIntra = pPicData->FrameIsIntra;

    const uint32_t sx = pStdColorConfig->subsampling_x, sy = pStdColorConfig->subsampling_y;
    if (!sx && sy) {
        return false;  // 4:4:0 has no Vulkan chroma subsampling
    }
    pPicData->ChromaFormat = (sx && sy) ? 1 : (sx ? 2 : 3);
    return true;
}

bool VulkanVP9Decoder::ParseColorConfig()
{
    StdVideoDecodeVP9PictureInfo* pStdPicInfo = &m_PicData.stdPictureInfo;
    StdVideoVP9ColorConfig* pStdColorConfig = &m_PicData.stdColorConfig;
    const bool odd = pStdPicInfo->profile == STD_VIDEO_VP9_PROFILE_1 || pStdPicInfo->profile == STD_VIDEO_VP9_PROFILE_3;

    *pStdColorConfig = StdVideoVP9ColorConfig();
    if (pStdPicInfo->profile >= STD_VIDEO_VP9_PROFILE_2) {
        pStdColorConfig->BitDepth = u(1) ? 12 : 10;
    } else {
        pStdColorConfig->BitDepth = 8;
    }
    pStdColorConfig->color_space = (StdVideoVP9ColorSpace)u(3);
    if (pStdColorConfig->color_space != STD_VIDEO_VP9_COLOR_SPACE_RGB) {
        pStdColorConfig->flags.color_range = u(1);
        if (odd) {
            pStdColorConfig->subsampling_x = u(1);
            pStdColorConfig->subsampling_y = u(1);
            if (u(1)) return false;
        } else {
            pStdColorConfig->subsampling_x = 1;
            pStdColorConfig->subsampling_y = 1;
        }
    } else {
        pStdColorConfig->flags.color_range = 1;
        if (!odd || u(1)) return false;  // RGB is 4:4:4, profile 1 or 3 only
    }
    return true;
}

void VulkanVP9Decoder::ParseRenderSize()
{
    if (u(1)) { // render_and_frame_size_different
        m_PicData.renderWidth = u(16) + 1;
        m_PicData.renderHeight = u(16) + 1;
    } else {
        m_PicData.renderWidth = m_PicData.FrameWidth;
        m_PicData.renderHeight = m_PicData.FrameHeight;
    }
}

static bool SetImageSize(VkParserVp9PictureData* p, uint32_t width, uint32_t height)
{
    if (width == 0 || height == 0 || width > VP9_MAX_DIMENSION || height > VP9_MAX_DIMENSION) {
        return false;
    }
    p->FrameWidth = width;
    p->FrameHeight = height;
    p->MiCols = (width + 7) >> 3;
    p->MiRows = (height + 7) >> 3;
    p->Sb64Cols = (p->MiCols + 7) >> 3;
    p->Sb64Rows = (p->MiRows + 7) >> 3;
    return true;
}

bool VulkanVP9Decoder::ParseFrameAndRenderSize()
{
    const uint32_t width = u(16) + 1;
    const uint32_t height = u(16) + 1;
    if (!SetImageSize(&m_PicData, width, height)) {
        return false;
    }
    ParseRenderSize();
    return true;
}

bool VulkanVP9Decoder::ParseFrameAndRenderSizeWithRefs()
{
    bool found = false;
    for (uint32_t i = 0; i < STD_VIDEO_VP9_REFS_PER_FRAME && !found; ++i) {
        found = u(1);
        if (found) {
            VkPicIf* pRefPic = m_pBuffers[m_PicData.ref_frame_idx[i]].buffer;
            if (!pRefPic || !SetImageSize(&m_PicData, pRefPic->decodeWidth, pRefPic->decodeHeight)) {
                return false;  // size unknown: the reference is lost
            }
            m_PicData.stdColorConfig = m_pBuffers[m_PicData.ref_frame_idx[i]].color;  // as FFmpeg
            ParseRenderSize();
        }
    }
    if (!found && !ParseFrameAndRenderSize()) {
        return false;
    }
    // Matching format for every reference; scaling limits for at least one (libvpx, FFmpeg).
    const StdVideoVP9ColorConfig& cc = m_PicData.stdColorConfig;
    const int64_t w = m_PicData.FrameWidth, h = m_PicData.FrameHeight;
    bool scalable = false;
    for (uint32_t i = 0; i < STD_VIDEO_VP9_REFS_PER_FRAME; ++i) {
        const vp9_ref_frames_s& ref = m_pBuffers[m_PicData.ref_frame_idx[i]];
        if (!ref.buffer) {
            scalable = true;  // the client substitutes or drops
            continue;
        }
        if (ref.color.BitDepth != cc.BitDepth || ref.color.subsampling_x != cc.subsampling_x ||
            ref.color.subsampling_y != cc.subsampling_y) {
            return false;
        }
        scalable |= 2 * w >= ref.buffer->decodeWidth && 2 * h >= ref.buffer->decodeHeight &&
                    w <= 16ll * ref.buffer->decodeWidth && h <= 16ll * ref.buffer->decodeHeight;
    }
    return scalable;
}

void VulkanVP9Decoder::ParseLoopFilterParams()
{
    VkParserVp9PictureData *pPicData = &m_PicData;
    StdVideoDecodeVP9PictureInfo *pStdPicInfo = &m_PicData.stdPictureInfo;
    StdVideoVP9LoopFilter* pStdLoopFilter = &m_PicData.stdLoopFilter;

    if (pPicData->FrameIsIntra || pStdPicInfo->flags.error_resilient_mode) {
        // setup_past_independence() for loop filter params
        m_loopFilterRefDeltas[0] = 1;
        m_loopFilterRefDeltas[1] = 0;
        m_loopFilterRefDeltas[2] = -1;
        m_loopFilterRefDeltas[3] = -1;
        memset(m_loopFilterModeDeltas, 0, sizeof(m_loopFilterModeDeltas));
    }

    *pStdLoopFilter = StdVideoVP9LoopFilter();  // XEV: update masks accumulated across frames
    pStdLoopFilter->loop_filter_level = u(6);
    pStdLoopFilter->loop_filter_sharpness = u(3);
    pStdLoopFilter->flags.loop_filter_delta_enabled = u(1);
    if (pStdLoopFilter->flags.loop_filter_delta_enabled) {
        pStdLoopFilter->flags.loop_filter_delta_update = u(1);
        if (pStdLoopFilter->flags.loop_filter_delta_update) {
            for (uint32_t i = 0; i < STD_VIDEO_VP9_MAX_REF_FRAMES; i++) {
                if (u(1)) {
                    pStdLoopFilter->update_ref_delta |= 1 << i;
                    const int v = u(6);
                    m_loopFilterRefDeltas[i] = u(1) ? -v : v;
                }
            }
            for (uint32_t i = 0; i < STD_VIDEO_VP9_LOOP_FILTER_ADJUSTMENTS; i++) {
                if (u(1)) {
                    pStdLoopFilter->update_mode_delta |= 1 << i;
                    const int v = u(6);
                    m_loopFilterModeDeltas[i] = u(1) ? -v : v;  // XEV: negated the ref delta
                }
            }
        }
    }
    memcpy(pStdLoopFilter->loop_filter_ref_deltas, m_loopFilterRefDeltas, sizeof(m_loopFilterRefDeltas));
    memcpy(pStdLoopFilter->loop_filter_mode_deltas, m_loopFilterModeDeltas, sizeof(m_loopFilterModeDeltas));
}

void VulkanVP9Decoder::ParseQuantizationParams()
{
   VkParserVp9PictureData *pPicData = &m_PicData;
   StdVideoDecodeVP9PictureInfo* pStdPicInfo = &pPicData->stdPictureInfo;

    pStdPicInfo->base_q_idx = u(8);
    pStdPicInfo->delta_q_y_dc = ReadDeltaQ();
    pStdPicInfo->delta_q_uv_dc = ReadDeltaQ();
    pStdPicInfo->delta_q_uv_ac = ReadDeltaQ();
}

int32_t VulkanVP9Decoder::ReadDeltaQ()
{
    int32_t delta;
    if (u(1)) {
        delta = u(4);
        if (u(1)) {
            delta = -delta;
        }
        return delta;
    } else {
        return 0;
    }
}

void VulkanVP9Decoder::ParseSegmentationParams()
{
    uint8_t segmentation_feature_bits[STD_VIDEO_VP9_SEG_LVL_MAX] = { 8, 6, 2, 0};
    uint8_t segmentation_feature_signed[STD_VIDEO_VP9_SEG_LVL_MAX] = {1, 1, 0, 0};

    StdVideoDecodeVP9PictureInfo* pStdPicInfo = &m_PicData.stdPictureInfo;
    StdVideoVP9Segmentation* pSegment = &m_PicData.stdSegmentation;

    pSegment->flags.segmentation_update_map = 0;
    pSegment->flags.segmentation_temporal_update = 0;
    pSegment->flags.segmentation_update_data = 0;  // XEV: was left from the previous frame

    pStdPicInfo->flags.segmentation_enabled = u(1);
    if (pStdPicInfo->flags.segmentation_enabled == 0) {
        return;
    }

    pSegment->flags.segmentation_update_map = u(1);

    if (pSegment->flags.segmentation_update_map == 1) {

        for (uint32_t i = 0; i < STD_VIDEO_VP9_MAX_SEGMENTATION_TREE_PROBS; i++) {
            uint8_t prob_coded = u(1);
            pSegment->segmentation_tree_probs[i] = (prob_coded == 1) ? u(8) : VP9_MAX_PRBABILITY;
        }

        pSegment->flags.segmentation_temporal_update = u(1);
        for (uint32_t i = 0; i < STD_VIDEO_VP9_MAX_SEGMENTATION_PRED_PROB; i++) {
            if (pSegment->flags.segmentation_temporal_update) {
                uint8_t prob_coded = u(1);
                pSegment->segmentation_pred_prob[i] = (prob_coded == 1) ? u(8) : VP9_MAX_PRBABILITY;
            } else {
                pSegment->segmentation_pred_prob[i] = VP9_MAX_PRBABILITY;
            }
        }
    }

    pSegment->flags.segmentation_update_data = u(1);
    if (pSegment->flags.segmentation_update_data == 1) {
        pSegment->flags.segmentation_abs_or_delta_update = u(1);

        /* Clear all previous segment data */
        memset(pSegment->FeatureEnabled, 0, sizeof(pSegment->FeatureEnabled));
        memset(pSegment->FeatureData, 0, sizeof(pSegment->FeatureData));

        for (uint32_t i = 0; i < STD_VIDEO_VP9_MAX_SEGMENTS; i++) {
            for (uint32_t j = 0; j < STD_VIDEO_VP9_SEG_LVL_MAX; j++) {
                uint8_t feature_enabled = u(1);
                pSegment->FeatureEnabled[i] |= (feature_enabled << j);

                if (feature_enabled == 1) {
                    pSegment->FeatureData[i][j] = u(segmentation_feature_bits[j]);

                    if (segmentation_feature_signed[j] == 1) {
                        if (u(1) == 1) {
                            pSegment->FeatureData[i][j] = -pSegment->FeatureData[i][j];
                        }
                    }
                }
            }
        }

    } // segmentation_update_data
}

void VulkanVP9Decoder::ParseTileInfo()
{
    VkParserVp9PictureData* pPicData = &m_PicData;
    StdVideoDecodeVP9PictureInfo* pStdPicInfo = &m_PicData.stdPictureInfo;

    uint32_t minLog2 = 0;
    while (((uint32_t)VP9_MAX_TILE_WIDTH_B64 << minLog2) < pPicData->Sb64Cols) {
        minLog2++;
    }
    uint32_t maxLog2 = 1;
    while ((pPicData->Sb64Cols >> maxLog2) >= VP9_MIN_TILE_WIDTH_B64) {
        maxLog2++;
    }
    maxLog2--;

    pStdPicInfo->tile_cols_log2 = minLog2;
    while (pStdPicInfo->tile_cols_log2 < maxLog2 && u(1)) {
        pStdPicInfo->tile_cols_log2++;
    }
    pStdPicInfo->tile_rows_log2 = u(1);
    if (pStdPicInfo->tile_rows_log2 == 1) {
        pStdPicInfo->tile_rows_log2 += u(1);
    }
    pPicData->numTiles = (1 << pStdPicInfo->tile_rows_log2) * (1 << pStdPicInfo->tile_cols_log2);
}

bool VulkanVP9Decoder::BeginPicture(VkParserPictureData* pnvpd)
{
    VkParserVp9PictureData* const vp9 = &pnvpd->CodecSpecific.vp9;
    const StdVideoVP9ColorConfig& cc = vp9->stdColorConfig;
    const uint32_t width = vp9->FrameWidth;
    const uint32_t height = vp9->FrameHeight;

    VkParserSequenceInfo nvsi = m_ExtSeqInfo;
    nvsi.eCodec = VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR;
    nvsi.nChromaFormat = vp9->ChromaFormat;
    nvsi.nMaxWidth = width;
    nvsi.nMaxHeight = height;
    nvsi.nCodedWidth = width;
    nvsi.nCodedHeight = height;
    // The frame size is what gets displayed; render_size only hints the aspect.
    nvsi.nDisplayWidth = width;
    nvsi.nDisplayHeight = height;
    nvsi.lDARWidth = vp9->renderWidth;
    nvsi.lDARHeight = vp9->renderHeight;
    nvsi.bProgSeq = true; // VP9 doesn't have explicit interlaced coding.
    nvsi.nMinNumDpbSlots = 9;
    nvsi.nMinNumDecodeSurfaces = 9;
    nvsi.uBitDepthLumaMinus8 = cc.BitDepth - 8;
    nvsi.uBitDepthChromaMinus8 = cc.BitDepth - 8;
    nvsi.codecProfile = vp9->stdPictureInfo.profile;
    static const uint8_t matrix[8] = { 2, 5, 1, 6, 7, 9, 2, 0 };
    nvsi.uVideoFullRange = cc.flags.color_range;
    nvsi.lVideoFormat = VideoFormatUnspecified;
    nvsi.lColorPrimaries = ColorPrimariesUnspecified;
    nvsi.lTransferCharacteristics = TransferCharacteristicsUnspecified;
    nvsi.lMatrixCoefficients = matrix[cc.color_space & 7];

    if (!init_sequence(&nvsi)) {
        return false;
    }

    if (!m_pClient->AllocPictureBuffer(&m_pCurrPic) || !m_pCurrPic) {
        return false;
    }
    m_pCurrPic->decodeWidth = width;
    m_pCurrPic->decodeHeight = height;

    pnvpd->PicWidthInMbs = (width + 15) >> 4;
    pnvpd->FrameHeightInMbs = (height + 15) >> 4;
    pnvpd->pCurrPic = m_pCurrPic;
    pnvpd->progressive_frame = 1;
    pnvpd->ref_pic_flag = 1;
    pnvpd->intra_pic_flag = vp9->FrameIsIntra;
    pnvpd->chroma_format = vp9->ChromaFormat;

    for (uint32_t i = 0; i < STD_VIDEO_VP9_NUM_REF_FRAMES; i++) {
        vkPicBuffBase* pb = static_cast<vkPicBuffBase*>(m_pBuffers[i].buffer);
        vp9->pic_idx[i] = pb ? pb->m_picIdx : 0xff;
    }
    return true;
}
