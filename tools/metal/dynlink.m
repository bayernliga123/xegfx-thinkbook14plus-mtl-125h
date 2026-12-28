// Dynamic libraries: every way a function of a dynamic library can reach a pipeline.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <unistd.h>
#include <mach-o/dyld.h>
static id<MTLDevice> dev; static id<MTLCommandQueue> q; static int bad; static NSString *tmp; static const char *only;
#define H @"#include <metal_stdlib>\nusing namespace metal;\n"
#define EXP "__attribute__((visibility(\"default\"))) "
static void res(const char *n, BOOL ok, NSString *why) { if (!ok) bad++; printf("%s %s %s\n", ok ? "PASS" : "FAIL", n, ok ? "" : [[why ?: @"?" stringByReplacingOccurrencesOfString:@"\n" withString:@" | "] UTF8String]); fflush(stdout); }
static void eq(const char *n, unsigned got, unsigned want) { res(n, got == want, [NSString stringWithFormat:@"%u want %u", got, want]); }
static id<MTLLibrary> srcLib(NSString *s, NSString *install, NSArray *libs, NSError **e) {
    MTLCompileOptions *o = [MTLCompileOptions new];
    if (install) { o.libraryType = MTLLibraryTypeDynamic; o.installName = install; }
    if (libs) o.libraries = libs;
    return [dev newLibraryWithSource:[H stringByAppendingString:s] options:o error:e];
}
static id<MTLDynamicLibrary> dyn(NSString *s, NSString *install, NSArray *libs, NSError **e) {
    id<MTLLibrary> l = srcLib(s, install, libs, e); return l ? [dev newDynamicLibrary:l error:e] : nil;
}
static id<MTLComputePipelineState> mkpipe(id<MTLLibrary> l, NSArray *pre, NSError **e) {
    id<MTLFunction> f = [l newFunctionWithName:@"k"]; if (!f) return nil;
    MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new]; d.computeFunction = f; if (pre) d.preloadedLibraries = pre;
    return [dev newComputePipelineStateWithDescriptor:d options:0 reflection:NULL error:e];
}
static unsigned run(id<MTLComputePipelineState> p, id<MTLVisibleFunctionTable> t) {
    id<MTLBuffer> b = [dev newBufferWithLength:16 options:0]; id<MTLCommandBuffer> c = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [c computeCommandEncoder]; [e setComputePipelineState:p]; [e setBuffer:b offset:0 atIndex:0];
    if (t) [e setVisibleFunctionTable:t atBufferIndex:1];
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)]; [e endEncoding]; [c commit]; [c waitUntilCompleted];
    return c.status == MTLCommandBufferStatusCompleted ? *(unsigned *)b.contents : 0xdead;
}
static void chk(const char *n, id<MTLLibrary> l, NSArray *pre, unsigned want, NSError *e) {
    if (!l) { res(n, NO, [@"library: " stringByAppendingString:e.localizedDescription ?: @"nil"]); return; }
    e = nil; id<MTLComputePipelineState> p = mkpipe(l, pre, &e);
    if (!p) { res(n, NO, [@"pipeline: " stringByAppendingString:e.localizedDescription ?: @"nil"]); return; }
    eq(n, run(p, nil), want);
}
#define K(ext, expr) @ext "\nkernel void k(device uint *o [[buffer(0)]]) { o[0] = " expr "; }"
static void render(const char *n, id<MTLLibrary> l, NSArray *vp, NSArray *fp, unsigned want) {
    NSError *e = nil; MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [l newFunctionWithName:@"v"]; d.fragmentFunction = [l newFunctionWithName:@"f"]; d.colorAttachments[0].pixelFormat = MTLPixelFormatR32Uint;
    if (vp) d.vertexPreloadedLibraries = vp; if (fp) d.fragmentPreloadedLibraries = fp;
    id<MTLRenderPipelineState> p = [dev newRenderPipelineStateWithDescriptor:d error:&e];
    if (!p) { res(n, NO, e.localizedDescription); return; }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:4 height:4 mipmapped:NO]; td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> t = [dev newTextureWithDescriptor:td]; id<MTLBuffer> b = [dev newBufferWithLength:64*1024 options:0];
    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor new]; r.colorAttachments[0].texture = t; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> c = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [c renderCommandEncoderWithDescriptor:r];
    [re setRenderPipelineState:p]; [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
    id<MTLBlitCommandEncoder> bl = [c blitCommandEncoder]; [bl copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(4,4,1) toBuffer:b destinationOffset:0 destinationBytesPerRow:256 destinationBytesPerImage:1024]; [bl endEncoding];
    [c commit]; [c waitUntilCompleted]; eq(n, ((unsigned *)b.contents)[1], want);
}
int main(int argc, char **argv) { @autoreleasepool {
    dev = MTLCreateSystemDefaultDevice(); q = [dev newCommandQueue]; NSError *e = nil;
    if (argc > 2 && !strcmp(argv[1], "child")) {   // a new process: library and client from files
        NSString *dir = @(argv[2]);
        id<MTLDynamicLibrary> d = [dev newDynamicLibraryWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"add.metallib"]] error:&e];
        chk("child: URL + source client", d ? srcLib(K("extern uint add(uint);", "add(5)"), nil, @[d], &e) : nil, nil, 16, e);
        struct { const char *f; unsigned want; } c[] = { { "cexe", 32 }, { "lib/cload", 16 }, { "two/cload", 100 }, { "lib/cload", 16 }, { "cabs", 32 } };
        for (int i = 0; i < 5; i++) { e = nil; chk([NSString stringWithFormat:@"child: %s", c[i].f].UTF8String, [dev newLibraryWithURL:[NSURL fileURLWithPath:[dir stringByAppendingFormat:@"/%s.metallib", c[i].f]] error:&e], nil, c[i].want, e); }
        for (NSString *n in @[@"cgone", @"crpath"]) { e = nil; id<MTLLibrary> l = [dev newLibraryWithURL:[NSURL fileURLWithPath:[dir stringByAppendingFormat:@"/%@.metallib", n]] error:&e]; NSError *pe = nil; id p = mkpipe(l, nil, &pe);
            res([@"child: error for " stringByAppendingString:n].UTF8String, l && !p && [pe.domain isEqual:MTLDynamicLibraryDomain] && pe.code == ([n isEqual:@"cgone"] ? MTLDynamicLibraryErrorDependencyLoadFailure : MTLDynamicLibraryErrorUnresolvedInstallName), pe.description);
            chk([@"child: preloaded instead of " stringByAppendingString:n].UTF8String, l, d ? @[d] : nil, 16, e); }
        return bad != 0;
    }
    if (argc > 1) only = argv[1];
    char exe[4096]; uint32_t es = sizeof exe; _NSGetExecutablePath(exe, &es);
    tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"dynlink-%d", getpid()]]; [NSFileManager.defaultManager createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *addSrc = @EXP "uint add(uint x) { return x + 11; }";
    id<MTLDynamicLibrary> add = dyn(addSrc, @"@rpath/add.metallib", nil, &e); res("source to dynamic library", add != nil, e.localizedDescription);
    if (!add) return 1;
    id<MTLLibrary> client = srcLib(K("extern uint add(uint);", "add(5)"), nil, @[add], &e);
    chk("compute, compile-time library", client, nil, 16, e);
    chk("compute, compile-time and preloaded", client, @[add], 16, e);
    // plain (no attribute) functions are exported by default
    e = nil; id<MTLDynamicLibrary> plain = dyn(@"uint plainf(uint x) { return x * 3; }", @"@rpath/plain.metallib", nil, &e);
    chk("function without attribute", plain ? srcLib(K("extern uint plainf(uint);", "plainf(5)"), nil, @[plain], &e) : nil, nil, 15, e);
    // [[visible]] gives the function its plain name: C linkage on the other side finds it, a mangled declaration does not (Apple's linker says so)
    e = nil; id<MTLDynamicLibrary> vis = dyn(@"[[visible]] uint shift(uint x) { return x + 11; }", @"@rpath/vis.metallib", nil, &e);
    chk("[[visible]] function, extern \"C\" declaration", vis ? srcLib(K("extern \"C\" uint shift(uint);", "shift(7)"), nil, @[vis], &e) : nil, nil, 18, e);
    // allowReferencingUndefinedSymbols + preloaded only
    e = nil; MTLCompileOptions *u = [MTLCompileOptions new]; u.allowReferencingUndefinedSymbols = YES;
    id<MTLLibrary> undef = [dev newLibraryWithSource:[H stringByAppendingString:K("extern uint add(uint);", "add(5)")] options:u error:&e];
    chk("undefined allowed, preloaded supplies", undef, @[add], 16, e);
    if (undef) { NSError *pe = nil; id p = mkpipe(undef, nil, &pe); res("undefined allowed, nothing supplies: error", !p && pe, @"a pipeline was made"); if (pe) printf("  error: %s %ld %s\n", pe.domain.UTF8String, (long)pe.code, pe.localizedDescription.UTF8String); }
    // chain a -> b -> kernel
    e = nil; id<MTLDynamicLibrary> mul = dyn(@"extern uint add(uint);\n" EXP "uint mul(uint x) { return add(x) * 2; }", @"@rpath/mul.metallib", @[add], &e);
    res("dynamic library that uses another", mul != nil, e.localizedDescription);
    if (mul) { e = nil; id<MTLLibrary> cc = srcLib(K("extern uint mul(uint);", "mul(5)"), nil, @[mul], &e);
        chk("chain, only the outer one named", cc, nil, 32, e); chk("chain, both preloaded", cc, @[mul, add], 32, e); chk("chain, preloaded in reverse", cc, @[add, mul], 32, e);
        e = nil; chk("chain, kernel uses both", srcLib(K("extern uint mul(uint); extern uint add(uint);", "mul(5) + add(100)"), nil, @[mul, add], &e), nil, 143, e); }
    // same symbol in two libraries: first listed wins
    e = nil; id<MTLDynamicLibrary> s1 = dyn(@"uint same(uint x) { return x + 100; }", @"@rpath/s1.metallib", nil, &e), s2 = dyn(@"uint same(uint x) { return x + 200; }", @"@rpath/s2.metallib", nil, &e);
    if (s1 && s2) { e = nil; chk("same symbol, order 1 2", srcLib(K("extern uint same(uint);", "same(1)"), nil, @[s1, s2], &e), nil, 101, e);
        e = nil; id<MTLLibrary> c21 = srcLib(K("extern uint same(uint);", "same(1)"), nil, @[s2, s1], &e); chk("same symbol, order 2 1", c21, nil, 201, e);
        // preloaded libraries take part before the ones the library names (insertion, as documented)
        chk("same symbol, preloaded before compiled", c21, @[s1], 101, e); }
    // several functions, statics of the same name, constants, globals
    e = nil; id<MTLDynamicLibrary> st = dyn(@"static uint helper(uint x) { return x * 5; }\nconstant uint tab[4] = {3, 5, 7, 9};\nuint viaStatic(uint x) { return helper(x) + tab[x & 3]; }\nfloat3 twice3(float3 a, thread uint &n) { n += 4; return a * 2; }", @"@rpath/st.metallib", nil, &e);
    if (st) { e = nil; chk("static helper and constant table of both sides", srcLib(K("extern uint viaStatic(uint);\nstatic __attribute__((noinline)) uint helper(uint x) { return x + 1000; }\nconstant uint tab[4] = {10, 20, 30, 40};", "viaStatic(o[1] + 2) + helper(o[2]) + tab[o[3]]"), nil, @[st], &e), nil, 10 + 7 + 1000 + 10, e);
        e = nil; chk("vectors and references", srcLib(K("extern float3 twice3(float3, thread uint &);\nstatic uint go() { uint n = 1; float3 r = twice3(float3(1, 2, 3), n); return n * 100 + uint(r.x + r.y + r.z); }", "go()"), nil, @[st], &e), nil, 512, e); }
    else res("static helper", NO, e.localizedDescription);
    { MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new]; d.computeFunction = [undef newFunctionWithName:@"k"]; d.insertLibraries = @[add]; e = nil;
        id<MTLComputePipelineState> p = undef ? [dev newComputePipelineStateWithDescriptor:d options:0 reflection:NULL error:&e] : nil; if (p) eq("insertLibraries", run(p, nil), 16); else res("insertLibraries", NO, e.localizedDescription); }
    // function constants in the client
    e = nil; id<MTLLibrary> fcl = srcLib(K("constant uint fc [[function_constant(0)]]; extern uint add(uint);", "add(fc)"), nil, @[add], &e);
    if (fcl) { MTLFunctionConstantValues *v = [MTLFunctionConstantValues new]; uint32_t x = 31; [v setConstantValue:&x type:MTLDataTypeUInt atIndex:0]; e = nil;
        id<MTLFunction> f = [fcl newFunctionWithName:@"k" constantValues:v error:&e]; id<MTLComputePipelineState> p = f ? [dev newComputePipelineStateWithFunction:f error:&e] : nil;
        if (p) eq("function constant in the client", run(p, nil), 42); else res("function constant in the client", NO, e.localizedDescription); } else res("function constant in the client", NO, e.localizedDescription);
    // render
    e = nil; id<MTLLibrary> rl = srcLib(@"extern uint add(uint);\nstruct V { float4 p [[position]]; uint c [[flat]]; };\nvertex V v(uint i [[vertex_id]]) { V o; o.p = float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1); o.c = add(4); return o; }\nfragment uint f(V i [[stage_in]]) { return i.c * 100 + add(1); }", nil, @[add], &e);
    if (rl) { render("vertex and fragment", rl, nil, nil, 1512); render("vertex and fragment, preloaded", rl, @[add], @[add], 1512); } else res("vertex and fragment", NO, e.localizedDescription);
    // function table next to a dynamic library; the visible function itself uses the library
    e = nil; id<MTLLibrary> tl = srcLib(@"extern uint add(uint);\n[[visible]] uint t0(uint x) { return x + 1; }\n[[visible]] uint t1(uint x) { return add(x) + 1000; }\nkernel void k(device uint *o [[buffer(0)]], visible_function_table<uint(uint)> t [[buffer(1)]]) { o[0] = add(t[o[1]](5)) + t[o[1] + 1](2); }", nil, @[add], &e);
    if (tl) { MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new]; d.computeFunction = [tl newFunctionWithName:@"k"];
        id<MTLFunction> t0 = [tl newFunctionWithName:@"t0"], t1 = [tl newFunctionWithName:@"t1"]; MTLLinkedFunctions *lf = [MTLLinkedFunctions new]; lf.functions = @[t0, t1]; d.linkedFunctions = lf; e = nil;
        id<MTLComputePipelineState> p = [dev newComputePipelineStateWithDescriptor:d options:0 reflection:NULL error:&e];
        if (p) { MTLVisibleFunctionTableDescriptor *td = [MTLVisibleFunctionTableDescriptor new]; td.functionCount = 2; id<MTLVisibleFunctionTable> t = [p newVisibleFunctionTableWithDescriptor:td];
            [t setFunction:[p functionHandleWithFunction:t0] atIndex:0]; [t setFunction:[p functionHandleWithFunction:t1] atIndex:1]; eq("function table next to it", run(p, t), 17 + 1013); } else res("function table next to it", NO, e.localizedDescription); }
    else res("function table next to it", NO, e.localizedDescription);
    // private linked function that uses the library, called directly
    e = nil; id<MTLLibrary> pc = srcLib(K("[[visible]] uint lf0(uint);", "lf0(5)"), nil, nil, &e), pl = srcLib(@"extern uint mul(uint); extern uint add(uint);\n[[visible]] uint lf0(uint x) { return mul(x) + add(100); }", nil, mul ? @[mul, add] : @[add], &e);
    if (pc && pl) { MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new]; d.computeFunction = [pc newFunctionWithName:@"k"]; MTLLinkedFunctions *lf = [MTLLinkedFunctions new]; lf.privateFunctions = @[[pl newFunctionWithName:@"lf0"]]; d.linkedFunctions = lf; e = nil;
        id<MTLComputePipelineState> p = [dev newComputePipelineStateWithDescriptor:d options:0 reflection:NULL error:&e]; if (p) eq("private linked function uses it", run(p, nil), 143); else res("private linked function uses it", NO, e.localizedDescription); }
    else res("private linked function uses it", NO, e.localizedDescription);
    // binary archive
    e = nil; id<MTLBinaryArchive> ar = [dev newBinaryArchiveWithDescriptor:[MTLBinaryArchiveDescriptor new] error:&e];
    if (ar && client) { MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new]; d.computeFunction = [client newFunctionWithName:@"k"]; d.preloadedLibraries = @[add]; e = nil;
        BOOL ok = [ar addComputePipelineFunctionsWithDescriptor:d error:&e]; res("archive takes a pipeline with a library", ok, e.localizedDescription);
        NSURL *au = [NSURL fileURLWithPath:[tmp stringByAppendingPathComponent:@"a.binarchive"]]; if (ok) res("archive is written", [ar serializeToURL:au error:&e], e.localizedDescription);
        MTLBinaryArchiveDescriptor *ad = [MTLBinaryArchiveDescriptor new]; ad.url = au; id<MTLBinaryArchive> a2 = [dev newBinaryArchiveWithDescriptor:ad error:&e];
        if (a2) { d.binaryArchives = @[a2]; id<MTLComputePipelineState> p = [dev newComputePipelineStateWithDescriptor:d options:0 reflection:NULL error:&e]; if (p) eq("pipeline from the archive", run(p, nil), 16); else res("pipeline from the archive", NO, e.localizedDescription); } else res("pipeline from the archive", NO, e.localizedDescription); }
    // errors
    e = nil; id miss = srcLib(K("extern uint nowhere(uint);", "nowhere(5)"), nil, @[add], &e); res("missing symbol: compile error", !miss && [e.domain isEqualToString:MTLLibraryErrorDomain], e.description); if (e) printf("  error: %s %ld\n", e.domain.UTF8String, (long)e.code);
    e = nil; id nd = client ? [dev newDynamicLibrary:client error:&e] : nil; res("executable library as dynamic: error", !nd && [e.domain isEqual:MTLDynamicLibraryDomain] && e.code == MTLDynamicLibraryErrorInvalidFile, @"made"); if (e) printf("  error: %s %ld %s\n", e.domain.UTF8String, (long)e.code, e.localizedDescription.UTF8String);
    e = nil; nd = [dev newDynamicLibraryWithURL:[NSURL fileURLWithPath:@"/nonexistent/x.metallib"] error:&e]; res("missing file: error", !nd && e, @"made"); if (e) printf("  error: %s %ld %s\n", e.domain.UTF8String, (long)e.code, e.localizedDescription.UTF8String);
    // files, install names, new process
    e = nil; res("serialise", [add serializeToURL:[NSURL fileURLWithPath:[tmp stringByAppendingPathComponent:@"add.metallib"]] error:&e], e.localizedDescription);
    // cexe: the client in tmp/ names @executable_path/lib/mul_e; that one names @loader_path/add_l, which lies next to it in lib/
    NSString *lib = [tmp stringByAppendingPathComponent:@"lib"]; [NSFileManager.defaultManager createDirectoryAtPath:lib withIntermediateDirectories:YES attributes:nil error:NULL];
    id<MTLDynamicLibrary> al = dyn(addSrc, @"@loader_path/add_l.metallib", nil, &e); res("install name kept", [al.installName isEqual:@"@loader_path/add_l.metallib"], al.installName);
    id<MTLDynamicLibrary> me = dyn(@"extern uint add(uint);\nuint mul(uint x) { return add(x) * 2; }", @"@executable_path/lib/mul_e.metallib", @[al], &e);
    NSString *abs = [lib stringByAppendingPathComponent:@"add_a.metallib"]; id<MTLDynamicLibrary> aa = dyn(@"uint add(uint x) { return x + 27; }", abs, nil, &e);
    id<MTLDynamicLibrary> gone = dyn(addSrc, @"/nonexistent/gone.metallib", nil, &e), rp = dyn(addSrc, @"@rpath/none.metallib", nil, &e);
#define PUT(o, p) res("write " p, [(NSData *)[(id)(o) valueForKey:@"raw"] writeToFile:[tmp stringByAppendingPathComponent:@p] atomically:YES], nil)
    res("write lib", [al serializeToURL:[NSURL fileURLWithPath:[lib stringByAppendingPathComponent:@"add_l.metallib"]] error:&e] && [me serializeToURL:[NSURL fileURLWithPath:[lib stringByAppendingPathComponent:@"mul_e.metallib"]] error:&e] && [aa serializeToURL:[NSURL fileURLWithPath:abs] error:&e], e.localizedDescription);
    id<MTLLibrary> cl = srcLib(K("extern uint add(uint);", "add(5)"), nil, @[al], &e);
    PUT(srcLib(K("extern uint mul(uint);", "mul(5)"), nil, @[me], &e), "cexe.metallib"); PUT(cl, "lib/cload.metallib"); PUT(srcLib(K("extern uint add(uint);", "add(5)"), nil, @[aa], &e), "cabs.metallib");
    PUT(srcLib(K("extern uint add(uint);", "add(5)"), nil, @[gone], &e), "cgone.metallib"); PUT(srcLib(K("extern uint add(uint);", "add(5)"), nil, @[rp], &e), "crpath.metallib");
    // the same client file in another folder, with another library next to it
    id<MTLDynamicLibrary> a2l = dyn(@"uint add(uint x) { return x + 95; }", @"@loader_path/add_l.metallib", nil, &e); [NSFileManager.defaultManager createDirectoryAtPath:[tmp stringByAppendingPathComponent:@"two"] withIntermediateDirectories:YES attributes:nil error:NULL];
    [a2l serializeToURL:[NSURL fileURLWithPath:[tmp stringByAppendingPathComponent:@"two/add_l.metallib"]] error:&e]; PUT(cl, "two/cload.metallib");
    chk("two versions of one library, first", cl, nil, 16, nil); chk("two versions of one library, second", srcLib(K("extern uint add(uint);", "add(5)"), nil, @[a2l], &e), nil, 100, e); chk("two versions of one library, first again", cl, nil, 16, nil);
    for (uint32_t i = 0; i < _dyld_image_count(); i++) if (strstr(_dyld_get_image_name(i), "/MacOS/NVMTLDriver")) setenv("NVMTL_PREWARM_DRIVER_BIN", _dyld_get_image_name(i), 1);   // the test loader forgets it
    NSTask *t = [NSTask new]; t.executableURL = [NSURL fileURLWithPath:@(exe)]; t.arguments = @[@"child", tmp]; [t launchAndReturnError:&e]; [t waitUntilExit]; if (t.terminationStatus) bad++;
 [NSFileManager.defaultManager removeItemAtPath:tmp error:NULL];
    printf("DONE %d bad\n", bad); return bad != 0;
} }
