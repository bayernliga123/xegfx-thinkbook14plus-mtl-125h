// What the pipeline declares against what the pass binds, with the pixels that Metal without validation gives. PASS or FAIL for every case.
// pass_misfit dry [case ...]: builds the commands, executes nothing (needs a Mesa that knows XG_DRY_RUN). pass_misfit gpu <case ...>: runs these cases and stops at the first failed command buffer.
// Without arguments: the cases that no driver is known to hang on. NEVER run the d.* cases (nor x.*.miss, x.self.depth.write, p.par, p.icb) on a driver before 449f1b3, "Draw with separate stencil textures ...":
// a pipeline with a packed depth and stencil format in a pass that binds only depth HANGS THE GPU there. They run only when they are named.
#import <Metal/Metal.h>
#define F(x) MTLPixelFormat##x
typedef struct { const char *n; int pf[8]; int pd, ps, psamp; const char *fs; int tf[8]; int td, ts, tsamp; int res, w1, h1, lev, sli, nl, rtw, rth, blend, mask0, second, dtest, stest, a2c, load, tn, vp, dsamp, viewpos, par, icb, tsamp1, only3d, dw, dh, wantlayer, noatt; const char *want; int usage, memless, samp, twice, arch, only_named, mesh; } C;
static const char *src = "#include <metal_stdlib>\nusing namespace metal;\n"
"struct V { float4 p [[position]]; }; struct VL { float4 p [[position]]; uint l [[render_target_array_index]]; uint v [[viewport_array_index]]; };\n"
"vertex V vs(uint v [[vertex_id]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); return { float4(p * 2 - 1, 0.25, 1) }; }\n"
"vertex VL vsl(uint v [[vertex_id]], uint i [[instance_id]]) { float2 p = float2(float((v << 1) & 2), float(v & 2)); return { float4(p * 2 - 1, 0.25, 1), i, i }; }\n"
"struct O2 { float4 a [[color(0)]]; float4 b [[color(1)]]; }; struct O3 { float4 a [[color(0)]]; float4 b [[color(1)]]; float4 c [[color(2)]]; };\n"
"struct OG { float4 a [[color(0)]]; float4 c [[color(2)]]; }; struct OU { uint4 a [[color(0)]]; }; struct OD { float4 a [[color(0), index(0)]]; float4 b [[color(0), index(1)]]; };\n"
"struct OT { float4 a [[color(0), index(0)]]; float4 b [[color(0), index(1)]]; float4 c [[color(1)]]; }; fragment OT fdt() { return { float4(1, 0, 0, 1), float4(0.5), float4(0, 1, 0, 1) }; }\n"
"struct OZ { float4 a [[color(0)]]; float z [[depth(any)]]; uint s [[stencil]]; }; struct O1 { float4 b [[color(1)]]; };\n"
"fragment float4 f1() { return float4(1, 0, 0, 1); }\n fragment O2 f2() { return { float4(1, 0, 0, 1), float4(0, 1, 0, 1) }; }\n fragment O3 f3() { return { float4(1, 0, 0, 1), float4(0, 1, 0, 1), float4(1, 1, 0, 1) }; }\n"
"fragment OG fg() { return { float4(1, 0, 0, 1), float4(1, 1, 0, 1) }; }\n fragment OU fu() { return { uint4(1, 2, 3, 4) }; }\n fragment OD fd() { return { float4(1, 0, 0, 1), float4(0.5) }; }\n"
"fragment OZ fz() { return { float4(1, 0, 0, 1), 0.5, 5 }; }\n fragment O1 fb() { return { float4(0, 1, 0, 1) }; }\n"
"fragment float4 ff(float4 c [[color(0)]]) { return c * 0.5 + float4(0.5, 0, 0, 0); }\n fragment float4 ff1(float4 c [[color(1)]]) { return c + float4(0.5, 0, 0, 0); }\n"
"fragment float4 ft(V i [[stage_in]], texture2d<float> t [[texture(0)]]) { return t.read(uint2(i.p.xy)) * 0.5 + float4(0.5, 0, 0, 0); }\n fragment float4 ftd(V i [[stage_in]], depth2d<float> t [[texture(0)]]) { return float4(t.read(uint2(i.p.xy)), 0, 0, 1); }\n"
"fragment float4 fs8(V i [[stage_in]], uint s [[sample_id]]) { return float4(1, float(s) / 8, 0, 1); }\n fragment void fv() {}\n";
static const char *msrc = "#include <metal_stdlib>\nusing namespace metal;\nstruct V { float4 p [[position]]; }; struct Pay { uint n; };\n"
"[[mesh]] void ms(mesh<V, void, 3, 1, topology::triangle> m) { m.set_primitive_count(1); for (uint v = 0; v < 3; v++) { V o; o.p = float4(float((v << 1) & 2) * 2 - 1, float(v & 2) * 2 - 1, 0.25, 1); m.set_vertex(v, o); m.set_index(v, v); } }\n"
"[[object]] void ob(object_data Pay &p [[payload]], mesh_grid_properties g) { p.n = 1; g.set_threadgroups_per_grid(uint3(1)); }\n";
static const C cases[] = {
#define P4 F(RGBA8Unorm)
#define BG F(BGRA8Unorm)
#define D32 F(Depth32Float)
#define DS F(Depth32Float_Stencil8)
#define S8 F(Stencil8)
#define D16 F(Depth16Unorm)
  { "ok", {P4}, 0,0,1, "f1", {P4}, .want="a0 ff0000ff/0000ffff" },
  { "okds", {P4}, DS,DS,1, "f1", {P4}, DS,DS, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75 sten0 09/03" },
  { "c.missing1", {P4,P4}, 0,0,1, "f2", {P4}, .want="a0 ff0000ff/0000ffff" },
  { "c.missing0", {P4,P4}, 0,0,1, "f2", {0,P4}, .want="a1 00ff00ff/0000ffff" },
  { "c.missing.all.depth", {P4}, D32,0,1, "f1", {0}, D32, .dtest=1, .want="depth0 0.25/0.75" },
  { "c.missing.all", {P4}, 0,0,1, "f1", {0}, .noatt=1 },
  { "c.extra1", {P4}, 0,0,1, "f1", {P4,P4}, .want="a0 ff0000ff/0000ffff a1 0000ffff/0000ffff" },
  { "c.extra1.fs2", {P4}, 0,0,1, "f2", {P4,P4}, .want="a0 ff0000ff/0000ffff a1 0000ffff/0000ffff" },
  { "c.none.in.pipe", {0}, 0,0,1, "f1", {P4}, .want="a0 0000ffff/0000ffff" },
  { "c.gap", {P4,0,P4}, 0,0,1, "f3", {P4,P4}, .want="a0 ff0000ff/0000ffff a1 0000ffff/0000ffff" },
  { "c.gap2", {P4,P4}, 0,0,1, "f3", {P4,0,P4}, .want="a0 ff0000ff/0000ffff a2 0000ffff/0000ffff" },
  { "c.eight", {P4,P4,P4,P4,P4,P4,P4,P4}, 0,0,1, "f3", {P4}, .want="a0 ff0000ff/0000ffff" },
  { "c.fmt.same", {BG}, 0,0,1, "f1", {P4}, .want="a0 ff0000ff/0000ffff" },
  { "c.fmt.srgb", {F(BGRA8Unorm_sRGB)}, 0,0,1, "f1", {BG}, .want="a0 0000ffff/ff0000ff" },
  { "c.fmt.size", {F(RGBA32Float)}, 0,0,1, "f1", {F(R8Unorm)}, .want="a0 ff/00" },
  { "c.fmt.size2", {F(R8Unorm)}, 0,0,1, "f1", {F(RGBA16Float)}, .want="a0 003c00000000003c/00000000003c003c" },
  { "c.fmt.a8", {P4}, 0,0,1, "f1", {F(A8Unorm)}, .want="a0 ff/ff" },
  { "c.fmt.a8p", {F(A8Unorm)}, 0,0,1, "f1", {P4}, .want="a0 ff0000ff/0000ffff" },
  { "c.int.float", {F(RGBA8Uint)}, 0,0,1, "fu", {P4} },
  { "c.float.int", {P4}, 0,0,1, "f1", {F(RGBA32Uint)}, .blend=1 },
  { "c.uint.sint", {F(RGBA8Uint)}, 0,0,1, "fu", {F(RGBA8Sint)} },
  { "c.dual", {P4}, 0,0,1, "fd", {P4}, .blend=2, .want="a0 ff0080ff/0000ffff" },
  { "c.dual.extra", {P4,P4}, 0,0,1, "fd", {P4,P4}, .blend=2, .want="a0 ff0080ff/0000ffff" },
  { "c.dual.missing", {P4,P4}, 0,0,1, "fd", {P4}, .blend=2, .want="a0 ff0080ff/0000ffff" },
  { "c.dual.none", {P4}, D32,0,1, "fd", {0}, D32, .blend=2 },
  { "c.dual.two", {P4,P4}, 0,0,1, "fdt", {P4,P4}, .blend=2, .want="a0 ff0080ff/0000ffff" },
  { "c.dual.two.noblend", {P4,P4}, 0,0,1, "fdt", {P4,P4}, .want="a0 ff0000ff/0000ffff" },
  { "c.dual.two.one", {P4,P4}, 0,0,1, "fdt", {P4}, .blend=2, .want="a0 ff0080ff/0000ffff" },
  { "c.dual.two.eight", {P4,P4,P4,P4,P4,P4,P4,P4}, 0,0,1, "fdt", {P4,P4,P4,P4,P4,P4,P4,P4}, .blend=2, .want="a0 ff0080ff/0000ffff" },
  { "c.fetch", {P4}, 0,0,1, "ff", {P4}, .want="a0 80008080/0000ffff" },
  { "c.fetch.missing", {P4,P4}, 0,0,1, "ff1", {P4} },
  { "c.fetch.none", {P4}, D32,0,1, "ff", {0}, D32 },
  { "c.a2c.none", {P4}, D32,0,1, "f1", {0}, D32, .a2c=1 },
  { "s.p4t1", {P4}, 0,0,4, "f1", {P4}, .want="a0 ff0000ff/0000ffff" },
  { "s.p1t4", {P4}, 0,0,1, "f1", {P4}, .tsamp=4, .res=1, .want="res0 ff0000ff/0000ffff" },
  { "s.p4t1d", {P4}, D32,0,4, "f1", {P4}, D32, .dtest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "s.p1t4d", {P4}, D32,0,1, "f1", {P4}, D32, .tsamp=4, .res=1, .dtest=1, .want="res0 ff0000ff/0000ffff" },
  { "s.p4t2", {P4}, 0,0,4, "f1", {P4}, .tsamp=2, .res=1, .want="res0 ff0000ff/0000ffff" },
  { "s.p8t4", {P4}, DS,DS,8, "fs8", {P4}, DS,DS, .tsamp=4, .res=1, .dtest=1, .stest=1, .want="res0 ff3000ff/0000ffff" },
  { "s.mixed.cd", {P4}, D32,0,1, "f1", {P4}, D32, .dsamp=4, .dtest=1, .want="a0 ff0000ff/0000ffff" },
  { "s.mixed.cd4", {P4}, D32,0,4, "f1", {P4}, D32, .tsamp=4, .dsamp=1, .res=1, .dtest=1, .want="res0 ff0000ff/0000ffff" },
  { "s.mixed.cc", {P4,P4}, 0,0,4, "f2", {P4,P4}, .tsamp=4, .tsamp1=1 },
  { "s.mixed.empty", {P4}, D32,0,0, "f1", {P4}, D32, .dsamp=4 },
  { "s.noatt", {0}, 0,0,4, "f1", {0}, .noatt=1 },
  { "s.res1", {P4}, 0,0,1, "f1", {P4}, .res=1, .want="a0 ff0000ff/0000ffff" },
  { "s.resfmt", {P4}, 0,0,4, "f1", {P4}, .tsamp=4, .res=2, .want="res0 003c00000000003c/00000000003c003c" },
  { "s.ressize", {P4}, 0,0,4, "f1", {P4}, .tsamp=4, .res=3, .want="res0 ff0000ff/0000ffff" },
  { "s.reslevel", {P4}, 0,0,4, "f1", {P4}, .tsamp=4, .res=4, .want="res0 ff0000ff/0000ffff" },
  { "s.resint", {P4}, 0,0,4, "f1", {P4}, .tsamp=4, .res=5 },
  { "s.positions", {P4}, 0,0,1, "f1", {P4}, .viewpos=4, .want="a0 ff0000ff/0000ffff" },
  { "s.positions2", {P4}, 0,0,4, "f1", {P4}, .tsamp=4, .res=1, .viewpos=2, .want="res0 ff0000ff/0000ffff" },
  { "d.pd.none", {P4}, D32,0,1, "f1", {P4}, .dtest=1, .want="a0 ff0000ff/0000ffff" },
  { "d.pds.none", {P4}, DS,DS,1, "f1", {P4}, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff" },
  { "d.none.td", {P4}, 0,0,1, "f1", {P4}, D32, .dtest=1, .want="a0 ff0000ff/0000ffff" },
  { "d.none.tds", {P4}, 0,0,1, "f1", {P4}, DS,DS, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff" },
  { "d.pds.td", {P4}, DS,DS,1, "f1", {P4}, D32, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "d.pd_s8.td", {P4}, D32,S8,1, "f1", {P4}, D32, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "d.pd.tds", {P4}, D32,0,1, "f1", {P4}, DS,DS, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75 sten0 03/03" },
  { "d.pd.ts", {P4}, D32,0,1, "f1", {P4}, 0,S8, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff stencil0 03/03" },
  { "d.ps.td", {P4}, 0,S8,1, "f1", {P4}, D32, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff" },
  { "d.ps.tds", {P4}, 0,S8,1, "f1", {P4}, DS,DS, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff sten0 09/03" },
  { "d.pds.ts", {P4}, DS,DS,1, "f1", {P4}, 0,S8, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff stencil0 09/03" },
  { "d.pds.tsofds", {P4}, DS,DS,1, "f1", {P4}, 0,DS, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff stencil0 09/03" },
  { "d.d16.d32", {P4}, D16,0,1, "f1", {P4}, D32, .dtest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "d.d32.d16", {P4}, D32,0,1, "f1", {P4}, D16, .dtest=1, .want="a0 ff0000ff/0000ffff depth0 0040/ffbf" },
  { "d.d16s8", {P4}, D16,S8,1, "f1", {P4}, D16,S8, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0040/ffbf stencil0 09/03" }, // known: Depth16Unorm with a separate Stencil8 texture loses the stencil (the GPU has no packed D16 with S8)
  { "d.pds.d16", {P4}, DS,DS,1, "f1", {P4}, D16, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0040/ffbf" },
  { "d.pds.ms.td", {P4}, DS,DS,4, "f1", {P4}, D32, .tsamp=4, .res=1, .dtest=1, .stest=1, .want="res0 ff0000ff/0000ffff" },
  { "d.ms.s8", {P4}, D32,S8,4, "f1", {P4}, D32,S8, .tsamp=4, .res=1, .dtest=1, .stest=1, .want="res0 ff0000ff/0000ffff" },
  { "d.fz.td", {P4}, DS,DS,1, "fz", {P4}, D32, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0.5/0.75" },
  { "d.fz.none", {P4}, DS,DS,1, "fz", {P4}, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff" },
  { "d.only", {0}, DS,DS,1, "fv", {0}, D32, .dtest=1, .stest=1, .want="depth0 0.25/0.75" },
  { "z.color1small", {P4,P4}, 0,0,1, "f2", {P4,P4}, .w1=16, .h1=16, .want="a0 ff0000ff/0000ffff a1 00ff00ff/0000ffff" },
  { "z.depthsmall", {P4}, D32,0,1, "f1", {P4}, D32, .dw=16, .dh=16, .dtest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "z.level", {P4,P4}, 0,0,1, "f2", {P4,P4}, .lev=2, .want="a0 ff0000ff/0000ffff a1 00ff00ff/0000ffff" },
  { "z.rtw", {P4}, 0,0,1, "f1", {P4}, .rtw=4096, .rth=4096, .want="a0 ff0000ff/0000ffff" },
  { "z.scissor", {P4}, 0,0,1, "f1", {P4}, .vp=1, .want="a0 0000ffff/ff0000ff" },
  { "z.viewport", {P4}, 0,0,1, "f1", {P4}, .vp=2, .want="a0 ff0000ff/ff0000ff", .only_named=1 }, // known: a viewport of a million pixels draws nothing
  { "z.viewport.z", {P4}, 0,0,1, "f1", {P4}, .vp=4, .want="a0 ff0000ff/ff0000ff" },
  { "z.viewport.8k", {P4}, 0,0,1, "f1", {P4}, .vp=5, .want="a0 ff0000ff/ff0000ff" },
  { "z.viewport.40k", {P4}, 0,0,1, "f1", {P4}, .vp=6, .want="a0 ff0000ff/ff0000ff" },
  { "z.viewport.1m", {P4}, 0,0,1, "f1", {P4}, .vp=7, .want="a0 ff0000ff/ff0000ff", .only_named=1 }, // known: a viewport of a million pixels draws nothing
  { "z.viewport.nan", {P4}, 0,0,1, "f1", {P4}, .vp=3, .only_named=1 },
  { "z.layers", {P4}, 0,0,1, "f1", {P4}, .sli=2, .nl=8, .wantlayer=8, .want="slice0 ff0000ff/0000ffff slice1 ff0000ff/0000ffff" },
  { "z.layers.depth", {P4}, D32,0,1, "f1", {P4}, D32, .sli=4, .nl=4, .wantlayer=4, .dtest=1, .tn=7, .want="slice0 ff0000ff/0000ffff slice3 !ff0000ff depth0 0.25/0.75 depth1 0.25/0.75" },
  { "z.layerindex", {P4}, 0,0,1, "f1", {P4}, .sli=4, .nl=2, .wantlayer=40, .want="slice0 ff0000ff/0000ffff slice3 !ff0000ff", .only_named=1 },
  { "z.layerindex1", {P4}, 0,0,1, "f1", {P4}, .sli=4, .wantlayer=40, .want="slice0 ff0000ff/0000ffff slice3 !ff0000ff", .only_named=1 },
  { "z.3d", {P4}, 0,0,1, "f1", {P4}, .only3d=8, .nl=8, .lev=2, .wantlayer=8, .want="a0 ff0000ff/0000ffff" },
  { "z.badlevel", {P4}, 0,0,1, "f1", {P4}, .lev=30, .only_named=1 },
  { "x.nousage", {P4}, D32,0,1, "f1", {P4}, D32, .usage=1, .dtest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  // Not renderable on Mac2: Metal refuses the pipeline ("is not color renderable") and its validation refuses the pass, so nothing is promised here but a finished command buffer.
  { "x.bc1", {P4}, 0,0,1, "f1", {F(BC1_RGBA)}, .only_named=1 },
  { "x.bc1.second", {P4}, 0,0,1, "f1", {P4,F(BC1_RGBA)}, .want="a0 ff0000ff/0000ffff", .only_named=1 },
  { "x.rgb9e5", {P4,P4}, 0,0,1, "f2", {P4,F(RGB9E5Float)}, .only_named=1 },
  { "x.memless", {P4}, DS,DS,4, "f1", {P4}, DS,DS, .tsamp=4, .res=1, .memless=1, .dtest=1, .stest=1, .want="res0 ff0000ff/0000ffff" },
  { "x.memless.miss", {P4,P4}, DS,DS,1, "f2", {P4}, D32, .tsamp=4, .res=1, .memless=1, .dtest=1, .stest=1, .want="res0 ff0000ff/0000ffff" },
  { "x.self", {P4}, 0,0,1, "ft", {P4}, .samp=1, .want="a0 80008080/0000ffff" },
  { "x.self.miss", {P4,P4}, DS,DS,1, "ft", {P4}, D32, .samp=1, .dtest=1, .stest=1, .want="a0 80008080/0000ffff depth0 0.25/0.75" },
  { "x.self.depth", {P4}, D32,0,1, "ftd", {P4}, D32, .samp=2, .want="a0 bf0000ff/0000ffff depth0 0.75/0.75" },
  { "x.self.depth.write", {P4}, DS,DS,1, "ftd", {P4}, D32, .samp=2, .dtest=1, .stest=1 },
  { "x.twice", {P4,P4}, 0,0,1, "f2", {P4,P4}, .twice=1 },
  { "z.layers.in", {P4}, 0,0,1, "f1", {P4}, .sli=8, .nl=8, .wantlayer=8, .want="slice0 ff0000ff/0000ffff slice7 ff0000ff/0000ffff" },
  { "z.layersafe", {P4}, 0,0,1, "f1", {P4}, .sli=41, .nl=2, .wantlayer=41, .want="slice0 ff0000ff/0000ffff slice40 !ff0000ff" }, // every index has a slice behind the two bound ones: what the GPU does with an index that is too large, without a write outside the texture
  { "z.layersafe1", {P4}, 0,0,1, "f1", {P4}, .sli=41, .wantlayer=41, .want="slice0 ff0000ff/0000ffff slice40 !ff0000ff" },
  { "x.archive", {P4}, D32,0,1, "f1", {P4}, D32, .dtest=1, .arch=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "x.archive.miss", {P4,P4}, DS,DS,1, "f2", {P4}, D32, .dtest=1, .stest=1, .arch=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "x.archive.ms", {P4,P4}, D32,0,1, "f2", {P4}, .tsamp=4, .res=1, .arch=1, .want="res0 ff0000ff/0000ffff" },
  { "m.ok", {P4}, D32,0,1, "f1", {P4}, D32, .dtest=1, .mesh=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "m.ok.ind", {P4}, D32,0,1, "f1", {P4}, D32, .dtest=1, .mesh=2, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "m.ok.obj", {P4}, D32,0,1, "f1", {P4}, D32, .dtest=1, .mesh=3, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "m.miss", {P4,P4}, DS,DS,1, "f2", {P4}, D32, .dtest=1, .stest=1, .mesh=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "m.miss.ind", {P4,P4}, DS,DS,1, "f2", {P4}, D32, .dtest=1, .stest=1, .mesh=2, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "m.miss.obj", {P4,P4}, DS,DS,1, "f2", {P4}, D32, .dtest=1, .stest=1, .mesh=3, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "m.miss.ms", {P4,P4}, D32,0,1, "f2", {P4}, .tsamp=4, .res=1, .mesh=2, .want="res0 ff0000ff/0000ffff" },
  { "p.two", {P4}, 0,0,1, "f1", {P4,P4}, D32, .second=1, .dtest=1, .want="a0 ff0000ff/0000ffff a1 00ff00ff/0000ffff depth0 0.25/0.75" },
  { "p.two.samples", {P4}, 0,0,1, "f1", {P4}, .second=2, .want="a0 ff0000ff/0000ffff" },
  { "p.par", {P4,P4}, DS,DS,1, "f2", {P4}, D32, .par=1, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
  { "p.icb", {P4,P4}, DS,DS,1, "f2", {P4}, D32, .icb=1, .dtest=1, .stest=1, .want="a0 ff0000ff/0000ffff depth0 0.25/0.75" },
};
static id<MTLDevice> d; static id<MTLLibrary> lib; static int dry;
static int usage, memless;
static id<MTLTexture> tex(int f, int w, int h, int samp, int mips, int layers, int vol) {
  MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; t.storageMode = MTLStorageModePrivate; if (usage) t.usage = MTLTextureUsageShaderRead; if (memless && samp > 1) { t.storageMode = MTLStorageModeMemoryless; t.usage = MTLTextureUsageRenderTarget; }
  t.sampleCount = samp; t.textureType = samp > 1 ? MTLTextureType2DMultisample : vol ? MTLTextureType3D : layers > 1 ? MTLTextureType2DArray : MTLTextureType2D; if (vol) t.depth = vol; else t.arrayLength = layers; t.mipmapLevelCount = mips; return [d newTextureWithDescriptor:t]; }
static int bpp(int f) { switch (f) { case F(R8Unorm): case F(A8Unorm): case S8: return 1; case D16: return 2; case F(RGBA16Float): return 8; case F(BC1_RGBA): return 0; case F(RGBA32Uint): case F(RGBA32Float): return 16; default: return 4; } }
static id<MTLRenderPipelineState> mkpipe(const C *c, const int *pf, int samp, NSError **e) {
  if (c->mesh) { MTLMeshRenderPipelineDescriptor *p = [MTLMeshRenderPipelineDescriptor new]; static id<MTLLibrary> ml; if (!ml) ml = [d newLibraryWithSource:@(msrc) options:nil error:e]; p.meshFunction = [ml newFunctionWithName:@"ms"]; if (c->mesh == 3) { p.objectFunction = [ml newFunctionWithName:@"ob"]; p.payloadMemoryLength = 4; p.maxTotalThreadgroupsPerMeshGrid = 1; }
    p.fragmentFunction = [lib newFunctionWithName:@(c->fs)]; for (int i = 0; i < 8; i++) p.colorAttachments[i].pixelFormat = pf[i]; p.depthAttachmentPixelFormat = c->pd; p.stencilAttachmentPixelFormat = c->ps; p.rasterSampleCount = samp; return [d newRenderPipelineStateWithMeshDescriptor:p options:0 reflection:nil error:e]; }
  MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new]; p.vertexFunction = [lib newFunctionWithName:c->wantlayer ? @"vsl" : @"vs"]; p.fragmentFunction = [lib newFunctionWithName:@(c->fs)];
  if (c->wantlayer) p.inputPrimitiveTopology = MTLPrimitiveTopologyClassTriangle;
  for (int i = 0; i < 8; i++) { p.colorAttachments[i].pixelFormat = pf[i]; if (c->blend && pf[i] && (c->blend == 1 || i == 0)) { MTLRenderPipelineColorAttachmentDescriptor *a = p.colorAttachments[i]; a.blendingEnabled = YES;
    a.sourceRGBBlendFactor = MTLBlendFactorOne; a.destinationRGBBlendFactor = c->blend == 2 ? MTLBlendFactorSource1Color : MTLBlendFactorOne; } }
  p.depthAttachmentPixelFormat = c->pd; p.stencilAttachmentPixelFormat = c->ps; p.rasterSampleCount = samp; p.alphaToCoverageEnabled = c->a2c; p.supportIndirectCommandBuffers = c->icb;
  if (c->arch) { NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingFormat:@"pass_misfit.%d.metalarchive", getpid()]]; MTLBinaryArchiveDescriptor *ad = [MTLBinaryArchiveDescriptor new]; id<MTLBinaryArchive> a = [d newBinaryArchiveWithDescriptor:ad error:e];
    BOOL ok = [a addRenderPipelineFunctionsWithDescriptor:p error:e] && [a serializeToURL:u error:e]; ad.url = u; a = ok ? [d newBinaryArchiveWithDescriptor:ad error:e] : nil; [[NSFileManager defaultManager] removeItemAtURL:u error:nil]; if (!a) return nil; p.binaryArchives = @[a];
    return [d newRenderPipelineStateWithDescriptor:p options:MTLPipelineOptionFailOnBinaryArchiveMiss reflection:nil error:e]; }
  return [d newRenderPipelineStateWithDescriptor:p error:e]; }
static int bad, fails;
// "slice3 !x" = the drawing must not be there. "a0 x/y depth0 z" -> " a0 x/y ", " depth0 z ": the targets whose pixels Metal defines; what is not named is only printed
static NSArray *split(NSString *w) { NSArray *p = [w componentsSeparatedByString:@" "]; NSMutableArray *r = [NSMutableArray array]; for (NSUInteger i = 0; i + 1 < p.count; i += 2) [r addObject:[NSString stringWithFormat:@" %@ %@ ", p[i], p[i + 1]]]; return r; }
static void run(const C *c) { @autoreleasepool {
  NSError *e = nil; usage = c->usage; memless = c->memless; fprintf(stderr, "case %s\n", c->n); id<MTLRenderPipelineState> s = c->psamp ? mkpipe(c, c->pf, c->psamp, &e) : nil;
  if (c->psamp && !s) { printf("case %-20s no pipeline: %s\n", c->n, e.localizedDescription.UTF8String); return; }
  int samp = c->tsamp ?: 1, W = 64, H = 64, L = c->sli ?: 1; id<MTLTexture> t[8] = {0}, r = nil; MTLRenderPassDescriptor *q = [MTLRenderPassDescriptor renderPassDescriptor]; int rf = 0;
  for (int i = 0; i < 8; i++) if (c->tf[i]) { int w = i && c->w1 ? c->w1 : W, h = i && c->h1 ? c->h1 : H, sm = i && c->tsamp1 ? c->tsamp1 : samp;
    t[i] = tex(c->tf[i], w, h, sm, c->lev && c->lev < 7 ? c->lev + 1 : 1, L, c->only3d); if (i && c->twice) t[i] = t[0]; MTLRenderPassColorAttachmentDescriptor *a = q.colorAttachments[i]; a.texture = t[i]; if (c->lev && (i || c->only3d || c->lev > 7)) a.level = c->lev;
    a.loadAction = c->load ? MTLLoadActionLoad : MTLLoadActionClear; a.clearColor = MTLClearColorMake(0, 0, 1, 1); a.storeAction = memless && sm > 1 ? MTLStoreActionDontCare : MTLStoreActionStore;
    if (c->res && !i) { rf = c->res == 2 ? F(RGBA16Float) : c->res == 5 ? F(RGBA8Uint) : c->tf[0]; r = tex(rf, c->res == 3 ? 16 : W, c->res == 3 ? 16 : H, 1, c->res == 4 ? 3 : 1, 1, 0); a.resolveTexture = r; a.resolveLevel = c->res == 4 ? 2 : 0; a.storeAction = memless ? MTLStoreActionMultisampleResolve : MTLStoreActionStoreAndMultisampleResolve; } }
  id<MTLTexture> dt = nil, st = nil; int ds = c->dsamp ?: samp, dw = c->dw ?: W, dh = c->dh ?: H, dl = c->tn ? 2 : L;
  if (c->td) { dt = tex(c->td, dw, dh, ds, 1, dl, 0); q.depthAttachment.texture = dt; q.depthAttachment.loadAction = MTLLoadActionClear; q.depthAttachment.clearDepth = 0.75; q.depthAttachment.storeAction = memless ? MTLStoreActionDontCare : MTLStoreActionStore; }
  if (c->ts) { st = c->ts == c->td ? dt : tex(c->ts, dw, dh, ds, 1, dl, 0); q.stencilAttachment.texture = st; q.stencilAttachment.loadAction = MTLLoadActionClear; q.stencilAttachment.clearStencil = 3; q.stencilAttachment.storeAction = memless ? MTLStoreActionDontCare : MTLStoreActionStore; }
  if (c->nl) q.renderTargetArrayLength = c->nl; if (c->rtw) { q.renderTargetWidth = c->rtw; q.renderTargetHeight = c->rth; } if (c->noatt) { q.renderTargetWidth = W; q.renderTargetHeight = H; q.defaultRasterSampleCount = 1; }
  if (c->viewpos) { MTLSamplePosition sp[8]; for (int i = 0; i < 8; i++) sp[i] = MTLSamplePositionMake(0.0625 + i * 0.125, 0.5); [q setSamplePositions:sp count:c->viewpos]; }
  MTLDepthStencilDescriptor *z = [MTLDepthStencilDescriptor new]; if (c->dtest) { z.depthCompareFunction = MTLCompareFunctionLess; z.depthWriteEnabled = YES; }
  if (c->stest) { MTLStencilDescriptor *f = [MTLStencilDescriptor new]; f.depthStencilPassOperation = MTLStencilOperationReplace; z.frontFaceStencil = z.backFaceStencil = f; } id<MTLDepthStencilState> zs = [d newDepthStencilStateWithDescriptor:z];
  id<MTLCommandBuffer> k = [[d newCommandQueue] commandBuffer]; id<MTLParallelRenderCommandEncoder> pe = c->par ? [k parallelRenderCommandEncoderWithDescriptor:q] : nil;
  id<MTLRenderCommandEncoder> x = pe ? [pe renderCommandEncoder] : [k renderCommandEncoderWithDescriptor:q];
  if (x) { [x setDepthStencilState:zs]; [x setStencilReferenceValue:9];
    if (s) { [x setRenderPipelineState:s]; if (c->samp) [x setFragmentTexture:c->samp == 1 ? t[0] : dt atIndex:0];
      if (!c->vp) [x setScissorRect:(MTLScissorRect){0, 0, 8, 64}];
      if (c->vp == 1) [x setScissorRect:(MTLScissorRect){8, 8, 1000000, 1000000}];
      if (c->vp == 2) [x setViewport:(MTLViewport){-1e6, -1e6, 1e8, 1e8, -5, 5}];
      if (c->vp >= 4) { double g[] = { 64, 8192, 40000, 1e6 }, w = g[c->vp - 4]; [x setViewport:(MTLViewport){c->vp == 4 ? 0 : -w / 4, c->vp == 4 ? 0 : -w / 4, w, w, c->vp == 4 ? -5 : 0, c->vp == 4 ? 5 : 1}]; }
      if (c->vp == 3) [x setViewport:(MTLViewport){NAN, 0, INFINITY, 0, NAN, NAN}];
      if (c->mesh == 2) { id<MTLBuffer> ib = [d newBufferWithLength:16 options:0]; memcpy(ib.contents, (uint32_t[]){1, 1, 1}, 12); [x drawMeshThreadgroupsWithIndirectBuffer:ib indirectBufferOffset:0 threadsPerObjectThreadgroup:MTLSizeMake(1, 1, 1) threadsPerMeshThreadgroup:MTLSizeMake(1, 1, 1)]; }
      else if (c->mesh) [x drawMeshThreadgroups:MTLSizeMake(1, 1, 1) threadsPerObjectThreadgroup:MTLSizeMake(1, 1, 1) threadsPerMeshThreadgroup:MTLSizeMake(1, 1, 1)];
      else if (c->icb) { MTLIndirectCommandBufferDescriptor *b = [MTLIndirectCommandBufferDescriptor new]; b.commandTypes = MTLIndirectCommandTypeDraw; b.inheritPipelineState = NO; b.inheritBuffers = YES;
        id<MTLIndirectCommandBuffer> ib = [d newIndirectCommandBufferWithDescriptor:b maxCommandCount:1 options:0]; id<MTLIndirectRenderCommand> g = [ib indirectRenderCommandAtIndex:0]; [g setRenderPipelineState:s]; [g drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:0]; [x executeCommandsInBuffer:ib withRange:NSMakeRange(0, 1)]; }
      else [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:c->wantlayer ?: 1];
      if (c->second) { int pf2[8] = { c->pf[0], c->second == 1 ? P4 : 0 }; C c2 = *c; if (c->second == 1) { c2.pd = c->td; c2.fs = "f2"; } id<MTLRenderPipelineState> s2 = mkpipe(&c2, pf2, c->second == 2 ? 4 : 1, &e);
        [x setScissorRect:(MTLScissorRect){0, 0, 4, 64}]; if (s2) { [x setRenderPipelineState:s2]; [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } [x setRenderPipelineState:s]; [x setScissorRect:(MTLScissorRect){0, 0, 2, 64}]; [x drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; } }
    [x endEncoding]; [pe endEncoding]; }
  id<MTLBuffer> b = [d newBufferWithLength:64 * 64 * 16 * 12 options:MTLResourceStorageModeShared]; memset(b.contents, 0xAB, b.length); NSUInteger o = 0; id<MTLBlitCommandEncoder> y = [k blitCommandEncoder]; NSMutableString *out = [NSMutableString string]; struct { const char *n; int i, bp; NSUInteger o; } rd[40]; int nr = 0;
  for (int i = 0; i < 11; i++) { id<MTLTexture> u = i < 8 ? t[i] : i == 8 ? dt : i == 9 ? st : r; int f = i < 8 ? c->tf[i] : i == 8 ? c->td : i == 9 ? c->ts : rf; if (!u || u.sampleCount > 1 || !bpp(f)) continue; int lv = i == 10 ? (c->res == 4 ? 2 : 0) : i < 8 && (i || c->only3d) && c->lev && c->lev < 7 ? c->lev : 0;
    int w = MAX(1, (int)u.width >> lv), h = MAX(1, (int)u.height >> lv), bp = i == 9 ? 1 : bpp(f), ns = u.textureType == MTLTextureType3D ? 1 : MIN(2, (int)u.arrayLength);
    for (int j = 0; j < ns; j++) { int sl = j ? (int)u.arrayLength - 1 : 0; NSUInteger rb = (w * bp + 255) & ~255; [y copyFromTexture:u sourceSlice:sl sourceLevel:lv sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:b destinationOffset:o destinationBytesPerRow:rb destinationBytesPerImage:rb * h options:f != DS ? 0 : i == 9 ? MTLBlitOptionStencilFromDepthStencil : MTLBlitOptionDepthFromDepthStencil];
      rd[nr].n = i < 8 ? (L > 1 ? "slice" : "a") : i == 8 ? "depth" : i == 9 ? (st == dt ? "sten" : "stencil") : "res"; rd[nr].i = i < 8 && L == 1 ? i : sl; rd[nr].bp = bp; rd[nr].o = o + rb * MIN(12, h - 1); o += rb * h; nr++; } }
  [y endEncoding]; [k commit]; [k waitUntilCompleted];
  if (!dry) for (int i = 0; i < nr; i++) { const unsigned char *g = (unsigned char *)b.contents + rd[i].o; [out appendFormat:@" %s%d ", rd[i].n, rd[i].i]; for (int m = 0; m < 2; m++) { const unsigned char *v = g + (m ? 12 : 1) * rd[i].bp; if (!strcmp(rd[i].n, "depth") && rd[i].bp == 4) [out appendFormat:@"%g", *(float *)v]; else for (int n = 0; n < rd[i].bp; n++) [out appendFormat:@"%02x", v[n]]; if (!m) [out appendString:@"/"]; } }
  int ok = k.status == 4; if (!dry && c->want) for (NSString *one in split(@(c->want))) ok &= [one containsString:@"!"] ? ![out containsString:[[one stringByReplacingOccurrencesOfString:@"!" withString:@""] stringByReplacingCharactersInRange:NSMakeRange(one.length - 2, 1) withString:@"/"]] : [[out stringByAppendingString:@" "] containsString:one];
  printf("%s %-20s status %ld %s |%s%s%s\n", dry ? "case" : ok ? "PASS" : "FAIL", c->n, (long)k.status, k.error ? k.error.localizedDescription.UTF8String : "", out.UTF8String, dry || ok ? "" : " | expected ", dry || ok ? "" : c->want ?: "status 4"); fflush(stdout); fprintf(stderr, "end %s status %ld\n", c->n, (long)k.status); bad |= k.status != 4; fails += !ok; } }
int main(int n, char **v) { @autoreleasepool {
  setvbuf(stdout, NULL, _IOLBF, 0); d = MTLCreateSystemDefaultDevice(); NSError *e = nil; dry = n > 1 && !strcmp(v[1], "dry");
  int plain = n == 1; if (!dry && !plain && (n < 3 || strcmp(v[1], "gpu"))) { printf("refused: dry, or gpu with the names of cases that are proved good\n"); return 2; }
  if (dry) { setenv("XG_DRY_RUN", "1", 1); id<MTLBuffer> f = [d newBufferWithLength:256 options:MTLResourceStorageModeShared]; memset(f.contents, 0xAB, 256); id<MTLCommandBuffer> g = [[d newCommandQueue] commandBuffer];
    id<MTLBlitCommandEncoder> h = [g blitCommandEncoder]; [h fillBuffer:f range:NSMakeRange(0, 256) value:7]; [h endEncoding]; [g commit]; [g waitUntilCompleted];
    if (*(unsigned char *)f.contents != 0xAB) { printf("refused: this Mesa executes in spite of XG_DRY_RUN\n"); return 3; } fprintf(stderr, "DRY RUN PROVED\n"); }
  lib = [d newLibraryWithSource:@(src) options:nil error:&e]; if (!lib) { printf("no library: %s\n", e.localizedDescription.UTF8String); return 1; }
  for (unsigned i = 0; i < sizeof cases / sizeof *cases; i++) { const C *c = &cases[i]; int sel = plain ? (c->pd == c->td && c->ps == c->ts && c->n[0] != 'd' && !c->only_named) : n < 3; for (int j = 2; j < n; j++) sel |= !strcmp(v[j], cases[i].n); if (sel) run(&cases[i]); if (bad && !dry) return 1; }
  return fails != 0; } }
