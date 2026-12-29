#ifndef XEVENC_SIZE_H
#define XEVENC_SIZE_H

#include <stdbool.h>
#include <stdint.h>

static inline bool xevenc_size_allowed(int32_t width, int32_t height, bool isH264, bool isAV1) {
    /* HEVC and AV1 within one 64x64 block hang the GPU. AV1 cannot crop to a size off its 8-pixel grid. */
    const int32_t least = isH264 ? 16 : 65;
    return width >= least && height >= least && width <= 4096 && height <= 4096 &&
           (!isAV1 || ((width | height) & 7) == 0);
}

static inline uint32_t xevenc_image_edge(uint32_t edge, bool isHEVC) {
    const uint32_t mask = isHEVC ? 7u : 1u;
    return (edge + mask) & ~mask;
}

static inline bool xevenc_edge_fits(uint32_t visible, uint32_t image, uint32_t min, uint32_t max) {
    /* VkVideoPictureResourceInfoKHR uses the requested extent within the aligned backing image. */
    return visible >= min && image <= max;
}

#endif
