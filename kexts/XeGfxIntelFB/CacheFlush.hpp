#pragma once
#include <stddef.h>
#include <stdint.h>

// Shared x86_64 CPU WB cache-line drain helper (CLWB / CLFLUSHOPT / CLFLUSH + SFENCE)
// used by Pipe A hardware cursor and Pipe B HDMI framebuffer slots to keep WB CPU writes
// coherent with Intel Display Engine PAT=2 (uncached) GGTT scanout without PAT WC/WB aliasing.
namespace XifbCache {

static uint8_t gFlushMode = 0xffu;

static inline uint8_t detectMode() {
#if defined(__x86_64__)
    uint32_t maxLeaf = 0, b = 0, c = 0, d = 0;
    __asm__ __volatile__("cpuid" : "=a"(maxLeaf), "=b"(b), "=c"(c), "=d"(d) : "a"(0u), "c"(0u));
    if (maxLeaf >= 7u) {
        uint32_t a7 = 0, b7 = 0, c7 = 0, d7 = 0;
        __asm__ __volatile__("cpuid" : "=a"(a7), "=b"(b7), "=c"(c7), "=d"(d7) : "a"(7u), "c"(0u));
        if (b7 & (1u << 24)) return 2u; // CLWB (Meteor Lake / Arrow Lake)
        if (b7 & (1u << 23)) return 1u; // CLFLUSHOPT
    }
#endif
    return 0u; // CLFLUSH
}

static inline uint8_t mode() {
    uint8_t m = __atomic_load_n(&gFlushMode, __ATOMIC_RELAXED);
    if (m == 0xffu) {
        m = detectMode();
        __atomic_store_n(&gFlushMode, m, __ATOMIC_RELAXED);
    }
    return m;
}

static inline void flushRange(const void *ptr, size_t bytes, uint8_t m = mode()) {
    if (!ptr || !bytes) return;
#if defined(__x86_64__)
    const uintptr_t base = (uintptr_t)ptr & ~(uintptr_t)63u;
    const size_t lead = (size_t)((uintptr_t)ptr - base);
    if (bytes > ~(size_t)0 - lead) return;
    const size_t total = lead + bytes;
    if (total > ~(size_t)0 - 63u) return;
    if (m == 2u) {
        for (size_t off = 0u; off < total; off += 64u)
            __asm__ __volatile__("clwb (%0)" :: "r"(base + off) : "memory");
    } else if (m == 1u) {
        for (size_t off = 0u; off < total; off += 64u)
            __asm__ __volatile__("clflushopt (%0)" :: "r"(base + off) : "memory");
    } else {
        for (size_t off = 0u; off < total; off += 64u)
            __asm__ __volatile__("clflush (%0)" :: "r"(base + off) : "memory");
    }
    __asm__ __volatile__("sfence" ::: "memory");
#else
    (void)m;
#endif
}

} // namespace XifbCache
