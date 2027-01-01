"""Run the driver's image decisions with optimal UNORM storage and no sRGB storage."""
from pathlib import Path
import os, re, subprocess, tempfile

here = Path(__file__).resolve().parent
vk = (here / 'nvmtl_vk.c').read_text()
def section(a, b):
    start = vk.index(a)
    return vk[start:vk.index(b, start)] + '\n'

live = section('uint32_t nvmtl_vk_storage_format(', '/*\n * The formats')
live += section('static const VkFormat nvmtl_vk_view1', '/* Every format named')
live += section('typedef struct { VkImageFormatListCreateInfo info;', 'static int nvmtl_vk_view_guard(')
formats = sorted(set(re.findall(r'\bVK_FORMAT_\w+', live)))
src = '''
#include <assert.h>
#include <CoreFoundation/CoreFoundation.h>
#include "nvmtl_vk.h"
typedef unsigned VkFormat;
enum { ''' + ','.join(formats) + ''' };
enum { VK_IMAGE_USAGE_STORAGE_BIT=8, VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT=16,
 VK_IMAGE_USAGE_INPUT_ATTACHMENT_BIT=32, VK_IMAGE_USAGE_SAMPLED_BIT=4,
 VK_IMAGE_USAGE_ATTACHMENT_FEEDBACK_LOOP_BIT_EXT=64, VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT=8,
 VK_IMAGE_CREATE_EXTENDED_USAGE_BIT=256, VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT=16,
 VK_IMAGE_CREATE_2D_ARRAY_COMPATIBLE_BIT=32, VK_STRUCTURE_TYPE_IMAGE_FORMAT_LIST_CREATE_INFO=1,
 VK_IMAGE_TYPE_2D=1, VK_IMAGE_TYPE_3D=2, VK_SAMPLE_COUNT_1_BIT=1 };
typedef struct { int type; const void *next; unsigned n; const VkFormat *list; } VkImageFormatListCreateInfo;
typedef struct { void *pNext; unsigned usage, format, flags, tiling, imageType, samples, arrayLayers;
 struct { unsigned width, height; } extent; } VkImageCreateInfo;
int g_maint5, g_feedback_loop;
#define nvmtl_fbfetch_on() 0
#define nvmtl_vk_format_color_supported(...) 1
#define nvmtl_vk_cube_compat(...) 0
#define nvmtl_vk_3d_slice_ok(...) 0
int nvmtl_vk_format_is_storage(unsigned f) { return f == VK_FORMAT_R8G8B8A8_UNORM || f == VK_FORMAT_B8G8R8A8_UNORM; }
int nvmtl_vk_format_sampled_supported(unsigned f) { return 1; }
''' + live + '''
int main(void) {
    unsigned pairs[][2] = {{VK_FORMAT_R8G8B8A8_SRGB,VK_FORMAT_R8G8B8A8_UNORM},
                           {VK_FORMAT_B8G8R8A8_SRGB,VK_FORMAT_B8G8R8A8_UNORM}};
    for (int p=0; p<2; p++) for (int broad=0; broad<2; broad++) for (int layers=1; layers<=3; layers+=2) {
        unsigned f=pairs[p][0], l=pairs[p][1];
        int made=nvmtl_image_made_for(broad ? 19 : 3, 1);
        assert(nvmtl_vk_storage_format(f)==l && nvmtl_vk_storage_format(l)==l);
        assert(!nvmtl_vk_image_storage(made,f,4) && !nvmtl_vk_image_storage(2,f,1));
        nvk_image im={.own_views=!!(made & NVMTL_IMAGE_OWN_VIEWS)};
        VkImageCreateInfo ci={.format=f,.usage=16|4,.samples=1,.imageType=1,.arrayLayers=layers};
        if (nvmtl_vk_image_storage(made,f,1)) ci.usage |= 8;
        nvmtl_own_views own;
        nvmtl_vk_image_mutable(&ci,&im,&own);
        assert((im.usage & 8) && (im.vkflags & 264)==264 && ci.pNext==&own.info);
        int found=0;
        for (int i=0;i<own.info.n;i++) found |= (own.info.list[i]==f) | ((own.info.list[i]==l)<<1);
        assert(found==3 && (!broad || own.info.n>4));
    }
    assert(!nvmtl_vk_image_storage(1,VK_FORMAT_R8_SRGB,1));
}
'''
with tempfile.TemporaryDirectory(dir=here) as tmp:
    exe = Path(tmp) / 'image'
    subprocess.run(['clang','-x','c','-I',here,'-','-o',exe], input=src, text=True,
                   env=dict(os.environ,TMPDIR=tmp),check=True)
    subprocess.run([exe], check=True)
