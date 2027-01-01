#!/usr/bin/env python3
"""A freed sampler heap slot must not be handed out while an earlier command buffer still runs."""
import os
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
vk = (here / 'nvmtl_vk.c').read_text()


def section(text, start, stop):
    i = text.index(start)
    return text[i:text.index(stop, i + len(start))] + '\n'


live = section((here / 'nvmtl_gfx_opt.h').read_text(), 'static inline uint64_t nvmtl_splitmix64(', 'static inline uint64_t nvmtl_surf_cache_key_hash(')
live += ''.join(section(vk, a, b) for a, b in [
    ('#define VKCK(', '\n'),
    ('#define NVMTL_NBUF ', '#define NVMTL_STEX_DESCS'),
    ('#define NVMTL_BINDLESS_SAMPLER_SLOTS ', '\n'),
    ('#define NVMTL_TABLES_PER_PAGE ', '#define NVMTL_KEEP '),
    ('#define NVMTL_READ_SAMP ', '\n'),
    ('static void nvmtl_twin_mark(', 'static uint32_t nvmtl_spirv_stex_hi('),
    ('static VkDescriptorType binding_type(', 'static int g_descriptor_state;'),
    ('enum { NVMTL_SLOT_NONE', 'static VkDescriptorSetLayout g_setLayout'),
    ('#define NVMTL_SAMPLER_INTERN_CAP ', 'int nvmtl_table_ubo(void)'),
    ('static uint8_t g_sampler_slots[', 'static uint32_t nvmtl_heap_take_locked'),
    ('static inline void nvmtl_note_offset(', '/* The table outlives'),
    ('static void nvmtl_sampler_table_write(', 'static void nvmtl_spirv_retarget_set'),
    ('#define NVMTL_E78_HAS(', 'static int nvmtl_fbfetch_on(void);'),
    ('void *(*nvmtl_cube_faces_hook)', 'static VkDescriptorSet nvmtl_dpool_take('),
    ('static VkDescriptorSet nvmtl_snapshot_set_md(', 'void nvmtl_vk_get_host_copy_bindings('),
    ('int nvmtl_vk_bind_sampler(', 'struct nvmtl_vertex_keep {'),
    ('static VkResult nvmtl_sampler_acquire_state(', 'static void nvmtl_device_pcache_init(void)'),
])

with tempfile.TemporaryDirectory(dir=here) as tmp:
    work = Path(tmp)
    env = dict(os.environ, TMPDIR=tmp)
    (work / 'live.h').write_text(live)
    exe = work / 'slots'
    flags = ['clang', '-fobjc-arc', '-fblocks', '-Wall', '-Werror', '-Wno-unused-variable',
             '-Wno-unused-function', '-I', work, '-I', here]
    subprocess.run([*flags, here / 'tests_sampler_slots.m', '-framework', 'Foundation', '-o', exe],
                   env=env, check=True, timeout=20)
    run = subprocess.run([exe], env=env, text=True, capture_output=True, timeout=10)
    print(run.stdout, end='')
    if run.stderr:
        print(run.stderr, end='')
    raise SystemExit(run.returncode)
