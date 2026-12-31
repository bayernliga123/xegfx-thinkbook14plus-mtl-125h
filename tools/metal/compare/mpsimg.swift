import Foundation
import Metal
import MetalPerformanceShaders
var r = RNG(7)
let W = 37, H = 23
let src = (0..<W*H).map { _ in Float(Int(r.next() % 256)) }
func at(_ a: [Float], _ w: Int, _ h: Int, _ x: Int, _ y: Int) -> Float { x < 0 || y < 0 || x >= w || y >= h ? 0 : a[y*w+x] }
let inner: (Int)->Bool = { i in let x = i % W, y = i / W; return x > 2 && y > 2 && x < W-3 && y < H-3 }
func unary(_ k: MPSUnaryImageKernel, _ s: MTLTexture, _ d: MTLTexture, _ n: String) { run(n) { k.encode(commandBuffer: $0, sourceTexture: s, destinationTexture: d) } }

test("laplacian") {
  let k = MPSImageLaplacian(device: dev); let d = tex(W,H); unary(k, tex(W,H,src), d, "laplacian")
  var w = [Float](); for y in 0..<H { for x in 0..<W { w.append(at(src,W,H,x-1,y)+at(src,W,H,x+1,y)+at(src,W,H,x,y-1)+at(src,W,H,x,y+1)-4*at(src,W,H,x,y)) } }
  cmp("laplacian", read(d), w, 1e-4, inner)
}
for (n, k) in [("reduceRowMax", MPSImageReduceRowMax(device: dev) as MPSImageReduceUnary), ("reduceRowMin", MPSImageReduceRowMin(device: dev)), ("reduceRowSum", MPSImageReduceRowSum(device: dev)), ("reduceRowMean", MPSImageReduceRowMean(device: dev))] {
  test(n) { let d = tex(1,H); unary(k, tex(W,H,src), d, n)
    let w: [Float] = (0..<H).map { y in let row = Array(src[y*W..<(y+1)*W]); if n.hasSuffix("Max") { return row.max()! }; if n.hasSuffix("Min") { return row.min()! }; let s = row.reduce(0,+); return n.hasSuffix("Sum") ? s : s/Float(W) }
    cmp(n, read(d), w, 1e-4) }
}
for (n, k) in [("reduceColumnMax", MPSImageReduceColumnMax(device: dev) as MPSImageReduceUnary), ("reduceColumnMin", MPSImageReduceColumnMin(device: dev)), ("reduceColumnSum", MPSImageReduceColumnSum(device: dev)), ("reduceColumnMean", MPSImageReduceColumnMean(device: dev))] {
  test(n) { let d = tex(W,1); unary(k, tex(W,H,src), d, n)
    let w: [Float] = (0..<W).map { x in let col = (0..<H).map { src[$0*W+x] }; if n.hasSuffix("Max") { return col.max()! }; if n.hasSuffix("Min") { return col.min()! }; let s = col.reduce(0,+); return n.hasSuffix("Sum") ? s : s/Float(H) }
    cmp(n, read(d), w, 1e-4) }
}
test("normalizedHistogram") {
  var info = MPSImageHistogramInfo(numberOfHistogramEntries: 256, histogramForAlpha: false, minPixelValue: vector_float4(0,0,0,0), maxPixelValue: vector_float4(1,1,1,1))
  let k = MPSImageNormalizedHistogram(device: dev, histogramInfo: &info)
  // unorm8 source spanning 40..200: normalised histogram stretches min..max over the bins
  let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: W, height: H, mipmapped: false); let t = dev.makeTexture(descriptor: d)!
  let bytes: [UInt8] = (0..<W*H).map { UInt8(40 + $0 % 161) }; bytes.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0,0,W,H), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: W) }
  let size = k.histogramSize(forSourceFormat: .r8Unorm); let b = dev.makeBuffer(length: size, options: .storageModeShared)!; memset(b.contents(), 0xff, size)
  let mm = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 2, height: 1, mipmapped: false); mm.usage = [.shaderRead,.shaderWrite]; let mt = dev.makeTexture(descriptor: mm)!
  run("minmax") { MPSImageStatisticsMinAndMax(device: dev).encode(commandBuffer: $0, sourceTexture: t, destinationTexture: mt) }
  run("normalizedHistogram") { k.encode(to: $0, sourceTexture: t, minmaxTexture: mt, histogram: b, histogramOffset: 0) }
  let p = b.contents().assumingMemoryBound(to: UInt32.self); let n = size/4; var sum = 0; for i in 0..<min(n,256) { sum += Int(p[i]) }
  report("normalizedHistogram", sum == W*H && p[0] > 0 && p[255] > 0, "sum \(sum) want \(W*H) first \(p[0]) last \(p[255])")
}
test("pyramidGaussian") {
  let k = MPSImageGaussianPyramid(device: dev); k.edgeMode = .clamp
  var t = tex(64,64,[Float](repeating: 5, count: 4096), 7)
  run("pyramidGaussian") { cb in _ = k.encode(commandBuffer: cb, inPlaceTexture: &t, fallbackCopyAllocator: nil) }
  for l in 1...6 { cmp("pyramidGaussian_const_l\(l)", read(t,l), [Float](repeating: 5, count: (64>>l)*(64>>l)), 1e-4) }
  var t2 = tex(64,64,(0..<4096).map { Float($0 % 64) }, 2)
  run("pyramidGaussian2") { cb in _ = k.encode(commandBuffer: cb, inPlaceTexture: &t2, fallbackCopyAllocator: nil) }
  let g = read(t2,1); cmp("pyramidGaussian_ramp", g, (0..<1024).map { Float(2*($0 % 32)) }, 0.02, { let x = $0 % 32; return x > 1 && x < 30 })
}
test("pyramidLaplacian") {
  let n = 64; let g = tex(n,n,[Float](repeating: 3, count: n*n), 7)
  let gk = MPSImageGaussianPyramid(device: dev); gk.edgeMode = .clamp; var gv = g
  run("pyrL0") { cb in _ = gk.encode(commandBuffer: cb, inPlaceTexture: &gv, fallbackCopyAllocator: nil) }
  let lap = tex(n,n,nil,7); let wt: [Float] = [1,4,6,4,1].flatMap { a in [1,4,6,4,1].map { b in Float(a*b)*4/256 } }
  let lk = MPSImageLaplacianPyramidSubtract(device: dev, kernelWidth: 5, kernelHeight: 5, weights: wt); lk.edgeMode = .clamp
  run("pyrL1") { lk.encode(commandBuffer: $0, sourceTexture: g, destinationTexture: lap) }
  let lv = read(lap,0); say("lap interior \(lv[32*n+32])")
  cmp("pyramidLaplacianSub_const", lv, [Float](repeating: 0, count: n*n), 1e-3, { let x = $0 % n, y = $0 / n; return x > 4 && y > 4 && x < n-5 && y < n-5 })
  let back = tex(n,n,nil,7); let ak = MPSImageLaplacianPyramidAdd(device: dev, kernelWidth: 5, kernelHeight: 5, weights: wt); ak.edgeMode = .clamp
  var z = [Float](repeating: 3, count: 1); for l in 0..<7 { let s = max(1,n>>l); let zz = [Float](repeating: l == 6 ? 3 : 0, count: s*s); back.replace(region: MTLRegionMake2D(0,0,s,s), mipmapLevel: l, withBytes: zz, bytesPerRow: 4*s) }; _ = z; z = []
  var three: Float = 3; lap.replace(region: MTLRegionMake2D(0,0,1,1), mipmapLevel: 6, withBytes: &three, bytesPerRow: 4)
  run("pyrL2") { ak.encode(commandBuffer: $0, sourceTexture: lap, destinationTexture: back) }
  cmp("pyramidLaplacianAdd_const", read(back,0), [Float](repeating: 3, count: n*n), 1e-3, { let x = $0 % n, y = $0 / n; return x > 8 && y > 8 && x < n-9 && y < n-9 })
}
test("scaleBilinear") {
  let k = MPSImageBilinearScale(device: dev); k.edgeMode = .clamp; let d = tex(64,16)
  unary(k, tex(32,8,(0..<256).map { Float($0 % 32) }), d, "scaleBilinear")
  cmp("scaleBilinear", read(d), (0..<1024).map { Float($0 % 64) * 0.5 - 0.25 }, 0.01, { let x = $0 % 64; return x > 0 && x < 63 })
}
test("scaleLanczos") {
  let k = MPSImageLanczosScale(device: dev); k.edgeMode = .clamp
  for (w,h) in [(64,16),(19,5),(100,100),(1,1)] { let d = tex(w,h); unary(k, tex(32,8,[Float](repeating: 7, count: 256)), d, "scaleLanczos"); cmp("scaleLanczos_const_\(w)x\(h)", read(d), [Float](repeating: 7, count: w*h), 1e-3) }
}
test("canny") {
  let k = MPSImageCanny(device: dev); let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 64, height: 64, mipmapped: false); d.usage = [.shaderRead,.shaderWrite]
  let s = dev.makeTexture(descriptor: d)!, o = dev.makeTexture(descriptor: d)!
  let px: [UInt8] = (0..<4096).map { $0 % 64 < 32 ? 0 : 255 }; px.withUnsafeBytes { s.replace(region: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 64) }
  run("canny") { k.encode(commandBuffer: $0, sourceTexture: s, destinationTexture: o) }
  var out = [UInt8](repeating: 9, count: 4096); out.withUnsafeMutableBytes { o.getBytes($0.baseAddress!, bytesPerRow: 64, from: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0) }
  var cols = Set<Int>(), n = 0; for y in 8..<56 { for x in 0..<64 where out[y*64+x] > 127 { cols.insert(x); n += 1 } }
  report("canny", n >= 44 && n <= 100 && cols.allSatisfy { ($0 >= 29 && $0 <= 34) || $0 == 63 }, "edge pixels \(n) columns \(cols.sorted())")
}
test("findKeypoints") {
  let info = MPSImageKeypointRangeInfo(maximumKeypoints: 100, minimumThresholdValue: 0.5)
  var i = info; let k = MPSImageFindKeypoints(device: dev, info: &i)
  let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 64, height: 64, mipmapped: false); d.usage = [.shaderRead]
  let s = dev.makeTexture(descriptor: d)!; var px = [UInt8](repeating: 0, count: 4096); let pts = [(3,4),(10,4),(63,63),(0,0),(31,32)]; for (x,y) in pts { px[y*64+x] = 255 }
  px.withUnsafeBytes { s.replace(region: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: 64) }
  let cnt = dev.makeBuffer(length: 4, options: .storageModeShared)!, kp = dev.makeBuffer(length: 100*8, options: .storageModeShared)!
  var reg = MTLRegionMake2D(0,0,64,64)
  run("findKeypoints") { k.encode(to: $0, sourceTexture: s, regions: &reg, numberOfRegions: 1, keypointCount: cnt, keypointCountBufferOffset: 0, keypointDataBuffer: kp, keypointDataBufferOffset: 0) }
  let n = Int(cnt.contents().load(as: UInt32.self))
  var got = Set<String>(); for j in 0..<min(n,100) { let c = kp.contents().advanced(by: j*8).assumingMemoryBound(to: UInt16.self); got.insert("\(c[0]),\(c[1])") }
  report("findKeypoints", n == 5 && got == Set(pts.map { "\($0.0),\($0.1)" }), "n \(n) \(got.sorted())")
}
test("imageCopyToMatrix") {
  let w = 5, h = 4, c = 8; let data = (0..<w*h*c).map { Float($0) }
  let d = MPSMatrixDescriptor(dimensions: 1, columns: w*h*c, rowBytes: 4*w*h*c, dataType: .float32)
  let b = dev.makeBuffer(length: 4*w*h*c, options: .storageModeShared)!
  let k = MPSImageCopyToMatrix(device: dev, dataLayout: .HeightxWidthxFeatureChannels); let s = img(w,h,c,data)
  run("imageCopyToMatrix") { k.encode(commandBuffer: $0, sourceImage: s, destinationMatrix: MPSMatrix(buffer: b, descriptor: d)) }
  cmp("imageCopyToMatrix", floats(b, w*h*c), data)
  let o = img(w,h,c); let k2 = MPSMatrixCopyToImage(device: dev, dataLayout: .HeightxWidthxFeatureChannels)
  run("matrixCopyToImage") { k2.encode(commandBuffer: $0, sourceMatrix: MPSMatrix(buffer: b, descriptor: d), destinationImage: o) }
  cmp("matrixCopyToImage", read(o), data)
}
test("temporaryImage") {
  let desc = MPSImageDescriptor(channelFormat: .float32, width: 16, height: 16, featureChannels: 8)
  let a = img(16,16,8,(0..<2048).map { Float($0) }), o = img(16,16,8)
  let n = MPSCNNNeuron(device: dev, neuronDescriptor: MPSNNNeuronDescriptor.cnnNeuronDescriptor(with: .linear, a: 2, b: 1))
  run("temporaryImage") { cb in let t = MPSTemporaryImage(commandBuffer: cb, imageDescriptor: desc); n.encode(commandBuffer: cb, sourceImage: a, destinationImage: t); n.encode(commandBuffer: cb, sourceImage: t, destinationImage: o) }
  cmp("temporaryImage", read(o), (0..<2048).map { Float(4*$0+3) })
}
test("temporalAA") {
  if #available(macOS 14.0, *) {
  func rgba(_ f: MTLPixelFormat) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: 64, height: 64, mipmapped: false); d.usage = [.shaderRead,.shaderWrite]; return dev.makeTexture(descriptor: d)! }
  func fill(_ t: MTLTexture, _ v: SIMD4<Float>) { var a = [SIMD4<Float>](repeating: v, count: 4096); t.replace(region: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0, withBytes: &a, bytesPerRow: 1024) }
  let cur = rgba(.rgba32Float), prev = rgba(.rgba32Float), mv = rgba(.rgba32Float), depth = rgba(.rgba32Float), out = rgba(.rgba32Float)
  fill(cur, [0.25,0.5,0.75,1]); fill(prev, [0.25,0.5,0.75,1]); fill(mv, [0,0,0,0]); fill(depth, [0.5,0,0,0])
  let k = MPSTemporalAA(device: dev)
  run("temporalAA") { k.encode(to: $0, sourceTexture: cur, previousTexture: prev, destinationTexture: out, motionVectorTexture: mv, depthTexture: depth) }
  var o = [SIMD4<Float>](repeating: .zero, count: 4096); out.getBytes(&o, bytesPerRow: 1024, from: MTLRegionMake2D(0,0,64,64), mipmapLevel: 0)
  cmp("temporalAA", o.flatMap { [$0.x,$0.y,$0.z] }, (0..<4096).flatMap { _ in [Float(0.25),0.5,0.75] }, 0.01)
  }
}
test("svgf") {
  if #available(macOS 14.0, *) {
  let n = 64
  func t(_ f: MTLPixelFormat) -> MTLTexture { let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: n, height: n, mipmapped: false); d.usage = [.shaderRead,.shaderWrite]; d.storageMode = .shared; return dev.makeTexture(descriptor: d)! }
  let s = t(.rgba32Float), dn = t(.rgba32Float), mv = t(.rg32Float)
  var a = [SIMD4<Float>](repeating: [0.5,0.25,0.125,1], count: n*n); s.replace(region: MTLRegionMake2D(0,0,n,n), mipmapLevel: 0, withBytes: &a, bytesPerRow: n*16)
  var g = [SIMD4<Float>](repeating: [Float(Double(ProcessInfo.processInfo.environment["Z"] ?? "1")!),0,0,1], count: n*n); dn.replace(region: MTLRegionMake2D(0,0,n,n), mipmapLevel: 0, withBytes: &g, bytesPerRow: n*16)
  var z = [SIMD2<Float>](repeating: .zero, count: n*n); mv.replace(region: MTLRegionMake2D(0,0,n,n), mipmapLevel: 0, withBytes: &z, bytesPerRow: n*8)
  let svgf = MPSSVGF(device: dev)
  let den = MPSSVGFDenoiser(SVGF: svgf, textureAllocator: MPSSVGFDefaultTextureAllocator(device: dev))
  var out: MTLTexture? = nil
  for _ in 0..<2 { run("svgf") { cb in out = den.encode(commandBuffer: cb, sourceTexture: s, motionVectorTexture: mv, depthNormalTexture: dn, previousDepthNormalTexture: dn) } }
  guard let o = out else { report("svgf", false, "no texture"); return }
  let blit = t(o.pixelFormat == .rgba32Float ? .rgba32Float : o.pixelFormat)
  run("svgfb") { let e = $0.makeBlitCommandEncoder()!; e.copy(from: o, to: blit); e.endEncoding() }
  if o.pixelFormat == .rgba16Float { var v = [UInt16](repeating: 0, count: n*n*4); blit.getBytes(&v, bytesPerRow: n*8, from: MTLRegionMake2D(0,0,n,n), mipmapLevel: 0)
    cmp("svgf", (0..<n*n).flatMap { [half(v[4*$0]),half(v[4*$0+1]),half(v[4*$0+2])] }, (0..<n*n).flatMap { _ in [Float(0.5),0.25,0.125] }, 0.01) }
  else { var v = [SIMD4<Float>](repeating: .zero, count: n*n); blit.getBytes(&v, bytesPerRow: n*16, from: MTLRegionMake2D(0,0,n,n), mipmapLevel: 0)
    cmp("svgf", v.flatMap { [$0.x,$0.y,$0.z] }, (0..<n*n).flatMap { _ in [Float(0.5),0.25,0.125] }, 0.01) }
  }
}
done()
