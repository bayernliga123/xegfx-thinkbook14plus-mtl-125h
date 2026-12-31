import Foundation
import Metal
let src = """
#include <metal_stdlib>
using namespace metal;
struct VO { float4 p [[position]]; };
vertex VO v(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p*2-1, 0, 1) }; }
struct O { float4 c [[color(0)]]; uint m [[sample_mask]]; };
fragment O fconst() { return { float4(1), 3u }; }
fragment O funi(constant uint &m [[buffer(0)]]) { return { float4(1), m }; }
struct WO { float4 c; }; struct O2 { float4 c [[color(0)]]; uint m [[sample_mask]]; };
fragment O2 fand(uint inm [[sample_mask]]) { return { float4(1), inm & 3u }; }
fragment O fpos(VO in [[stage_in]]) { return { float4(1), in.p.x < 32 ? 1u : 7u }; }
fragment float4 fplain() { return float4(1); }
fragment O fzero() { return { float4(1), 0u }; }
"""
let lib = try! dev.makeLibrary(source: src, options: nil)
func draw(_ fname: String, _ samples: Int, _ mask: UInt32 = 3) -> [UInt8] {
  let d = MTLRenderPipelineDescriptor(); d.vertexFunction = lib.makeFunction(name: "v"); d.fragmentFunction = lib.makeFunction(name: fname); d.colorAttachments[0].pixelFormat = .rgba8Unorm; d.rasterSampleCount = samples
  if fname == "fplain" { say("responds setSampleMask \(d.responds(to: NSSelectorFromString("setSampleMask:"))) coverage \(d.responds(to: NSSelectorFromString("setSampleCoverage:")))"); if d.responds(to: NSSelectorFromString("setSampleMask:")) { d.setValue(NSNumber(value: mask), forKey: "sampleMask"); say("now \(d.value(forKey: "sampleMask")!)") } }
  let p = try! dev.makeRenderPipelineState(descriptor: d)
  let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 64, height: 64, mipmapped: false); td.usage = [.renderTarget]; let t = dev.makeTexture(descriptor: td)!
  let rp = MTLRenderPassDescriptor(); rp.colorAttachments[0].texture = t; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .store
  if samples > 1 { td.textureType = .type2DMultisample; td.sampleCount = samples; td.storageMode = .private; rp.colorAttachments[0].texture = dev.makeTexture(descriptor: td)!; rp.colorAttachments[0].resolveTexture = t; rp.colorAttachments[0].storeAction = .multisampleResolve }
  run(fname) { cb in let e = cb.makeRenderCommandEncoder(descriptor: rp)!; e.setRenderPipelineState(p); var m = mask; e.setFragmentBytes(&m, length: 4, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); e.endEncoding() }
  var out = [UInt8](repeating: 0, count: 64*64*4); t.getBytes(&out, bytesPerRow: 256, from: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0); return out
}
func chk(_ n: String, _ a: [UInt8], _ want: (Int)->Int) { var bad = 0, first = ""; for i in 0..<4096 { if abs(Int(a[4*i]) - want(i%64)) > 1 { if bad == 0 { first = "got \(a[4*i]) want \(want(i%64))" }; bad += 1 } }; report(n, bad == 0, "\(bad) \(first)") }
for s in [1,2,4,8] where dev.supportsTextureSampleCount(s) {
  test("const\(s)") { chk("sample_mask_const_\(s)x", draw("fconst", s)) { _ in s == 1 ? 255 : min(2,s)*255/s } }
  test("uniform\(s)") { chk("sample_mask_uniform_\(s)x", draw("funi", s, 1)) { _ in s == 1 ? 255 : (255 + s/2)/s } }
  test("and\(s)") { chk("sample_mask_and_in_\(s)x", draw("fand", s)) { _ in s == 1 ? 255 : min(2,s)*255/s } }
  test("pos\(s)") { chk("sample_mask_pos_\(s)x", draw("fpos", s)) { x in s == 1 ? 255 : x < 32 ? (255 + s/2)/s : min(3,s)*255/s } }
  test("zero\(s)") { chk("sample_mask_zero_\(s)x", draw("fzero", s)) { _ in 0 } }
}
for s in [2,4] { test("spi\(s)") { chk("pipeline_sampleMask_spi_\(s)x", draw("fplain", s, 1)) { _ in (255 + s/2)/s } } }
done()
