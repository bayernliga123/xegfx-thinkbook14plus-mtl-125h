import Foundation
import Foundation
import Metal
import MetalPerformanceShaders

let dev = MTLCreateSystemDefaultDevice()!
let q = dev.makeCommandQueue()!
var npass = 0, nfail = 0
let only = Set(CommandLine.arguments.dropFirst())
func say(_ s: String) { print(s); fflush(stdout) }
func report(_ name: String, _ ok: Bool, _ info: String = "") { if ok { npass += 1 } else { nfail += 1 }; say("\(ok ? "PASS" : "FAIL") \(name) \(info)") }
func test(_ name: String, _ f: () -> Void) { if !only.isEmpty && !only.contains(name) { return }; say("RUN \(name)"); autoreleasepool(invoking: f) }
func done() { say("DONE \(npass) pass, \(nfail) fail") }
func cmp(_ name: String, _ got: [Float], _ want: [Float], _ tol: Float = 1e-3, _ sel: ((Int)->Bool)? = nil) {
  if got.count != want.count { report(name, false, "count \(got.count) != \(want.count)"); return }
  var n = 0, worst: Float = 0, at = -1, tot = 0
  for i in 0..<got.count { if let s = sel, !s(i) { continue }; tot += 1
    let g = got[i], w = want[i]; var d = abs(g - w); if g.isNaN != w.isNaN { d = .infinity }; if g == w { d = 0 }
    let lim = tol * max(1, abs(w)); if d > lim { n += 1; if d >= worst { worst = d; at = i } } }
  report(name, n == 0 && tot > 0, n == 0 ? "n=\(tot)" : "bad \(n)/\(tot) worst \(worst) at \(at) got \(got[at]) want \(want[at])")
}
// run a command buffer and check it
@discardableResult func run(_ name: String, _ f: (MTLCommandBuffer) -> Void) -> Bool {
  let cb = q.makeCommandBuffer()!; f(cb); cb.commit(); cb.waitUntilCompleted()
  if cb.status != .completed { report(name, false, "command buffer status \(cb.status.rawValue) \(cb.error?.localizedDescription ?? "")"); return false }
  return true
}
// MPSImage float32, data in H x W x C order
func img(_ w: Int, _ h: Int, _ c: Int, _ data: [Float]? = nil) -> MPSImage {
  let d = MPSImageDescriptor(channelFormat: .float32, width: w, height: h, featureChannels: c)
  d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .shared
  let i = MPSImage(device: dev, imageDescriptor: d)
  var v = data ?? [Float](repeating: -777, count: w*h*c)
  precondition(v.count == w*h*c)
  v.withUnsafeMutableBytes { i.writeBytes($0.baseAddress!, dataLayout: .HeightxWidthxFeatureChannels, imageIndex: 0) }
  return i
}
func read(_ i: MPSImage) -> [Float] {
  var v = [Float](repeating: -888, count: i.width*i.height*i.featureChannels)
  v.withUnsafeMutableBytes { i.readBytes($0.baseAddress!, dataLayout: .HeightxWidthxFeatureChannels, imageIndex: 0) }
  return v
}
func tex(_ w: Int, _ h: Int, _ data: [Float]? = nil, _ mips: Int = 1) -> MTLTexture {
  let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: w, height: h, mipmapped: false)
  d.usage = [.shaderRead, .shaderWrite, .pixelFormatView]; d.mipmapLevelCount = mips; d.storageMode = .shared
  let t = dev.makeTexture(descriptor: d)!
  var v = data ?? [Float](repeating: -777, count: w*h)
  t.replace(region: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0, withBytes: &v, bytesPerRow: 4*w)
  return t
}
func read(_ t: MTLTexture, _ level: Int = 0) -> [Float] {
  let w = max(1, t.width >> level), h = max(1, t.height >> level)
  var v = [Float](repeating: -888, count: w*h)
  t.getBytes(&v, bytesPerRow: 4*w, from: MTLRegionMake2D(0,0,w,h), mipmapLevel: level)
  return v
}
func buf(_ v: [Float]) -> MTLBuffer { dev.makeBuffer(bytes: v, length: max(4, v.count*4), options: .storageModeShared)! }
func floats(_ b: MTLBuffer, _ n: Int, _ off: Int = 0) -> [Float] { Array(UnsafeBufferPointer(start: b.contents().advanced(by: off).assumingMemoryBound(to: Float.self), count: n)) }
struct RNG { var s: UInt64; init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
  mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
  mutating func f(_ lo: Float = -1, _ hi: Float = 1) -> Float { lo + (hi - lo) * Float(next() % 100000) / 100000 }
  mutating func array(_ n: Int, _ lo: Float = -1, _ hi: Float = 1) -> [Float] { (0..<n).map { _ in f(lo, hi) } } }
func half(_ h: UInt16) -> Float { let s: Float = h & 0x8000 != 0 ? -1 : 1, e = Int((h >> 10) & 31), m = Float(h & 1023)
  if e == 31 { return m == 0 ? s * .infinity : .nan }; if e == 0 { return s * m * pow(2, -24) }; return s * (1 + m/1024) * pow(2, Float(e-15)) }
