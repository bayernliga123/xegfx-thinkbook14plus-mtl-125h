// Command buffers run in the order of enqueue, whatever the order in which they are encoded. Each seed makes a random list of
// commands (defined contents only), runs it encoded in order (twice, control) and then encoded in other orders and by several threads;
// every pixel and byte must be the same. Arguments: first seed, number of seeds (0: as many as fit), mask of command kinds, VERBOSE=1.
#define CASE "order_fuzz"
#define OWN_MAIN
enum { N = 1 };
#include "test.h"
static void model(void) {}
static void execute(void) {}
enum { NT = 8, NB = 2, NC = 6, NO_ = 4, BUFLEN = 65536 };
enum { CLR, DRAW, SAMPLE, COPYTT, BUF2T, T2BUF, KERN, DEPTH, MIPS, MSAA, ATOM, FILL, OCC, ICB, ARGB, UPDFENCE, KINDS };
static const char *kname[] = { "clear", "draw", "sample", "copy", "buf2tex", "tex2buf", "kernel", "depth", "mips", "msaa", "bufkernel", "fill", "occlusion", "icb", "argbuf", "events" };
typedef struct { int kind, a, b, la, lb, init; uint32_t r[8]; } Op;
typedef struct { int size, levels, kind; } Tex;   // kind 0 RGBA8, 1 RGBA8 + write, 2 RGBA16F, 3 depth32, 4 depth32+stencil8, 5 msaa4 RGBA8
static Tex T[NT]; static Op ops[NC][NO_]; static int nops[NC];
static uint64_t rs; static uint32_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return (uint32_t)(rs >> 16); }
static uint32_t mask = ~0u, have[NT];
static id<MTLRenderPipelineState> pGrad[2], pTex[2], pDepth[4], pMs, pArg; static id<MTLComputePipelineState> kWrite, kBuf; static id<MTLDepthStencilState> dsLess, dsAlways;
static id<MTLIndirectCommandBuffer> icbs[4];
static BOOL skipKnown;   // SKIPKNOWN=1 leaves out the two faults repaired in r106: mips made after a copy into level 0, multisample targets loaded by another buffer
static BOOL depthKind(int k) { return k == 3 || k == 4; }
static MTLPixelFormat fmt(int k) { return k == 2 ? MTLPixelFormatRGBA16Float : k == 3 ? MTLPixelFormatDepth32Float : k == 4 ? MTLPixelFormatDepth32Float_Stencil8 : RGBA; }
static int bpp(int k) { return k == 2 ? 8 : 4; }

static int pick(BOOL (^ok)(int)) { for (int i = 0; i < 40; i++) { int t = rnd() % NT; if (ok(t)) return t; } return -1; }
static void generate(uint64_t s) {
    rs = s * 0x9e3779b97f4a7c15ull + 77; for (int i = 0; i < 8; i++) rnd();
    static const int sz[] = { 32, 64, 128, 256 };
    for (int i = 0; i < NT; i++) { T[i].kind = i < 2 ? i : rnd() % (skipKnown ? 5 : 6); T[i].size = sz[rnd() % 4]; T[i].levels = T[i].kind < 3 && rnd() % 3 == 0 ? 4 : 1; }
    memset(have, 0, sizeof have); uint32_t bhave = 0;
    memset(ops, 0, sizeof ops);
    for (int c = 0; c < NC; c++) { nops[c] = 1 + rnd() % NO_;
      for (int o = 0; o < nops[c]; o++) { Op *p = &ops[c][o];
        for (int tries = 0; ; tries++) {
            memset(p, 0, sizeof *p); p->kind = rnd() % KINDS; for (int i = 0; i < 8; i++) p->r[i] = rnd();
            if (!(mask >> p->kind & 1)) { if (tries > 500) { p->kind = FILL; } else continue; }
            BOOL (^col)(int) = ^BOOL(int t) { return T[t].kind < 3; };
            BOOL (^colHave)(int) = ^BOOL(int t) { return T[t].kind < 3 && (have[t] & 1); };
            p->la = p->lb = 0; p->a = p->b = -1;
            #define LEVEL(t) (rnd() % T[t].levels)
            if (p->kind == ATOM || p->kind == FILL) { p->a = rnd() % NB; if (!(bhave >> p->a & 1)) { p->init = 1; bhave |= 1u << p->a; } break; }
            if (p->kind == UPDFENCE) break;
            if (p->kind == CLR || p->kind == DRAW || p->kind == BUF2T || p->kind == ICB) {
                p->a = p->kind == CLR ? (int)(rnd() % NT) : pick(col); if (p->a < 0) continue; p->la = LEVEL(p->a);
                if (p->kind == BUF2T && (!(bhave & 1) || (skipKnown && !p->la && T[p->a].levels > 1))) continue;
                if (!(have[p->a] >> p->la & 1)) { p->init = 1; have[p->a] |= 1u << p->la; } break; }
            if (p->kind == SAMPLE || p->kind == ARGB || p->kind == OCC) {
                p->b = pick(p->kind == OCC ? colHave : ^BOOL(int t) { return (have[t] & 1) && T[t].kind != 5; }); if (p->b < 0) continue;
                p->a = pick(^BOOL(int t) { return t != p->b && T[t].kind < 3; }); if (p->a < 0) continue; p->la = LEVEL(p->a);
                if (p->kind == OCC && !(bhave >> 1 & 1)) continue;
                if (!(have[p->a] >> p->la & 1)) { p->init = 1; have[p->a] |= 1u << p->la; } break; }
            if (p->kind == COPYTT) { p->b = pick(^BOOL(int t) { return (have[t] & 1) && T[t].kind != 5; }); if (p->b < 0) continue;
                p->a = pick(^BOOL(int t) { return t != p->b && fmt(T[t].kind) == fmt(T[p->b].kind) && T[t].kind != 5 && (!depthKind(T[t].kind) || T[t].size == T[p->b].size) && ((have[t] & 1) || T[t].size <= T[p->b].size); }); if (p->a < 0) continue;
                if (!(have[p->a] & 1)) { p->init = 1; have[p->a] |= 1; } break; }
            if (p->kind == T2BUF) { p->b = pick(^BOOL(int t) { return (have[t] & 1) && T[t].kind != 5; }); if (p->b < 0 || !(bhave & 1)) continue; break; }
            if (p->kind == KERN) { p->b = pick(^BOOL(int t) { return (have[t] & 1) && T[t].kind != 5; }); if (p->b < 0) continue;
                p->a = pick(^BOOL(int t) { return t != p->b && T[t].kind == 1; }); if (p->a < 0) continue; if (!(have[p->a] & 1)) { p->init = 1; have[p->a] |= 1; } break; }
            if (p->kind == DEPTH) { p->b = pick(^BOOL(int t) { return depthKind(T[t].kind); }); if (p->b < 0) continue;
                p->a = pick(^BOOL(int t) { return T[t].kind < 3 && T[t].size == T[p->b].size && (have[t] & 1); }); if (p->a < 0) continue;
                if (!(have[p->b] & 1)) { p->init = 1; have[p->b] |= 1; } break; }
            if (p->kind == MIPS) { p->a = pick(^BOOL(int t) { return T[t].levels > 1 && (have[t] & 1); }); if (p->a < 0) continue; have[p->a] = 15; break; }
            if (p->kind == MSAA) { p->b = pick(^BOOL(int t) { return T[t].kind == 5; }); if (p->b < 0) continue;
                p->a = pick(^BOOL(int t) { return T[t].kind < 2 && T[t].size == T[p->b].size; }); if (p->a < 0) continue;
                if (!(have[p->b] & 1)) { p->init = 1; have[p->b] |= 1; } have[p->a] |= 1; break; }
        }
      } }
    for (int i = 0; i < NT; i++) T[i].kind |= (int)have[i] << 8;   // levels that are defined at the end
}
#define K(t) (T[t].kind & 255)
#define HAVE(t) (T[t].kind >> 8)
static id<MTLTexture> make(int i) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt(K(i)) width:T[i].size height:T[i].size mipmapped:NO];
    d.mipmapLevelCount = T[i].levels; d.storageMode = MTLStorageModePrivate; d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    if (K(i) == 1) d.usage |= MTLTextureUsageShaderWrite;
    if (K(i) == 0) d.usage |= MTLTextureUsagePixelFormatView;
    if (K(i) == 5) { d.textureType = MTLTextureType2DMultisample; d.sampleCount = 4; }
    return texture(d);
}
static MTLRenderPassDescriptor *passOn(id<MTLTexture> t, int level, BOOL clear, const uint32_t *r) {
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = t; p.colorAttachments[0].level = level; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].loadAction = clear ? MTLLoadActionClear : MTLLoadActionLoad;
    p.colorAttachments[0].clearColor = r[7] & 1 ? MTLClearColorMake(r[7] >> 1 & 1, r[7] >> 2 & 1, 0, 1) : MTLClearColorMake((r[0] & 255) / 255.0, (r[1] & 255) / 255.0, (r[2] & 255) / 255.0, 1);
    return p;
}
static void part(id<MTLRenderCommandEncoder> e, int px, const uint32_t *r) {
    NSUInteger x = r[3] % (px / 2 + 1), y = r[4] % (px / 2 + 1);
    [e setScissorRect:(MTLScissorRect){ x, y, 1 + r[5] % (px - x), 1 + r[6] % (px - y) }];
}
static void enc(id<MTLCommandBuffer> cb, const Op *p, NSArray<id<MTLTexture>> *t, NSArray<id<MTLBuffer>> *b, id<MTLBuffer> args, int slot, id<MTLArgumentEncoder> ae) {
    float k[4] = { (p->r[0] & 255) / 255.0f, (p->r[1] & 255) / 255.0f, (p->r[2] & 255) / 255.0f, 0.1f + 0.8f * (p->r[3] & 255) / 255.0f };
    const int px = p->a >= 0 && p->kind != ATOM && p->kind != FILL && p->kind != UPDFENCE ? T[p->a].size >> p->la : 0;
    switch (p->kind) {
    case CLR:
        if (depthKind(K(p->a))) {
            MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor]; d.depthAttachment.texture = t[p->a]; d.depthAttachment.loadAction = MTLLoadActionClear; d.depthAttachment.clearDepth = k[3]; d.depthAttachment.storeAction = MTLStoreActionStore;
            if (K(p->a) == 4) { d.stencilAttachment.texture = t[p->a]; d.stencilAttachment.loadAction = MTLLoadActionClear; d.stencilAttachment.clearStencil = p->r[1] & 255; d.stencilAttachment.storeAction = MTLStoreActionStore; }
            [[cb renderCommandEncoderWithDescriptor:d] endEncoding];
        } else [[cb renderCommandEncoderWithDescriptor:passOn(t[p->a], p->la, YES, p->r)] endEncoding];
        break;
    case DRAW: case SAMPLE: case ARGB: case ICB: case OCC: {
        MTLRenderPassDescriptor *d = passOn(t[p->a], p->la, p->init, p->r);
        if (p->r[7] & 16) { d.colorAttachments[0].texture = [t[p->a] newTextureViewWithPixelFormat:t[p->a].pixelFormat textureType:MTLTextureType2D levels:NSMakeRange(p->la, 1) slices:NSMakeRange(0, 1)]; d.colorAttachments[0].level = 0; }
        if (p->kind == OCC) d.visibilityResultBuffer = b[1];
        id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:d]; const int f = K(p->a) == 2;
        part(e, px, p->r);
        if (p->kind == OCC) [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:(p->r[7] % 64) * 8];
        if (p->kind == SAMPLE || p->kind == OCC) { [e setRenderPipelineState:pTex[f]]; id<MTLTexture> v = t[p->b];
            if (p->r[7] & 8 && K(p->b) < 3) v = [v newTextureViewWithPixelFormat:K(p->b) ? v.pixelFormat : MTLPixelFormatBGRA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0, 1) slices:NSMakeRange(0, 1)];
            REQUIRE(v); [e setFragmentTexture:v atIndex:0]; }
        else if (p->kind == ARGB && !f) { [ae setArgumentBuffer:args offset:slot * 256]; [ae setTexture:t[p->b] atIndex:0]; [e setRenderPipelineState:pArg]; [e useResource:t[p->b] usage:MTLResourceUsageRead stages:MTLRenderStageFragment]; [e setFragmentBuffer:args offset:slot * 256 atIndex:1]; }
        else [e setRenderPipelineState:pGrad[f]];
        [e setVertexBytes:k length:16 atIndex:0]; [e setFragmentBytes:k length:16 atIndex:0];
        if (p->kind == ICB) [e executeCommandsInBuffer:icbs[p->r[0] & 3] withRange:NSMakeRange(0, 2)];
        else [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding]; break; }
    case DEPTH: {
        MTLRenderPassDescriptor *d = passOn(t[p->a], 0, NO, p->r); d.depthAttachment.texture = t[p->b]; d.depthAttachment.loadAction = p->init ? MTLLoadActionClear : MTLLoadActionLoad; d.depthAttachment.clearDepth = 0.5; d.depthAttachment.storeAction = MTLStoreActionStore;
        if (K(p->b) == 4) { d.stencilAttachment.texture = t[p->b]; d.stencilAttachment.loadAction = p->init ? MTLLoadActionClear : MTLLoadActionLoad; d.stencilAttachment.storeAction = MTLStoreActionStore; }
        id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:d]; part(e, px, p->r);
        [e setRenderPipelineState:pDepth[(K(p->a) == 2) + 0]]; if (K(p->b) == 4) [e setRenderPipelineState:pDepth[(K(p->a) == 2) + 2]];
        [e setDepthStencilState:p->r[7] & 1 ? dsLess : dsAlways]; [e setVertexBytes:k length:16 atIndex:0]; [e setFragmentBytes:k length:16 atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; break; }
    case MSAA: {
        MTLRenderPassDescriptor *d = passOn(t[p->b], 0, p->init, p->r); d.colorAttachments[0].resolveTexture = t[p->a]; d.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve;
        id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:d]; part(e, px, p->r); [e setRenderPipelineState:pMs]; [e setVertexBytes:k length:16 atIndex:0]; [e setFragmentBytes:k length:16 atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; break; }
    case COPYTT: case BUF2T: case T2BUF: case MIPS: case FILL: {
        id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
        if (p->kind == MIPS) [e generateMipmapsForTexture:t[p->a]];
        else if (p->kind == FILL) [e fillBuffer:b[p->a] range:p->init ? NSMakeRange(0, BUFLEN) : NSMakeRange((p->r[0] % 1000) * 4, (1 + p->r[1] % 1000) * 4) value:p->r[2] & 255];
        else if (p->kind == COPYTT) { int s = MIN(T[p->a].size, T[p->b].size); BOOL whole = p->init || depthKind(K(p->a)); int w = whole ? s : 1 + p->r[0] % s, h = whole ? s : 1 + p->r[1] % s;
            [e copyFromTexture:t[p->b] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(T[p->b].size - w, T[p->b].size - h, 0) sourceSize:MTLSizeMake(w, h, 1) toTexture:t[p->a] destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)]; }
        else if (p->kind == BUF2T) { int bp = bpp(K(p->a)), row = px * bp; // small rows repeat: the buffer is 64 KB
            int h = p->init ? px : 1 + p->r[1] % px; for (int y = 0; y < h; ) { int n = MIN(h - y, BUFLEN / row); [e copyFromBuffer:b[0] sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row * n sourceSize:MTLSizeMake(px, n, 1) toTexture:t[p->a] destinationSlice:0 destinationLevel:p->la destinationOrigin:MTLOriginMake(0, y, 0)]; y += n; } }
        else { int s = T[p->b].size, bp = bpp(K(p->b)), row = s * bp, h = MIN(s, BUFLEN / row); h = 1 + p->r[1] % h;
            [e copyFromTexture:t[p->b] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, s - h, 0) sourceSize:MTLSizeMake(s, h, 1) toBuffer:b[0] destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:row * h options:K(p->b) == 4 ? MTLBlitOptionDepthFromDepthStencil : MTLBlitOptionNone]; }
        [e endEncoding]; break; }
    case KERN: case ATOM: {
        if (p->kind == ATOM && p->init) { id<MTLBlitCommandEncoder> f = [cb blitCommandEncoder]; [f fillBuffer:b[p->a] range:NSMakeRange(0, BUFLEN) value:3]; [f endEncoding]; }
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder]; uint32_t u[4] = { p->r[0], p->r[1], p->r[2], (uint32_t)px };
        [e setBytes:u length:16 atIndex:1];
        if (p->kind == ATOM) { [e setComputePipelineState:kBuf]; [e setBuffer:b[p->a] offset:0 atIndex:0]; [e dispatchThreads:MTLSizeMake(1 + p->r[1] % (BUFLEN / 4), 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; }
        else { [e setComputePipelineState:kWrite]; [e setTexture:t[p->b] atIndex:0]; [e setTexture:t[p->a] atIndex:1]; [e dispatchThreads:MTLSizeMake(p->init ? px : 1 + p->r[1] % px, p->init ? px : 1 + p->r[2] % px, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; }
        [e endEncoding]; break; }
    }
}
static size_t outLen(void) { size_t n = NB * BUFLEN; for (int i = 0; i < NT; i++) n += (size_t)T[i].size * T[i].size * 8 * 2 + 4096; return n; }
static NSData *once(const int *perm, int mode, id<MTLArgumentEncoder> ae) {   // mode 0 encode in perm's order, commit at once; 1: commit afterwards in run order; 2: threads
    NSMutableArray *t = [NSMutableArray new], *b = [NSMutableArray new], *cbs = [NSMutableArray new];
    for (int i = 0; i < NT; i++) [t addObject:make(i)];
    for (int i = 0; i < NB; i++) { id x = [dev newBufferWithLength:BUFLEN options:MTLResourceStorageModePrivate]; REQUIRE(x); [b addObject:x]; }
    id<MTLBuffer> args = shared(256 * NC * NO_); 
    for (int c = 0; c < NC; c++) { id<MTLCommandBuffer> cb = command(queue); [cb enqueue]; [cbs addObject:cb]; }
    static NSLock *al; if (!al) al = [NSLock new];
    void (^one)(int) = ^(int c) { for (int o = 0; o < nops[c]; o++) { const Op *p = &ops[c][o]; BOOL lock = p->kind == ARGB; if (lock) [al lock]; enc(cbs[c], p, t, b, args, c * NO_ + o, ae); if (lock) [al unlock]; } };
    if (mode == 2) dispatch_apply(NC, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) { @autoreleasepool { one(perm[i]); [cbs[perm[i]] commit]; } });
    else for (int i = 0; i < NC; i++) @autoreleasepool { one(perm[i]); if (!mode) [cbs[perm[i]] commit]; }
    if (mode == 1) for (int i = 0; i < NC; i++) [cbs[i] commit];
    for (id c in cbs) waitFor(c);
    id<MTLBuffer> out = shared(outLen()); memset(out.contents, 0, out.length); size_t at = 0;
    id<MTLCommandBuffer> cb = command(queue);
    NSMutableArray *res = [NSMutableArray new];
    for (int i = 0; i < NT; i++) if (K(i) == 5 && (HAVE(i) & 1)) {   // a multisample texture through a resolve
        MTLTextureDescriptor *d = target(T[i].size, T[i].size); id<MTLTexture> r = texture(d); [res addObject:r];
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor]; p.colorAttachments[0].texture = t[i]; p.colorAttachments[0].loadAction = MTLLoadActionLoad; p.colorAttachments[0].resolveTexture = r; p.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
        [[cb renderCommandEncoderWithDescriptor:p] endEncoding]; t[i] = r; }
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    for (int i = 0; i < NB; i++) { [e copyFromBuffer:b[i] sourceOffset:0 toBuffer:out destinationOffset:at size:BUFLEN]; at += BUFLEN; }
    for (int i = 0; i < NT; i++) { size_t a = at; for (int l = 0; l < T[i].levels; l++) { int s = T[i].size >> l, row = MAX(256, s * bpp(K(i)));
        if (HAVE(i) >> l & 1) [e copyFromTexture:t[i] sourceSlice:0 sourceLevel:l sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(s,s,1) toBuffer:out destinationOffset:a destinationBytesPerRow:row destinationBytesPerImage:row * s options:K(i) == 4 ? MTLBlitOptionDepthFromDepthStencil : MTLBlitOptionNone];
        a += row * s; } at += (size_t)T[i].size * T[i].size * 8 * 2 + 4096; }
    [e endEncoding]; finish(cb);
    return [NSData dataWithBytes:out.contents length:out.length];
}
static NSString *diff(NSData *x, NSData *y) {
    const uint8_t *p = x.bytes, *q = y.bytes; NSMutableString *s = [NSMutableString new]; size_t at = 0;
    for (int i = 0; i < NB; i++, at += BUFLEN) if (memcmp(p + at, q + at, BUFLEN)) [s appendFormat:@" buffer%d", i];
    for (int i = 0; i < NT; i++) { size_t a = at; for (int l = 0; l < T[i].levels; l++) { int sz = T[i].size >> l, bp = bpp(K(i)), row = MAX(256, sz * bp), bad = 0, fx = 0, fy = 0; uint32_t w = 0, g = 0;
        for (int yy = 0; yy < sz; yy++) for (int xx = 0; xx < sz; xx++) if (memcmp(p + a + yy * row + xx * bp, q + a + yy * row + xx * bp, bp) && !bad++) { memcpy(&w, p + a + yy * row + xx * bp, 4); memcpy(&g, q + a + yy * row + xx * bp, 4); fx = xx; fy = yy; }
        if (bad) [s appendFormat:@" t%d(kind %d %dpx L%d): %d px differ, (%d,%d) %08x expected %08x found;", i, K(i), T[i].size, l, bad, fx, fy, w, g];
        a += row * sz; } at += (size_t)T[i].size * T[i].size * 8 * 2 + 4096; }
    return s;
}
static void list(void) {
    for (int i = 0; i < NT; i++) printf("  t%d kind %d %dpx %d levels, defined %x\n", i, K(i), T[i].size, T[i].levels, HAVE(i));
    for (int c = 0; c < NC; c++) { printf("  cb%d:", c); for (int o = 0; o < nops[c]; o++) { Op *p = &ops[c][o]; printf(" %s%s(%d.%d <- %d)", kname[p->kind], p->init ? "!" : "", p->a, p->la, p->b); } printf("\n"); }
}
static id<MTLRenderPipelineState> rp(id<MTLLibrary> l, NSString *f, MTLPixelFormat c, MTLPixelFormat d, int samples, BOOL icb) {
    MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [l newFunctionWithName:@"vz"]; p.fragmentFunction = [l newFunctionWithName:f]; REQUIRE(p.vertexFunction && p.fragmentFunction);
    p.colorAttachments[0].pixelFormat = c; p.depthAttachmentPixelFormat = d; if (d == MTLPixelFormatDepth32Float_Stencil8) p.stencilAttachmentPixelFormat = d; p.rasterSampleCount = samples; p.supportIndirectCommandBuffers = icb;
    return render(p);
}
int main(int argc, char **argv) { @autoreleasepool {
    setbuf(stdout, NULL); signal(SIGALRM, timeout); alarm(18);
    uint64_t s0 = argc > 1 ? strtoull(argv[1], 0, 0) : 1; int count = argc > 2 ? atoi(argv[2]) : 0; if (argc > 3) mask = (uint32_t)strtoul(argv[3], 0, 0);
    skipKnown = getenv("SKIPKNOWN") != NULL;
    dev = MTLCreateSystemDefaultDevice(); NEED(dev, "no Metal device"); queue = [dev newCommandQueue]; REQUIRE(queue); dry();
    id<MTLLibrary> lib = library(@"struct V { float4 p [[position]]; };\n"
        "vertex V vz(uint i [[vertex_id]], constant float4 &k [[buffer(0)]]) { V v; v.p = float4(i == 1 ? 3.0f : -1.0f, i == 2 ? 3.0f : -1.0f, k.w, 1); return v; }\n"
        "fragment float4 grad(V v [[stage_in]], constant float4 &k [[buffer(0)]]) { uint2 q = uint2(v.p.xy); return float4(float(q.x & 15) / 15, float(q.y & 15) / 15, k.z, 1); }\n"
        "fragment float4 tex(V v [[stage_in]], constant float4 &k [[buffer(0)]], texture2d<float> t [[texture(0)]]) { uint2 q = uint2(v.p.xy) % uint2(t.get_width(), t.get_height()); float4 c = t.read(q); return float4(c.y, c.z, c.x, 1); }\n"
        "struct A { texture2d<float> t [[id(0)]]; };\n"
        "fragment float4 arg(V v [[stage_in]], constant float4 &k [[buffer(0)]], constant A &a [[buffer(1)]]) { uint2 q = uint2(v.p.xy) % uint2(a.t.get_width(), a.t.get_height()); float4 c = a.t.read(q); return float4(c.z, c.x, c.y, 1); }\n"
        "kernel void kw(texture2d<float> t [[texture(0)]], texture2d<float, access::write> o [[texture(1)]], constant uint4 &u [[buffer(1)]], uint2 g [[thread_position_in_grid]]) { float4 c = t.read(g % uint2(t.get_width(), t.get_height())); o.write(float4(c.x, float((g.x ^ u.x) & 7) / 7, c.y, 1), g); }\n"
        "kernel void kb(device uint *b [[buffer(0)]], constant uint4 &u [[buffer(1)]], uint g [[thread_position_in_grid]]) { b[g] = b[g] * 3 + u.x; }\n");
    pGrad[0] = rp(lib, @"grad", RGBA, 0, 1, YES); pGrad[1] = rp(lib, @"grad", MTLPixelFormatRGBA16Float, 0, 1, YES);
    pTex[0] = rp(lib, @"tex", RGBA, 0, 1, NO); pTex[1] = rp(lib, @"tex", MTLPixelFormatRGBA16Float, 0, 1, NO); pArg = rp(lib, @"arg", RGBA, 0, 1, NO); pMs = rp(lib, @"grad", RGBA, 0, 4, NO);
    for (int i = 0; i < 4; i++) pDepth[i] = rp(lib, @"grad", i & 1 ? MTLPixelFormatRGBA16Float : RGBA, i & 2 ? MTLPixelFormatDepth32Float_Stencil8 : MTLPixelFormatDepth32Float, 1, NO);
    kWrite = compute(lib, @"kw"); kBuf = compute(lib, @"kb"); id<MTLArgumentEncoder> ae = [[lib newFunctionWithName:@"arg"] newArgumentEncoderWithBufferIndex:1]; REQUIRE(ae && ae.encodedLength <= 256);
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new]; dd.depthWriteEnabled = YES; dd.depthCompareFunction = MTLCompareFunctionLess; dsLess = [dev newDepthStencilStateWithDescriptor:dd]; dd.depthCompareFunction = MTLCompareFunctionAlways; dsAlways = [dev newDepthStencilStateWithDescriptor:dd];
    MTLIndirectCommandBufferDescriptor *id_ = [MTLIndirectCommandBufferDescriptor new]; id_.commandTypes = MTLIndirectCommandTypeDraw; id_.inheritBuffers = YES; id_.inheritPipelineState = YES;
    for (int i = 0; i < 4; i++) { icbs[i] = [dev newIndirectCommandBufferWithDescriptor:id_ maxCommandCount:2 options:MTLResourceStorageModeShared]; REQUIRE(icbs[i]); for (int j = 0; j < 2; j++) [[icbs[i] indirectRenderCommandAtIndex:j] drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:0]; }
    int bad = 0, seeds = 0, runs = 0; CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    for (uint64_t s = s0; count ? s < s0 + count : CFAbsoluteTimeGetCurrent() - t0 < 11; s++) @autoreleasepool {
        generate(s); seeds++; if (getenv("VERBOSE")) { printf("seed %llu\n", s); list(); }
        int id0[NC], rev[NC], r1[NC]; for (int i = 0; i < NC; i++) { id0[i] = r1[i] = i; rev[i] = NC - 1 - i; } for (int i = NC - 1; i > 0; i--) { int j = rnd() % (i + 1), x = r1[i]; r1[i] = r1[j]; r1[j] = x; }
        NSData *ref = once(id0, 0, ae);
        struct { const char *n; const int *p; int mode; } m[] = { { "control: in order", id0, 0 }, { "last first", rev, 0 }, { "last first, committed in order", rev, 1 }, { "shuffled", r1, 0 }, { "threads", id0, 2 } };
        int here = 0;
        for (int i = 0; i < 5; i++) { NSString *d = diff(ref, once(m[i].p, m[i].mode, ae)); runs++; if (d.length) { here++; if (bad + here <= 12) { printf("FAIL seed %llu, %s:%s", s, m[i].n, d.UTF8String); if (m[i].p == r1) { printf(" order"); for (int j = 0; j < NC; j++) printf(" %d", r1[j]); } printf("\n"); } if (i == 0) break; } }
        if (here && !bad) list(); bad += here;
    }
    printf("%s order_fuzz: %d seeds, %d runs, %d wrong\n", bad ? "FAIL" : "PASS", seeds, runs, bad);
    printf("DONE order_fuzz: %d failed\n", bad); return bad != 0;
} }
