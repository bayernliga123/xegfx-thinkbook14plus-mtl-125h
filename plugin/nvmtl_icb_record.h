/*
 * NullMoth NVIDIA driver for macOS
 * Copyright (c) 2026 NullMoth Systems.
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 */
/* One command of an indirect command buffer in memory that shaders write. The translator lowers render_command and
   compute_command to stores at these offsets (translator/src/native/icb_encode.rs): change both together. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>

enum { NVI_SLOTS = 31 };
enum { NVI_ARMED = 1, NVI_COMPUTE = 2, NVI_INDEXED = 4, NVI_INDEX32 = 8, NVI_THREADS = 16 };   /* THREADS: the grid counts threads */
enum { NVI_PRIMITIVES, NVI_PATCHES, NVI_MESH_GROUPS, NVI_MESH_THREADS };                        /* what a render command draws */
enum { NVI_CULL = 1, NVI_WINDING = 2, NVI_FILL = 4, NVI_CLIP = 8, NVI_BIAS = 16, NVI_REGION = 32, NVI_IMAGEBLOCK = 64 };
typedef struct {
    uint32_t flags, type, count, instances, start, base_instance;
    int32_t base_vertex;
    uint32_t kind;
    uint64_t pipeline;            /* gpuResourceID; 0: the encoder's */
    uint64_t index;               /* index buffer, or the control point indices of patches */
    uint32_t grid[3], state;      /* state: which of the NVI_CULL... fields count */
    uint32_t threadgroup[3], patch_points;
    uint64_t buffers[NVI_SLOTS], fragment_buffers[NVI_SLOTS], object_buffers[NVI_SLOTS], mesh_buffers[NVI_SLOTS];   /* vertex and kernel share the first */
    uint32_t strides[NVI_SLOTS];  /* of buffers[]; ~0: none given */
    uint32_t threadgroup_memory[NVI_SLOTS];
    uint32_t set_buffers, set_fragment_buffers, set_object_buffers, set_mesh_buffers, set_threadgroup_memory;   /* which slots count */
    uint32_t barrier;
    uint32_t object_threadgroup[3];
    uint32_t factor_stride;
    uint64_t patch_index, factors, depth_stencil;
    uint32_t cull, winding, fill, clip;
    float bias[3];
    uint32_t region[6], imageblock[2];
    uint32_t unused[7];
} nvmtl_icb_record;
#define NVI_AT(field, at) _Static_assert(offsetof(nvmtl_icb_record, field) == at, #field)
NVI_AT(flags, 0); NVI_AT(type, 4); NVI_AT(count, 8); NVI_AT(instances, 12); NVI_AT(start, 16); NVI_AT(base_instance, 20);
NVI_AT(base_vertex, 24); NVI_AT(kind, 28); NVI_AT(pipeline, 32); NVI_AT(index, 40); NVI_AT(grid, 48); NVI_AT(state, 60);
NVI_AT(threadgroup, 64); NVI_AT(patch_points, 76); NVI_AT(buffers, 80); NVI_AT(fragment_buffers, 328); NVI_AT(object_buffers, 576);
NVI_AT(mesh_buffers, 824); NVI_AT(strides, 1072); NVI_AT(threadgroup_memory, 1196); NVI_AT(set_buffers, 1320);
NVI_AT(set_fragment_buffers, 1324); NVI_AT(set_object_buffers, 1328); NVI_AT(set_mesh_buffers, 1332);
NVI_AT(set_threadgroup_memory, 1336); NVI_AT(barrier, 1340); NVI_AT(object_threadgroup, 1344); NVI_AT(factor_stride, 1356);
NVI_AT(patch_index, 1360); NVI_AT(factors, 1368); NVI_AT(depth_stencil, 1376); NVI_AT(cull, 1384); NVI_AT(winding, 1388);
NVI_AT(fill, 1392); NVI_AT(clip, 1396); NVI_AT(bias, 1400); NVI_AT(region, 1412); NVI_AT(imageblock, 1436);
_Static_assert(sizeof(nvmtl_icb_record) == 1472, "RECORD_BYTES");
