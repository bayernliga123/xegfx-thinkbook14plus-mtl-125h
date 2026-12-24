/*
* Copyright 2021 - 2023 NVIDIA Corporation.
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

#include "vkvideo_parser/VulkanVideoParserIf.h"
#include "vkvideo_parser/PictureBufferBase.h"
#include "VulkanVideoDecoder.h"
#include "nvVulkanVideoUtils.h"
#include "nvVulkanVideoParser.h"

VulkanVideoDecoder::VulkanVideoDecoder(VkVideoCodecOperationFlagBitsKHR std)
    : m_refCount(0)
    , m_standard(std)
    , m_264SvcEnabled(false)
    , m_outOfBandPictureParameters(false)
    , m_initSequenceIsCalled(false)
    , m_pClient()
    , m_defaultMinBufferSize(2 * 1024 * 1024)
    , m_bufferOffsetAlignment(256)
    , m_bufferSizeAlignment(256)
    , m_bitstreamData()
    , m_bitstreamDataLen()
    , m_bEmulBytesPresent()
    , m_bNoStartCodes(false)
    , m_MaxFrameBuffers()
    , m_nalu()
    , m_lClockRate()
    , m_llCurrentPTS()
    , m_lErrorThreshold()
    , m_PrevSeqInfo()
    , m_ExtSeqInfo()
    , m_DispInfo{}
    , m_pVkPictureData(new VkParserPictureData())
    , m_iTargetLayer(0)
    , m_eError(NV_NO_ERROR)
    , m_bPictureDropped(false)
    , m_bBitError(false)
{
}


VulkanVideoDecoder::~VulkanVideoDecoder()
{
    delete m_pVkPictureData;
}


VkResult VulkanVideoDecoder::Initialize(const VkParserInitDecodeParameters *pParserPictureData)
{
    if (pParserPictureData->interfaceVersion != NV_VULKAN_VIDEO_PARSER_API_VERSION) {
        return VK_ERROR_INCOMPATIBLE_DRIVER;
    }

    Deinitialize();
    m_pClient = pParserPictureData->pClient;
    m_defaultMinBufferSize  = pParserPictureData->defaultMinBufferSize;
    m_bufferOffsetAlignment = pParserPictureData->bufferOffsetAlignment;
    m_bufferSizeAlignment   = pParserPictureData->bufferSizeAlignment;
    m_outOfBandPictureParameters = pParserPictureData->outOfBandPictureParameters;
    m_lClockRate = (pParserPictureData->referenceClockRate > 0) ? pParserPictureData->referenceClockRate : 10000000; // Use 10Mhz as default clock
    m_lErrorThreshold = pParserPictureData->errorThreshold;
    m_bNoStartCodes = false;
    m_bEmulBytesPresent = false;
    if (pParserPictureData->pExternalSeqInfo) {
        m_ExtSeqInfo = *pParserPictureData->pExternalSeqInfo;
    } else {
        memset(&m_ExtSeqInfo, 0, sizeof(m_ExtSeqInfo));
    }

    if (!new_bitstream_buffer(m_defaultMinBufferSize)) {
        return VK_ERROR_OUT_OF_HOST_MEMORY;
    }
    CreatePrivateContext();
    memset(&m_nalu, 0, sizeof(m_nalu));
    memset(&m_PrevSeqInfo, 0, sizeof(m_PrevSeqInfo));
    memset(&m_DispInfo, 0, sizeof(m_DispInfo));
    m_MaxFrameBuffers = 0;
    InitParser();
    memset(&m_nalu, 0, sizeof(m_nalu)); // reset nalu again (in case parser used init_dbits during initialization)

    return VK_SUCCESS;
}


bool VulkanVideoDecoder::Deinitialize()
{
    FreeContext();
    m_bitstreamData.ResetBitstreamBuffer();
    return true;
}


bool VulkanVideoDecoder::new_bitstream_buffer(VkDeviceSize size)
{
    VkSharedBaseObj<VulkanBitstreamBuffer> buffer;
    size = std::max<VkDeviceSize>(size, m_defaultMinBufferSize);
    m_pClient->GetBitstreamBuffer(size, m_bufferOffsetAlignment, m_bufferSizeAlignment, nullptr, 0, buffer);
    if (!buffer || buffer->GetMaxSize() < size) {
        return false;
    }
    m_bitstreamDataLen = m_bitstreamData.SetBitstreamBuffer(buffer);
    return true;
}


void VulkanVideoDecoder::init_dbits()
{
    m_nalu.get_offset = m_nalu.start_offset + ((m_bNoStartCodes) ? 0 : 3);  // Skip over start_code_prefix
    m_nalu.get_zerocnt = 0;
    m_nalu.get_emulcnt = 0;
    m_nalu.get_bfr = 0;
    m_bBitError = false;
    // prime bit buffer
    m_nalu.get_bfroffs = 32;
    skip_bits(0);
}


void VulkanVideoDecoder::skip_bits(uint32_t n)
{
    // XEV: never step further than a few bytes past the end.
    const int64_t left = (m_nalu.end_offset - m_nalu.get_offset) * 8 + 64;
    if ((int64_t)n > left) {
        m_bBitError = true;
        n = left > 0 ? (uint32_t)left : 0;
    }
    m_nalu.get_bfroffs += n;
    while (m_nalu.get_bfroffs >= 8)
    {
        m_nalu.get_bfr <<= 8;
        if (m_nalu.get_offset < m_nalu.end_offset)
        {
            uint32_t c = m_bitstreamData[m_nalu.get_offset++];
            if (m_bEmulBytesPresent)
            {
                // detect / discard emulation_prevention_three_byte
                if (m_nalu.get_zerocnt == 2)
                {
                    if (c == 3)
                    {
                        m_nalu.get_zerocnt = 0;
                        c = (m_nalu.get_offset < m_nalu.end_offset) ? m_bitstreamData[m_nalu.get_offset] : 0;
                        m_nalu.get_offset++;
                        m_nalu.get_emulcnt++;
                    }
                }
                if (c != 0)
                    m_nalu.get_zerocnt = 0;
                else
                    m_nalu.get_zerocnt += (m_nalu.get_zerocnt < 2);
            }
            m_nalu.get_bfr |= c;
        } else
        {
            m_nalu.get_offset++;
        }
        m_nalu.get_bfroffs -= 8;
    }
}

void VulkanVideoDecoder::rbsp_trailing_bits()
{
    f(1, 1); // rbsp_stop_one_bit
    while (!byte_aligned())
        f(1, 0); // rbsp_alignment_zero_bit
}

bool VulkanVideoDecoder::more_rbsp_data()
{
    // If the NAL unit contains any non-zero bits past the next bit we have more RBSP data.
    // These non-zero bits may either already be in bfr (first check)
    // or may not have been read yet (second check).
    // Note that the assumption that end() == false implies that there are more unread
    // non-zero bits is invalid for CABAC slices (because of cabac_zero_word). This is not
    // a problem because more_rbsp_data is not used in CABAC slices.
    return (m_nalu.get_bfr << (m_nalu.get_bfroffs+1)) != 0 || !end();
}

uint32_t VulkanVideoDecoder::u(uint32_t n)
{
    uint32_t bits = 0;

    if (n > 32) { // XEV
        m_bBitError = true;
        return 0;
    }
    if (n > 0)
    {
        if (n <= 25)
        {
            bits = next_bits(n);
            skip_bits(n);
        } else
        {
            // n == 26..32
            bits = next_bits(n-25) << 25;
            skip_bits(n-25);
            bits |= next_bits(25);
            skip_bits(25);
        }
    }
    return bits;
}


// 9.1
uint32_t VulkanVideoDecoder::ue()
{
    uint32_t leadingZeroBits = 0;
    while (leadingZeroBits < 32 && !u(1))
        leadingZeroBits++;
    if (leadingZeroBits >= 32) { // XEV: upstream shifted by 32 here
        m_bBitError = true;
        return 0xffffffff;
    }
    return (1u << leadingZeroBits) - 1 + u(leadingZeroBits);
}


// 9.1.1
int32_t VulkanVideoDecoder::se()
{
    uint32_t eg = ue();  // Table 9-3

    if (eg == 0xffffffff)
        return INT32_MIN;
    if (eg & 1)
        return (int32_t)((eg>>1)+1);
    return -(int32_t)(eg>>1);
}


// H.264 / H.265: one packet is one Annex B access unit.
bool VulkanVideoDecoder::ParseByteStream(const VkParserBitstreamPacket* pck, size_t *pParsedBytes)
{
    if (pParsedBytes) {
        *pParsedBytes = 0;
    }
    if (pck->bDiscontinuity) {
        reset_picture_state();
        ResetPictures();
    }
    m_bPictureDropped = false;
    m_llCurrentPTS = pck->bPTSValid ? pck->llPTS : 0;

    const uint8_t* const data = pck->pByteStream;
    const size_t size = data ? pck->nDataLength : 0;
    if (size > 0) {
        // Kept NAL units are never larger than in the packet (3 byte start code).
        if (!new_bitstream_buffer(size + 64)) {
            return false;
        }
        m_nalu = NvVkNalUnit();
        size_t nal = size;  // first byte after the current start code
        size_t zeros = 0;
        for (size_t i = 0; i <= size; i++) {
            const bool startCode = i < size && data[i] == 1 && zeros >= 2;
            if ((startCode || i == size) && nal < size) {
                size_t end = startCode ? i - 2 : size;
                while (end > nal && data[end - 1] == 0) {
                    end--;  // trailing_zero_8bits
                }
                if (end > nal) {
                    nal_unit(data + nal, end - nal);
                }
                nal = size;
            }
            if (i == size) {
                break;
            }
            if (startCode) {
                nal = i + 1;
            }
            zeros = data[i] == 0 ? zeros + 1 : 0;
        }
        end_of_picture();
        AbandonPicture();
        m_nalu = NvVkNalUnit();
        m_bitstreamData.ResetStreamMarkers();
        if (pParsedBytes) {
            *pParsedBytes = size;
        }
    }
    if (pck->bEOS) {
        end_of_stream();
    }
    return !m_bPictureDropped;
}


void VulkanVideoDecoder::nal_unit(const uint8_t* data, size_t size)
{
    if ((uint64_t)m_nalu.end_offset + size + 3 > m_bitstreamDataLen) {
        m_bPictureDropped = true;
        return;
    }
    auto write = [&](int64_t offset) {
        m_nalu.start_offset = offset;
        m_nalu.end_offset = offset + 3 + (int64_t)size;
        m_bitstreamData.SetSliceStartCodeAtOffset(offset);
        uint8_t* dst = &m_bitstreamData[offset + 3 + size - 1] - (size - 1);
        memcpy(dst, data, size);
    };
    write(m_nalu.end_offset);

    init_dbits();
    if (IsPictureBoundary(available_bits() >> 3) && m_bitstreamData.GetStreamMarkersCount() > 0) {
        end_of_picture();
        if (!new_bitstream_buffer(m_bitstreamDataLen)) {
            m_bPictureDropped = true;
            m_nalu = NvVkNalUnit();
            m_bitstreamData.ResetStreamMarkers();
            return;
        }
        write(0);
    }
    init_dbits();
    if (ParseNalUnit() == NALU_SLICE && m_bitstreamData.GetStreamMarkersCount() < MAX_SLICES) {
        m_bitstreamData.AddStreamMarker((uint32_t)m_nalu.start_offset);
        m_nalu.start_offset = m_nalu.end_offset;
    } else {
        m_nalu.end_offset = m_nalu.start_offset;
    }
}


int VulkanVideoDecoder::init_sequence(VkParserSequenceInfo *pnvsi)
{
    if (m_pClient != NULL)
    {
        // Detect sequence info changes
        if (memcmp(pnvsi, &m_PrevSeqInfo, sizeof(VkParserSequenceInfo)))
        {
            memcpy(&m_PrevSeqInfo, pnvsi, sizeof(VkParserSequenceInfo));
            m_MaxFrameBuffers = m_pClient->BeginSequence(&m_PrevSeqInfo);
            if (m_MaxFrameBuffers <= 0)
            {
                // XEV: ask again at the next sequence instead of failing for ever.
                m_MaxFrameBuffers = 0;
                memset(&m_PrevSeqInfo, 0, sizeof(m_PrevSeqInfo));
            }
        }
    }
    return m_MaxFrameBuffers;
}


void VulkanVideoDecoder::end_of_picture()
{
    if ((m_nalu.end_offset <= 3) || (m_bitstreamData.GetStreamMarkersCount() == 0)) {
        return;
    }
    *m_pVkPictureData = VkParserPictureData();
    m_pVkPictureData->bitstreamData = m_bitstreamData.GetBitstreamBuffer();
    m_pVkPictureData->bitstreamDataLen = (size_t)m_nalu.start_offset;
    m_pVkPictureData->numSlices = m_bitstreamData.GetStreamMarkersCount();
    if (!BeginPicture(m_pVkPictureData)) {
        m_bPictureDropped = true;
        return;
    }
    VkPicIf* const pic = m_pVkPictureData->pCurrPic;
    if (pic && m_pClient) {
        int32_t lDisp = -1;
        for (int32_t i = 0; i < MAX_DELAY && lDisp < 0; i++) {
            if (m_DispInfo[i].pPicBuf == pic) lDisp = i;
        }
        // The second field keeps the timestamp of the first.
        const bool keepPts = m_pVkPictureData->second_field && lDisp >= 0;
        for (int32_t i = 0; i < MAX_DELAY && lDisp < 0; i++) {
            if (m_DispInfo[i].pPicBuf == nullptr) lDisp = i;
        }
        if (lDisp < 0) lDisp = 0;
        m_DispInfo[lDisp].pPicBuf = pic;
        m_DispInfo[lDisp].bSkipped = false;
        if (!keepPts) m_DispInfo[lDisp].llPTS = m_llCurrentPTS;
        if (!m_pClient->DecodePicture(m_pVkPictureData)) {
            m_DispInfo[lDisp].bSkipped = true;
            m_bPictureDropped = true;
        }
    } else {
        m_bPictureDropped = true;
    }
    // Call back codec for post-decode event (display the decoded frame)
    EndPicture();
}


void VulkanVideoDecoder::display_picture(VkPicIf *pPicBuf, bool bEvict)
{
    for (int32_t i = 0; pPicBuf && i < MAX_DELAY; i++) {
        if (m_DispInfo[i].pPicBuf == pPicBuf) {
            if (m_pClient && !m_DispInfo[i].bSkipped) {
                if (!m_pClient->DisplayPicture(pPicBuf, m_DispInfo[i].llPTS)) {
                    m_bPictureDropped = true;
                }
            }
            if (bEvict) {
                m_DispInfo[i].pPicBuf = nullptr;
            }
            return;
        }
    }
}


void VulkanVideoDecoder::reset_picture_state()
{
    memset(&m_nalu, 0, sizeof(m_nalu));
    memset(&m_DispInfo, 0, sizeof(m_DispInfo));
    m_bitstreamData.ResetStreamMarkers();
}


void VulkanVideoDecoder::end_of_stream()
{
    EndOfStream();
    reset_picture_state();
    memset(&m_PrevSeqInfo, 0, sizeof(m_PrevSeqInfo));
}

#include "VulkanH264Decoder.h"
#include "VulkanH265Decoder.h"
#include "VulkanAV1Decoder.h"
#include "VulkanVP9Decoder.h"

NVPARSER_EXPORT
VkResult CreateVulkanVideoDecodeParser(VkVideoCodecOperationFlagBitsKHR videoCodecOperation,
                                       const VkExtensionProperties* pStdExtensionVersion,
                                       nvParserLogFuncType /*pParserLogFunc*/, int /*logLevel*/,
                                       const VkParserInitDecodeParameters* pParserPictureData,
                                       VkSharedBaseObj<VulkanVideoDecodeParser>& nvVideoDecodeParser)
{
    switch((uint32_t)videoCodecOperation)
    {
    case VK_VIDEO_CODEC_OPERATION_DECODE_H264_BIT_KHR:
    {
        if ((pStdExtensionVersion == nullptr) ||
                (0 != strcmp(pStdExtensionVersion->extensionName, VK_STD_VULKAN_VIDEO_CODEC_H264_DECODE_EXTENSION_NAME)) ||
                (pStdExtensionVersion->specVersion != VK_STD_VULKAN_VIDEO_CODEC_H264_DECODE_SPEC_VERSION)) {
            nvParserErrorLog("The requested decoder h.264 Codec STD version is NOT supported\n");
            nvParserErrorLog("The supported decoder h.264 Codec STD version is version %d of %s\n",
                    VK_STD_VULKAN_VIDEO_CODEC_H264_DECODE_SPEC_VERSION, VK_STD_VULKAN_VIDEO_CODEC_H264_DECODE_EXTENSION_NAME);
            return VK_ERROR_INCOMPATIBLE_DRIVER;
        }
        VkSharedBaseObj<VulkanH264Decoder> nvVideoH264DecodeParser( new VulkanH264Decoder(videoCodecOperation));
        if (!nvVideoH264DecodeParser) {
            return VK_ERROR_OUT_OF_HOST_MEMORY;
        }
        nvVideoDecodeParser = nvVideoH264DecodeParser;
    }
        break;
    case VK_VIDEO_CODEC_OPERATION_DECODE_H265_BIT_KHR:
    {
        if ((pStdExtensionVersion == nullptr) ||
                (0 != strcmp(pStdExtensionVersion->extensionName, VK_STD_VULKAN_VIDEO_CODEC_H265_DECODE_EXTENSION_NAME)) ||
                (pStdExtensionVersion->specVersion != VK_STD_VULKAN_VIDEO_CODEC_H265_DECODE_SPEC_VERSION)) {
            nvParserErrorLog("The requested decoder h.265 Codec STD version is NOT supported\n");
             nvParserErrorLog("The supported decoder h.265 Codec STD version is version %d of %s\n",
                     VK_STD_VULKAN_VIDEO_CODEC_H265_DECODE_SPEC_VERSION, VK_STD_VULKAN_VIDEO_CODEC_H265_DECODE_EXTENSION_NAME);
             return VK_ERROR_INCOMPATIBLE_DRIVER;
        }
        VkSharedBaseObj<VulkanH265Decoder> nvVideoH265DecodeParser(new VulkanH265Decoder(videoCodecOperation));
        if (!nvVideoH265DecodeParser) {
            return VK_ERROR_OUT_OF_HOST_MEMORY;
        }
        nvVideoDecodeParser = nvVideoH265DecodeParser;
    }
        break;
    case VK_VIDEO_CODEC_OPERATION_DECODE_AV1_BIT_KHR:
        if ((pStdExtensionVersion == nullptr) ||
                (0 != strcmp(pStdExtensionVersion->extensionName, VK_STD_VULKAN_VIDEO_CODEC_AV1_DECODE_EXTENSION_NAME)) ||
                (pStdExtensionVersion->specVersion != VK_STD_VULKAN_VIDEO_CODEC_AV1_DECODE_SPEC_VERSION)) {
             nvParserErrorLog("The requested decoder av1 Codec STD version is NOT supported\n");
             nvParserErrorLog("The supported decoder av1 Codec STD version is verion %d of %s\n",
                    VK_STD_VULKAN_VIDEO_CODEC_AV1_DECODE_SPEC_VERSION, VK_STD_VULKAN_VIDEO_CODEC_AV1_DECODE_EXTENSION_NAME);
             return VK_ERROR_INCOMPATIBLE_DRIVER;
        }
        nvVideoDecodeParser =  VkSharedBaseObj<VulkanAV1Decoder>(new VulkanAV1Decoder(videoCodecOperation, pParserPictureData->isAnnexB));
        break;
    case VK_VIDEO_CODEC_OPERATION_DECODE_VP9_BIT_KHR:
        if ((pStdExtensionVersion == nullptr) ||
                (0 != strcmp(pStdExtensionVersion->extensionName, VK_STD_VULKAN_VIDEO_CODEC_VP9_DECODE_EXTENSION_NAME)) ||
                (pStdExtensionVersion->specVersion != VK_STD_VULKAN_VIDEO_CODEC_VP9_DECODE_SPEC_VERSION)) {
             nvParserErrorLog("The requested decoder VP9 Codec STD version is NOT supported\n");
             nvParserErrorLog("The supported decoder VP9 Codec STD version is verion %d of %s\n",
                    VK_STD_VULKAN_VIDEO_CODEC_VP9_DECODE_SPEC_VERSION, VK_STD_VULKAN_VIDEO_CODEC_VP9_DECODE_EXTENSION_NAME);
             return VK_ERROR_INCOMPATIBLE_DRIVER;
        }
        nvVideoDecodeParser =  VkSharedBaseObj<VulkanVP9Decoder>(new VulkanVP9Decoder(videoCodecOperation));
        break;
    default:
        return VK_ERROR_VIDEO_PROFILE_CODEC_NOT_SUPPORTED_KHR;
    }
    VkResult result = nvVideoDecodeParser->Initialize(pParserPictureData);
    if (result != VK_SUCCESS) {
        nvVideoDecodeParser = nullptr;
    }
    return result;
}
