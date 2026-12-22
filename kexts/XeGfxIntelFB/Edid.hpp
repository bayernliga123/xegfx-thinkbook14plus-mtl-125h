#pragma once
#include "HdmiMode.hpp"

namespace HdmiB {

static inline bool validExternal(const uint8_t *e, unsigned len) {
    return supportsAnyMode(e, len);
}

static inline unsigned readExternal(const uint8_t *e, unsigned len, int index, unsigned block,
                                    uint8_t *dst, size_t capacity) {
    return readEdidBlock(e, len, index, block, dst, capacity);
}

} // namespace HdmiB
