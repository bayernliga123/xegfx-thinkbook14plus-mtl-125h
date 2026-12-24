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

#ifndef _VULKANVIDEODECODER_H_
#define _VULKANVIDEODECODER_H_

#include <atomic>
#include <limits>
#include <new>

#include <cassert>

#include "vkvideo_parser/VulkanVideoParserIf.h"
#include "VkCodecUtils/VulkanBitstreamBuffer.h"

#define UNUSED_LOCAL_VAR(expr) do { (void)(expr); } while (0)

typedef struct NvVkNalUnit
{
    int64_t start_offset;     // Start offset in byte stream buffer
    int64_t end_offset;       // End offset in byte
    int64_t get_offset;       // Current read ptr in this NALU
    int32_t get_zerocnt;     // Zero byte count
    uint32_t get_bfr;        // Bit buffer for reading
    uint32_t get_bfroffs;    // Offset in bit buffer
    uint32_t get_emulcnt;    // Emulation prevention byte count
} NvVkNalUnit;

typedef struct NvVkPresentationInfo
{
    VkPicIf *pPicBuf;   // NOTE: May not be valid -> only used to uniquely identify a frame
    int32_t bSkipped;       // true if frame was not decoded (skip display)
    int64_t llPTS;          // Timestamp of the packet that carried the picture
} NvVkPresentationInfo;

// XEV: the base class was rewritten. Each packet is one complete access unit, so
// the SIMD start code scanners, the partial-NAL state and the timestamp
// interpolation of upstream are gone, and every read is bounds checked.
class VulkanVideoDecoder:  public VulkanVideoDecodeParser
{
public:
    enum { MAX_SLICES = 1 << 17 };          // XEV: every macroblock of a level 6 picture
    enum { MAX_DELAY = 32 };                // Maximum frame delay between decode & display

    enum {
        NALU_DISCARD=0, // Discard this nal unit
        NALU_SLICE,     // This NALU contains picture data (keep)
        NALU_UNKNOWN,   // This NALU type is not supported (callback client)
    };

    typedef enum {
        NV_NO_ERROR = 0,         // No error detected
        NV_NON_COMPLIANT_STREAM  // Stream is not compliant with codec standards
    } NVCodecErrors;

protected:
    std::atomic<int32_t>             m_refCount;
    VkVideoCodecOperationFlagBitsKHR m_standard;        // Encoding standard
    uint32_t                         m_264SvcEnabled:1;    // enabled NVCS_H264_SVC
    uint32_t                         m_outOfBandPictureParameters:1; // Enable out of band parameters cb
    uint32_t                         m_initSequenceIsCalled:1;
    VkParserVideoDecodeClient *m_pClient;  // Interface to decoder client
    uint32_t m_defaultMinBufferSize;       // Minimum default buffer size that the parser is going to allocate
    uint32_t m_bufferOffsetAlignment;      // Minimum buffer offset alignment of the bitstream data for each frame
    uint32_t m_bufferSizeAlignment;        // Minimum buffer size alignment of the bitstream data for each frame
    VulkanBitstreamBufferStream m_bitstreamData;// bitstream for the current picture
    VkDeviceSize                m_bitstreamDataLen; // bitstream buffer size
    int32_t m_bEmulBytesPresent;                // Startcode emulation prevention bytes are present in the byte stream
    int32_t m_bNoStartCodes;                    // No startcode parsing (VP9, AV1)
    int32_t m_MaxFrameBuffers;                  // Max frame buffers to keep as reference
    NvVkNalUnit m_nalu;                         // Current NAL unit being filled
    int64_t m_lClockRate;                       // System Reference Clock Rate
    int64_t m_llCurrentPTS;                     // Timestamp of the packet being parsed
    int32_t m_lErrorThreshold;                  // Error threshold (0=strict, 100=ignore errors)
    VkParserSequenceInfo m_PrevSeqInfo;          // Current sequence info
    VkParserSequenceInfo m_ExtSeqInfo;           // External sequence info from system layer
    NvVkPresentationInfo m_DispInfo[MAX_DELAY]; // Keeps track of display attributes
    VkParserPictureData *m_pVkPictureData;
    int32_t m_iTargetLayer;                     // Specific to SVC only
    NVCodecErrors m_eError;
    bool m_bPictureDropped;                     // XEV: something in this packet could not be decoded
    bool m_bBitError;                           // XEV: the current NAL/OBU had impossible syntax

public:
    VulkanVideoDecoder(VkVideoCodecOperationFlagBitsKHR std);
    virtual ~VulkanVideoDecoder();

public:
    int32_t AddRef()
    {
        return ++m_refCount;
    }

    int32_t Release()
    {
        uint32_t ret;
        ret = --m_refCount;
        if (ret == 0) {
            Deinitialize();
            delete this;
        }
        return ret;
    }

    virtual VkResult Initialize(const VkParserInitDecodeParameters *pNvVkp);
    virtual bool Deinitialize();
    virtual bool ParseByteStream(const VkParserBitstreamPacket *pck, size_t *pParsedBytes);
    virtual bool GetDisplayMasteringInfo(VkParserDisplayMasteringInfo *) { return false; }
    virtual void FlushDisplay() {}

protected:
    virtual void CreatePrivateContext() = 0;                   // Implemented by derived classes
    virtual void InitParser() = 0;                             // Initialize codec-specific parser state
    virtual bool IsPictureBoundary(int32_t rbsp_size) = 0;     // Returns true if the current NAL unit belongs to a new picture
    virtual int32_t  ParseNalUnit() = 0;                       // Must return NALU_DISCARD or NALU_SLICE
    virtual bool BeginPicture(VkParserPictureData *pnvpd) = 0; // Fills in picture data. Return true if picture should be sent to client
    virtual void EndPicture() {}                               // Called after a picture has been decoded
    virtual void EndOfStream() {}                              // Called to reset parser
    virtual void ResetPictures() {}                            // Drop all pictures, keep parameter sets
    virtual void AbandonPicture() {}                           // XEV: end of packet: no picture stays open
    virtual void FreeContext() = 0;

protected:
    void nal_unit(const uint8_t* data, size_t size);
    bool new_bitstream_buffer(VkDeviceSize size);
    void reset_picture_state();
    void init_dbits();
    int32_t available_bits() {
        const int64_t bits = (m_nalu.end_offset - m_nalu.get_offset) * 8 + (32 - (int64_t)m_nalu.get_bfroffs);
        return bits < 0 ? 0 : (int32_t)bits;
    }
    int32_t consumed_bits() {
        return (int32_t)((m_nalu.get_offset - m_nalu.start_offset - m_nalu.get_emulcnt) * 8 - (32 - (int64_t)m_nalu.get_bfroffs));
    }
    // XEV: true when more bits were read than the NAL unit / OBU holds.
    bool overrun() const {
        return m_bBitError || m_nalu.get_offset * 8 - (32 - (int64_t)m_nalu.get_bfroffs) > m_nalu.end_offset * 8;
    }
    uint32_t next_bits(uint32_t n) { return n ? (m_nalu.get_bfr << m_nalu.get_bfroffs) >> (32 - n) : 0; } // n must be <= 25
    void skip_bits(uint32_t n);  // advance bitstream position
    uint32_t u(uint32_t n);   // return next n bits, advance bitstream position
    bool flag()          { return (0 != u(1)); }     // returns flag value
    uint32_t u16_le()    { uint32_t tmp = u(8); tmp |= u(8) << 8; return tmp; }
    uint32_t u24_le()    { uint32_t tmp = u16_le(); tmp |= u(8) << 16; return tmp; }
    uint32_t u32_le()    { uint32_t tmp = u16_le(); tmp |= u16_le() << 16; return tmp; }
    uint32_t ue();
    int32_t se();
    uint32_t f(uint32_t n, uint32_t) { return u(n); }
    // XEV: range checked ue(v) / se(v): out of range marks the NAL unit bad.
    uint32_t uev(uint32_t max) {
        const uint32_t v = ue();
        if (v > max) { m_bBitError = true; return 0; }
        return v;
    }
    int32_t sev(int32_t lo, int32_t hi) {
        const int32_t v = se();
        if (v < lo || v > hi) { m_bBitError = true; return 0; }
        return v;
    }
    bool byte_aligned() const { return ((m_nalu.get_bfroffs & 7) == 0); }
    void byte_alignment() { while (!byte_aligned()) u(1); }
    void end_of_picture();
    void end_of_stream();
    int32_t init_sequence(VkParserSequenceInfo *pnvsi);  // Must be called by derived classes to initialize the sequence
    void display_picture(VkPicIf *pPicBuf, bool bEvict = true);
    // XEV: the picture will never be shown; free its presentation entry.
    void forget_picture(VkPicIf *pPicBuf) {
        for (int i = 0; pPicBuf && i < MAX_DELAY; i++) {
            if (m_DispInfo[i].pPicBuf == pPicBuf) m_DispInfo[i].pPicBuf = nullptr;
        }
    }
    // VP9 / AV1: show now, stamped with the current packet's timestamp.
    void output_picture(VkPicIf *pPicBuf) {
        if (pPicBuf && m_pClient && !m_pClient->DisplayPicture(pPicBuf, m_llCurrentPTS)) {
            m_bPictureDropped = true;
        }
    }
    void rbsp_trailing_bits();
    bool end() { return m_nalu.get_offset >= m_nalu.end_offset; }
    bool more_rbsp_data();
};

// XEV: the parser never prints.
inline void nvParserLog(const char*, ...) {}
inline void nvParserVerboseLog(const char*, ...) {}
inline void nvParserErrorLog(const char*, ...) {}

#endif // _VULKANVIDEODECODER_H_
