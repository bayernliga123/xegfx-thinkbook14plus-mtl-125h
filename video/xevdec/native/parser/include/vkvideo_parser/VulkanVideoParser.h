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

#ifndef _VULKANVIDEOPARSER_H_
#define _VULKANVIDEOPARSER_H_

#include "VkCodecUtils/VkVideoRefCountBase.h"
#include "VulkanVideoParserParams.h"

class IVulkanVideoDecoderHandler : public VkVideoRefCountBase {
public:
    virtual int32_t StartVideoSequence(VkParserDetectedVideoFormat* pVideoFormat) = 0;

    virtual bool UpdatePictureParameters(VkSharedBaseObj<StdVideoPictureParametersSet>& pictureParametersObject,
                                         VkSharedBaseObj<VkVideoRefCountBase>& client) = 0;

    virtual int32_t DecodePictureWithParameters(VkParserPerFrameDecodeParameters* pPicParams, VkParserDecodePictureInfo* pDecodePictureInfo) = 0;

    virtual VkDeviceSize GetBitstreamBuffer(VkDeviceSize size,
                                      VkDeviceSize minBitstreamBufferOffsetAlignment,
                                      VkDeviceSize minBitstreamBufferSizeAlignment,
                                      const uint8_t* pInitializeBufferMemory,
                                      VkDeviceSize initializeBufferMemorySize,
                                      VkSharedBaseObj<VulkanBitstreamBuffer>& bitstreamBuffer) = 0;

    virtual ~IVulkanVideoDecoderHandler() { }
};

struct VulkanVideoDisplayPictureInfo;
class vkPicBuffBase;

class IVulkanVideoFrameBufferParserCb : public VkVideoRefCountBase {
public:
    virtual int32_t QueueDecodedPictureForDisplay(int8_t picId, VulkanVideoDisplayPictureInfo* pDispInfo) = 0;

    virtual ~IVulkanVideoFrameBufferParserCb() { }

    virtual vkPicBuffBase* ReservePictureBuffer() = 0;
};

struct VkParserSourceDataPacket;
// XEV: how the caller learns about damaged input.
// (a) Dropped picture: ParseVideoData() returns an error. It does so whenever
//     anything in the packet could not be decoded (bad syntax, missing parameter
//     set, no usable reference, unsupported feature, or the handler returned < 0).
//     A dropped picture is never queued for display. Parsing may continue with the
//     next packet; a later key frame recovers.
// (b) Missing reference: the picture is still submitted, with
//     VkParserPerFrameDecodeParameters::missingReference set and another decoded
//     picture standing in for each lost one. ParseVideoData() may return success.
// ReservePictureBuffer() must return a buffer that already holds one reference,
// with m_picIdx in 0..31.
// QueueDecodedPictureForDisplay(): the timestamp is the one of the packet that
// carried the picture (show_existing_frame: of the packet that shows it); for a
// field pair, of the first field.
class IVulkanVideoParser : public VkVideoRefCountBase {
public:
    static VkResult Create(
        VkSharedBaseObj<IVulkanVideoDecoderHandler>& decoderHandler,
        VkSharedBaseObj<IVulkanVideoFrameBufferParserCb>& videoFrameBufferCb,
        VkVideoCodecOperationFlagBitsKHR codecType,
        uint32_t maxNumDecodeSurfaces,
        uint32_t maxNumDpbSurfaces,
        uint32_t defaultMinBufferSize,
        uint64_t clockRate,
        uint32_t errorThreshold,
        bool useInlineSessionParameters,
        VkSharedBaseObj<IVulkanVideoParser>& vulkanVideoParser);

    // doPartialParsing 0: parse entire packet, 1: parse until next decode/display event
    virtual VkResult ParseVideoData(VkParserSourceDataPacket* pPacket,
                                    size_t* pParsedBytes,
                                    bool doPartialParsing = false) = 0;

    // XEV: queue every decoded picture still waiting for output reordering, in
    // output order. References are kept and decoding continues undisturbed;
    // pictures decoded later are still output, even with a lower POC.
    virtual void FlushDisplay() = 0;

protected:
    virtual ~IVulkanVideoParser() { }
};

class IVulkanVideoParser;
class IVulkanVideoDecoderHandler;
class IVulkanVideoFrameBufferParserCb;

VkResult vulkanCreateVideoParser(
    VkSharedBaseObj<IVulkanVideoDecoderHandler>& decoderHandler,
    VkSharedBaseObj<IVulkanVideoFrameBufferParserCb>& videoFrameBufferCb,
    VkVideoCodecOperationFlagBitsKHR videoCodecOperation,
    const VkExtensionProperties* pStdExtensionVersion,
    uint32_t maxNumDecodeSurfaces,
    uint32_t maxNumDpbSurfaces,
    uint32_t defaultMinBufferSize,
    uint64_t clockRate,
    bool useInlineSessionParameters,
    VkSharedBaseObj<IVulkanVideoParser>& vulkanVideoParser);

#endif /* _VULKANVIDEOPARSER_H_ */
