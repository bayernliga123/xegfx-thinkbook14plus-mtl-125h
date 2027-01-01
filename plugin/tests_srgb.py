"""Host checks of the storage slot mask, pipeline key and live SPIR-V editor."""
import math, os, shutil, struct, subprocess, tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
vk = (here / 'nvmtl_vk.c').read_text()
obj = (here / 'NVMTLObjects.m').read_text()

def section(s, a, b):
    i = s.index(a)
    return s[i:s.index(b, i+len(a))] + '\n'

src = '''
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#include <stdatomic.h>
@interface MTLIOAccelDevice : NSObject @end
#define nvlog(...) ((void)0)
#import "NVMTLObjects.h"
''' + section(vk, 'static void nvmtl_twin_mark(', 'static uint32_t nvmtl_spirv_stex_hi(') + section(
    vk, 'typedef struct { uint32_t *w; size_t n, cap;', 'typedef struct { uint32_t op, a, b; } nvt_def;') + section(
    vk, 'struct nvmtl_parked_textures {', 'int nvmtl_vk_bind_parked_texture(').replace('NVMTL_NTEX', '128') + section(
    vk, 'static void nvmtl_srgb_slots(', 'static void nvmtl_unpark_texture(') + section(
    obj, '@interface NVMTLComputeCommandEncoder ()', 'enum { NVMTL_E78_RING') + '''
@implementation NVMTLFunction @end
@implementation NVMTLComputePipelineState @end
@implementation NVMTLCommandBuffer @end
#define NVMTL_SET_VERTEX 0
#define nvmtl_fscache_active() 0
#define MTLCommandBufferErrorDomain @"host"
#define nvmtl_retain_resource(...) ((void)0)
#define nvmtl_enc78_on(...) 1
#define nvmtl_enc78_count(...) ((void)0)
#define nvmtl_bind_embedded(...) YES
#define nvmtl_compute_sampler_spirv(f,...) ((f)->_spirv)
#define nvmtl_vk_compute_pipeline_create_cap(...) 0
#define nvmtl_function_reflection(f) ((f)->_refl)
#define _nvcIn NO
''' + section(obj, 'static int nvmtl_function_write_tex_mask(', '// `fn`: the kernel') + section(
    obj, 'extern BOOL nvmtl_embeds_nothing(NVMTLFunction *);', '- (unsigned long long)globalTraceObjectID') + '''
- (BOOL)nvmtlPickStrides { abort(); }
''' + section(obj, '- (NVMTLComputePipelineState *)nvmtlSamplerPipeline {',
              '- (void)setTexture:(id<MTLTexture>)t atTextureIndex:').replace(
              'static int nvmtl_zprobe_on(void);','static int nvmtl_zprobe_on(void) {return 0;}') + '''
@end
int main(int argc, char **argv) { @autoreleasepool {
    nvk_cmdbuf cb = {0};
    uint64_t direct[] = { 5, 1ull<<63 }, slots[2];
    nvmtl_srgb_slots(&cb, direct, slots);
    NSData *a = nvmtl_srgb_key(slots);
    assert([a isEqual:nvmtl_srgb_key(direct)]);
    struct nvmtl_parked_textures parked = {.mask={6,0}};
    cb.parked_tex[0] = &parked;
    cb.srgb_embedded[0] = 2;
    nvmtl_srgb_slots(&cb, direct, slots);
    assert(slots[0]==3 && slots[1]==direct[1] && ![a isEqual:nvmtl_srgb_key(slots)]);
    slots[1] = 0;
    assert(![nvmtl_srgb_key(slots) isEqual:nvmtl_srgb_key((uint64_t[]){3,1ull<<63})]);
    nvk_level_run levels[NVK_LEVEL_RUNS] = {{127, 16, 1}};
    assert(nvmtl_srgb_element(direct, levels, 31) && !nvmtl_srgb_element(direct, levels, 32));
    NSData *input = [NSData dataWithContentsOfFile:@(argv[1])];
    uint64_t bits[2] = {2,0};
    NVMTLComputeCommandEncoder *enc = [NVMTLComputeCommandEncoder new];
    enc->_cb = [NVMTLCommandBuffer new];
    NVMTLComputePipelineState *ps = [NVMTLComputePipelineState new];
    ps->_function = [NVMTLFunction new]; ps->_function->_spirv = input;
    ps->_function->_refl = @{@"bindings":@[@{@"kind":@(argv[3]), @"access":@(argv[4]), @"metal_index":@1},
                                           @{@"kind":@"Texture", @"access":@"ReadOnly", @"metal_index":@2}]};
    enc->_srgbBound[0] = 6;
    [enc setComputePipelineState:ps];
    NVMTLComputePipelineState *curve = [enc nvmtlSamplerPipeline];
    assert(curve && curve != ps && curve == ps->_samplerVariants[nvmtl_srgb_key(bits)]);
    NVMTLComputePipelineState *other = [NVMTLComputePipelineState new];
    [enc setComputePipelineState:other]; assert([enc nvmtlSamplerPipeline] == other);
    enc->_srgbBound[0] = 4;
    [enc setComputePipelineState:ps]; assert([enc nvmtlSamplerPipeline] == ps);
    enc->_cb->_c.srgb_embedded[0] = 2;
    assert([enc nvmtlSamplerPipeline] == curve);
    enc->_cb->_c.srgb_embedded[0] = 0;
    assert([enc nvmtlSamplerPipeline] == ps);
    NSData *result = curve->_variantSpirv;
    assert([result isEqual:curve->_variantMake()]);
    assert(result && [result writeToFile:@(argv[2]) atomically:NO]);
    NSData *odd = [input subdataWithRange:NSMakeRange(0,24)];   // not understood: the kernel runs as it is
    assert(nvmtl_srgb_module(odd,a) == odd);
} }
'''

# Hand-written compute shader with an unselected slot and a matching binding in another set.
def op(code, *args):
    return [((len(args)+1)<<16)|code, *args]

def module(array, mode):
    long = array == 'long'   # the index is a ulong, the module has no other use for it
    short = array == 'short'   # an array of one: the chosen slot behind it belongs to somebody else
    if long or short: array = 'dynamic'
    w = [0x07230203,0x10300,0,34,0] + op(17,1) + (op(17,11) if long else [])
    if array:
        w += op(11,28,*struct.unpack('<4I',b'GLSL.std.450\0\0\0\0'))
    w += op(14,0,1) + op(15,5,20,0x6e69616d,0) + op(16,20,17,1,1,1)
    if array == 'levels':
        w += op(330,*struct.unpack('<5I',b'nvmtl.levels 1 16 1\0'))
    for var,ds,b in [(10,0,480 if array else 481),(11,0,482),(12,1,481)]:
        w += op(71,var,33,b) + op(71,var,34,ds)
    w += (op(21,32,64,0) if long else []) + op(19,1) + op(33,2,1) + op(22,3,32) + op(23,4,3,4) + op(21,5,32,0) + op(23,6,5,2)
    w += op(25,7,3,1,0,0,0,2,4) + op(32,8,0,7) + op(43,5,9,0)
    w += op(44,6,13,9,9) + op(43,3,14,0x3f000000) + op(44,4,15,14,14,14,14)
    if array:
        w += op(43,5,16,1 if short else 32) + op(28,17,7,16) + op(32,18,0,17) + op(43,5,19,17 if array == 'levels' else 1)
    w += op(59,18 if array else 8,10,0) + op(59,8,11,0) + op(59,8,12,0)
    w += op(54,1,20,0,2) + op(248,21)
    if array:
        w += op(128,5,26,9,19) + (op(113,32,33,26) if long else []) + op(65,8,27,10,33 if long else 26 if array == 'dynamic' else 19)
    w += op(61,7,22,27 if array else 10) + op(83,7,25,22)
    if mode != 'store': w += op(98,4,29,25,13,0)
    if mode == 'modify': w += op(142,4,30,29,14)
    if mode != 'load': w += op(99,25,13,dict(store=15,forward=29,modify=30)[mode],0)
    w += op(61,7,23,11) + op(98,4,31,23,13) + op(99,23,13,15) + op(61,7,24,12) + op(99,24,13,15)
    return w + op(253) + op(56)

def check(w, rgb, index, mode):
    values = {15: (*rgb,.37),26:index}
    stores = []
    i = 5
    while i < len(w):
        wc, code = w[i]>>16, w[i]&65535
        assert wc and i+wc <= len(w)
        x = w[i+1:i+wc]
        i += wc
        if code == 43:
            values[x[1]] = struct.unpack('<f',struct.pack('<I',x[2]))[0] if x[0]==3 else x[2]
        if code == 81: values[x[1]] = values[x[2]][x[3]]
        if code == 80: values[x[1]] = tuple(values[v] for v in x[2:])
        if code == 98 and x[2]==23: assert x==(4,31,23,13)
        elif code == 98:
            assert x[0]==4 and x[1]>=34 and x[2:]==(25,13,0)
            values[x[1]] = values[15]
        if code == 142: values[x[1]] = tuple(t*values[x[3]] for t in values[x[2]])
        if code in (186,188,129,133,131,136,170,166):
            a,b = values[x[2]],values[x[3]]
            values[x[1]] = a/b if code==136 else {186:a>b,188:a<=b,129:a+b,133:a*b,131:a-b,170:a==b,166:a or b}[code]
        if code == 113: values[x[1]] = values[x[2]]
        if code == 169: values[x[1]] = values[x[3] if values[x[2]] else x[4]]
        if code == 12:
            assert x[3] in (26,37)
            values[x[1]] = (math.pow if x[3]==26 else min)(values[x[4]],values[x[5]])
        if code == 99: stores.append(x)
    assert stores[-2:]==[(23,13,15),(24,13,15)]
    if mode != 'store':
        if index:
            rgb = tuple(t/12.92 if t<=.04045 else ((t+.055)/1.055)**2.4 for t in rgb)
        assert all(abs(a-t)<1e-6 for a,t in zip(values[29],rgb)) and values[29][3]==.37
        if mode == 'load':
            assert len(stores)==2
            return
        if mode == 'modify': rgb = tuple(t*.5 for t in rgb)
    assert len(stores)==3 and stores[0][:2]==(25,13) and stores[0][3:]==(0,)
    def curve(t):
        t = min(1,max(0,t))
        return t*12.92 if t<=.0031308 else 1.055*t**(1/2.4)-.055
    result = values[stores[0][2]]
    assert result[3] == (.185 if mode=='modify' else .37)
    for a,t in zip(result,rgb):
        assert abs(a-(curve(t) if index else t))<1e-6

with tempfile.TemporaryDirectory(dir=here) as tmp:
    exe, inp, out = (Path(tmp)/s for s in ['test','in.spv','out.spv'])
    subprocess.run(['clang','-x','objective-c','-fobjc-arc','-O1','-Wno-protocol','-Wno-incomplete-implementation',
                    '-Wno-objc-protocol-property-synthesis','-Wno-deprecated-declarations','-I',here,'-','-framework','Foundation','-o',exe],
                   input=src,text=True,check=True,env=dict(os.environ,TMPDIR=tmp))
    for array,mode in [(None,'store'),('dynamic','store'),('long','store'),('short','store'),(None,'modify'),('dynamic','modify'),
                       ('constant','forward'),('levels','load'),(None,'load')]:
        w = module(array,mode)
        inp.write_bytes(struct.pack(f'<{len(w)}I',*w))
        kind, access = 'Texture', 'WriteOnly' if mode=='store' else 'ReadWrite'
        if array == 'levels': kind, access = 'StorageImage', 'ReadOnly'
        subprocess.run([exe,inp,out,kind,access], check=True)
        if shutil.which('spirv-val'):
            for path in (inp,out):
                subprocess.run(['spirv-val','--target-env','vulkan1.1',path],check=True)
        data = out.read_bytes()
        if array == 'short':
            assert data == inp.read_bytes(); continue
        edited = struct.unpack(f'<{len(data)//4}I',data)
        samples = [(-2,float('nan'),2),(.001,.0031308,.004)] if mode=='store' else [(10/255,11/255,.04045),(0,1,.5)]
        for rgb in [(0.25,0.5,0.75), *samples]:
            check(edited,rgb,1,mode)
        if array in ('dynamic','long'): check(edited,(.5,.75,.25),0,mode)
