#!/usr/bin/env python3
"""Host-only sampler checks. Each mutation must compile and fail its own assertion."""
import os
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
vk = (here / 'nvmtl_vk.c').read_text()
obj = (here / 'NVMTLEmbedded.m').read_text()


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
live += section(obj, '#import <os/lock.h>', 'static uint64_t nvmtl_resid_assign(')
live += section(obj, 'static id nvmtl_resid_lookup(', 'uint64_t nvmtl_resid_for_texture(')
live += section(obj, 'uint64_t nvmtl_resid_for_sampler(', 'void nvmtl_resid_texture_gone(')

faults = [
    ('marks', 'src | (kind << 5)', 'src | (kind << 4)'),
    ('range', 'dst >= NVMTL_NSAMP - 1', 'dst >= NVMTL_NSAMP'),
    ('malformed', 'while (p < mark + bytes) if (*p++) return;', ''),
    ('resolve', 'nvmtl_sampler_variant(entry, code >> 5)', 'entry->handle'),
    ('rebind', 'bits && changed', 'bits && !changed'),
    ('survive', 'return resolved;', '((nvmtl_bindtable *)t)->s[which][i] = *resolved; return resolved;'),
    ('pipeline', '!memcmp(t->last_twin[which], p->twin[which], sizeof p->twin[which])', '1'),
    ('key', '64 * w + __builtin_ctzll(bits), key.twin', '64 * w + __builtin_ctzll(bits), (uint8_t[32]){0}'),
    ('distinct', 'memcpy(key.twin, p->twin[1], sizeof key.twin);', 'memset(key.twin, 0, sizeof key.twin);'),

    ('minimal', 'border && opaque', 'opaque'),
    ('integer', 'VK_BORDER_COLOR_INT_OPAQUE_WHITE', 'VK_BORDER_COLOR_INT_OPAQUE_BLACK'),
    ('gradient', 'variant.mipLodBias = 0', 'variant.mipLodBias = 1'),
    ('release', 'i < 3; ++i) nvmtl_sampler_release', 'i < 2; ++i) nvmtl_sampler_release'),
    ('outlives', '                    ++entry->refs;\n', ''),
    ('sweep', 'if (pass == 1) nvmtl_sampler_heap_sweep();', ''),
    ('heap', 'g_sampler_slots[entry->heap + k] = live;', 'g_sampler_slots[entry->heap + k] = live || k == 3;'),
    ('share', 'NVMTL_BINDLESS_SAMPLER_SLOTS / 4 * 3', 'NVMTL_BINDLESS_SAMPLER_SLOTS / 2'),
]

with tempfile.TemporaryDirectory(dir=here) as tmp:
    work = Path(tmp)
    env = dict(os.environ, TMPDIR=tmp)
    env.pop('NVMTL_NO_DIRTYONLY', None)
    exe = work / 'twins'
    flags = ['clang', '-fobjc-arc', '-fblocks', '-Wall', '-Werror', '-Wno-unused-variable',
             '-Wno-unused-function', '-I', work, '-I', here]
    # NVMTLDevice.m normally provides these declarations before importing the fragment.
    context = work / 'context.h'
    context.write_text("""#import <Foundation/Foundation.h>
#include <stdatomic.h>
void nvlog(const char *, ...);
@interface MTLIOAccelDevice : NSObject
@end
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#import "NVMTLObjects.h"
#pragma clang diagnostic pop
MTLBindingAccess nvmtl_access_for(id);
nvmtl_heap_views nvmtl_texture_heap_views(NVMTLTexture *);
void nvmtl_retain_resource(NVMTLCommandBuffer *, id);
void nvmtl_retain_write(NVMTLCommandBuffer *, id);
void nvmtl_surface_in_for_cb(NVMTLCommandBuffer *, NVMTLTexture *);
void nvmtl_surf_dirty_full(NVMTLCommandBuffer *, NVMTLTexture *);
void nvmtl_mips_written(NVMTLCommandBuffer *, NVMTLTexture *);
void *nvmtl_storage_view_for(NVMTLCommandBuffer *, NVMTLTexture *, BOOL, BOOL *, BOOL *);
""")
    subprocess.run([*flags, '-fsyntax-only', '-include', context, here / 'NVMTLEmbedded.m'],
                   env=env, check=True, timeout=20)
    for label, old, new in [('baseline', None, None), *faults]:
        if old and live.count(old) != 1:
            raise RuntimeError(f'{label} mutation site changed')
        (work / 'live.h').write_text(live.replace(old, new) if old else live)
        src = Path(__file__).with_suffix('.m').resolve()
        if not old:
            subprocess.run([*flags, '-fsyntax-only', src], env=env, check=True, timeout=20)
        subprocess.run([*flags, src, '-framework', 'Foundation', '-o', exe], env=env, check=True, timeout=20)
        run = subprocess.run([exe], env=env, text=True, capture_output=True, timeout=10)
        if run.returncode != int(bool(old)) or run.stdout.strip() != label:
            raise RuntimeError(f'{label}: {run.returncode} {run.stdout} {run.stderr}')
        print(f'detected {label}' if old else 'baseline PASS')
print('PASS')
