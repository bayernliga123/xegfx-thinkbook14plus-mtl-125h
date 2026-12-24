/*
 * Copyright 2021 NVIDIA Corporation.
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
// XEV: rewritten glue between the codec parsers and the Vulkan Video handler.
// Upstream relied on assert() for DPB slot bookkeeping, which untrusted input can
// break; here every picture, slot and reference index is checked.
#include <stdlib.h>
#include <string.h>

#include <algorithm>
#include <new>

#include "vkvideo_parser/VulkanVideoParserIf.h"
#include "NvVideoParser/nvVulkanVideoParser.h"
#include "NvVideoParser/nvVulkanVideoUtils.h"
#include "vkvideo_parser/PictureBufferBase.h"
#include "vkvideo_parser/StdVideoPictureParametersSet.h"
#include "vkvideo_parser/VulkanVideoParser.h"

namespace NvVulkanDecoder
{

enum { MAX_SLOTS = 17, MAX_REFS = 16, MAX_PICS = 32 };

static vkPicBuffBase* GetPic(VkPicIf* p) { return static_cast<vkPicBuffBase*>(p); }

class VulkanVideoParser : public VkParserVideoDecodeClient, public IVulkanVideoParser {
public:
    VulkanVideoParser(VkVideoCodecOperationFlagBitsKHR codecType, uint64_t clockRate)
        : m_codecType(codecType), m_clockRate(clockRate) {}
    virtual ~VulkanVideoParser() { Deinitialize(); }

    int32_t AddRef() override { return ++m_refCount; }
    int32_t Release() override
    {
        int32_t ret = --m_refCount;
        if (ret == 0) delete this;
        return ret;
    }

    VkResult Initialize(VkSharedBaseObj<IVulkanVideoDecoderHandler>& handler,
                        VkSharedBaseObj<IVulkanVideoFrameBufferParserCb>& cb,
                        uint32_t defaultMinBufferSize, bool inlineParams, uint32_t errorThreshold);

    VkResult ParseVideoData(VkParserSourceDataPacket* pPacket, size_t* pParsedBytes, bool doPartialParsing) override;
    void FlushDisplay() override
    {
        try {
            if (m_vkParser) m_vkParser->FlushDisplay();
        } catch (const std::bad_alloc&) {
        }
    }

    // VkParserVideoDecodeClient
    int32_t BeginSequence(const VkParserSequenceInfo* pnvsi) override;
    bool AllocPictureBuffer(VkPicIf** ppPicBuf) override;
    bool DecodePicture(VkParserPictureData* pd) override;
    bool DisplayPicture(VkPicIf* pPicBuf, int64_t llPTS) override;
    void UnhandledNALU(const uint8_t*, size_t) override {}
    bool UpdatePictureParameters(VkSharedBaseObj<StdVideoPictureParametersSet>& obj,
                                 VkSharedBaseObj<VkVideoRefCountBase>& client) override
    {
        return m_decoderHandler && obj && m_decoderHandler->UpdatePictureParameters(obj, client);
    }
    VkDeviceSize GetBitstreamBuffer(VkDeviceSize size, VkDeviceSize offsetAlign, VkDeviceSize sizeAlign,
                                    const uint8_t* initData, VkDeviceSize initSize,
                                    VkSharedBaseObj<VulkanBitstreamBuffer>& buf) override
    {
        return m_decoderHandler->GetBitstreamBuffer(size, offsetAlign, sizeAlign, initData, initSize, buf);
    }

private:
    // One picture's references, built per codec and then handed to the handler.
    struct Frame {
        VkParserPerFrameDecodeParameters params{};
        VkVideoReferenceSlotInfoKHR slots[MAX_SLOTS + 1]{};
        uint32_t numRefs = 0;
    };

    void Deinitialize()
    {
        m_vkParser = nullptr;
        ResetPictures();
        m_decoderHandler = nullptr;
        m_videoFrameBufferCb = nullptr;
    }
    void ResetPictures()
    {
        for (int i = 0; i < MAX_SLOTS; i++) FreeSlot(i);
        m_valid = 0;
    }
    void FreeSlot(int slot)
    {
        if (m_slot[slot]) {
            vkPicBuffBase* pic = m_slot[slot];
            m_slot[slot] = nullptr;
            pic->Release();
        }
    }
    void SetSlot(int slot, vkPicBuffBase* pic)
    {
        pic->AddRef();
        FreeSlot(slot);
        m_slot[slot] = pic;
    }
    int FindSlot(const vkPicBuffBase* pic) const
    {
        for (int i = 0; pic && i < MAX_SLOTS; i++) {
            if (m_slot[i] == pic) return i;
        }
        return -1;
    }
    static int PicIndex(const vkPicBuffBase* pic)
    {
        return (pic && pic->m_picIdx >= 0 && pic->m_picIdx < MAX_PICS) ? pic->m_picIdx : -1;
    }
    // Decoded successfully and still held in a DPB slot: usable as a reference.
    bool Usable(const vkPicBuffBase* pic) const
    {
        int idx = PicIndex(pic);
        return idx >= 0 && (m_valid & (1u << idx)) && FindSlot(pic) >= 0;
    }
    vkPicBuffBase* AnyUsable(const vkPicBuffBase* exclude) const
    {
        for (int i = 0; i < m_numSlots; i++) {
            if (m_slot[i] && m_slot[i] != exclude && Usable(m_slot[i])) return m_slot[i];
        }
        return nullptr;
    }
    // Free the slots that are neither in keep[] nor the current picture, then
    // return the current picture's slot (allocating one), or -1.
    int AssignCurrentSlot(vkPicBuffBase* cur, vkPicBuffBase* const* keep, int numKeep, bool* newSlot)
    {
        for (int i = 0; i < MAX_SLOTS; i++) {
            if (m_slot[i] && m_slot[i] != cur && std::find(keep, keep + numKeep, m_slot[i]) == keep + numKeep) {
                FreeSlot(i);
            }
        }
        int slot = FindSlot(cur);
        *newSlot = slot < 0;
        for (int i = 0; slot < 0 && i < m_numSlots; i++) {
            if (!m_slot[i]) {
                SetSlot(i, cur);
                slot = i;
            }
        }
        return slot;
    }
    void AddRef_(Frame& f, int slot, vkPicBuffBase* pic, const void* dpbInfo, VkExtent2D extent = {})
    {
        uint32_t n = f.numRefs++;
        f.params.pictureResources[n].sType = VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR;
        f.params.pictureResources[n].codedExtent = extent;
        f.params.pGopReferenceImagesIndexes[n] = (int8_t)PicIndex(pic);
        f.slots[n].sType = VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR;
        f.slots[n].pNext = dpbInfo;
        f.slots[n].slotIndex = slot;
        f.slots[n].pPictureResource = &f.params.pictureResources[n];
    }
    // Calls the handler. setupSlot is the current picture's DPB slot.
    bool Submit(Frame& f, VkParserPictureData* pd, VkParserDecodePictureInfo& info, int setupSlot,
                bool newSlot, VkExtent2D extent = {},
                const void* setupDpbInfo = nullptr)
    {
        VkParserPerFrameDecodeParameters& p = f.params;
        vkPicBuffBase* cur = GetPic(pd->pCurrPic);
        VkVideoReferenceSlotInfoKHR setup{};
        setup.sType = VK_STRUCTURE_TYPE_VIDEO_REFERENCE_SLOT_INFO_KHR;
        setup.slotIndex = setupSlot;
        setup.pNext = setupDpbInfo;
        setup.pPictureResource = &p.dpbSetupPictureResource;
        p.dpbSetupPictureResource.sType = VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR;
        p.dpbSetupPictureResource.codedExtent = extent;
        p.numGopReferenceSlots = f.numRefs;
        p.decodeFrameInfo.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_INFO_KHR;
        p.decodeFrameInfo.dstPictureResource.sType = VK_STRUCTURE_TYPE_VIDEO_PICTURE_RESOURCE_INFO_KHR;
        p.decodeFrameInfo.pReferenceSlots = f.numRefs ? f.slots : nullptr;
        p.decodeFrameInfo.referenceSlotCount = f.numRefs;
        p.decodeFrameInfo.pSetupReferenceSlot = &setup;
        f.slots[f.numRefs] = setup;
        p.currPicIdx = PicIndex(cur);
        p.firstSliceIndex = 0;
        p.numSlices = pd->numSlices;
        p.bitstreamDataOffset = pd->bitstreamDataOffset;
        p.bitstreamDataLen = pd->bitstreamDataLen;
        p.bitstreamData = pd->bitstreamData;
        p.useInlinedPictureParameters = m_useInlineSessionParameters;

        info.pictureIndex = p.currPicIdx;
        info.flags.progressiveFrame = pd->progressive_frame;
        info.flags.fieldPic = pd->field_pic_flag;
        info.flags.repeatFirstField = pd->repeat_first_field;
        info.flags.refPic = pd->ref_pic_flag;
        if (pd->field_pic_flag) {
            info.flags.bottomField = pd->bottom_field_flag;
            info.flags.secondField = pd->second_field;
            info.flags.topFieldFirst = pd->top_field_first;
            info.flags.unpairedField = !pd->second_field;
        }
        info.frameSyncinfo.unpairedField = info.flags.unpairedField;

        const bool ok = m_decoderHandler->DecodePictureWithParameters(&p, &info) >= 0;
        if (ok) {
            m_valid |= 1u << p.currPicIdx;
        } else {
            m_valid &= ~(1u << p.currPicIdx);
            if (newSlot) FreeSlot(setupSlot);
        }
        return ok;
    }

    bool DecodeH264(VkParserPictureData* pd, VkParserDecodePictureInfo& info);
    bool DecodeH265(VkParserPictureData* pd, VkParserDecodePictureInfo& info);
    bool DecodeAV1(VkParserPictureData* pd, VkParserDecodePictureInfo& info);
    bool DecodeVP9(VkParserPictureData* pd, VkParserDecodePictureInfo& info);

    VkSharedBaseObj<VulkanVideoDecodeParser> m_vkParser;
    VkSharedBaseObj<IVulkanVideoDecoderHandler> m_decoderHandler;
    VkSharedBaseObj<IVulkanVideoFrameBufferParserCb> m_videoFrameBufferCb;
    std::atomic<int32_t> m_refCount{0};
    VkVideoCodecOperationFlagBitsKHR m_codecType;
    uint64_t m_clockRate;
    bool m_useInlineSessionParameters = false;
    VkParserSequenceInfo m_nvsi{};
    vkPicBuffBase* m_slot[MAX_SLOTS]{};   // holds a reference
    vkPicBuffBase* m_pics[MAX_PICS]{};    // picture index -> buffer (owned by the handler)
    uint32_t m_valid = 0;                 // picture indexes with decoded content
    int m_numSlots = MAX_SLOTS;
};

bool VulkanVideoParser::AllocPictureBuffer(VkPicIf** ppPicBuf)
{
    *ppPicBuf = nullptr;
    vkPicBuffBase* pic = m_videoFrameBufferCb ? m_videoFrameBufferCb->ReservePictureBuffer() : nullptr;
    if (!pic) return false;
    const int idx = PicIndex(pic);
    if (idx < 0) {
        pic->Release();
        return false;
    }
    m_pics[idx] = pic;
    m_valid &= ~(1u << idx);
    *ppPicBuf = pic;
    return true;
}

bool VulkanVideoParser::DisplayPicture(VkPicIf* pPicBuf, int64_t timestamp)
{
    vkPicBuffBase* pic = GetPic(pPicBuf);
    const int idx = PicIndex(pic);
    // XEV: a picture the handler never decoded must not be shown.
    if (idx < 0 || !(m_valid & (1u << idx)) || !m_videoFrameBufferCb) return false;
    VulkanVideoDisplayPictureInfo dispInfo{};
    dispInfo.timestamp = (VkVideotimestamp)timestamp;
    return m_videoFrameBufferCb->QueueDecodedPictureForDisplay((int8_t)idx, &dispInfo) == idx;
}

int32_t VulkanVideoParser::BeginSequence(const VkParserSequenceInfo* pnvsi)
{
    const bool update = m_nvsi.nCodedWidth != 0;
    const bool reformat = update && (pnvsi->nChromaFormat != m_nvsi.nChromaFormat ||
                                     pnvsi->uBitDepthLumaMinus8 != m_nvsi.uBitDepthLumaMinus8 ||
                                     pnvsi->uBitDepthChromaMinus8 != m_nvsi.uBitDepthChromaMinus8 ||
                                     pnvsi->codecProfile != m_nvsi.codecProfile);
    const bool resize = update && (pnvsi->nCodedWidth != m_nvsi.nCodedWidth || pnvsi->nCodedHeight != m_nvsi.nCodedHeight);
    const bool vpx = pnvsi->eCodec == VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR ||
                     pnvsi->eCodec == VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR;

    int slots = vpx ? 9 : MAX_SLOTS;
    if (pnvsi->nMinNumDpbSlots > 0) slots = std::min<int>(slots, pnvsi->nMinNumDpbSlots);
    // HEVC: the DPB (current picture included) holds at most 16, which is also all the driver offers.
    if (pnvsi->eCodec == VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR) slots = std::min(slots, 16);

    VkParserDetectedVideoFormat fmt{};
    fmt.sequenceUpdate = update;
    fmt.sequenceReconfigureFormat = reformat;
    fmt.sequenceReconfigureCodedExtent = resize;
    fmt.codec = pnvsi->eCodec;
    fmt.frame_rate.numerator = NV_FRAME_RATE_NUM(pnvsi->frameRate);
    fmt.frame_rate.denominator = NV_FRAME_RATE_DEN(pnvsi->frameRate);
    fmt.progressive_sequence = pnvsi->bProgSeq;
    fmt.coded_width = pnvsi->nCodedWidth;
    fmt.coded_height = pnvsi->nCodedHeight;
    fmt.display_area.right = pnvsi->nDisplayWidth;
    fmt.display_area.bottom = pnvsi->nDisplayHeight;
    fmt.max_session_width = pnvsi->nMaxWidth;
    fmt.max_session_height = pnvsi->nMaxHeight;
    fmt.filmGrainUsed = pnvsi->hasFilmGrain;
    fmt.chromaSubsampling = pnvsi->nChromaFormat == 0 ? VK_VIDEO_CHROMA_SUBSAMPLING_MONOCHROME_BIT_KHR
                          : pnvsi->nChromaFormat == 2 ? VK_VIDEO_CHROMA_SUBSAMPLING_422_BIT_KHR
                          : pnvsi->nChromaFormat == 3 ? VK_VIDEO_CHROMA_SUBSAMPLING_444_BIT_KHR
                                                      : VK_VIDEO_CHROMA_SUBSAMPLING_420_BIT_KHR;
    auto depth = [](int minus8) -> VkVideoComponentBitDepthFlagsKHR {
        return minus8 == 0 ? VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR
             : minus8 == 2 ? VK_VIDEO_COMPONENT_BIT_DEPTH_10_BIT_KHR
             : minus8 == 4 ? VK_VIDEO_COMPONENT_BIT_DEPTH_12_BIT_KHR
                           : VK_VIDEO_COMPONENT_BIT_DEPTH_INVALID_KHR;
    };
    fmt.lumaBitDepth = depth(pnvsi->uBitDepthLumaMinus8);
    fmt.chromaBitDepth = depth(pnvsi->uBitDepthChromaMinus8);
    if (!fmt.lumaBitDepth || !fmt.chromaBitDepth) return 0;
    fmt.bit_depth_luma_minus8 = pnvsi->uBitDepthLumaMinus8;
    fmt.bit_depth_chroma_minus8 = pnvsi->uBitDepthChromaMinus8;
    fmt.bitrate = pnvsi->lBitrate;
    fmt.display_aspect_ratio.x = pnvsi->lDARWidth;
    fmt.display_aspect_ratio.y = pnvsi->lDARHeight;
    fmt.video_signal_description.video_format = pnvsi->lVideoFormat;
    fmt.video_signal_description.video_full_range_flag = pnvsi->uVideoFullRange;
    fmt.video_signal_description.color_primaries = pnvsi->lColorPrimaries;
    fmt.video_signal_description.transfer_characteristics = pnvsi->lTransferCharacteristics;
    fmt.video_signal_description.matrix_coefficients = pnvsi->lMatrixCoefficients;
    fmt.minNumDecodeSurfaces = pnvsi->nMinNumDecodeSurfaces;
    fmt.maxNumDpbSlots = slots;
    fmt.codecProfile = pnvsi->codecProfile;

    const int32_t ret = m_decoderHandler ? m_decoderHandler->StartVideoSequence(&fmt) : 0;
    if (ret <= 0) return 0;

    // Pictures of another format (or, for H.26x, size) cannot be referenced any
    // more. VP9 and AV1 may predict across a size change.
    if (reformat || (resize && !vpx)) ResetPictures();
    for (int i = slots; i < MAX_SLOTS; i++) FreeSlot(i);
    m_numSlots = slots;
    m_nvsi = *pnvsi;
    return ret > 1 ? ret : pnvsi->nMinNumDecodeSurfaces;
}

bool VulkanVideoParser::DecodePicture(VkParserPictureData* pd)
{
    if (!m_decoderHandler || !pd->pCurrPic || PicIndex(GetPic(pd->pCurrPic)) < 0 || !pd->bitstreamData ||
        pd->numSlices == 0) {
        return false;
    }
    VkParserDecodePictureInfo info{};
    info.displayWidth = m_nvsi.nDisplayWidth;
    info.displayHeight = m_nvsi.nDisplayHeight;
    switch ((uint32_t)m_codecType) {
    case VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR: return DecodeH264(pd, info);
    case VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR: return DecodeH265(pd, info);
    case VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR: return DecodeAV1(pd, info);
    case VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR: return DecodeVP9(pd, info);
    default: return false;
    }
}

bool VulkanVideoParser::DecodeH264(VkParserPictureData* pd, VkParserDecodePictureInfo& info)
{
    const VkParserH264PictureData& in = pd->CodecSpecific.h264;
    if (!in.pStdSps || !in.pStdPps) return false;
    vkPicBuffBase* cur = GetPic(pd->pCurrPic);
    // The second field of a frame whose first field was not decoded.
    if (pd->second_field && !Usable(cur)) return false;

    Frame f;
    VkVideoDecodeH264DpbSlotInfoKHR dpbInfo[MAX_REFS];
    StdVideoDecodeH264ReferenceInfo refInfo[MAX_REFS];

    // Which entries have a real picture, and what can stand in for the others.
    vkPicBuffBase* keep[MAX_SLOTS + 1];
    int numKeep = 0, numEntries = 0;
    const VkParserH264DpbEntry* entry[MAX_REFS];
    vkPicBuffBase* real[MAX_REFS];
    bool broken = false;
    for (int i = 0; i < 17 && numEntries < MAX_REFS; i++) {
        const VkParserH264DpbEntry& e = in.dpb[i];
        if (!(e.used_for_reference & 3)) continue;
        vkPicBuffBase* pic = e.not_existing ? nullptr : GetPic(e.pPicBuf);
        entry[numEntries] = &e;
        real[numEntries] = Usable(pic) ? pic : nullptr;
        if (real[numEntries]) keep[numKeep++] = real[numEntries];
        else if (!e.not_existing) broken = true;
        numEntries++;
    }
    vkPicBuffBase* fallback = numKeep ? keep[numKeep - 1] : AnyUsable(cur);
    if (broken && !fallback) return false;
    // An inter picture without a single reference cannot be decoded.
    if (!pd->intra_pic_flag && !pd->second_field && numEntries == 0) {
        if (!fallback) return false;
        info.flags.refPic = pd->ref_pic_flag;
        f.params.missingReference = true;
    }
    if (fallback) keep[numKeep++] = fallback;

    bool newSlot;
    const int setup = AssignCurrentSlot(cur, keep, numKeep, &newSlot);
    if (setup < 0) return false;

    uint32_t taken = 1u << setup;
    for (int i = 0; i < numEntries; i++) {
        const VkParserH264DpbEntry& e = *entry[i];
        vkPicBuffBase* pic = real[i];
        int slot = FindSlot(pic);
        if (!pic) {
            // Non-existing frame (frame_num gap) or lost reference.
            if (!e.not_existing) f.params.missingReference = true;
            pic = fallback;
            if (!pic) continue;
            // Closest POC among the real references.
            int best = INT32_MAX;
            for (int j = 0; j < numEntries; j++) {
                if (!real[j]) continue;
                int64_t d = llabs((int64_t)entry[j]->FieldOrderCnt[0] - e.FieldOrderCnt[0]);
                if (d < best) {
                    best = (int)std::min<int64_t>(d, INT32_MAX - 1);
                    pic = real[j];
                }
            }
            slot = -1;
            for (int s = 0; s < m_numSlots; s++) {
                if (!m_slot[s] && !(taken & (1u << s))) {
                    slot = s;
                    break;
                }
            }
            if (slot < 0) continue;
        }
        taken |= 1u << slot;
        const uint32_t n = f.numRefs;
        StdVideoDecodeH264ReferenceInfo& r = refInfo[n] = StdVideoDecodeH264ReferenceInfo();
        r.FrameNum = (uint16_t)e.FrameIdx;
        r.flags.used_for_long_term_reference = e.is_long_term != 0;
        r.flags.is_non_existing = e.not_existing != 0;
        const uint32_t used = e.used_for_reference & 3;
        if (e.field_picture) {
            r.flags.top_field_flag = used & 1;
            r.flags.bottom_field_flag = (used >> 1) & 1;
        }
        r.PicOrderCnt[0] = e.FieldOrderCnt[0];
        r.PicOrderCnt[1] = e.FieldOrderCnt[1];
        dpbInfo[n] = { VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_DPB_SLOT_INFO_KHR, nullptr, &r };
        AddRef_(f, slot, pic, &dpbInfo[n]);
    }

    StdVideoDecodeH264PictureInfo std{};
    std.seq_parameter_set_id = in.seq_parameter_set_id;
    std.pic_parameter_set_id = in.pic_parameter_set_id;
    std.frame_num = (uint16_t)in.frame_num;
    std.idr_pic_id = in.idr_pic_id;
    std.flags.is_intra = pd->intra_pic_flag;
    std.flags.IdrPicFlag = in.IdrPicFlag;
    std.flags.field_pic_flag = pd->field_pic_flag;
    std.flags.bottom_field_flag = pd->field_pic_flag && pd->bottom_field_flag;
    std.flags.complementary_field_pair = pd->field_pic_flag && !pd->second_field;  // as FFmpeg
    std.flags.is_reference = pd->ref_pic_flag;
    if (!pd->field_pic_flag || pd->second_field) {
        std.PicOrderCnt[0] = in.CurrFieldOrderCnt[0];
        std.PicOrderCnt[1] = in.CurrFieldOrderCnt[1];
    } else {
        std.PicOrderCnt[pd->bottom_field_flag] = in.CurrFieldOrderCnt[pd->bottom_field_flag];
    }

    StdVideoDecodeH264ReferenceInfo curRef{};
    curRef.FrameNum = std.frame_num;
    curRef.flags.top_field_flag = pd->field_pic_flag && !pd->bottom_field_flag;
    curRef.flags.bottom_field_flag = pd->field_pic_flag && pd->bottom_field_flag;
    curRef.PicOrderCnt[0] = in.CurrFieldOrderCnt[0];
    curRef.PicOrderCnt[1] = in.CurrFieldOrderCnt[1];
    VkVideoDecodeH264DpbSlotInfoKHR curDpb = { VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_DPB_SLOT_INFO_KHR, nullptr, &curRef };

    VkVideoDecodeH264InlineSessionParametersInfoKHR inl{};
    inl.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_INLINE_SESSION_PARAMETERS_INFO_KHR;
    inl.pStdSPS = in.pStdSps->GetStdH264Sps();
    inl.pStdPPS = in.pStdPps->GetStdH264Pps();
    VkVideoDecodeH264PictureInfoKHR pic{};
    pic.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_H264_PICTURE_INFO_KHR;
    pic.pNext = m_useInlineSessionParameters ? &inl : nullptr;
    pic.pStdPictureInfo = &std;
    pic.sliceCount = pd->numSlices;
    uint32_t maxCount = 0;
    pic.pSliceOffsets = pd->bitstreamData->GetStreamMarkersPtr(0, maxCount);
    if (!pic.pSliceOffsets || maxCount < pd->numSlices) return false;

    f.params.pStdSps = in.pStdSps;
    f.params.pStdPps = in.pStdPps;
    f.params.decodeFrameInfo.pNext = &pic;
    return Submit(f, pd, info, setup, newSlot, {}, &curDpb);
}

bool VulkanVideoParser::DecodeH265(VkParserPictureData* pd, VkParserDecodePictureInfo& info)
{
    const VkParserHevcPictureData& in = pd->CodecSpecific.hevc;
    if (!in.pStdSps || !in.pStdPps) return false;
    vkPicBuffBase* cur = GetPic(pd->pCurrPic);

    Frame f;
    VkVideoDecodeH265DpbSlotInfoKHR dpbInfo[MAX_REFS];
    StdVideoDecodeH265ReferenceInfo refInfo[MAX_REFS];
    StdVideoDecodeH265PictureInfo std{};
    memset(std.RefPicSetStCurrBefore, 0xff, sizeof(std.RefPicSetStCurrBefore));
    memset(std.RefPicSetStCurrAfter, 0xff, sizeof(std.RefPicSetStCurrAfter));
    memset(std.RefPicSetLtCurr, 0xff, sizeof(std.RefPicSetLtCurr));

    const int num[3] = { in.NumPocStCurrBefore, in.NumPocStCurrAfter, in.NumPocLtCurr };
    const int8_t* const src[3] = { in.RefPicSetStCurrBefore, in.RefPicSetStCurrAfter, in.RefPicSetLtCurr };
    uint8_t* const dst[3] = { std.RefPicSetStCurrBefore, std.RefPicSetStCurrAfter, std.RefPicSetLtCurr };
    if (num[0] < 0 || num[1] < 0 || num[2] < 0 || num[0] > 8 || num[1] > 8 || num[2] > 8) return false;

    vkPicBuffBase* keep[MAX_SLOTS + 1];
    int numKeep = 0;
    vkPicBuffBase* real[MAX_REFS];
    for (int i = 0; i < MAX_REFS; i++) {
        vkPicBuffBase* pic = GetPic(in.RefPics[i]);
        real[i] = (Usable(pic) && pic != cur) ? pic : nullptr;
        if (real[i] && std::find(keep, keep + numKeep, real[i]) == keep + numKeep) keep[numKeep++] = real[i];
    }
    bool needFallback = false;
    for (int s = 0; s < 3; s++) {
        for (int i = 0; i < num[s]; i++) {
            const int idx = src[s][i];
            if (idx < 0 || idx >= MAX_REFS || !real[idx]) needFallback = true;
        }
    }
    vkPicBuffBase* fallback = nullptr;
    if (needFallback) {
        fallback = numKeep ? keep[numKeep - 1] : AnyUsable(cur);
        if (!fallback) return false;
        keep[numKeep++] = fallback;
        f.params.missingReference = true;
    }

    bool newSlot;
    const int setup = AssignCurrentSlot(cur, keep, numKeep, &newSlot);
    if (setup < 0) return false;

    uint32_t listed = 0;
    auto list = [&](vkPicBuffBase* pic, int poc, bool longTerm) {
        const int slot = FindSlot(pic);
        if (slot < 0 || (listed & (1u << slot)) || f.numRefs >= MAX_REFS) return;
        listed |= 1u << slot;
        const uint32_t n = f.numRefs;
        refInfo[n] = StdVideoDecodeH265ReferenceInfo();
        refInfo[n].PicOrderCntVal = poc;
        refInfo[n].flags.used_for_long_term_reference = longTerm;
        dpbInfo[n] = { VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_DPB_SLOT_INFO_KHR, nullptr, &refInfo[n] };
        AddRef_(f, slot, pic, &dpbInfo[n]);
    };
    for (int i = 0; i < MAX_REFS; i++) {
        if (real[i]) list(real[i], in.PicOrderCntVal[i], in.IsLongTerm[i] == 1);
    }
    for (int s = 0; s < 3; s++) {
        for (int i = 0; i < num[s]; i++) {
            const int idx = src[s][i];
            const bool ok = idx >= 0 && idx < MAX_REFS && real[idx];
            vkPicBuffBase* pic = ok ? real[idx] : fallback;
            if (!ok) list(pic, (idx >= 0 && idx < MAX_REFS) ? in.PicOrderCntVal[idx] : in.CurrPicOrderCntVal, s == 2);
            dst[s][i] = (uint8_t)FindSlot(pic);
        }
    }

    std.flags.IrapPicFlag = in.IrapPicFlag;
    std.flags.IdrPicFlag = in.IdrPicFlag;
    std.flags.IsReference = pd->ref_pic_flag;
    std.flags.short_term_ref_pic_set_sps_flag = in.short_term_ref_pic_set_sps_flag;
    std.sps_video_parameter_set_id = in.vps_video_parameter_set_id;
    std.pps_seq_parameter_set_id = in.seq_parameter_set_id;
    std.pps_pic_parameter_set_id = in.pic_parameter_set_id;
    std.NumDeltaPocsOfRefRpsIdx = (uint8_t)in.NumDeltaPocsOfRefRpsIdx;
    std.NumBitsForSTRefPicSetInSlice = (uint16_t)in.NumBitsForShortTermRPSInSlice;
    std.PicOrderCntVal = in.CurrPicOrderCntVal;

    StdVideoDecodeH265ReferenceInfo curRef{};
    curRef.PicOrderCntVal = in.CurrPicOrderCntVal;
    VkVideoDecodeH265DpbSlotInfoKHR curDpb = { VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_DPB_SLOT_INFO_KHR, nullptr, &curRef };

    VkVideoDecodeH265InlineSessionParametersInfoKHR inl{};
    inl.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_INLINE_SESSION_PARAMETERS_INFO_KHR;
    inl.pStdSPS = in.pStdSps->GetStdH265Sps();
    inl.pStdPPS = in.pStdPps->GetStdH265Pps();
    inl.pStdVPS = in.pStdVps ? in.pStdVps->GetStdH265Vps() : nullptr;
    if (m_useInlineSessionParameters && !inl.pStdVPS) return false;
    VkVideoDecodeH265PictureInfoKHR pic{};
    pic.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_H265_PICTURE_INFO_KHR;
    pic.pNext = m_useInlineSessionParameters ? &inl : nullptr;
    pic.pStdPictureInfo = &std;
    pic.sliceSegmentCount = pd->numSlices;
    uint32_t maxCount = 0;
    pic.pSliceSegmentOffsets = pd->bitstreamData->GetStreamMarkersPtr(0, maxCount);
    if (!pic.pSliceSegmentOffsets || maxCount < pd->numSlices) return false;

    f.params.pStdVps = in.pStdVps;
    f.params.pStdSps = in.pStdSps;
    f.params.pStdPps = in.pStdPps;
    f.params.decodeFrameInfo.pNext = &pic;
    return Submit(f, pd, info, setup, newSlot, {}, &curDpb);
}

bool VulkanVideoParser::DecodeAV1(VkParserPictureData* pd, VkParserDecodePictureInfo& info)
{
    VkParserAv1PictureData* in = &pd->CodecSpecific.av1;
    if (!in->pStdSps || in->khr_info.tileCount == 0) return false;
    vkPicBuffBase* cur = GetPic(pd->pCurrPic);
    const bool intra = in->std_info.frame_type == STD_VIDEO_AV1_FRAME_TYPE_KEY ||
                       in->std_info.frame_type == STD_VIDEO_AV1_FRAME_TYPE_INTRA_ONLY;

    Frame f;
    VkVideoDecodeAV1DpbSlotInfoKHR dpbInfo[8];

    vkPicBuffBase* map[STD_VIDEO_AV1_NUM_REF_FRAMES];
    vkPicBuffBase* keep[STD_VIDEO_AV1_NUM_REF_FRAMES + 1];
    int numKeep = 0;
    for (int i = 0; i < STD_VIDEO_AV1_NUM_REF_FRAMES; i++) {
        const int idx = in->pic_idx[i];
        vkPicBuffBase* pic = (idx >= 0 && idx < MAX_PICS) ? m_pics[idx] : nullptr;
        map[i] = (Usable(pic) && pic != cur) ? pic : nullptr;
        if (map[i] && std::find(keep, keep + numKeep, map[i]) == keep + numKeep) keep[numKeep++] = map[i];
    }
    vkPicBuffBase* fallback = nullptr;
    for (int i = 0; !intra && i < STD_VIDEO_AV1_REFS_PER_FRAME; i++) {
        const unsigned r = in->ref_frame_idx[i];
        if (r >= STD_VIDEO_AV1_NUM_REF_FRAMES) return false;
        if (!map[r] && !fallback) {
            fallback = numKeep ? keep[0] : AnyUsable(cur);
            // Hardware reference scaling only works within 2x down / 16x up.
            if (!fallback || 2ll * in->frame_width < fallback->decodeWidth ||
                2ll * in->frame_height < fallback->decodeHeight ||
                in->frame_width > 16ll * fallback->decodeWidth || in->frame_height > 16ll * fallback->decodeHeight) {
                return false;
            }
            keep[numKeep++] = fallback;
            f.params.missingReference = true;
        }
    }

    bool newSlot;
    const int setup = AssignCurrentSlot(cur, keep, numKeep, &newSlot);
    if (setup < 0) return false;

    VkVideoDecodeAV1PictureInfoKHR pic{};
    pic.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_PICTURE_INFO_KHR;
    uint32_t listed = 0;
    for (int i = 0; i < STD_VIDEO_AV1_REFS_PER_FRAME; i++) {
        pic.referenceNameSlotIndices[i] = -1;
        if (intra) continue;
        const unsigned r = in->ref_frame_idx[i];
        vkPicBuffBase* ref = map[r] ? map[r] : fallback;
        const int slot = FindSlot(ref);
        if (slot < 0) return false;
        pic.referenceNameSlotIndices[i] = slot;
        if (!(listed & (1u << slot))) {
            listed |= 1u << slot;
            const uint32_t n = f.numRefs;
            dpbInfo[n] = { VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_DPB_SLOT_INFO_KHR, nullptr, &in->dpbSlotInfos[r] };
            AddRef_(f, slot, ref, &dpbInfo[n]);
        }
    }

    StdVideoDecodeAV1PictureInfo std = in->std_info;
    std.pTileInfo = &in->tileInfo;
    std.pQuantization = &in->quantization;
    std.pSegmentation = &in->segmentation;
    std.pLoopFilter = &in->loopFilter;
    std.pCDEF = &in->CDEF;
    std.pLoopRestoration = &in->loopRestoration;
    std.pGlobalMotion = &in->globalMotion;
    std.pFilmGrain = &in->filmGrain;
    in->tileInfo.pWidthInSbsMinus1 = in->width_in_sbs_minus_1;
    in->tileInfo.pHeightInSbsMinus1 = in->height_in_sbs_minus_1;
    in->tileInfo.pMiColStarts = in->MiColStarts;
    in->tileInfo.pMiRowStarts = in->MiRowStarts;

    VkVideoDecodeAV1InlineSessionParametersInfoKHR inl{};
    inl.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_INLINE_SESSION_PARAMETERS_INFO_KHR;
    inl.pStdSequenceHeader = in->pStdSps->GetStdAV1Sps();
    pic.pNext = m_useInlineSessionParameters ? &inl : nullptr;
    pic.pStdPictureInfo = &std;
    pic.tileCount = in->khr_info.tileCount;
    pic.pTileOffsets = in->tileOffsets;
    pic.pTileSizes = in->tileSizes;

    VkVideoDecodeAV1DpbSlotInfoKHR setupDpb = { VK_STRUCTURE_TYPE_VIDEO_DECODE_AV1_DPB_SLOT_INFO_KHR, nullptr, &in->setupSlotInfo };
    pic.frameHeaderOffset = in->khr_info.frameHeaderOffset;
    // XEV: the profile is created without film grain support.
    std.flags.apply_grain = 0;

    f.params.pStdSps = in->pStdSps;
    f.params.decodeFrameInfo.pNext = &pic;
    info.displayWidth = in->upscaled_width;
    info.displayHeight = in->frame_height;
    return Submit(f, pd, info, setup, newSlot, { in->frame_width, in->frame_height }, &setupDpb);
}

bool VulkanVideoParser::DecodeVP9(VkParserPictureData* pd, VkParserDecodePictureInfo& info)
{
    VkParserVp9PictureData* in = &pd->CodecSpecific.vp9;
    vkPicBuffBase* cur = GetPic(pd->pCurrPic);
    const bool intra = in->FrameIsIntra;

    Frame f;
    vkPicBuffBase* map[STD_VIDEO_VP9_NUM_REF_FRAMES];
    vkPicBuffBase* keep[STD_VIDEO_VP9_NUM_REF_FRAMES + 1];
    int numKeep = 0;
    for (int i = 0; i < STD_VIDEO_VP9_NUM_REF_FRAMES; i++) {
        const unsigned idx = in->pic_idx[i];
        vkPicBuffBase* pic = idx < MAX_PICS ? m_pics[idx] : nullptr;
        map[i] = (Usable(pic) && pic != cur) ? pic : nullptr;
        if (map[i] && std::find(keep, keep + numKeep, map[i]) == keep + numKeep) keep[numKeep++] = map[i];
    }
    auto scalable = [&](const vkPicBuffBase* ref) {
        return 2ll * in->FrameWidth >= ref->decodeWidth && 2ll * in->FrameHeight >= ref->decodeHeight &&
               in->FrameWidth <= 16ll * ref->decodeWidth && in->FrameHeight <= 16ll * ref->decodeHeight;
    };
    vkPicBuffBase* fallback = nullptr;
    for (int i = 0; !intra && i < STD_VIDEO_VP9_REFS_PER_FRAME; i++) {
        const unsigned r = in->ref_frame_idx[i];
        if (r >= STD_VIDEO_VP9_NUM_REF_FRAMES) return false;
        if (map[r] && scalable(map[r])) continue;
        // The driver programs a scale factor for every name, so a reference outside the hardware
        // limits (legal if no block uses it) is replaced like a lost one.
        if (!fallback) {
            for (int k = 0; k < numKeep && !fallback; k++) {
                if (scalable(keep[k])) fallback = keep[k];
            }
            if (!fallback) fallback = AnyUsable(cur);
            if (!fallback || !scalable(fallback)) return false;
            keep[numKeep++] = fallback;
        }
        if (!map[r]) f.params.missingReference = true;
    }

    bool newSlot;
    const int setup = AssignCurrentSlot(cur, keep, numKeep, &newSlot);
    if (setup < 0) return false;

    StdVideoDecodeVP9PictureInfo std = in->stdPictureInfo;
    std.pColorConfig = &in->stdColorConfig;
    std.pSegmentation = std.flags.segmentation_enabled ? &in->stdSegmentation : nullptr;
    std.pLoopFilter = &in->stdLoopFilter;
    VkVideoDecodeVP9PictureInfoKHR pic{};
    pic.sType = VK_STRUCTURE_TYPE_VIDEO_DECODE_VP9_PICTURE_INFO_KHR;
    pic.pStdPictureInfo = &std;
    pic.uncompressedHeaderOffset = in->uncompressedHeaderOffset;
    pic.compressedHeaderOffset = in->compressedHeaderOffset;
    pic.tilesOffset = in->tilesOffset;
    uint32_t listed = 0;
    for (int i = 0; i < STD_VIDEO_VP9_REFS_PER_FRAME; i++) {
        pic.referenceNameSlotIndices[i] = -1;
        if (intra) continue;
        const unsigned r = in->ref_frame_idx[i];
        vkPicBuffBase* ref = map[r] && scalable(map[r]) ? map[r] : fallback;
        const int slot = FindSlot(ref);
        if (slot < 0) return false;
        pic.referenceNameSlotIndices[i] = slot;
        if (!(listed & (1u << slot))) {
            listed |= 1u << slot;
            AddRef_(f, slot, ref, nullptr, { (uint32_t)ref->decodeWidth, (uint32_t)ref->decodeHeight });
        }
    }

    f.params.decodeFrameInfo.pNext = &pic;
    info.displayWidth = in->FrameWidth;
    info.displayHeight = in->FrameHeight;
    return Submit(f, pd, info, setup, newSlot, { in->FrameWidth, in->FrameHeight });
}

VkResult VulkanVideoParser::Initialize(VkSharedBaseObj<IVulkanVideoDecoderHandler>& handler,
                                       VkSharedBaseObj<IVulkanVideoFrameBufferParserCb>& cb,
                                       uint32_t defaultMinBufferSize, bool inlineParams, uint32_t errorThreshold)
{
    Deinitialize();
    m_useInlineSessionParameters = inlineParams;
    m_decoderHandler = handler;
    m_videoFrameBufferCb = cb;
    memset(&m_nvsi, 0, sizeof(m_nvsi));

    VkParserInitDecodeParameters nvdp{};
    nvdp.interfaceVersion = NV_VULKAN_VIDEO_PARSER_API_VERSION;
    nvdp.pClient = this;
    nvdp.defaultMinBufferSize = std::max<uint32_t>(defaultMinBufferSize, 64 * 1024);
    nvdp.bufferOffsetAlignment = 256;
    nvdp.bufferSizeAlignment = 256;
    nvdp.referenceClockRate = m_clockRate;
    nvdp.errorThreshold = errorThreshold;
    nvdp.outOfBandPictureParameters = !inlineParams;
    nvdp.isAnnexB = false;

    static const VkExtensionProperties h264 = { VK_STD_VULKAN_VIDEO_CODEC_H264_DECODE_EXTENSION_NAME, VK_STD_VULKAN_VIDEO_CODEC_H264_DECODE_SPEC_VERSION };
    static const VkExtensionProperties h265 = { VK_STD_VULKAN_VIDEO_CODEC_H265_DECODE_EXTENSION_NAME, VK_STD_VULKAN_VIDEO_CODEC_H265_DECODE_SPEC_VERSION };
    static const VkExtensionProperties av1 = { VK_STD_VULKAN_VIDEO_CODEC_AV1_DECODE_EXTENSION_NAME, VK_STD_VULKAN_VIDEO_CODEC_AV1_DECODE_SPEC_VERSION };
    static const VkExtensionProperties vp9 = { VK_STD_VULKAN_VIDEO_CODEC_VP9_DECODE_EXTENSION_NAME, VK_STD_VULKAN_VIDEO_CODEC_VP9_DECODE_SPEC_VERSION };
    const VkExtensionProperties* ver = m_codecType == VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR ? &h264
                                     : m_codecType == VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR ? &h265
                                     : m_codecType == VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR ? &av1
                                     : m_codecType == VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR ? &vp9 : nullptr;
    if (!ver) return VK_ERROR_VIDEO_PROFILE_CODEC_NOT_SUPPORTED_KHR;
    return CreateVulkanVideoDecodeParser(m_codecType, ver, nullptr, 0, &nvdp, m_vkParser);
}

VkResult VulkanVideoParser::ParseVideoData(VkParserSourceDataPacket* pPacket, size_t* pParsedBytes,
                                           bool doPartialParsing)
{
    if (pParsedBytes) *pParsedBytes = 0;
    if (!m_vkParser || !pPacket || (pPacket->payload_size && !pPacket->payload) ||
        pPacket->payload_size > (1u << 28)) {
        return VK_ERROR_INITIALIZATION_FAILED;
    }
    bool ok = true;
    // XEV: no exception may leave the parser (std::bad_alloc is the only source).
    try {
        VkParserBitstreamPacket pkt{};
        if (pPacket->flags & VK_PARSER_PKT_DISCONTINUITY) {
            pkt.bDiscontinuity = true;
            m_vkParser->ParseByteStream(&pkt);
            ResetPictures();
            pkt.bDiscontinuity = false;
        }
        pkt.pByteStream = pPacket->payload;
        pkt.nDataLength = pPacket->payload_size;
        pkt.bEOS = !!(pPacket->flags & VK_PARSER_PKT_ENDOFSTREAM);
        pkt.bEOP = !!(pPacket->flags & VK_PARSER_PKT_ENDOFPICTURE);
        pkt.bPTSValid = !!(pPacket->flags & VK_PARSER_PKT_TIMESTAMP);
        pkt.llPTS = pPacket->timestamp;
        pkt.bPartialParsing = doPartialParsing;
        ok = m_vkParser->ParseByteStream(&pkt, pParsedBytes);
        if (pkt.bEOS) ResetPictures();
    } catch (const std::bad_alloc&) {
        return VK_ERROR_OUT_OF_HOST_MEMORY;
    }
    return ok ? VK_SUCCESS : VK_ERROR_INITIALIZATION_FAILED;
}

} // namespace NvVulkanDecoder

VkResult IVulkanVideoParser::Create(
    VkSharedBaseObj<IVulkanVideoDecoderHandler>& decoderHandler,
    VkSharedBaseObj<IVulkanVideoFrameBufferParserCb>& videoFrameBufferCb,
    VkVideoCodecOperationFlagBitsKHR codecType,
    uint32_t /*maxNumDecodeSurfaces*/,
    uint32_t /*maxNumDpbSurfaces*/,
    uint32_t defaultMinBufferSize,
    uint64_t clockRate,
    uint32_t errorThreshold,
    bool useInlineSessionParameters,
    VkSharedBaseObj<IVulkanVideoParser>& vulkanVideoParser)
{
    if (!decoderHandler || !videoFrameBufferCb) return VK_ERROR_INITIALIZATION_FAILED;
    try {
        VkSharedBaseObj<NvVulkanDecoder::VulkanVideoParser> parser(
            new NvVulkanDecoder::VulkanVideoParser(codecType, clockRate));
        VkResult result = parser->Initialize(decoderHandler, videoFrameBufferCb, defaultMinBufferSize,
                                             useInlineSessionParameters, errorThreshold);
        if (result != VK_SUCCESS) return result;
        vulkanVideoParser = parser;
    } catch (const std::bad_alloc&) {
        return VK_ERROR_OUT_OF_HOST_MEMORY;
    }
    return VK_SUCCESS;
}

VkResult vulkanCreateVideoParser(
    VkSharedBaseObj<IVulkanVideoDecoderHandler>& decoderHandler,
    VkSharedBaseObj<IVulkanVideoFrameBufferParserCb>& videoFrameBufferCb,
    VkVideoCodecOperationFlagBitsKHR videoCodecOperation,
    const VkExtensionProperties* /*pStdExtensionVersion*/,
    uint32_t maxNumDecodeSurfaces,
    uint32_t maxNumDpbSurfaces,
    uint32_t defaultMinBufferSize,
    uint64_t clockRate,
    bool useInlineSessionParameters,
    VkSharedBaseObj<IVulkanVideoParser>& vulkanVideoParser)
{
    return IVulkanVideoParser::Create(decoderHandler, videoFrameBufferCb, videoCodecOperation,
                                      maxNumDecodeSurfaces, maxNumDpbSurfaces, defaultMinBufferSize,
                                      clockRate, 100, useInlineSessionParameters, vulkanVideoParser);
}
