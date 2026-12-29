// clang -I. test_scheduled.c && ./a.out
#include <assert.h>
#include <stdio.h>
#include "nvmtl_gfx_opt.h"

static void test_handoff(void)
{
    static const struct {
        int cg;
        uint32_t vendor;
        int ws, drawable, presents, host, ready, offer, armed, failed, wait;
    } cases[] = {
        // cg: Core Graphics calls. Only an armed lock orders host writes.
        // cg vendor  ws dr pr ho rd of ar er wait
        { 0, 0x8086, 0, 0, 0, 1, 1, 0, 0, 0, 0 },
        { 1, 0x8086, 0, 0, 0, 1, 1, 0, 0, 0, 1 },
        { 1, 0x8086, 0, 0, 1, 1, 1, 0, 0, 0, 1 },
        { 0, 0x8086, 0, 0, 0, 1, 1, 0, 0, 0, 0 },
        { 1, 0x8086, 0, 0, 0, 1, 1, 1, 1, 0, 0 },
        { 0, 0x8086, 0, 0, 0, 1, 1, 1, 1, 0, 0 },
        { 1, 0x8086, 0, 0, 0, 1, 1, 1, 0, 0, 1 }, // refused
        { 1, 0x8086, 0, 0, 0, 0, 1, 1, 1, 0, 1 }, // driver copy
        { 1, 0x8086, 0, 1, 0, 1, 1, 0, 0, 0, 0 },
        { 1, 0x8086, 0, 1, 1, 0, 1, 0, 0, 0, 0 },
        { 1, 0x8086, 0, 1, 0, 1, 0, 0, 0, 0, 1 }, // no kernel ordering
        { 1, 0x8086, 1, 0, 0, 1, 1, 0, 0, 0, 0 },
        { 1, 0x8086, 0, 0, 0, 1, 1, 0, 0, 1, 0 },
        { 1, 0x10de, 0, 0, 0, 1, 1, 0, 0, 0, 0 },
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; ++i) {
        const int publish = nvmtl_surface_delays_scheduled(cases[i].vendor, cases[i].ws,
            cases[i].drawable, cases[i].presents, cases[i].host, cases[i].ready,
            cases[i].offer && cases[i].armed);
        assert(nvmtl_cg_waits_for_writes(cases[i].cg, publish, cases[i].failed) == cases[i].wait);
    }
}

static void test_writers(void)
{
    nvmtl_cb_dirty_map current = {0}, other = {0};
    int keys[NVMTL_CB_DIRTY_INLINE + 2];
    nvmtl_cb_dirty_entry *a = nvmtl_cb_dirty_map_get_or_add(&current, &keys[0]);
    assert(a);
    a->surfaceID = 42;
    for (unsigned i = 1; i <= NVMTL_CB_DIRTY_INLINE + 1; i++) {
        nvmtl_cb_dirty_entry *b = nvmtl_cb_dirty_map_get_or_add(&other, &keys[i]);
        assert(b);
        b->surfaceID = 43;
    }
    assert(!nvmtl_earlier_surface_writer(&current, 3, &other, 1));
    other.heap[other.count - 1].surfaceID = 42; // distinct textures, same IOSurface
    assert(nvmtl_earlier_surface_writer(&current, 3, &other, 1));
    assert(nvmtl_earlier_surface_writer(&current, 3, &other, 2));
    assert(!nvmtl_earlier_surface_writer(&current, 3, &other, 3));
    assert(!nvmtl_earlier_surface_writer(&current, 3, &other, 4));
    assert(!nvmtl_earlier_surface_writer(&current, 3, &other, 0));
    a->drawable = a->hostImg = current.foreignReady = 1;
    assert(!nvmtl_earlier_surface_writer(&current, 3, &other, 1));
    current.foreignReady = 0;
    assert(nvmtl_earlier_surface_writer(&current, 3, &other, 1));
    current.presents = 1;
    assert(!nvmtl_earlier_surface_writer(&current, 3, &other, 1));
    nvmtl_cb_dirty_map_free(&other);
}

int main(void)
{
    test_handoff();
    test_writers();
    puts("PASS");
    return 0;
}
