"""Exercise the live descriptor selection with a host stand-in for image view creation."""
import os, subprocess, tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
m = (here / 'NVMTLObjects.m').read_text()
vk = (here / 'nvmtl_vk.c').read_text()
storage = vk[vk.index('uint32_t nvmtl_vk_storage_format('):vk.index('static int nvmtl_vk_image_storage(')]
def body(start):
    i = m.index(start)
    return m[i:m.index('\n}', i) + 2]

src = '''
#import <Foundation/Foundation.h>
#import <stdatomic.h>
@interface MTLIOAccelDevice : NSObject @end
#define nvlog(...) ((void)0)
#import "NVMTLObjects.h"
enum { VK_FORMAT_R8G8B8A8_UNORM = 37, VK_FORMAT_R8G8B8A8_SRGB = 43,
       VK_FORMAT_B8G8R8A8_UNORM = 44, VK_FORMAT_B8G8R8A8_SRGB = 50, VK_FORMAT_A8_UNORM_KHR = 1000470001, VK_FORMAT_D16_UNORM_S8_UINT = 128,
       VK_FORMAT_D24_UNORM_S8_UINT, VK_FORMAT_D32_SFLOAT_S8_UINT, VK_IMAGE_ASPECT_STENCIL_BIT = 4 };
#define nvmtl_depthfmt_public(...) abort()
#define nvmtl_vk_image_view_create_range_aspect(...) (abort(), 1)
#define MTLCommandBufferErrorDomain @"host"
#define nvmtl_retain_resource(...) ((void)0)
#define nvmtl_retain_write(...) ((void)0)
#define nvmtl_surf_dirty_full(...) ((void)0)
#define nvmtl_vk_cmd_prepare_sampled_image(...) 0
#define nvmtl_vk_image_destroy(...) abort()
#define nvmtl_vk_cmd_copy_image_sub(...) (abort(),1)
#define nvmtl_function_write_tex_mask(...) -1
#define nvmtl_vk_twin_written(...) 1
#define nvmtl_vk_srgb_format(f) ((f)==43 || (f)==50)
static int created, blits, errors;
@implementation NVMTLCommandBuffer
- (void)nvmtlRecordEncodingError:(NSError *)error { assert(error); errors++; }
@end
int nvmtl_vk_image_create_typed(uint32_t w, uint32_t h, uint32_t fmt, uint32_t bpp, int a8,
    uint32_t mips, int storage, uint32_t type, uint32_t layers, nvk_image *out) {
    assert(fmt==97 && bpp==8 && storage);
    created++;
    out->img = out->view = &created; out->fmt = fmt; out->storage = 1;
    return 0;
}
int nvmtl_vk_cmd_blit_image_2d(nvk_cmdbuf *c, nvk_image *src, nvk_image *dst, uint32_t w, uint32_t h) {
    assert((blits % 2 ? src : dst)->fmt == 97);
    blits++;
    return 0;
}
''' + storage + body('static void *nvmtl_storage_view_for(') + body('static void nvmtl_storage_twins_out(') + '''
static int handles[2], made, dropped, expected = 1000470001;
int nvmtl_vk_view_storage(const nvk_image *im, uint32_t fmt) { return im->storage && fmt == expected; }
static int nvmtl_pixfmt_public(int f, uint32_t *fmt, uint32_t *bpp, int *a8) {
    *a8 = f == MTLPixelFormatA8Unorm; *fmt = *a8 ? 9 : f == MTLPixelFormatRGBA8Unorm_sRGB ? 43 : 50; *bpp = *a8 ? 1 : 4; return 0;
}
int nvmtl_vk_image_view_create_range(nvk_image *im, uint32_t f, int swz, uint32_t l, uint32_t n,
                                     uint32_t s, uint32_t count, uint32_t type, void **out) {
    assert(f == expected && !swz && n == 1);
    if (type == 2) assert(l == 0 && s == 0 && count == 1);
    else assert(l == 2 + made && s == 3 && count == 2 && type == 3);
    *out = &handles[made++]; return 0;
}
void nvmtl_vk_image_view_destroy(void *v) { assert(v == &handles[dropped]); dropped++; }
@implementation NVMTLTexture
- (nvk_image *)nvi { return &_i; }
- (NSUInteger)mipmapLevelCount { return _parent ? 2 : 1; }
- (MTLTextureType)textureType { return _parent ? MTLTextureType2DArray : MTLTextureType2D; }
''' + '\n'.join(body(s) for s in ['- (void *)nvview {', '- (void *)nvLevelView:', '- (void)nvmtlDropLevelViews {',
                                '- (void *)nvsampleview {']) + '\n@end\n' + body('static nvmtl_heap_views nvmtl_texture_heap_views(') + '''
int main(void) {
    NVMTLTexture *t = [NVMTLTexture new];
    t->_fmt = MTLPixelFormatA8Unorm; t->_stex = YES; t->_i.view = &made;
    t->_parent = [NVMTLTexture new]; t->_baseLevel = 2; t->_baseSlice = 3; t->_viewSlices = 2;
    nvmtl_heap_views v = nvmtl_texture_heap_views(t);
    assert(v.sample == &made && v.storage == handles && v.storage == [t nvview]);
    assert([t nvLevelView:1] == &handles[1] && ![t nvLevelView:2] && made == 2);
    [t nvmtlDropLevelViews]; assert(dropped == 2);
    t->_usage = MTLTextureUsageShaderRead; assert(!nvmtl_texture_heap_views(t).storage);
    t->_usage = MTLTextureUsageShaderWrite; t->_fmt = MTLPixelFormatR8Unorm;
    assert(nvmtl_texture_heap_views(t).storage == &made);
    BOOL twin, curve;
    assert(nvmtl_storage_view_for(nil,t,YES,&twin,&curve) == &made && !curve && !twin);
    t->_stex = NO; t->_i.storage = 1; t->_mips = 2;
    for (int bgra = 0; bgra <= 1; bgra++) {
        made = dropped = 0; expected = bgra ? 44 : 37;
        t->_fmt = bgra ? MTLPixelFormatBGRA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm_sRGB;
        t->_usage = MTLTextureUsageShaderRead; assert(!nvmtl_storage_view_for(nil,t,YES,&twin,&curve));
        t->_usage = 0;
        assert(nvmtl_storage_view_for(nil,t,YES,&twin,&curve) == handles && curve && !twin);
        assert(!nvmtl_storage_view_for(nil,t,YES,&twin,NULL) && !twin);
        assert([t nvsampleview] == &made);
        assert(nvmtl_level_token(t) && [t nvLevelView:1] == handles+1 && made == 2);
        [t nvmtlDropLevelViews]; assert(dropped == 2);
    }
    for (int bgra = 0; bgra <= 1; bgra++) {
        NVMTLCommandBuffer *cb = [NVMTLCommandBuffer new];
        t = [NVMTLTexture new];
        t->_fmt = bgra ? MTLPixelFormatBGRA8Unorm_sRGB : MTLPixelFormatRGBA8Unorm_sRGB;
        t->_i = (nvk_image){.img=&made, .fmt=bgra ? 50 : 43, .w=4, .h=4, .mtl_type=2, .storage=1};
        expected = bgra ? 44 : 37;
        made = dropped = 0;
        created = blits = errors = 0;
        assert(nvmtl_storage_view_for(cb,t,NO,&twin,&curve)==handles && curve && !twin);
        assert(nvmtl_storage_view_for(cb,t,YES,&twin,&curve)==handles && curve && !twin && made==1);
        [t nvmtlDropLevelViews];
        expected = 0;  // simulate refusal of the UNORM view on a storage-capable image
        assert(!nvmtl_storage_view_for(cb,t,YES,&twin,&curve) && !curve && !twin && errors==1);
        assert(!nvmtl_storage_view_for(cb,t,YES,&twin,NULL));
        nvmtl_storage_twins_out(cb,nil);
        assert(!created && !blits && !cb->_stTwins.count);
        t->_i.storage = 0;
        assert(!nvmtl_storage_view_for(cb,t,NO,&twin,&curve) && !created);
        for (int i=0; i<2; i++)
            assert(nvmtl_storage_view_for(cb,t,YES,&twin,&curve)==&created && twin && !curve);
        assert(created==1 && blits==1);
        nvmtl_storage_twins_out(cb,nil);
        assert(blits==2);
    }
}
'''
with tempfile.TemporaryDirectory(dir=here) as tmp:
    exe = Path(tmp) / 'test'
    subprocess.run(['clang', '-x', 'objective-c', '-fobjc-arc', '-Wno-protocol', '-Wno-incomplete-implementation',
                    '-Wno-objc-protocol-property-synthesis', '-Wno-deprecated-declarations', '-I', here, '-', '-framework', 'Foundation',
                    '-o', exe], input=src, text=True, check=True, env=dict(os.environ, TMPDIR=tmp))
    subprocess.run([exe], check=True, timeout=10)
