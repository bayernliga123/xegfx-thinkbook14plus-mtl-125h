// No Vulkan loader or Metal device. Handles point at copies of the creation info.
#import <Foundation/Foundation.h>
#include <pthread.h>
#include "nvmtl_vk.h"
#define CHECK(label, expr) do { if (!(expr)) { puts(#label); exit(1); } } while (0)
#define nvlog(...) ((void)0)
typedef int VkResult, VkSamplerAddressMode, VkBorderColor, VkCompareOp, VkDescriptorType, VkImageLayout;
typedef void *VkImageView, *VkBuffer, *VkBufferView;
#define VK_WHOLE_SIZE SIZE_MAX
enum { VK_STRUCTURE_TYPE_COPY_DESCRIPTOR_SET = 100, VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER_DYNAMIC,
    VK_DESCRIPTOR_TYPE_STORAGE_IMAGE, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE,
    VK_DESCRIPTOR_TYPE_UNIFORM_TEXEL_BUFFER, VK_DESCRIPTOR_TYPE_STORAGE_TEXEL_BUFFER,
    VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_UNDEFINED };
enum { VK_SUCCESS, VK_ERROR_INITIALIZATION_FAILED, VK_ERROR_FEATURE_NOT_PRESENT, VK_ERROR_TOO_MANY_OBJECTS,
    VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO, VK_STRUCTURE_TYPE_SAMPLER_REDUCTION_MODE_CREATE_INFO,
    VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, VK_DESCRIPTOR_TYPE_SAMPLER, VK_SAMPLER_REDUCTION_MODE_WEIGHTED_AVERAGE,
    VK_SAMPLER_REDUCTION_MODE_MIN, VK_SAMPLER_REDUCTION_MODE_MAX, VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
    VK_SAMPLER_ADDRESS_MODE_MIRROR_CLAMP_TO_EDGE, VK_SAMPLER_ADDRESS_MODE_REPEAT,
    VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT, VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER,
    VK_FILTER_LINEAR, VK_FILTER_NEAREST, VK_SAMPLER_MIPMAP_MODE_LINEAR, VK_SAMPLER_MIPMAP_MODE_NEAREST,
    VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK, VK_BORDER_COLOR_FLOAT_OPAQUE_BLACK, VK_BORDER_COLOR_FLOAT_OPAQUE_WHITE,
    VK_BORDER_COLOR_INT_OPAQUE_WHITE, VK_BORDER_COLOR_INT_OPAQUE_BLACK, VK_LOD_CLAMP_NONE = 1000,
    VK_FALSE = 0, VK_TRUE = 1 };
#define VK_NULL_HANDLE NULL
typedef struct { int sType; const void *pNext; unsigned reductionMode; } VkSamplerReductionModeCreateInfo;
typedef struct {
    int sType; const void *pNext;
    unsigned flags, magFilter, minFilter, mipmapMode;
    int addressModeU, addressModeV, addressModeW;
    float mipLodBias, maxAnisotropy, minLod, maxLod;
    unsigned anisotropyEnable, compareEnable, compareOp, borderColor, unnormalizedCoordinates;
} VkSamplerCreateInfo, *VkSampler;
#include "nvmtl_sampler_state.h"
typedef struct { VkSampler slots[NVMTL_NSAMP]; } MockSet, *VkDescriptorSet;
typedef struct { VkSampler sampler; VkImageView view; VkImageLayout layout; } VkDescriptorImageInfo;
typedef struct { int type; void *next; VkDescriptorSet set; unsigned binding, start, count, desc;
    const VkDescriptorImageInfo *images; const void *buf, *view; } VkWriteDescriptorSet;
typedef struct { int type; void *next; VkDescriptorSet src; unsigned binding, start;
    VkDescriptorSet dst; unsigned dest, offset, count; } VkCopyDescriptorSet;
static MockSet sets[16], heapSet;
static VkDescriptorSet g_heapSet = &heapSet;
static VkDescriptorSet nvmtl_alloc_set(nvk_cmdbuf *c) {
    CHECK(capacity, c->nsets < 16);
    unsigned i = c->nsets++;
    return c->sets[i].set = &sets[i];
}
static nvk_image g_dummyImg, g_dummyStex;
static VkBufferView g_dummyTexView;
static VkSampler g_readSampler;
static int g_mutable, g_ssbo_align = 1;
int nvmtl_table_ubo(void) { return 0; }
uint16_t nvmtl_vk_vendor(void) { return 0; }
#define nvmtl_enc78_on(x) 1
#define nvmtl_enc78_count(x, y) ((void)0)
typedef struct { void *buffer; size_t offset, range; } VkDescriptorBufferInfo;
static struct { unsigned maxSamplerAllocationCount; float maxSamplerAnisotropy; } g_lim = {4096, 16};
static int g_dev, g_sampler_anisotropy, g_sampler_mirror_clamp, g_sampler_minmax, g_heap_sampler_binding = 1;
static VkSamplerCreateInfo pool[8192], dummy;
static VkSampler heap[2048], g_dummySampler = &dummy;
static int created, destroyed;
static VkResult pvkCreateSampler(int dev, const VkSamplerCreateInfo *s, void *alloc, VkSampler *out) {
    CHECK(capacity, created < 8192);
    *out = &pool[created++]; **out = *s;
    return VK_SUCCESS;
}
static void pvkDestroySampler(int dev, VkSampler s, void *alloc) {
    CHECK(release, s->sType == VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO);
    s->sType = 0; ++destroyed;
}
static void pvkUpdateDescriptorSets(int dev, int n, VkWriteDescriptorSet *w, int copies, VkCopyDescriptorSet *cp) {
    for (int i = 0; i < n; ++i, ++w) {
        if (w->desc != VK_DESCRIPTOR_TYPE_SAMPLER) continue;
        if (w->set == g_heapSet) {
            CHECK(write, n == 1 && w->binding == 1 && w->start && w->start + w->count <= 2048);
            for (unsigned j = 0; j < w->count; ++j) heap[w->start+j] = w->images[j].sampler;
        } else {
            CHECK(write, w->binding >= 160 && w->binding < 192 && w->count == 1);
            w->set->slots[w->binding - 160] = w->images->sampler;
        }
    }
    for (int i = 0; i < copies; ++i, ++cp)
        if (cp->binding >= 160 && cp->binding < 192)
            cp->dst->slots[cp->dest - 160] = cp->src->slots[cp->binding - 160];
}
int nvmtl_vk_init(void) { return 0; }
static int ensure_bindless_heap(void) { return 0; }
int nvmtl_vk_heap_written(void) { return 0; }
static uint64_t table[192], g_dummyBuf_addr;
static nvk_buffer g_dummyBuf, page = { .map = table };
static nvk_buffer *nvmtl_upload_slot(nvk_cmdbuf *c, size_t *off) { *off = 0; return &page; }
uint64_t nvmtl_vk_buffer_address(nvk_buffer *b) { return 1; }
static uint32_t nvmtl_bl_slot(void *a, void *b, int c, int d) { return 0; }
static void (*panv_use_images)(void *, unsigned, VkImageView *);

@interface NVMTLSamplerState : NSObject { @public nvk_sampler _s, _argS; } @end
@implementation NVMTLSamplerState @end
uint64_t nvmtl_ep_now(void) { return 0; }
uint64_t nvmtl_ep_drained(void) { return 0; }
void nvmtl_ep_step(void) {}
#include "live.h"

static nvk_sampler make(unsigned color, int border, float bias, int compare) {
    nvmtl_sampler_desc d = { .border_color = color, .address_r = border ? 5 : 0,
        .lod_bias = bias, .compare_function = compare, .max_anisotropy = 1, .mip_filter = 1, .lod_max = 9 };
    nvk_sampler s;
    CHECK(create, !nvmtl_vk_sampler_create_desc(&d, &s));
    return s;
}

static void variants(void) {
    for (int color = 0; color <= 2; ++color) for (int flags = 0; flags < 8; ++flags) {
        int border = flags & 1, biased = flags & 2, compare = flags >> 2;
        int integer = border && color && !compare, zero = biased && !compare;
        int before = created;
        nvk_sampler s = make(color, border, biased ? -2 : 0, compare);
        CHECK(minimal, created - before == (1 + integer) * (1 + zero));
        uint32_t id = nvmtl_vk_bindless_sampler_slot(s.s);
        const int lone = !integer && !zero, first = lone ? 2047 : 1;
        CHECK(flag, id == (lone ? 2047u : 2049u));
        for (int k = 0; k < 4; ++k) {
            CHECK(allocated, g_sampler_slots[1+k] == !lone && g_sampler_slots[2047-k] == (lone && k == 0));
            VkSampler h = heap[first + (lone ? 0 : k)], base = s.s;
            unsigned expected = integer && (k & 1) ?
                (color == 1 ? VK_BORDER_COLOR_INT_OPAQUE_BLACK : VK_BORDER_COLOR_INT_OPAQUE_WHITE) : base->borderColor;
            CHECK(integer, h && h->borderColor == expected);
            CHECK(gradient, h->mipLodBias == (zero && (k & 2) ? 0 : base->mipLodBias));
            CHECK(alias, (h == base) == (!(integer && (k & 1)) && !(zero && (k & 2))));
        }
        static VkSampler was[2048];
        memcpy(was, heap, sizeof was);
        nvmtl_vk_sampler_destroy(&s);
        CHECK(outlives, destroyed < created && !memcmp(was, heap, sizeof was) && was[first]->sType);   // an argument buffer may still name the slot
        nvmtl_sampler_heap_sweep();
        CHECK(release, created == destroyed && !g_sampler_intern_live);
        for (int i = 1; i < 2048; ++i)
            CHECK(heap, !g_sampler_slots[i] && (!heap[i] || heap[i] == g_dummySampler));
    }
}

static size_t mark(uint32_t *words, const char *text) {
    size_t n = 1 + (strlen(text) + 4) / 4;
    words[0] = (uint32_t)(n << 16) | 330;
    memcpy(words + 1, text, strlen(text) + 1);
    return n;
}

static void marks(void) {
    nvk_pipeline p = {0};
    uint32_t w[128] = {0x07230203};
    size_t n = 5;
    for (int i = 0; i < NVK_LEVEL_RUNS; ++i) n += mark(w + n, "nvmtl.levels 3 0 1");
    n += mark(w + n, "nvmtl.twin 0 17 2");
    n += mark(w + n, "nvmtl.twin 30 0 1");
    w[n++] = (1u << 16) | 54;
    n += mark(w + n, "nvmtl.twin 1 2 3");
    nvmtl_spirv_stage_marks(w, n * 4, &p, 1);
    CHECK(marks, p.levels[1][7].count && p.twin_mask[1] == (1u | (1u << 30)) &&
          p.twin[1][0] == 81 && p.twin[1][30] == 32 && !p.twin_mask[0]);
    const char *bad[] = {"nvmtl.twin 31 2 1", "nvmtl.twin 32 2 1", "nvmtl.twin 9 32 1",
        "nvmtl.twin 9 2 0", "nvmtl.twin 9 2 4", "nvmtl.twin 9 9 1", "nvmtl.twin 9 4294967296 1",
        "nvmtl.twin 9 2 1x", "nvmtl.twin 9 2 1 2", "nvmtl.twin -1 2 1", "nvmtl.twin 9 2", "nvmtl.twin"};
    for (unsigned i = 0; i < sizeof bad / sizeof *bad; ++i) {
        memset(w + 5, 0, sizeof w - 20);
        n = 5 + mark(w + 5, bad[i]);
        nvmtl_spirv_stage_marks(w, n * 4, &p, 0);
        if (i < 7) CHECK(range, !p.twin_mask[0]);
        CHECK(malformed, !p.twin_mask[0]);
    }
    n = 5 + mark(w + 5, "nvmtl.twin 9 2 3");
    nvmtl_spirv_stage_marks(w, n * 4 - 1, &p, 0);
    CHECK(malformed, !p.twin_mask[0]);
    w[n-1] |= 0xff000000;
    nvmtl_spirv_stage_marks(w, n * 4, &p, 0);
    CHECK(malformed, !p.twin_mask[0] && p.twin[1][0] == 81);
}

static void bindings(void) {
    nvk_setref refs[16] = {0};
    nvk_cmdbuf cmd = { .sets = refs }, *c = &cmd;
    nvk_pipeline p = { .gmask_ok = 1 };
    uint32_t w[16] = {0x07230203};
    size_t n = 5 + mark(w + 5, "nvmtl.twin 9 2 3");
    for (unsigned stage = 0; stage < 2; ++stage) {
        nvmtl_spirv_stage_marks(w, n * 4, &p, stage);
        p.gmask[stage][2] = 1ull << 41; // The shader reads only J.
    }
    nvk_pipeline q = p, app = { .gmask_ok = 1 };
    app.gmask[0][2] = p.gmask[0][2];
    q.twin[0][9] = 2 | (2 << 5);
    q.twin[1][9] = 2 | (1 << 5);
    nvk_sampler a = make(2, 1, -2, 0), b = make(1, 1, 0, 0), plain = make(0, 0, 0, 0);
    CHECK(bind, !nvmtl_vk_bind_sampler(c, 0, 9, &plain) && !nvmtl_vk_bind_sampler(c, 0, 2, &a));
    nvmtl_bindtable *t = c->table;
    VkDescriptorSet first = nvmtl_snapshot_set_c(c, 0, &p);
    VkSampler white = first->slots[9];
    CHECK(resolve, white && white->borderColor == VK_BORDER_COLOR_INT_OPAQUE_WHITE && !white->mipLodBias);
    CHECK(survive, t->s[0][169].h == plain.s && !t->park_mask[0]);
    CHECK(reuse, nvmtl_snapshot_set_c(c, 0, &p) == first);
    VkDescriptorBufferInfo info;
    t->address_tex_valid[0] = 1;
    t->address_tex[0][54] = 73;
    CHECK(array, !nvmtl_address_snapshot(c, 0, NVMTL_TABLE_SAMPLERS | NVMTL_TABLE_TEXTURES | NVMTL_TABLE_PRESENCE, &info));
    CHECK(array, table[66] >> 32 == 1 && table[86] >> 32 == 2 && table[102] >> 32 == 3 &&
          table[118] == ((4ull << 32) | 73) && table[73] >> 32 == 2047 && !table[80]);
    CHECK(bind, !nvmtl_vk_bind_sampler(c, 0, 2, &b));
    VkDescriptorSet second = nvmtl_snapshot_set_c(c, 0, &p);
    CHECK(rebind, second != first && second->slots[9]->borderColor == VK_BORDER_COLOR_INT_OPAQUE_BLACK);
    VkDescriptorSet other = nvmtl_snapshot_set_c(c, 0, &q);
    CHECK(pipeline, other != second && other->slots[9] == b.s);
    CHECK(survive, nvmtl_snapshot_set_c(c, 0, &app)->slots[9] == plain.s);
    CHECK(clear, !nvmtl_vk_bind_sampler(c, 0, 2, NULL) && nvmtl_snapshot_set_c(c, 0, &p)->slots[9] == g_dummySampler);
    CHECK(bind, !nvmtl_vk_bind_sampler(c, 0, 2, &a));
    CHECK(dense, nvmtl_snapshot_set_md(c, 0, 0, 0, &p, NULL, NULL, NULL, NULL, 0, 0)->slots[9] == white);

    // A sampled texture change enters the small-set cache. Both kinds resolve to the same black sampler.
    CHECK(bind, !nvmtl_vk_bind_sampler(c, 1, 9, &plain) && !nvmtl_vk_bind_parked_sampler(c, 1, 2, &b));
    CHECK(bind, !nvmtl_bind_slot(c, 1, 32, NVMTL_SLOT_TEX, &sets[0], 0));
    VkDescriptorSet frag = nvmtl_snapshot_set_c(c, 1, &p);
    CHECK(bind, !nvmtl_bind_slot(c, 1, 32, NVMTL_SLOT_TEX, &sets[1], 0));
    VkDescriptorSet alt = nvmtl_snapshot_set_c(c, 1, &q);
    CHECK(distinct, frag != alt && frag->slots[9] == second->slots[9] && alt->slots[9] == frag->slots[9]);
    CHECK(bind, !nvmtl_vk_bind_sampler(c, 1, 2, &a) && !nvmtl_bind_slot(c, 1, 32, NVMTL_SLOT_TEX, &sets[2], 0));
    VkDescriptorSet changed = nvmtl_snapshot_set_c(c, 1, &p);
    CHECK(key, changed != frag && changed->slots[9] == white);
    free(t);
    nvmtl_vk_sampler_destroy(&a); nvmtl_vk_sampler_destroy(&b); nvmtl_vk_sampler_destroy(&plain);
}

static void exhaustion(void) {
    nvmtl_sampler_heap_sweep();
    NVMTLSamplerState *state = [NVMTLSamplerState new];
    state->_s = make(2, 1, -2, 0);
    memset(g_sampler_slots + 1, 1, 2047);
    uint64_t token = nvmtl_resid_for_sampler(state);
    CHECK(full, (token & NVMTL_RESID_SAMPLER) && !(uint32_t)token && nvmtl_resid_lookup(token) == state);
    memset(g_sampler_slots + 2044, 0, 4);   // a run fits here, but the last quarter is for single slots: a state goes without its twins
    nvk_sampler lone = make(2, 1, -4, 0);
    CHECK(lone, nvmtl_vk_bindless_sampler_slot(lone.s) == 2047 && heap[2047] == lone.s && !g_sampler_slots[2046]);
    nvmtl_vk_sampler_destroy(&lone); nvmtl_sampler_heap_sweep();
    CHECK(lone, !g_sampler_slots[2047] && heap[2047] == g_dummySampler);
    memset(g_sampler_slots + 2044, 1, 4); memset(g_sampler_slots + 1532, 0, 4);   // the last run before the last quarter
    token = nvmtl_resid_for_sampler(state);
    CHECK(last, (uint32_t)token == (2048 | 1532) && heap[1535] && !heap[1535]->mipLodBias);
    nvmtl_vk_sampler_destroy(&state->_s);
    CHECK(last, g_sampler_slots[1535] && heap[1535] != g_dummySampler);
    nvk_sampler next = make(2, 1, -3, 0);   // the heap is full: the run nobody owns goes to the next state
    CHECK(sweep, nvmtl_vk_bindless_sampler_slot(next.s) == (2048 | 1532) && heap[1532] == next.s);
    nvmtl_vk_sampler_destroy(&next);
    nvmtl_sampler_heap_sweep();
    CHECK(last, !g_sampler_slots[1535] && heap[1535] == g_dummySampler);
    memset(g_sampler_slots, 0, sizeof g_sampler_slots);
}

// Many states of one kind leave room for the other kind: 380 runs of four, then 500 single slots; 1100 single slots, then 20 runs.
static void shares(void) {
    for (int order = 0; order < 2; ++order) {
        const int runs = order ? 20 : 380, singles = order ? 1100 : 500, n = runs + singles;
        static nvk_sampler s[1200];
        for (int i = 0; i < n; ++i) {
            const int four = order ? i >= singles : i < runs;
            s[i] = make(four ? 2 : 0, four, four ? -1 - i / 64.0f : 1 + i / 64.0f, four ? 0 : 1);
            const uint32_t id = nvmtl_vk_bindless_sampler_slot(s[i].s);
            CHECK(share, id && !(id & 2048) == !four && heap[id & 2047] == s[i].s);
        }
        for (int i = 0; i < n; ++i) nvmtl_vk_sampler_destroy(&s[i]);
        nvmtl_sampler_heap_sweep();
        CHECK(release, created == destroyed && !g_sampler_intern_live);
    }
}

static void ownership(void) {
    nvk_sampler a = make(2, 1, -2, 0), copy = make(2, 1, -2, 0), other = make(2, 1, 0, 0);
    CHECK(shared, a.s == copy.s && nvmtl_vk_bindless_sampler_slot(a.s) == 2049 &&
          nvmtl_vk_bindless_sampler_slot(other.s) == 2053 && heap[3] == other.s);
    nvmtl_vk_sampler_destroy(&a);
    CHECK(shared, heap[1] == copy.s && heap[5] == other.s);
    nvmtl_vk_sampler_destroy(&other);
    nvmtl_sampler_heap_sweep();
    CHECK(shared, heap[5] == g_dummySampler && heap[3]->sType && heap[3] != g_dummySampler);
    nvmtl_vk_sampler_destroy(&copy);
    nvmtl_sampler_heap_sweep();
    g_lim.maxSamplerAllocationCount = 3;
    nvk_sampler failed;
    CHECK(rollback, nvmtl_vk_sampler_create_desc(&a.desc, &failed) && !failed.s);
    CHECK(release, created == destroyed && !g_sampler_intern_live);
}

int main(void) {
    @autoreleasepool { marks(); variants(); bindings(); shares(); exhaustion(); ownership(); }
    puts("baseline");
    return 0;
}
