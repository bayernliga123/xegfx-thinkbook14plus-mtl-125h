/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */

#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "nvmtl_fscache.h"

/* The one writer of the plugin log (NVMTLDevice.m). nvmtl_logf appends one formatted record; nvmtl_log_begin/end bracket a
   multi-line record under one lock. A log that cannot be opened is skipped silently. */
const char *nvmtl_log_path(void);
void nvmtl_logf(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
FILE *nvmtl_log_begin(void);
void nvmtl_log_end(FILE *f);
const char *nvmtl_image_ident(const void *addr, char *out, size_t n);
typedef struct { void *buf; void *mem; void *map; size_t size; size_t alloc; int placed; void *pool; size_t poff; int imported; int bar1; size_t moff; int sparse, sysmem; int mtype1; /* memory type + 1 when known (imported) */ uint64_t gpu_addr; } nvk_buffer;
#include "nvmtl_sample_positions.h"
typedef struct { void *img; void *mem; void *view; uint32_t w, h; size_t alloc; uint32_t layout; uint32_t mips; uint32_t fmt, bpp; uint32_t storage, mtl_type, layers; int placed; void *ipool; size_t ipoff; uint32_t bw, bh; uint32_t samples; uint32_t sysmem; uint32_t vkflags, usage;  uint32_t vfl;  uint32_t a8, own_views;  uint64_t up_token;  uint32_t stale;  nvmtl_sample_pattern ms_pattern; } nvk_image;   // stale: 1 the memory was another image's before and still holds its bytes, 2 zeros are owed before the next submission
#define NVMTL_NVAR 16
#define NVMTL_NVAR_MAX 4096
#define NVMTL_NCOL 8
#define NVMTL_RPX_MAX  1020
#define NVMTL_RPX_GROW 4
// force_general bit zero is direct self sampling. Higher bits keep whole storage images in GENERAL.
#define NVMTL_GENERAL_COLOR(i) (2u << (i))
#define NVMTL_LOAD_COLOUR(i) ((i) ? (1u << ((i) + 2)) : 1u)
#define NVMTL_LOAD_DEPTH 2u
#define NVMTL_LOAD_STENCIL 4u
#define NVMTL_LOAD_ALL 0x3ffu
/* Textures a shader writes at a level it computes: `count` textures from slot `tex` on, their views (one per level) at
 * binding 480 from element `first` on. The first entry with count 0 ends the list. */
#define NVK_LEVEL_VIEWS 16
#define NVK_LEVEL_RUNS 8
#define NVMTL_NSAMP 32
typedef struct { uint8_t tex, first, count; } nvk_level_run;
typedef struct { void *rp; void *pipe; void *layout; int has_depth; uint32_t dfmt; uint32_t stex_hi[2], stex_array[2]; nvk_level_run levels[2][NVK_LEVEL_RUNS];
    uint8_t twin[2][NVMTL_NSAMP]; /* zero or source | (kind << 5) */
    uint32_t twin_mask[2];
    void *rpv[4]; uint32_t cfmt;
    void *mod; uint32_t nvar, capvar; struct nvmtl_cvar { uint32_t l[3]; void *pipe; } *var;
    uint32_t vin_mask, vin_pull;
    uint32_t samples;
    uint32_t tess, tess_n, tess_cpidx, tess_nvb, tess_vb[8];
    uint32_t ncol, cfmts[NVMTL_NCOL], has_stencil, rmask;
    void **rpx; uint32_t *rpxk, nrpx, crpx;
    uint32_t vin_dyn, vin_stride[32];
    uint64_t bmask[4]; uint32_t bmask_ok;
    uint64_t gmask[2][4]; uint32_t gmask_ok;
    uint32_t render_readonly[2];
    uint32_t compute_readonly_slots; /* direct compute slots marked NonWritable before address lowering */
    uint32_t storage16_bias;
    uint32_t ag_mask, ag_req; void *ag_src; size_t ag_srcn;
    uint32_t ag_by2[2], ag_by4[2];   /* per set: buffers that need another module when bound off a 2-byte, a 4-byte boundary */
    const void *ag_owner;      /* the NVMTLComputePipelineState this is part of, not retained */
    void *ag_safe[3];          /* compute pipelines made on demand: [0] type alignment, [1] any address, [2] any multiple of 2 */
    uint64_t shape_identity;
    uint32_t lin;
    uint64_t tbm[2][7]; uint32_t tbany;
    uint32_t fetch_mask;   /* colour attachments the fragment shader reads ([[color(n)]], set 3 binding 192+n) */
    uint32_t fetch_zero;   /* framebuffer fetch is off but the fragment shader reads [[color(n)]]: set 3 holds the dummy image */
    uint32_t skip_draws;   /* NVMTL_SKIP_FS names this fragment shader: its draws are not recorded (hang bisection) */
    uint8_t  has_heap;     /* 1 iff this pipeline layout includes set 2 (g_heapLayout) */
    uint8_t  heap_written; /* its shaders use set 2 bindings 2 to 4 */
    uint8_t  table_mode[2]; /* stage address-table contents, also part of descriptor reuse */
    uint8_t  simd;         /* compute: the module uses SIMD-group operations, so it must run 32 wide */
    uint8_t  shared_layout;/* 1 iff layout is owned by global deduplicated layout cache */
    uint8_t  shared_rp;    /* 1 iff rp / rpv / rpx are owned by global deduplicated render pass cache */
    uint8_t  has_pso_key;  /* 1 iff pso_key[32] is populated for compute TG variant binary cache */
    uint8_t  has_stage_key;/* 1 iff stage_key[32] is populated for lazy compute SPIR-V fallback */
    uint8_t  pso_key[32];
    uint8_t  stage_key[32];
    uint8_t  vin_kinds[32];
} nvk_pipeline;
uint32_t nvmtl_vk_pci_device_id(void);
void nvmtl_vk_mesa_uuid(uint8_t out[16]);
int nvmtl_vk_pipeline_binary_active(void);
int nvmtl_vk_maint5_active(void);
int nvmtl_vk_sampled_a8(int mipmapped);
int nvmtl_table_ubo(void);
int nvmtl_vk_pipeline_create_rt_cap(const void *vs, size_t vn, const void *fs, size_t fn, const void *rt_, const void *vin_,
                                    uint32_t samples, const void *td_, nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len);
int nvmtl_vk_compute_pipeline_create_cap(const void *cs, size_t n, const uint8_t pso_key[32], const uint8_t stage_key[32],
                                         nvk_pipeline *out, uint8_t **out_bin, size_t *out_bin_len);
int nvmtl_vk_replay_render_pso_binary(const void *blob, size_t blob_len, const void *rt_, const void *vin_,
                                      uint32_t samples, const void *td_, nvk_pipeline *out);
int nvmtl_vk_replay_compute_pso_binary(const void *blob, size_t blob_len, const uint8_t pso_key[32], nvk_pipeline *out);
int nvmtl_fscache_active(void);
nvmtl_fsc_t *nvmtl_fsc_global(void);
nvmtl_fsc_t *nvmtl_fsc_global_if_init(void);
int nvmtl_vk_bindless_available(void);
int nvmtl_vk_has_barycentric(void);
int nvmtl_vk_has_raster_order(void);
void nvmtl_fsc_version_key(uint8_t out[32]);
int nvmtl_fsc_runtime_flush(void);
int nvmtl_fsc_runtime_stats(nvmtl_fsc_stats_t *out);
int nvmtl_fsc_runtime_export_ro_pair(const char *dir, const char *basename);
void nvmtl_vk_pipeline_destroy(nvk_pipeline *p);
typedef struct { void *pool; nvk_buffer stage; uint32_t prio_tier; } nvk_queue;
#include "nvmtl_sampler_desc.h"
typedef struct { void *s; int linear, repeat; float lod_min, lod_max; nvmtl_sampler_desc desc; int full_state;
    void *pixel;   /* the same sampler with coordinates in texels, for a shader that picks its sampler at run time; NULL: s has them normalized */
} nvk_sampler;
typedef struct { void *pool, *set; } nvk_setref;
typedef struct {
    uint64_t gpu_tick, uptime_ns, uncertainty_ns;
    uint32_t valid_bits;
    double period_ns;
    unsigned valid;
} nvmtl_gpu_clock;
typedef struct {
    nvmtl_gpu_clock clock;
    uint64_t start_tick, end_tick, host_before_ns, host_after_ns;
    unsigned valid;
} nvmtl_gpu_interval;
void nvmtl_vk_clock_refresh(void);
void nvmtl_vk_clock_refresh_async(void);
int nvmtl_vk_interval_seconds(const nvmtl_gpu_interval *t, double *start, double *end);

enum { NVMTL_HOST_COPY_TRACK_LIMIT = 32 };
typedef struct {
    const void *buffers[NVMTL_HOST_COPY_TRACK_LIMIT];
    uint32_t slots[NVMTL_HOST_COPY_TRACK_LIMIT];
    unsigned count;
} nvmtl_host_copy_bindings;

#define NVMTL_DIRTY_MAX 8
typedef struct { int32_t x, y; uint32_t w, h; } nvk_rect;

typedef struct { void *cb; void *fb; void *pool; void *dset[2]; void *depth_view; void *table;
                 void **fbs; unsigned nfb, capfb;
                 void **fb_refs; unsigned nfb_ref, capfb_ref;
                 unsigned surface_flush;
                 nvk_setref *sets; unsigned nsets, capsets;
                 void *address_pages; unsigned address_count;
                 struct nvmtl_address_page *bc_stage;
                 nvk_buffer *fill_page; size_t fill_offset;
                 unsigned nobind, skipped;
                 unsigned offset_refused;   /* a dispatch was dropped: no module could be made for its buffer offsets */
                 unsigned in_rp, occlusion_reset; uint32_t wseq;
                 void *fetchview[NVMTL_NCOL];   /* the open pass's colour views, read by [[color(n)]] framebuffer fetch */
                 unsigned fetch_draw, topo;   /* the bound pipeline reads [[color(n)]] in this pass; last MTLPrimitiveType set */
                 unsigned self_tex;   /* a texture bound in the open pass is also its colour attachment */
                 uint64_t self_tex_slots[2]; /* fragment texture slots (0..127) directly sampling a live colour attachment */
                 struct nvmtl_parked_textures *parked_tex[2];
                 uint8_t parked_tex_active[2];
                 uint64_t srgb_embedded[2];
                 // <wtl>
                 /* the last framebuffer fetch set made in this command buffer and what it points at: a draw whose pass
                    and mask are the same reuses it (Core Animation draws hundreds of fetch draws per pass) */
                 void *fetch_last_set; uint32_t fetch_last_mask; void *fetch_last_view[NVMTL_NCOL];
                 // </wtl>
                 uint32_t st_ref[2];   /* the stencil references last set */
                 /* the compute encoder's stage-in region (origin, size), pushed with every dispatch */
                 uint32_t si_region[6]; int si_set;
                 int skip_group;   /* inside a debug group NVMTL_SKIP_GROUP names: draws are not recorded (hang bisection) */
                 unsigned direct_sass;   /* recorded a dispatch of compiled machine code: never reuse this pool */
                 void *occlusion_pages; uint32_t occlusion_count;
                 void *timing_pool; nvmtl_gpu_interval timing;
                 void *pt_pool; unsigned pt_n, pt_open; uint32_t pt_w[128], pt_h[128], pt_f[128]; uint32_t pt_fs[128][4];
                 void *counter_recording; unsigned counter_error;
                 struct nvmtl_ms_use *ms_uses, **ms_table; uint32_t ms_n, ms_cap;
                 unsigned ms_error;
                 nvmtl_sample_pattern sample_pattern;
                 void **rvs; unsigned nrv, caprv;
                 unsigned restart_off;  /* GL turned primitive restart off (setPrimitiveRestartEnabled:NO) */
                 unsigned topo_set, topo_restart; /* cached dynamic primitive topology + restart state */
                 uint32_t dyn_out[2];   /* address-table dynamic offset of the set the last snapshot returned, per stage */
                 void *tab_out[2];      /* the table page buffer that set's descriptor names */
                 /* Vulkan graphics bindings persist until changed; compute has its own bind point. */
                 void *pushed_layout; nvmtl_sample_position pushed_positions[NVMTL_MAX_SAMPLE_POSITIONS];   // what the fragment stage holds
                 uint32_t graphics_pull;
                 void *graphics_pipeline, *graphics_layout, *graphics_sets[3];
                 uint32_t graphics_set_count, graphics_offset_count, graphics_offsets[2];
                 /* <barrierregion> what the open pass drew since its colour target was last copied into the self-read snapshot:
                    the scissor in force (has_sc; a new pass starts with none = the whole target), the active Metal viewport
                    (has_vp / vp_*), the pass extent, and up to NVMTL_DIRTY_MAX disjoint dirty rects (dr_state 0 = nothing drawn,
                    1 = dr_rects[0..dr_count-1] + union bbox dr_*, 2 = unknown = all) */
                 int32_t sc_x, sc_y; uint32_t sc_w, sc_h; unsigned has_sc; uint32_t rp_w, rp_h;
                 float vp_x, vp_y, vp_w, vp_h, vp_zn, vp_zf; unsigned has_vp;
                 uint8_t vp_cmd_set, sc_cmd_set;
                 nvk_rect dr_rects[NVMTL_DIRTY_MAX]; uint32_t dr_count;
                 int32_t dr_x0, dr_y0, dr_x1, dr_y1; unsigned dr_state;
                 uint8_t host_copy_untracked, heap_writes;
                 uint8_t prio_tier;
                 uint16_t compute_encoders;
                 void *pooled_table;
                 void *local_dpool;   /* nvmtl_dpool, as the elements of extra_dpools */
                 uint32_t local_dpool_nsets;
                 uint32_t nsets_global;
                 void **extra_dpools;
                 uint32_t nextra_dpools, capextra_dpools, cur_extra_nsets;
                 void *compute_pipeline;
                 void *bound_vbo[32];
                 size_t bound_vbo_off[32];
                 uint32_t bound_vbo_stride[32];
                 uint32_t bound_vbo_mask, bound_vbo_dyn_mask;
                 void *bound_ibo;
                 size_t bound_ibo_off;
                 uint8_t bound_ibo_is32;
                 uint8_t cull_set, cull_mode, front_face;
                 uint8_t depth_state_set, depth_test, depth_write_set, depth_cmp;
                 uint8_t stencil_state_set, stencil_ops_set, stencil_ref_set, stencil_en;
                 uint32_t stencil_f[6], stencil_b[6];
                 uint8_t blend_color_set, line_width_set, poly_set, poly_line, provoking_set, provoking_last, depth_clip_set, depth_clip_val, depth_bias_set;
                 float blend_rgba[4], line_width_px, db_const, db_slope, db_clamp;
                 uint8_t track_dirty, pass_fetch, pass_input_att;
                 uint32_t pass_resolved;   /* colour attachments the render pass begun last resolves at its end */
               } nvk_cmdbuf;
int  nvmtl_vk_ring_chunk_pop(size_t size, nvk_buffer *out);
int  nvmtl_vk_ring_chunk_push(nvk_buffer *b);
void nvmtl_vk_ring_pool_drain(void);
void nvmtl_vk_keep_pool_drain(void);
void nvmtl_vk_get_host_copy_bindings(const nvk_cmdbuf *c, unsigned encoders, nvmtl_host_copy_bindings *out);
void nvmtl_vk_note_host_copy_binding(nvk_cmdbuf *c, const void *handle, uint32_t index);
/* <barrierregion> 0: nothing was drawn since the last copy (the snapshot is current), 1: copy the rectangle(s), 2: copy it all.
   Takes the dirty state (the caller copies right after). nvmtl_region_on(): /Library/GPUBundles/nobarrierregion absent. */
int nvmtl_vk_snapshot_dirty(nvk_cmdbuf *c, int32_t *x, int32_t *y, uint32_t *w, uint32_t *h);
int nvmtl_vk_snapshot_dirty_rects(nvk_cmdbuf *c, nvk_rect *out, uint32_t max_rects, uint32_t *nrects);
int nvmtl_vk_cmd_copy_image_rects(nvk_cmdbuf *c, nvk_image *src, nvk_image *dst, const nvk_rect *rects, uint32_t nrects);
int nvmtl_region_on(void);
int  nvmtl_vk_init(void);
int nvmtl_vk_sample_positions_backend(void);
int nvmtl_vk_sample_payload_available(void);
int nvmtl_vk_sample_positions_default(uint32_t count, nvmtl_sample_pattern *out);
int  nvmtl_vk_cmd_abandon(nvk_cmdbuf *c);
void nvmtl_vk_cmd_counts(uint64_t *begun, uint64_t *submitted, uint64_t *abandoned);
const char *nvmtl_vk_device_name(void);
/* the GPU vendor (0x10de, 0x1002, 0x8086) of this process's Metal device; set from the accelerator it was made on */
uint16_t nvmtl_vk_set_accelerator(mach_port_t accelerator);
void nvmtl_vk_open_accounting(mach_port_t accelerator);
uint16_t nvmtl_vk_vendor(void);
void nvmtl_vk_limits(uint32_t *layers, uint32_t *shared_bytes, uint32_t wg[3], uint32_t *wg_inv, uint32_t *sm);
int nvmtl_vk_tg_reject(const uint32_t l[3], const uint32_t *t, const char *kernel, uint32_t lin);
void nvmtl_vk_pubcaps(uint32_t *color_samples, uint32_t *depth_samples, uint64_t *max_storage_range, uint64_t *linear_align);
uint64_t nvmtl_vk_max_buffer_size(void);
int  nvmtl_vk_buffer_create(size_t size, int host_visible, nvk_buffer *out);
enum { NVP_BEGIN, NVP_BUFNEW, NVP_BUFPOOL, NVP_BUFDEL, NVP_HEAP, NVP_SYNCIN, NVP_SYNCOUT, NVP_COPY, NVP_N };
uint64_t nvmtl_perf_now(void);
void nvmtl_perf_note(int what, uint64_t t0, uint64_t bytes);
int  nvmtl_vk_buffer_import_host(void *ptr, size_t size, nvk_buffer *out);
size_t nvmtl_vk_host_import_align(void);
#define NVMTL_MAX_GEOMS 256
typedef struct { void *as; uint64_t addr; size_t size; int instance; } nvk_accel;
typedef struct { uint64_t vertices; uint32_t stride; uint32_t count; uint32_t vertex_format; uint32_t max_vertex;
                 uint64_t indices; uint32_t index_type; uint32_t opaque;
                 uint64_t boxes; uint32_t box_stride; uint32_t is_boxes; } nvmtl_geom;
int  nvmtl_vk_rt_available(void);
int  nvmtl_vk_accel_sizes(const nvmtl_geom *g, uint32_t ngeom, int instance, uint32_t instance_count, size_t *as_size, size_t *scratch_size);
int  nvmtl_vk_accel_create(nvk_buffer *backing, size_t size, int instance, nvk_accel *out);
void nvmtl_vk_accel_destroy(nvk_accel *a);
int  nvmtl_vk_cmd_build_accel(nvk_cmdbuf *c, nvk_accel *dst, const nvmtl_geom *g, uint32_t ngeom, uint64_t instances_addr, uint32_t instance_count, uint64_t scratch_addr);
int  nvmtl_vk_cmd_copy_accel(nvk_cmdbuf *c, nvk_accel *src, nvk_accel *dst);
int  nvmtl_vk_convert_instances(const void *mtl_instances, uint32_t stride, uint32_t count, const uint64_t *as_addrs, uint32_t n_as, void *vk_instances_out,
                                uint32_t mtl_type,
                                uint32_t *uid_out,
                                const uint32_t *as_ift);
int  nvmtl_vk_image_create(uint32_t w, uint32_t h, nvk_image *out);
int  nvmtl_vk_image_create_fmt(uint32_t w, uint32_t h, int bgra, nvk_image *out);
int  nvmtl_vk_pipeline_create(const void *vs, size_t vn, const void *fs, size_t fn, nvk_pipeline *out);
int  nvmtl_vk_pipeline_create_fmt(const void *vs, size_t vn, const void *fs, size_t fn, int bgra, nvk_pipeline *out);
int  nvmtl_vk_pipeline_create_depth(const void *vs, size_t vn, const void *fs, size_t fn, int bgra, int hasDepth, nvk_pipeline *out);
int  nvmtl_vk_depth_create(uint32_t w, uint32_t h, nvk_image *out);
void nvmtl_vk_cmd_set_depth(nvk_cmdbuf *c, int test, int write, int compare);
int  nvmtl_vk_queue_create(nvk_queue *out);
void nvmtl_vk_queue_set_priority(nvk_queue *q, uint32_t mtl_priority);
int  nvmtl_vk_global_priority_active(void);
void nvmtl_vk_async_stage_pool_stats(uint64_t *hits, uint64_t *misses, uint32_t *pooled);
int  nvmtl_vk_cmd_begin(nvk_queue *q, nvk_cmdbuf *out);
int  nvmtl_vk_device_removed(void);
size_t nvmtl_vk_ssbo_align(void);
int  nvmtl_vk_robust_buffer(void);

#define NVMTL_SSBO_ALIGN_FALLBACK 16u
static inline size_t nvmtl_calc_ssbo_align(uint64_t raw)
{
    if (raw == 0) return NVMTL_SSBO_ALIGN_FALLBACK;
    if (raw <= 4u) return 4u;
    if (raw >= (1ull << 20)) return (size_t)1u << 20;
    size_t a = 4u;
    while (a < (size_t)raw) a <<= 1;
    return a;
}
static inline int nvmtl_ssbo_offset_ok(size_t off, size_t ssbo_align, uint32_t binding, uint32_t storage16_bias)
{
    if (ssbo_align == 0) return 0;
    if ((off & (ssbo_align - 1u)) == 0) return 1;
    return binding < 32u && (storage16_bias & (1u << binding)) != 0;
}
static inline size_t nvmtl_ssbo_bind_offset(size_t off, size_t ssbo_align)
{
    return off & ~(ssbo_align - 1u);
}
static inline unsigned nvmtl_variant_lock_bucket(const void *pipeline)
{
    const uintptr_t address = (uintptr_t)pipeline;
    return (unsigned)(((address >> 5) ^ (address >> 13)) & 7u);
}
static inline void nvmtl_addr_tex_mark_dirty(uint64_t dirty[2], uint32_t tex_idx)
{
    if (tex_idx < 128u) dirty[tex_idx >> 6] |= 1ull << (tex_idx & 63u);
}
static inline int nvmtl_addr_tex_take_dirty(uint64_t dirty[2], uint32_t *out_idx)
{
    for (unsigned w = 0; w < 2u; w++) {
        uint64_t bits = dirty[w];
        if (bits) {
            dirty[w] = bits & (bits - 1u);
            *out_idx = w * 64u + (uint32_t)__builtin_ctzll(bits);
            return 1;
        }
    }
    return 0;
}
/* Before address lowering, accept only unambiguous Logical descriptors in this stage's set. */
static inline uint32_t nvmtl_spirv_readonly_slots(const void *code, size_t size, uint32_t max_buf_slots, uint32_t set, bool render)
{
    const uint32_t *w = (const uint32_t *)code;
    const size_t words = size / sizeof *w;
    if (!w || size % sizeof *w || words < 5 || w[0] != 0x07230203u || !w[3] || w[3] > (1u << 20)) return 0;
    if (!max_buf_slots || max_buf_slots > 32u) return 0;

    /* Low 6 bits hold binding + 1 (1..32). */
    enum { SLOT = 63, READONLY = 64, MATCH_SET = 128, BLOCK = 256, UBO_PTR = 512 };
    uint16_t *annotations = (uint16_t *)calloc(w[3], sizeof *annotations);
    if (!annotations) return 0;
    uint32_t readonly = 0, seen = 0, result = 0;
    bool logical = false;
    for (size_t i = 5; i < words; ) {
        const uint32_t count = w[i] >> 16, op = w[i] & 0xffffu;
        if (!count || count > words - i) break;
        if (op == 14u) { /* OpMemoryModel */
            if (count != 3u || w[i + 1] != 0u) break;
            logical = true;
        } else if (op == 25u) { /* OpTypeImage: Sampled=1 for sampled-only views */
            if (count < 9u || w[i + 7] != 1u) break;
        } else if (op == 71u) { /* OpDecorate */
            if (count < 3u || w[i + 1] >= w[3]) break;
            uint16_t *a = &annotations[w[i + 1]];
            if (render && w[i + 2] == 2u && count == 3u) *a |= BLOCK;
            else if (w[i + 2] == 24u && count == 3u) *a |= READONLY; /* NonWritable */
            else if (w[i + 2] == 33u && count == 4u && w[i + 3] < max_buf_slots)
                *a = (uint16_t)((*a & ~SLOT) | (uint16_t)(w[i + 3] + 1u));
            else if (w[i + 2] == 34u) {
                if (count != 4u || w[i + 3] != set) break;
                *a |= MATCH_SET;
            }
        } else if (op == 74u || op == 75u || op == 332u) { /* OpDecorationGroup / OpGroupDecorate / OpDecorateId */
            break;
        } else if (render && op == 32u) { /* Uniform pointer to Block, never legacy BufferBlock */
            if (count != 4u || w[i + 1] >= w[3] || w[i + 3] >= w[3]) break;
            if (w[i + 2] == 2u && (annotations[w[i + 3]] & BLOCK)) annotations[w[i + 1]] |= UBO_PTR;
        } else if (op == 59u) { /* OpVariable */
            if (count < 4u || w[i + 2] >= w[3]) break;
            const uint16_t a = annotations[w[i + 2]];
            const unsigned slot = a & SLOT;
            const bool storage = w[i + 3] == 12u; /* StorageBuffer */
            if (storage && !slot) break;
            if (slot) {
                if (!(a & MATCH_SET)) break;
                const uint32_t bit = 1u << (slot - 1u);
                const bool ubo = render && w[i + 3] == 2u && w[i + 1] < w[3] && (annotations[w[i + 1]] & UBO_PTR);
                if ((ubo || (storage && (a & READONLY))) && !(seen & bit)) readonly |= bit;
                else readonly &= ~bit;
                seen |= bit;
            }
        } else if (op == 54u) { /* OpFunction: all global declarations have been seen */
            if (logical) result = readonly;
            break;
        }
        i += count;
    }
    free(annotations);
    return result;
}
static inline uint32_t nvmtl_spirv_compute_readonly_slots(const void *code, size_t size, uint32_t max_buf_slots)
{
    return nvmtl_spirv_readonly_slots(code, size, max_buf_slots, 0, false);
}
/* Scan SPIR-V type declarations (up to OpFunction) for any 16-bit int or float type.
 * Conservatively returns 1 on NULL, invalid-magic, misaligned-size, or truncated modules. */
static inline int nvmtl_spirv_has_16bit_type(const void *code, size_t size)
{
    if (!code || (size % sizeof(uint32_t)) != 0 || size < 5u * sizeof(uint32_t)) return 1;
    const uint8_t *bytes = (const uint8_t *)code;
    const size_t words = size / sizeof(uint32_t);
    uint32_t magic = 0;
    memcpy(&magic, bytes, sizeof magic);
    if (magic != 0x07230203u) return 1;
    for (size_t i = 5u; i < words; ) {
        uint32_t hdr = 0;
        memcpy(&hdr, bytes + i * sizeof hdr, sizeof hdr);
        const uint32_t count = hdr >> 16, op = hdr & 0xffffu;
        if (!count || count > words - i) return 1;
        if (op == 54u) return 0; /* OpFunction */
        if (op == 21u || op == 22u) { /* OpTypeInt / OpTypeFloat */
            const uint32_t min_words = op == 21u ? 4u : 3u;
            if (count < min_words) return 1;
            uint32_t width = 0;
            memcpy(&width, bytes + (i + 2u) * sizeof width, sizeof width);
            if (width == 16u) return 1;
        }
        i += count;
    }
    return 0;
}
/* shortcut: static Xe-LPG PCI/SKU table + 64-EU Intel fallback when Vulkan lacks EU topology query, upgrade to DRM_XE_DEVICE_QUERY_GT_TOPOLOGY when targeting non-MTL Intel GPUs */
static inline uint32_t nvmtl_intel_eu_count(uint32_t device_id, const char *cpu_brand)
{
    switch (device_id) {
        case 0x7d55u: return (cpu_brand && strstr(cpu_brand, "Ultra 5")) ? 112u : 128u;
        case 0x7dd5u: return 128u;
        case 0x7d45u: return 64u;
        case 0x7d40u: return 48u;
        case 0x7d60u: return 32u;
        default:      return 64u;
    }
}
/* Inspect a pre-address-lowering Logical SPIR-V module to check whether any DescriptorSet 0
 * variable at target_binding is referenced inside function bodies. Returns 1 (conservatively
 * active) on invalid, truncated, non-Logical, or decoration-group modules. */
static inline int nvmtl_spirv_set0_binding_used(const void *code, size_t size, uint32_t target_binding)
{
    const uint32_t *w = (const uint32_t *)code;
    const size_t words = size / sizeof *w;
    if (!w || size % sizeof *w || words < 5 || w[0] != 0x07230203u || !w[3] || w[3] > (1u << 20)) return 1;

    enum { SET0 = 1, BIND_MATCH = 2, TARGET_VAR = 4 };
    const uint32_t bound = w[3];
    uint8_t *ann = (uint8_t *)calloc(bound, 1);
    if (!ann) return 1;
    bool logical = false, in_fn = false;
    uint32_t n_targets = 0;
    size_t i = 5;
    while (i < words) {
        const uint32_t count = w[i] >> 16, op = w[i] & 0xffffu;
        if (!count || count > words - i) { free(ann); return 1; }
        if (!in_fn) {
            if (op == 14u) { /* OpMemoryModel */
                if (count != 3u || w[i + 1] != 0u) { free(ann); return 1; }
                logical = true;
            } else if (op == 74u || op == 75u || op == 332u) { /* OpDecorationGroup / OpGroupDecorate / OpDecorateId */
                free(ann);
                return 1;
            } else if (op == 71u) { /* OpDecorate */
                if (count >= 3u && w[i + 1] < bound) {
                    if (w[i + 2] == 34u && count == 4u && w[i + 3] == 0u) ann[w[i + 1]] |= SET0;
                    else if (w[i + 2] == 33u && count == 4u && w[i + 3] == target_binding) ann[w[i + 1]] |= BIND_MATCH;
                }
            } else if (op == 59u) { /* OpVariable */
                if (count >= 4u && w[i + 2] < bound && (ann[w[i + 2]] & (SET0 | BIND_MATCH)) == (SET0 | BIND_MATCH)) {
                    ann[w[i + 2]] |= TARGET_VAR;
                    n_targets++;
                }
            } else if (op == 54u) { /* OpFunction */
                if (!logical) { free(ann); return 1; }
                if (!n_targets) { free(ann); return 0; }
                in_fn = true;
            }
        }
        if (in_fn) {
            uint32_t max_k = count - 1u, skip_k = 0u;
            if (op == 8u || op == 56u || op == 248u || op == 252u || op == 253u || op == 255u || op == 317u) {
                max_k = 0u;
            } else if (op == 54u || op == 59u) { /* OpFunction / local OpVariable: skip literal word 3 */
                skip_k = 3u;
            } else if (op == 12u) { /* OpExtInst: skip literal instruction number at word 4 */
                skip_k = 4u;
            } else if (op == 61u || op == 64u || op == 81u || op == 249u) {
                if (max_k > 3u) max_k = 3u;
            } else if (op == 62u || op == 63u || op == 246u || op == 250u) {
                if (max_k > 2u) max_k = 2u;
            } else if (op == 79u || op == 82u) {
                if (max_k > 4u) max_k = 4u;
            } else if (op == 247u) {
                if (max_k > 1u) max_k = 1u;
            }
            for (uint32_t k = 1u; k <= max_k; k++) {
                if (k == skip_k) continue;
                const uint32_t id = w[i + k];
                if (id < bound && (ann[id] & TARGET_VAR)) { free(ann); return 1; }
            }
        }
        i += count;
    }
    free(ann);
    return logical ? 0 : 1;
}
/* Record one shared host-copy buffer binding in a compute command buffer; returns -1 on overflow or invalid slot.
 * shortcut: tracks up to NVMTL_HOST_COPY_TRACK_LIMIT (32) distinct host-copy buffers per segment, upgrade to hash set if multi-dispatch segments rebind >32 distinct host-copy buffers */
static inline int nvmtl_host_copy_bindings_record(nvmtl_host_copy_bindings *access, const void *handle,
                                                  uint32_t index, uint32_t max_buf_slots)
{
    if (!access || !handle || index >= max_buf_slots || max_buf_slots > 32u) return -1;
    unsigned i = 0;
    while (i < access->count && access->buffers[i] != handle) i++;
    if (i == access->count) {
        if (i == NVMTL_HOST_COPY_TRACK_LIMIT) return -1;
        access->buffers[access->count++] = handle;
    }
    /* A later rebind cannot remove an earlier possible write. */
    access->slots[i] |= 1u << index;
    return 0;
}
static inline void nvmtl_host_copy_bindings_seal(const nvmtl_host_copy_bindings *src, unsigned encoders,
                                                 uint16_t compute_encoders, uint8_t untracked, unsigned direct_sass,
                                                 nvmtl_host_copy_bindings *out)
{
    if (!out || !encoders || encoders != compute_encoders || untracked || direct_sass) return;
    if (src && src->count) *out = *src;
}
int  nvmtl_vk_cmd_begin_render(nvk_cmdbuf *c, nvk_image *img, nvk_pipeline *p, const double clear[4]);
int  nvmtl_vk_cmd_begin_render_ex(nvk_cmdbuf *c, nvk_image *img, nvk_pipeline *p, const double clear[4], uint32_t load);
int  nvmtl_vk_cmd_begin_render_ms(nvk_cmdbuf *c, nvk_image *img, nvk_pipeline *p, const double clear[4], uint32_t load, nvk_image *resolve);
uint64_t nvmtl_vk_working_set(void);
uint64_t nvmtl_vk_host_ram_bytes(void);
uint64_t nvmtl_vk_uma_working_set_for(uint64_t host_ram, uint64_t card_bytes);
uint64_t nvmtl_vk_uma_alloc_cap_bytes(void);
void     nvmtl_vk_bpark_drain_all(void);
void     nvmtl_vk_pool_drain_empty(void);
extern void (*nvmtl_uma_reap_hook)(void);
uint64_t nvmtl_vk_vram_bytes(void);
int      nvmtl_vk_has_sysmem_spill(void);
void     nvmtl_vk_mem_split(uint64_t *vram, uint64_t *sys);
int  nvmtl_vk_image_create_ms(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, uint32_t samples, nvk_image *out);
int  nvmtl_vk_image_create_ms_full(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int made_for, uint32_t samples, uint32_t mtl_type, uint32_t layers, nvk_image *out);
/* What the app says it will do with a colour image (the `storage` and `made_for` arguments): shader writes; no view in another
   format than its own and that format's sRGB pair, which is what Metal allows without MTLTextureUsagePixelFormatView. */
#define NVMTL_IMAGE_STORAGE   1
#define NVMTL_IMAGE_OWN_VIEWS 2
static inline int nvmtl_image_made_for(uint64_t usage, int writes)   // 0x10 is MTLTextureUsagePixelFormatView, 0 is MTLTextureUsageUnknown
{ return (writes ? NVMTL_IMAGE_STORAGE : 0) | (usage && !(usage & 0x10) ? NVMTL_IMAGE_OWN_VIEWS : 0); }
int  nvmtl_vk_depth_create_ms(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, nvk_image *out);
int  nvmtl_vk_pipeline_create_vin_ms(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend, const void *vin, uint32_t samples, void *out);
void nvmtl_vk_cmd_set_viewport(nvk_cmdbuf *c, float x, float y, float w, float h, float zn, float zf);
void nvmtl_vk_cmd_draw(nvk_cmdbuf *c, uint32_t first, uint32_t count, uint32_t instances, uint32_t baseInstance);
int  nvmtl_vk_cmd_clear_image(nvk_cmdbuf *c, nvk_image *img, const double clear[4]);
void nvmtl_vk_cmd_set_scissor(nvk_cmdbuf *c, int32_t x, int32_t y, uint32_t w, uint32_t h);
void nvmtl_vk_cmd_set_cull(nvk_cmdbuf *c, int mode);
int  nvmtl_vk_cmd_set_topology(nvk_cmdbuf *c, unsigned mtlType);
void nvmtl_vk_cmd_draw_indexed(nvk_cmdbuf *c, nvk_buffer *idx, size_t offset, uint32_t count, int is32,
                               uint32_t instances, int32_t baseVertex, uint32_t baseInstance);
#define NVMTL_NQUERY 128
#define NVMTL_NQUERY_WORDS ((NVMTL_NQUERY + 63) / 64)
#define NVMTL_NQUERY_NOANS 32
int nvmtl_vk_cmd_sum_occlusion(nvk_cmdbuf *c, nvk_buffer *src, size_t first, uint32_t count, nvk_buffer *dst, size_t offset);
int nvmtl_vk_cmd_copy_rows(nvk_cmdbuf *c, nvk_buffer *src, size_t so, size_t sr,
                           nvk_buffer *dst, size_t off, size_t dr, size_t span, size_t rows);
int nvmtl_vk_cmd_y422_convert(nvk_cmdbuf *c, nvk_buffer *src, size_t src_off, size_t pitch, nvk_buffer *dst, uint32_t w, uint32_t h, uint32_t mtl_format);
int nvmtl_vk_cmd_alloc_occlusion(nvk_cmdbuf *c, uint32_t *query);
void nvmtl_vk_cmd_retire_occlusion(nvk_cmdbuf *c);
int  nvmtl_vk_ts_available(void);
void *nvmtl_vk_ts_pool_create(uint32_t count);
void nvmtl_vk_ts_pool_destroy(void *pool);
int  nvmtl_vk_cmd_ts_write(nvk_cmdbuf *c, void *pool, uint32_t idx, int barrier);
int  nvmtl_vk_cmd_ts_resolve(nvk_cmdbuf *c, void *pool, uint32_t first, uint32_t count, nvk_buffer *dst, size_t off);
int  nvmtl_vk_ts_read(void *pool, uint32_t first, uint32_t count, uint64_t *out);
int  nvmtl_vk_gpu_timestamp(uint64_t *cpu_ns, uint64_t *gpu);
int  nvmtl_vk_cmd_begin_occlusion(nvk_cmdbuf *c, uint32_t idx);
void nvmtl_vk_cmd_end_occlusion(nvk_cmdbuf *c, uint32_t idx);
int  nvmtl_vk_cmd_copy_occlusion(nvk_cmdbuf *c, uint32_t first, uint32_t count, nvk_buffer *dst, size_t off);
int  nvmtl_vk_have_polygon_mode(void);
int  nvmtl_vk_cmd_set_depth_clip(nvk_cmdbuf *c, int clip);
int  nvmtl_vk_cmd_set_polygon_mode(nvk_cmdbuf *c, int line);
int  nvmtl_vk_have_provoking_last(void);
uint32_t nvmtl_vk_storage_formatless_caps(int need_heap);
void nvmtl_vk_cmd_set_provoking_last(nvk_cmdbuf *c, int last);
void nvmtl_vk_cmd_set_blend_color(nvk_cmdbuf *c, const float rgba[4]);
void nvmtl_vk_cmd_set_stencil_ref(nvk_cmdbuf *c, uint32_t front, uint32_t back);
void nvmtl_vk_cmd_set_depth_bias(nvk_cmdbuf *c, float constant, float slope, float clamp);
void nvmtl_vk_cmd_set_line_width(nvk_cmdbuf *c, float w);
int  nvmtl_vk_fill_buffer(nvk_queue *q, nvk_buffer *b, size_t offset, size_t size, uint8_t value);
int  nvmtl_vk_bind_buffer(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_buffer *b, size_t offset);
void *nvmtl_vk_buffers_keep(const nvk_cmdbuf *c);            /* the buffer bindings of both sets, as they are now */
void nvmtl_vk_buffers_back(nvk_cmdbuf *c, void *kept);       /* binds them again, and frees */
int  nvmtl_vk_trace_buffers(nvk_cmdbuf *c, char *out, size_t cap);
int  nvmtl_vk_bind_buffer_offset(nvk_cmdbuf *c, uint32_t set, uint32_t index, size_t offset);
int  nvmtl_vk_bind_texture(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_image *img);
int  nvmtl_vk_sampler_create(int linear, int repeat, nvk_sampler *out);
int  nvmtl_vk_sampler_create_desc(const nvmtl_sampler_desc *desc, nvk_sampler *out);
void nvmtl_vk_sampler_destroy(nvk_sampler *s);
uint64_t nvmtl_ep_now(void);       // number of the command buffers that start now
uint64_t nvmtl_ep_drained(void);
void nvmtl_ep_step(void);   // the GPU is done with every command buffer up to this number
int  nvmtl_vk_bind_sampler(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_sampler *s);
int  nvmtl_vk_bind_parked_sampler(nvk_cmdbuf *c, uint32_t set, uint32_t index, nvk_sampler *s);
void nvmtl_vk_parked_samplers_keep(nvk_cmdbuf *c, uint32_t set, uint32_t keep);
int nvmtl_vk_cmd_carry(nvk_cmdbuf *d, const nvk_cmdbuf *s);
int  nvmtl_vk_bind_parked_texture(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *sample, void *faces, void *storage, void *levels, int texel, int twin, int srgb);   /* levels: nvmtl_level_token() */
void nvmtl_vk_parked_textures_keep(nvk_cmdbuf *c, uint32_t set, const uint64_t keep[2]);
/* Mesh and object stages run on the vertex set: take what the app bound there, clear it for a stage, put it back. */
void *nvmtl_vk_vertex_take(nvk_cmdbuf *c);
void nvmtl_vk_vertex_clear(nvk_cmdbuf *c);
void nvmtl_vk_vertex_put(nvk_cmdbuf *c, void *keep);
void nvmtl_vk_cmd_bind_set(nvk_cmdbuf *c, nvk_pipeline *p);
void nvmtl_vk_encoder_begin(nvk_cmdbuf *c);
/* 0, or 1 or 2: a buffer is bound where this pipeline cannot read it, and one made for offsets of any multiple of so many bytes is needed. */
uint32_t nvmtl_vk_any_offset_unit(const nvk_cmdbuf *c, const nvk_pipeline *p);
void nvmtl_vk_cmd_dispatch_threads(nvk_cmdbuf *c, nvk_pipeline *p, const uint32_t threads[3], const uint32_t tg[3]);
void nvmtl_vk_cmd_dispatch_indirect_tg(nvk_cmdbuf *c, nvk_pipeline *p, nvk_buffer *b, size_t off, const uint32_t tg[3]);
void nvmtl_vk_cmd_end_render(nvk_cmdbuf *c);
int  nvmtl_vk_can_drop_resolves(void);              /* a render pass may name its resolves although it may not be the encoder's last one */
void nvmtl_vk_cmd_leave_render(nvk_cmdbuf *c);      /* ends the render pass without its colour resolves: the encoder goes on */
void nvmtl_vk_cmd_surface_flush(nvk_cmdbuf *c);
int  nvmtl_vk_submit_wait_at(nvk_cmdbuf *c, const char *who);
typedef struct nvmtl_inflight nvmtl_inflight;
nvmtl_inflight *nvmtl_vk_inflight_new(void);
void nvmtl_vk_inflight_free(nvmtl_inflight *f);
int nvmtl_vk_image_reback(nvk_image *i, int to_sysmem, int a8);
void nvmtl_vk_res1_stats(uint64_t out[6]);
int nvmtl_vk_image_migrate(nvk_image *i, int to_sysmem, int a8, nvk_image *old_out);
void nvmtl_vk_image_free_backing(nvk_image *old);
int nvmtl_vk_vram_room(uint64_t want);
uint64_t nvmtl_vk_vram_free_now(void);
uint64_t nvmtl_vk_vram_headroom(void);
typedef struct { void *sample, *storage, *texel, *storage_texel; int write_usage, twin; } nvmtl_heap_views;
void nvmtl_vk_bindless_rewrite(uint32_t slot, nvmtl_heap_views views);
int nvmtl_vk_heap_extended(void);
int nvmtl_vk_heap_written(void);   // some shader can write through the heap
void nvmtl_vk_res2_stats(uint64_t out[5]);
int nvmtl_vk_buffer_migrate(nvk_buffer *b, int to_sysmem);
void nvmtl_vk_res3_stats(uint64_t out[6]);
int  nvmtl_vk_submit_begin_at(nvk_cmdbuf *c, nvmtl_inflight *f, const char *who);
int  nvmtl_vk_submit_begin_batch(nvk_cmdbuf **cs, nvmtl_inflight **fs, uint32_t count);
#define nvmtl_vk_submit_wait(c) nvmtl_vk_submit_wait_at((c), __func__)
#define nvmtl_vk_submit_begin(c, f) nvmtl_vk_submit_begin_at((c), (f), __func__)
int  nvmtl_vk_submit_finish(nvmtl_inflight *f);
int  nvmtl_vk_submit_poll_signaled(const nvmtl_inflight *f);
int  nvmtl_vk_submit_seen(const nvmtl_inflight *f);   // 1: a wait has already seen it signalled (no kernel call)
int  nvmtl_vk_submit_wait_any(const nvmtl_inflight *const *fs, uint32_t count, uint64_t timeout_ns);
void nvmtl_vk_gsub_nvk_stats(uint64_t *out, unsigned n);
int nvmtl_vk_pre_open(void);
int nvmtl_vk_pre_copy(nvk_buffer *src, size_t srcOff, nvk_buffer *dst, size_t dstOff, size_t size);
int nvmtl_vk_pre_fill(nvk_buffer *b, size_t offset, size_t size, uint32_t word);
void nvmtl_vk_pre_hold(void *retained);
extern void (*nvmtl_pre_release_hook)(void *);
extern void (*nvmtl_pre_submit_hook)(void);
int  nvmtl_vk_image_read(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes);
int  nvmtl_vk_surface_host_on(void);
int  nvmtl_vk_surface_host_import(void *base, size_t alloc, nvk_buffer *out);
void nvmtl_vk_surface_release_late(CFTypeRef surf);   /* instead of CFRelease, after its import was destroyed */
int  nvmtl_vk_image_xfer_host(nvk_queue *q, nvk_image *img, nvk_buffer *hb, size_t off, size_t row_bytes, int to_image);
int  nvmtl_vk_image_write(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes);
int  nvmtl_vk_image_write_host(nvk_queue *q, nvk_image *img, void *base, size_t row_bytes, size_t bytes);
int  nvmtl_vk_copy_buffer(nvk_queue *q, nvk_buffer *src, size_t srcOff, nvk_buffer *dst, size_t dstOff, size_t size);
int  nvmtl_vk_image_create_mips(uint32_t w, uint32_t h, int bgra, uint32_t mips, nvk_image *out);
int  nvmtl_vk_image_create_ex(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, nvk_image *out);
int  nvmtl_vk_image_create_ex2(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, nvk_image *out);
int  nvmtl_vk_format_is_storage(uint32_t vkfmt);
uint32_t nvmtl_vk_storage_format(uint32_t fmt);
int nvmtl_vk_view_storage(const nvk_image *img, uint32_t fmt);
int  nvmtl_vk_bind_storage_view(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *view, void *levels, int twin);
int  nvmtl_vk_twin_written(const nvk_cmdbuf *c, uint32_t set, const void *view, const uint64_t writes[2]);
uint32_t nvmtl_vk_bindless_put(nvmtl_heap_views views);
uint32_t nvmtl_vk_bindless_sampler_slot(void *vksampler);
void     nvmtl_vk_bindless_drop(uint32_t slot);
int  nvmtl_vk_pipeline_create_ex(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, int hasDepth, nvk_pipeline *out);
int  nvmtl_vk_image_view_create_ex(nvk_image *img, uint32_t vkfmt, int a8, uint32_t baseLevel, uint32_t levelCount, void **out_view);
int  nvmtl_vk_depth_create_ex(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, nvk_image *out);
typedef struct { uint32_t enabled, src_rgb, dst_rgb, op_rgb, src_alpha, dst_alpha, op_alpha, write_mask; } nvk_blend_state;
int nvmtl_vk_pipeline_create_blend(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const nvk_blend_state *blend, nvk_pipeline *out);
#define NVMTL_NVIN 31
_Static_assert(NVMTL_NVIN <= 32, "nvk_pipeline.vin_stride and every vin mask hold 32 buffer indices");
#define NVMTL_STRIDE_DYNAMIC 0xFFFFFFFFu
typedef struct { uint32_t nattr; struct { uint32_t location, buffer, mtlfmt, offset; } attr[NVMTL_NVIN];
                 struct { uint32_t stride, step, rate; } layout[NVMTL_NVIN]; } nvk_vertex_input;
#define NVMTL_TESS_DESC_DEFINED
typedef struct { uint32_t patch_type, n, partition, winding, stepfn, scale_en, cpidx; float maxf; int32_t inst_loc, base_loc; } nvk_tess_desc;
int nvmtl_vk_pipeline_create_tess(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const void *blend,
                                  const void *vin, uint32_t samples, const nvk_tess_desc *td, void *out);
const char *nvmtl_vk_tess_why(void);   // why this thread's last tessellation pipeline was refused, "" when it was not
int nvmtl_spirv_tess_info(const void *spv, size_t bytes, uint32_t *patchType, uint32_t *cps);
typedef struct { uint32_t ncol, cfmt[NVMTL_NCOL]; nvk_blend_state blend[NVMTL_NCOL]; uint32_t dfmt, discard, a2c, a2one, multi_viewport, any_unit;
    uint32_t samples_off; // samples that the pipeline never writes
                 uint32_t logic_op_enabled, logic_op; } nvk_rt;   /* any_unit: see nvmtl_vk_any_offset_unit */
#define NVMTL_MAX_VIEWPORTS 16u
typedef struct { float x, y, w, h, zn, zf; } nvk_viewport;
int  nvmtl_vk_multi_viewport(void);
uint32_t nvmtl_vk_max_viewports(void);
void nvmtl_vk_cmd_set_viewports_and_scissors(nvk_cmdbuf *c, const nvk_viewport *vps, uint32_t vp_count,
                                             const nvk_rect *scs, uint32_t sc_count);
typedef struct { nvk_image *col[NVMTL_NCOL]; void *colview[NVMTL_NCOL]; uint32_t colw[NVMTL_NCOL], colh[NVMTL_NCOL];
    nvk_image *res[NVMTL_NCOL]; void *resview[NVMTL_NCOL]; uint32_t resw[NVMTL_NCOL], resh[NVMTL_NCOL];
    double clear[NVMTL_NCOL][4]; nvk_image *ds; void *dsview; float clear_depth; uint32_t clear_stencil, load, w, h;
    uint32_t layers; nvk_image *dres; void *dresview; uint32_t dresmode, sresmode;
    nvmtl_sample_pattern sample_pattern; uint32_t depth_store_options, stencil_store_options;
    uint32_t ds_level, ds_layer;
    uint32_t stencil_depth_filter, dres_level, dres_layer;
    uint32_t colfmt[NVMTL_NCOL], resfmt[NVMTL_NCOL];
    uint32_t col_level[NVMTL_NCOL], col_layer[NVMTL_NCOL];
    uint32_t load_dontcare, store_discard, force_general;
    uint8_t track_dirty, keep_dirty, ds_read; /* keep_dirty: this begin continues a pass, its dirty rects stay; ds_read: multisampled depth/stencil that shaders may read without another call naming it */ } nvk_pass;
typedef struct { uint32_t ncol, cfmts[NVMTL_NCOL], has_depth, dfmt, samples; } nvk_rtsig;
int  nvmtl_vk_pipeline_create_rt(const void *vs, size_t vn, const void *fs, size_t fn, const nvk_rt *rt, const void *vin, uint32_t samples,
                                 const nvk_tess_desc *td, void *out);
int  nvmtl_vk_cmd_begin_pass(nvk_cmdbuf *c, const nvk_pass *ps, nvk_pipeline *p);
uint32_t nvmtl_vk_pass_samples(const nvk_pass *ps);
int  nvmtl_vk_pass_misfit(const nvk_pass *ps, const nvk_pipeline *p, uint8_t fix[NVMTL_NCOL + 1], uint32_t *samples);
int  nvmtl_vk_cmd_empty_pass(nvk_cmdbuf *c, const nvk_pass *ps);
int  nvmtl_vk_cmd_resolve_stencil(nvk_cmdbuf *c, const nvk_pass *ps);
int  nvmtl_vk_pass_kind(const nvk_pass *ps);
void nvmtl_vk_cmd_set_stencil(nvk_cmdbuf *c, int enable, const uint32_t *front6, const uint32_t *back6);
int  nvmtl_vk_cmd_retire_view(nvk_cmdbuf *c, void *view);
int  nvmtl_vk_cmd_attachment_view(nvk_cmdbuf *c, nvk_image *img, int depth, uint32_t level, uint32_t slice, void **out, uint32_t *w, uint32_t *h);
int  nvmtl_vk_depth_create_full(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, uint32_t mtl_type,
                                uint32_t layers, uint32_t mips, nvk_image *out);
int  nvmtl_vk_dual_src(void);
int  nvmtl_vk_texel_on(void);
int  nvmtl_vk_texel_view_create(nvk_buffer *b, size_t offset, size_t range, uint32_t vkfmt, int storage, void **alias, void **view, int *storage_ok);
void nvmtl_vk_texel_view_destroy(void *alias, void *view);
int  nvmtl_vk_bind_texel_view(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *view, int storage);
int  nvmtl_spirv_has_index1(const void *p, size_t n);
int  nvmtl_vk_cmd_attachment_view_n(nvk_cmdbuf *c, nvk_image *img, int depth, uint32_t level, uint32_t slice, uint32_t nlayers,
                                    uint32_t vkfmt, int a8, void **out, uint32_t *w, uint32_t *h);
int  nvmtl_vk_image_view_create_range_swz(nvk_image *img, uint32_t vkfmt, int a8, uint32_t aspect, uint32_t baseLevel, uint32_t levelCount, uint32_t baseLayer,
                                          uint32_t layerCount, uint32_t mtl_view_type, const uint8_t mtl_swz[4], void **out_view);
void nvmtl_vk_pipeline_sig(const nvk_pipeline *p, nvk_rtsig *out);
int  nvmtl_vk_pipeline_compatible(const nvk_rtsig *sig, const nvk_pipeline *p);
int nvmtl_vk_cmd_draw_patches(nvk_cmdbuf *c, const nvk_pipeline *p, uint64_t fac, uint32_t istride, float scale, uint64_t cpx, uint64_t pix,
                              uint32_t start, uint32_t count, uint32_t instances, uint32_t baseInstance, nvk_buffer *ind, size_t indoff);
int nvmtl_vk_pipeline_create_vin(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, const nvk_blend_state *blend,
                                 const nvk_vertex_input *vin, nvk_pipeline *out);
uint32_t nvmtl_vk_vertex_stride_limit(void);
int nvmtl_vk_cmd_vertex_inputs(nvk_cmdbuf *c, const nvk_pipeline *p, const uint32_t *vstride, uint32_t vset);
int  nvmtl_vk_pipeline_create_ex2(const void *vs, size_t vn, const void *fs, size_t fn, uint32_t vkfmt, uint32_t depthfmt, nvk_pipeline *out);
void nvmtl_vk_cmd_bind_pipeline(nvk_cmdbuf *c, nvk_pipeline *p);
int  nvmtl_vk_image_gen_mipmaps(nvk_queue *q, nvk_image *img);
int  nvmtl_vk_image_view_create(nvk_image *img, int bgra, uint32_t baseLevel, uint32_t levelCount, void **out_view);
void nvmtl_vk_image_view_destroy(void *view);
int  nvmtl_vk_bind_texture_view(nvk_cmdbuf *c, uint32_t set, uint32_t index, void *view, void *faces);
int  nvmtl_vk_image_write_region_level(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes,
                                       uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level);
int  nvmtl_vk_image_read_region_level(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes,
                                      uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level);
int  nvmtl_vk_image_write_region(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes,
                                 uint32_t x, uint32_t y, uint32_t w, uint32_t h);
int  nvmtl_vk_image_read_region(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes,
                                uint32_t x, uint32_t y, uint32_t w, uint32_t h);
int  nvmtl_vk_copy_image(nvk_queue *q, nvk_image *src, uint32_t sx, uint32_t sy,
                         nvk_image *dst, uint32_t dx, uint32_t dy, uint32_t w, uint32_t h);
int  nvmtl_vk_copy_buffer_to_image(nvk_queue *q, nvk_buffer *b, size_t off, uint32_t row_bytes,
                                   nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h);
int  nvmtl_vk_copy_image_to_buffer(nvk_queue *q, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                                   nvk_buffer *b, size_t off, uint32_t row_bytes);
void nvmtl_vk_cmd_draw_indirect(nvk_cmdbuf *c, nvk_buffer *b, size_t off);
void nvmtl_vk_cmd_draw_indexed_indirect(nvk_cmdbuf *c, nvk_buffer *idx, size_t idxOff, int is32, nvk_buffer *b, size_t off);
void nvmtl_vk_cmd_barrier(nvk_cmdbuf *c);
void nvmtl_vk_cmd_barrier_c2c_indirect(nvk_cmdbuf *c);
void nvmtl_vk_buffer_destroy(nvk_buffer *b);
void nvmtl_vk_image_destroy(nvk_image *i);
int  nvmtl_vk_rt_pool_take(uint32_t w, uint32_t h, uint32_t mips, uint32_t samples, uint32_t vkfmt, uint32_t usage_want, int storage, int is_depth, uint32_t aspect, nvk_image *out);
int  nvmtl_vk_rt_pool_put(nvk_image *i, int is_depth, uint32_t aspect);
void nvmtl_vk_rt_pool_drain(void);
void nvmtl_vk_rt_pool_live(int64_t bytes);
int  nvmtl_vk_rt_pool_renew(nvk_image *i, int is_depth, uint32_t aspect);
int  nvmtl_vk_image_range(nvk_image *i, nvk_buffer *b, size_t *off);
int  nvmtl_vk_zero_image(nvk_cmdbuf *c, nvk_image *i);
uint32_t nvmtl_vk_image_zero_layout(const nvk_image *i);
void nvmtl_vk_cmd_zero_levels(nvk_cmdbuf *c, nvk_image *img, uint32_t mask);
// Finish any in-flight asynchronous texture upload to this image (NVMTL_ASYNC_TEX_UPLOAD) before its memory
// is read back, migrated or freed. A no-op when none is pending, which is always the case with the flag off.
void nvmtl_vk_image_upload_barrier(nvk_image *img);
void nvmtl_vk_queue_destroy(nvk_queue *q);
size_t nvmtl_vk_allocated_bytes(void);
size_t nvmtl_vk_imported_bytes(void);
uint64_t nvmtl_vk_buffer_address(nvk_buffer *b);

int nvmtl_vk_image_create_typed(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, nvk_image *out);
typedef struct { void *mem; void *map; size_t size; uint32_t memtype; int host_visible; } nvk_heap;
int  nvmtl_vk_heap_create(size_t size, int host_visible, nvk_heap *out);
int  nvmtl_vk_format_block(uint32_t vkfmt, uint32_t *bw, uint32_t *bh, uint32_t *block_bytes);
static inline uint32_t nvmtl_vk_layers_for_type(uint32_t t, uint32_t n) { n = n ? n : 1; return (t == 1 || t == 3 || t == 8) ? n : t == 5 ? 6u : t == 6 ? 6u * n : 1u; }
int nvmtl_ms_depth_unresolved(nvk_cmdbuf *c, nvk_image *img);
int nvmtl_vk_storage_ready(nvk_cmdbuf *c, nvk_image *img);
int nvmtl_vk_cmd_prepare_sampled_image(nvk_cmdbuf *c, nvk_image *img, int storage);
int  nvmtl_vk_image_view_create_range(nvk_image *img, uint32_t vkfmt, int a8, uint32_t baseLevel, uint32_t levelCount, uint32_t baseLayer, uint32_t layerCount, uint32_t mtl_view_type, void **out_view);
int  nvmtl_vk_image_view_create_range_aspect(nvk_image *img, uint32_t vkfmt, int a8, uint32_t aspect, uint32_t baseLevel, uint32_t levelCount, uint32_t baseLayer, uint32_t layerCount, uint32_t mtl_view_type, void **out_view);
int  nvmtl_vk_image_write_region_level_layer(nvk_queue *q, nvk_image *img, const void *src, size_t row_bytes, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level, uint32_t layer);
int  nvmtl_vk_image_read_region_level_layer(nvk_queue *q, nvk_image *img, void *dst, size_t row_bytes, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level, uint32_t layer);
int  nvmtl_vk_cmd_copy_image_sub(nvk_cmdbuf *c, nvk_image *src, uint32_t sl, uint32_t ss, uint32_t sx, uint32_t sy, nvk_image *dst, uint32_t dl, uint32_t ds, uint32_t dx, uint32_t dy, uint32_t w, uint32_t h);
/* Level 0, layer 0, colour: copies with format conversion (an sRGB side is decoded on read and encoded on write). */
int  nvmtl_vk_cmd_blit_image_2d(nvk_cmdbuf *c, nvk_image *src, nvk_image *dst, uint32_t w, uint32_t h);
int  nvmtl_vk_cmd_blit_image_scaled(nvk_cmdbuf *c, nvk_image *src, uint32_t sw, uint32_t sh, nvk_image *dst, uint32_t dw, uint32_t dh);
int  nvmtl_vk_cmd_blit_image_scaled_rect(nvk_cmdbuf *c, nvk_image *src, uint32_t sx0, uint32_t sy0, uint32_t sx1, uint32_t sy1,
                                         nvk_image *dst, uint32_t dx0, uint32_t dy0, uint32_t dx1, uint32_t dy1);
/* 1 when the VkFormat is an 8-bit sRGB colour format. */
int  nvmtl_vk_srgb_format(uint32_t fmt);
int  nvmtl_vk_cmd_copy_image_sub3(nvk_cmdbuf *c, nvk_image *src, uint32_t sl, uint32_t ss, uint32_t sx, uint32_t sy, uint32_t sz, nvk_image *dst, uint32_t dl, uint32_t ds, uint32_t dx, uint32_t dy, uint32_t dz, uint32_t w, uint32_t h, uint32_t depth);
int  nvmtl_vk_image_view_create_aspect(nvk_image *img, uint32_t vkfmt, uint32_t aspect, uint32_t baseLevel, uint32_t levelCount, void **out_view);
void nvmtl_vk_heap_destroy(nvk_heap *h);
int  nvmtl_vk_buffer_create_placed(size_t size, nvk_heap *heap, size_t offset, nvk_buffer *out);
int  nvmtl_vk_image_create_buffer_alias(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, int storage, int render,
                                        const nvk_buffer *b, size_t offset, size_t row_pitch, nvk_image *out);
int  nvmtl_vk_image_placed_fits(const nvk_image *img, size_t len);
int  nvmtl_vk_image_create_typed_placed(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t bpp, int a8, uint32_t mips, int storage, uint32_t mtl_type, uint32_t layers, uint32_t samples, nvk_heap *heap, size_t offset, nvk_image *out);
int  nvmtl_vk_depth_create_ex_placed(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t aspect, uint32_t samples, uint32_t mtl_type, uint32_t layers, uint32_t mips, nvk_heap *heap, size_t offset, nvk_image *out);
int  nvmtl_vk_buffer_size_align(size_t size, size_t *out_size, size_t *out_align);
int  nvmtl_vk_image_size_align(uint32_t w, uint32_t h, uint32_t vkfmt, uint32_t mips, uint32_t mtl_type, uint32_t layers, uint32_t samples, int depth_attachment, int made_for, size_t *out_size, size_t *out_align);
int nvmtl_vk_copy_buffer_to_image_layer(nvk_queue *q, nvk_buffer *b, size_t off, uint32_t row_bytes,
                                  nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t layer);
int nvmtl_vk_copy_image_to_buffer_layer(nvk_queue *q, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                                  nvk_buffer *b, size_t off, uint32_t row_bytes, uint32_t layer);

int nvmtl_vk_cmd_fill_buffer(nvk_cmdbuf *c, nvk_buffer *b, size_t offset, size_t size, uint8_t value);
int nvmtl_vk_cmd_write_word(nvk_cmdbuf *c, nvk_buffer *b, size_t offset, uint32_t word);
int nvmtl_vk_cmd_fill_word(nvk_cmdbuf *c, nvk_buffer *b, size_t offset, size_t size, uint32_t word);   // offset and size in whole words

int nvmtl_vk_cmd_copy_buffer(nvk_cmdbuf *c, nvk_buffer *src, size_t srcOff, nvk_buffer *dst, size_t dstOff, size_t size);

int nvmtl_vk_cmd_copy_image(nvk_cmdbuf *c, nvk_image *src, uint32_t sx, uint32_t sy,
                        nvk_image *dst, uint32_t dx, uint32_t dy, uint32_t w, uint32_t h);

void nvmtl_vk_copy_aspect_override(uint32_t aspect, uint32_t bpp);
int nvmtl_vk_cmd_copy_buffer_to_image_level_layer(nvk_cmdbuf *c, nvk_buffer *b, size_t off, uint32_t row_bytes, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t level, uint32_t layer);
int nvmtl_vk_cmd_copy_image_to_buffer_level_layer(nvk_cmdbuf *c, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h, nvk_buffer *b, size_t off, uint32_t row_bytes, uint32_t level, uint32_t layer);
int nvmtl_vk_cmd_copy_buffer_to_image_layer(nvk_cmdbuf *c, nvk_buffer *b, size_t off, uint32_t row_bytes,
                                  nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t layer);

int nvmtl_vk_cmd_copy_image_to_buffer_layer(nvk_cmdbuf *c, nvk_image *img, uint32_t x, uint32_t y, uint32_t w, uint32_t h,
                                  nvk_buffer *b, size_t off, uint32_t row_bytes, uint32_t layer);

int nvmtl_vk_cmd_image_gen_mipmaps(nvk_cmdbuf *c, nvk_image *img);
int nvmtl_vk_fill_mipmaps(nvk_cmdbuf *c, const nvk_image *img);
int nvmtl_vk_cmd_image_gen_mipmaps_range(nvk_cmdbuf *c, nvk_image *img, uint32_t base, uint32_t count, uint32_t layer, uint32_t layers);

int nvmtl_vk_surface_share_on(void);
int nvmtl_vk_surface_vram(uint32_t surfaceID, uint32_t plane, size_t need, nvk_buffer *out);
int nvmtl_vk_surface_dirty(uint32_t surfaceID, uint32_t plane);
int nvmtl_vk_surface_dirty_try(uint32_t surfaceID, uint32_t plane);
uint32_t nvmtl_vk_surface_gpu_mark(uint32_t surfaceID, int pending);
uint32_t nvmtl_vk_surface_gpu_mark_rect(uint32_t surfaceID, int pending, uint64_t packedDirty);
uint32_t nvmtl_vk_surface_gpu_mark_rect_bands(uint32_t surfaceID, int pending, uint64_t packedDirty, uint64_t bandMask64);
int nvmtl_vk_foreign_surf_ready(void);
uint32_t nvmtl_vk_foreign_surf_caps(void);
int nvmtl_vk_foreign_surf_mark(const uint32_t *sids, uint32_t count, int pending);
int nvmtl_vk_foreign_surf_release(const uint32_t *sids, uint32_t count, uint32_t *outFailed, uint32_t *outFailedCount);
int nvmtl_vk_foreign_surf_release_ro(const uint32_t *sids, uint32_t count, uint32_t *outFailed, uint32_t *outFailedCount);
int nvmtl_vk_foreign_surf_wait(const uint32_t *sids, uint32_t count);
// The jobs of the GPU that a CPU lock of their surfaces has to wait for. The first `writes` surfaces are written. Returns the job
// to end later, 0 when the kernel does not keep it.
uint32_t nvmtl_vk_surface_job_start(const uint32_t *sids, uint32_t count, uint32_t writes);
// Ends a job (0 = none) and gives these surfaces (28 at most) a new seed: bit k for surface k, bit 31 while CPU locks wait at all.
uint32_t nvmtl_vk_surface_job_end(uint32_t job, const uint32_t *sids, uint32_t count, bool *failed);   // failed: may be NULL
int nvmtl_vk_foreign_surf_wait_and_mark(const uint32_t *sids, uint32_t count, uint32_t *outLeaked, uint32_t *outLeakedCount);
int nvmtl_vk_foreign_surf_wait_and_mark_ro(const uint32_t *sids, uint32_t count, int *outUsedRO, uint32_t *outLeaked, uint32_t *outLeakedCount);
int nvmtl_vk_scale_ctl(uint32_t srcSid, uint32_t dstSid, uint64_t *outVal);
int nvmtl_vk_accel_surface_wait(void);
int nvmtl_vk_has_float16(void);
int nvmtl_vk_has_simd_shuffle(void);
int nvmtl_vk_fbfetch_enabled(void);
int nvmtl_vk_format_sampled_supported(uint32_t vkfmt);
void nvmtl_vk_fb_cache_stats(uint64_t *hits, uint64_t *misses, uint32_t *live_fbs, uint32_t *live_av);
void nvmtl_vk_async_stage_pool_drain(void);
void nvmtl_vk_on_display_wake(void);
int  nvmtl_vk_gpu_timing_active(void);
