import Foundation
import Metal
import MetalPerformanceShaders
var r = RNG(11)
let W = 13, H = 9, C = 12, N = W*H*C
let A = r.array(N, -3, 3), B = r.array(N, 0.5, 3)
func idx(_ x: Int, _ y: Int, _ c: Int, _ w: Int = W, _ cc: Int = C) -> Int { (y*w+x)*cc+c }
func unary(_ n: String, _ k: MPSCNNKernel, _ s: MPSImage, _ d: MPSImage) -> [Float] { run(n) { k.encode(commandBuffer: $0, sourceImage: s, destinationImage: d) }; return read(d) }

let neurons: [(String, MPSCNNNeuronType, Float, Float, Float, (Float)->Float)] = [
 ("relu", .reLU, 0.25, 0, 0, { $0 >= 0 ? $0 : 0.25*$0 }), ("linear", .linear, 2, -1, 0, { 2*$0-1 }), ("sigmoid", .sigmoid, 0, 0, 0, { 1/(1+exp(-$0)) }),
 ("hardSigmoid", .hardSigmoid, 0.2, 0.5, 0, { min(max(0.2*$0+0.5,0),1) }), ("tanh", .tanH, 1.5, 0.5, 0, { 1.5*tanh(0.5*$0) }), ("abs", .absolute, 0, 0, 0, { abs($0) }),
 ("softplus", .softPlus, 2, 0.5, 0, { 2*log(1+exp(0.5*$0)) }), ("softsign", .softSign, 0, 0, 0, { $0/(1+abs($0)) }), ("elu", .ELU, 0.7, 0, 0, { $0 >= 0 ? $0 : 0.7*(exp($0)-1) }),
 ("relun", .reLUN, 0.1, 2, 0, { min($0 >= 0 ? $0 : 0.1*$0, 2) }), ("power", .power, 0.5, 4, 2, { pow(0.5*$0+4, 2) }), ("exponential", .exponential, 0.5, 0.25, 2, { pow(2, 0.5*$0+0.25) }),
 ("logarithm", .logarithm, 1, 4, 2, { log2($0+4) }), ("gelu", .geLU, 0, 0, 0, { 0.5*$0*(1+Float(erf(Double($0)/2.0.squareRoot()))) })]
for (n, t, a, b, c, f) in neurons { test("neuron_"+n) {
  let d = MPSNNNeuronDescriptor.cnnNeuronDescriptor(with: t, a: a, b: b, c: c)
  cmp("neuron_"+n, unary(n, MPSCNNNeuron(device: dev, neuronDescriptor: d), img(W,H,C,A), img(W,H,C)), A.map(f), n == "gelu" ? 2e-2 : 2e-3)
} }
for (n, k, f) in [("add", MPSCNNAdd(device: dev) as MPSCNNArithmetic, { (a: Float, b: Float) in a+b }), ("sub", MPSCNNSubtract(device: dev), { $0-$1 }), ("mul", MPSCNNMultiply(device: dev), { $0*$1 }), ("div", MPSCNNDivide(device: dev), { $0/$1 })] {
  test("arith_"+n) { let o = img(W,H,C)
    run(n) { k.encode(commandBuffer: $0, primaryImage: img(W,H,C,A), secondaryImage: img(W,H,C,B), destinationImage: o) }
    cmp("arith_"+n, read(o), zip(A,B).map(f)) }
}
func softmaxCPU(_ v: [Float], _ cc: Int, _ logs: Bool) -> [Float] { var o = v
  for p in 0..<v.count/cc { let s = Array(v[p*cc..<(p+1)*cc]); let m = s.max()!; let z = s.map { exp($0-m) }.reduce(0,+); for c in 0..<cc { o[p*cc+c] = logs ? s[c]-m-log(z) : exp(s[c]-m)/z } }; return o }
for cc in [3, 4, 12, 17] {
  let v = Array(r.array(W*H*cc, -4, 4))
  test("softmax\(cc)") { cmp("softmax\(cc)", unary("softmax", MPSCNNSoftMax(device: dev), img(W,H,cc,v), img(W,H,cc)), softmaxCPU(v,cc,false)) }
  test("logsoftmax\(cc)") { cmp("logsoftmax\(cc)", unary("logsoftmax", MPSCNNLogSoftMax(device: dev), img(W,H,cc,v), img(W,H,cc)), softmaxCPU(v,cc,true)) }
}
for s in [2,3] {
  test("upNearest\(s)") { let o = unary("upn", MPSCNNUpsamplingNearest(device: dev, integerScaleFactorX: s, integerScaleFactorY: s), img(W,H,C,A), img(W*s,H*s,C))
    var w = [Float](); for y in 0..<H*s { for x in 0..<W*s { for c in 0..<C { w.append(A[idx(x/s,y/s,c)]) } } }; cmp("upNearest\(s)", o, w) }
  test("upBilinear\(s)") { let ramp = (0..<N).map { Float(($0 / C) % W) + Float(($0 / C) / W) * 10 + Float($0 % C)*100 }
    let o = unary("upb", MPSCNNUpsamplingBilinear(device: dev, integerScaleFactorX: s, integerScaleFactorY: s), img(W,H,C,ramp), img(W*s,H*s,C))
    var w = [Float](); for y in 0..<H*s { for x in 0..<W*s { for c in 0..<C {
      let fx = Float(x)/Float(s), fy = Float(y)/Float(s); w.append(fx + 10*fy + 100*Float(c)) } } }
    cmp("upBilinear\(s)", o, w, 1e-3, { let p = $0/C, x = p % (W*s), y = p/(W*s); return x > s && y > s && x < W*s-s-1 && y < H*s-s-1 }) }
}
// pooling forward and max-pool gradient, 2x2 stride 2
let PW = 12, PH = 8, PA = r.array(12*8*8, -2, 2)
func poolOffset(_ k: MPSCNNKernel) { k.offset = MPSOffset(x: 1, y: 1, z: 0) }
func poolCPU(_ f: ([Float])->Float) -> [Float] { var w = [Float](); for y in 0..<PH/2 { for x in 0..<PW/2 { for c in 0..<8 { var v = [Float](); for dy in 0..<2 { for dx in 0..<2 { v.append(PA[((y*2+dy)*PW + x*2+dx)*8+c]) } }; w.append(f(v)) } } }; return w }
test("poolMax") { let k = MPSCNNPoolingMax(device: dev, kernelWidth: 2, kernelHeight: 2, strideInPixelsX: 2, strideInPixelsY: 2); poolOffset(k); cmp("poolMax", unary("pm", k, img(PW,PH,8,PA), img(PW/2,PH/2,8)), poolCPU { $0.max()! }) }
test("poolAvg") { let k = MPSCNNPoolingAverage(device: dev, kernelWidth: 2, kernelHeight: 2, strideInPixelsX: 2, strideInPixelsY: 2); poolOffset(k); cmp("poolAvg", unary("pa", k, img(PW,PH,8,PA), img(PW/2,PH/2,8)), poolCPU { $0.reduce(0,+)/4 }) }
test("poolL2") { let k = MPSCNNPoolingL2Norm(device: dev, kernelWidth: 2, kernelHeight: 2, strideInPixelsX: 2, strideInPixelsY: 2); poolOffset(k); cmp("poolL2", unary("pl", k, img(PW,PH,8,PA), img(PW/2,PH/2,8)), poolCPU { sqrt($0.map { $0*$0 }.reduce(0,+)) }) }
test("poolDilatedMax") { let k = MPSCNNDilatedPoolingMax(device: dev, kernelWidth: 2, kernelHeight: 2, dilationRateX: 2, dilationRateY: 2, strideInPixelsX: 1, strideInPixelsY: 1); k.offset = MPSOffset(x: 1, y: 1, z: 0)
  let o = unary("pd", k, img(PW,PH,8,PA), img(PW-2,PH-2,8)); var w = [Float](); for y in 0..<PH-2 { for x in 0..<PW-2 { for c in 0..<8 { w.append(max(PA[(y*PW+x)*8+c], PA[(y*PW+x+2)*8+c], PA[((y+2)*PW+x)*8+c], PA[((y+2)*PW+x+2)*8+c])) } } }; cmp("poolDilatedMax", o, w) }
// normalisations
func meanVar(_ v: [Float]) -> (Float, Float) { let m = v.reduce(0,+)/Float(v.count); return (m, v.map { ($0-m)*($0-m) }.reduce(0,+)/Float(v.count)) }
test("spatialNorm") { let k = MPSCNNSpatialNormalization(device: dev, kernelWidth: 3, kernelHeight: 3); k.alpha = 0.5; k.beta = 0.75; k.delta = 1
  let o = unary("sn", k, img(W,H,C,A), img(W,H,C)); var w = [Float](repeating: 0, count: N)
  for y in 1..<H-1 { for x in 1..<W-1 { for c in 0..<C { var s: Float = 0; for dy in -1...1 { for dx in -1...1 { let v = A[idx(x+dx,y+dy,c)]; s += v*v } }; w[idx(x,y,c)] = A[idx(x,y,c)] / pow(1 + 0.5/9*s, 0.75) } } }
  cmp("spatialNorm", o, w, 2e-3, { let p = $0/C, x = p % W, y = p/W; return x > 0 && y > 0 && x < W-1 && y < H-1 }) }
test("crossChannelNorm") { let k = MPSCNNCrossChannelNormalization(device: dev, kernelSize: 5); k.alpha = 0.5; k.beta = 0.75; k.delta = 2
  let o = unary("cn", k, img(W,H,C,A), img(W,H,C)); var w = [Float](repeating: 0, count: N)
  for p in 0..<W*H { for c in 0..<C { var s: Float = 0; for j in max(0,c-2)...min(C-1,c+2) { s += A[p*C+j]*A[p*C+j] }; w[p*C+c] = A[p*C+c] / pow(2 + 0.5/5*s, 0.75) } }
  cmp("crossChannelNorm", o, w, 2e-3, { let c = $0 % C; return c > 1 && c < C-2 }) }
class IN: NSObject, MPSCNNInstanceNormalizationDataSource { let c: Int; init(_ c: Int) { self.c = c }
  required init?(coder: NSCoder) { nil }; func encode(with: NSCoder) {}; static var supportsSecureCoding: Bool { true }
  var numberOfFeatureChannels: Int { c }; func load() -> Bool { true }; func purge() {}; func label() -> String? { "in" }
  var g: [Float] = [], b: [Float] = []
  func gamma() -> UnsafeMutablePointer<Float>? { let p = UnsafeMutablePointer<Float>.allocate(capacity: c); for i in 0..<c { p[i] = 2 }; return p }
  func beta() -> UnsafeMutablePointer<Float>? { let p = UnsafeMutablePointer<Float>.allocate(capacity: c); for i in 0..<c { p[i] = 0.5 }; return p }
  func copy(with z: NSZone? = nil) -> Any { self }
  func epsilon() -> Float { 1e-5 } }
test("instanceNorm") { let k = MPSCNNInstanceNormalization(device: dev, dataSource: IN(C)); k.epsilon = 1e-5
  let o = unary("in", k, img(W,H,C,A), img(W,H,C)); var w = A
  for c in 0..<C { let v = (0..<W*H).map { A[$0*C+c] }; let (m,s) = meanVar(v); for p in 0..<W*H { w[p*C+c] = 2*(v[p]-m)/sqrt(s+1e-5) + 0.5 } }
  cmp("instanceNorm", o, w, 3e-3) }
// ---- MPSNN reductions
func reduce(_ n: String, _ k: MPSCNNKernel, _ ow: Int, _ oh: Int, _ oc: Int, _ groups: [[Int]], _ mode: String) { test(n) {
  let o = unary(n, k, img(W,H,C,A), img(ow,oh,oc))
  let w: [Float] = groups.map { g in let v = g.map { A[$0] }; switch mode { case "max": return v.max()!; case "min": return v.min()!; case "sum": return v.reduce(0,+); case "argmax": return Float(v.indices.max { v[$0] < v[$1] }!); case "argmin": return Float(v.indices.min { v[$0] < v[$1] }!); default: return v.reduce(0,+)/Float(v.count) } }
  cmp(n, o, w, 2e-3) } }
func mk() -> ([[Int]],[[Int]],[[Int]]) { var r: [[Int]] = [], c: [[Int]] = [], ch: [[Int]] = []
  for y in 0..<H { for z in 0..<C { var g: [Int] = []; for x in 0..<W { g.append(idx(x,y,z)) }; r.append(g) } }
  for x in 0..<W { for z in 0..<C { var g: [Int] = []; for y in 0..<H { g.append(idx(x,y,z)) }; c.append(g) } }
  for p in 0..<W*H { var g: [Int] = []; for z in 0..<C { g.append(p*C+z) }; ch.append(g) }
  return (r,c,ch) }
let (rows, cols, chans) = mk()
reduce("nnReduceRowMax", MPSNNReduceRowMax(device: dev), 1, H, C, rows, "max"); reduce("nnReduceRowMin", MPSNNReduceRowMin(device: dev), 1, H, C, rows, "min")
reduce("nnReduceRowMean", MPSNNReduceRowMean(device: dev), 1, H, C, rows, "mean"); reduce("nnReduceRowSum", MPSNNReduceRowSum(device: dev), 1, H, C, rows, "sum")
reduce("nnReduceColMax", MPSNNReduceColumnMax(device: dev), W, 1, C, cols, "max"); reduce("nnReduceColMin", MPSNNReduceColumnMin(device: dev), W, 1, C, cols, "min")
reduce("nnReduceColMean", MPSNNReduceColumnMean(device: dev), W, 1, C, cols, "mean"); reduce("nnReduceColSum", MPSNNReduceColumnSum(device: dev), W, 1, C, cols, "sum")
reduce("nnReduceChMax", MPSNNReduceFeatureChannelsMax(device: dev), W, H, 1, chans, "max"); reduce("nnReduceChMin", MPSNNReduceFeatureChannelsMin(device: dev), W, H, 1, chans, "min")
reduce("nnReduceChMean", MPSNNReduceFeatureChannelsMean(device: dev), W, H, 1, chans, "mean"); reduce("nnReduceChSum", MPSNNReduceFeatureChannelsSum(device: dev), W, H, 1, chans, "sum")
reduce("nnArgMax", MPSNNReduceFeatureChannelsArgumentMax(device: dev), W, H, 1, chans, "argmax"); reduce("nnArgMin", MPSNNReduceFeatureChannelsArgumentMin(device: dev), W, H, 1, chans, "argmin")
test("nnCompare") { let k = MPSNNCompare(device: dev); k.comparisonType = .greater; k.threshold = 1e-4; let o = img(W,H,C)
  run("cmpg") { k.encode(commandBuffer: $0, primaryImage: img(W,H,C,A), secondaryImage: img(W,H,C,B), destinationImage: o) }; cmp("nnCompare", read(o), zip(A,B).map { $0 > $1 ? 1 : 0 }) }
test("nnPad") { let k = MPSNNPad(device: dev, paddingSizeBefore: MPSImageCoordinate(x: 1, y: 2, channel: 0), paddingSizeAfter: MPSImageCoordinate(x: 3, y: 1, channel: 0)); k.fillValue = 7; k.edgeMode = .constant; k.offset = MPSOffset(x: -1, y: -2, z: 0)
  let o = unary("pad", k, img(W,H,C,A), img(W+4,H+3,C)); var w = [Float](); for y in 0..<H+3 { for x in 0..<W+4 { for c in 0..<C { let sx = x-1, sy = y-2; w.append(sx >= 0 && sy >= 0 && sx < W && sy < H ? A[idx(sx,sy,c)] : 7) } } }; cmp("nnPad", o, w) }
test("nnReshape") { let k = MPSNNReshape(device: dev); var res: MPSImage? = nil
  let o = img(W*2,H,C/2); let cp = MPSCNNNeuron(device: dev, neuronDescriptor: MPSNNNeuronDescriptor.cnnNeuronDescriptor(with: .linear, a: 1, b: 0)); var res2: MPSImage? = nil
  run("rs3") { res2 = k.encode(commandBuffer: $0, sourceImage: img(W,H,C,A), reshapedWidth: W*2, reshapedHeight: H, reshapedFeatureChannels: C/2); cp.encode(commandBuffer: $0, sourceImage: res2!, destinationImage: o) }
  cmp("nnReshape", read(o), A) }
test("nnSlice") { let k = MPSNNSlice(device: dev); k.offset = MPSOffset(x: 2, y: 3, z: 0); cmp("nnSlice", unary("sl", k, img(W,H,C,A), img(5,4,C)), (0..<4).flatMap { y in (0..<5).flatMap { x in (0..<C).map { c in A[idx(x+2,y+3,c)] } } }) }
test("nnResizeBilinear") { let k = MPSNNResizeBilinear(device: dev, resizeWidth: W*2-1, resizeHeight: H*2-1, alignCorners: true)
  let ramp = (0..<N).map { Float(($0 / C) % W) + Float(($0 / C) / W) * 10 + Float($0 % C)*100 }
  let o = unary("rb", k, img(W,H,C,ramp), img(W*2-1,H*2-1,C)); var w = [Float](); for y in 0..<H*2-1 { for x in 0..<W*2-1 { for c in 0..<C { w.append(Float(x)/2 + 10*Float(y)/2 + 100*Float(c)) } } }; cmp("nnResizeBilinear", o, w, 1e-3) }
test("nnCropResize") { var reg = [MPSRegion(origin: MPSOrigin(x: 0, y: 0, z: 0), size: MPSSize(width: 1, height: 1, depth: 1))]
  let k = MPSNNCropAndResizeBilinear(device: dev, resizeWidth: W, resizeHeight: H, numberOfRegions: 1, regions: &reg)
  for cc in [1,3,4,8,12] { let v = Array(A[0..<W*H*cc]); cmp("nnCropResize_identity\(cc)", unary("cr", k, img(W,H,cc,v), img(W,H,cc)), v, 2e-3) } }
test("gramMatrix") { let k = MPSNNGramMatrixCalculation(device: dev, alpha: 0.5); let o = img(C,C,1)
  let out = unary("gm", k, img(W,H,C,A), o); var w = [Float](); for i in 0..<C { for j in 0..<C { var s: Float = 0; for p in 0..<W*H { s += A[p*C+i]*A[p*C+j] }; w.append(0.5*s) } }; cmp("gramMatrix", out, w, 2e-3) }
// ---- matrix
func mat(_ v: [Float], _ rows: Int, _ cols: Int) -> MPSMatrix { MPSMatrix(buffer: buf(v), descriptor: MPSMatrixDescriptor(dimensions: rows, columns: cols, rowBytes: cols*4, dataType: .float32)) }
func mval(_ m: MPSMatrix) -> [Float] { floats(m.data, m.rows*m.columns) }
let MR = 17, MC = 11, MA = r.array(17*11, -2, 2)
func gelu(_ x: Float) -> Float { let e = Float(erf(Double(x)/2.0.squareRoot())); return 0.5*x*(1+e) }
let mns: [(String, MPSCNNNeuronType, Float, Float, (Float)->Float)] = [
  ("relu", .reLU, 0, 0, { (x: Float) -> Float in max(x,0) }), ("sigmoid", .sigmoid, 0, 0, { (x: Float) -> Float in 1/(1+exp(-x)) }),
  ("tanh", .tanH, 1, 1, { (x: Float) -> Float in tanh(x) }), ("linear", .linear, 3, 2, { (x: Float) -> Float in 3*x+2 }), ("gelu", .geLU, 0, 0, gelu)]
for (n, t, a, b, f) in mns {
  test("matrixNeuron_"+n) { let k = MPSMatrixNeuron(device: dev); k.setNeuronType(t, parameterA: a, parameterB: b, parameterC: 0); let o = mat([Float](repeating: 0, count: MR*MC), MR, MC)
    run(n) { k.encode(commandBuffer: $0, inputMatrix: mat(MA,MR,MC), biasVector: nil, resultMatrix: o) }; cmp("matrixNeuron_"+n, mval(o), MA.map(f), n == "gelu" ? 2e-2 : 2e-3) } }
test("matrixFullyConnected") { let outc = 5; let weights = r.array(outc*MC, -1, 1), bias = r.array(outc, -1, 1)
  let k = MPSMatrixFullyConnected(device: dev); let o = mat([Float](repeating: 0, count: MR*outc), MR, outc)
  let b = MPSVector(buffer: buf(bias), descriptor: MPSVectorDescriptor(length: outc, dataType: .float32))
  run("fc") { k.encode(commandBuffer: $0, inputMatrix: mat(MA,MR,MC), weightMatrix: mat(weights,MC,outc), biasVector: b, resultMatrix: o) }
  var w = [Float](); for i in 0..<MR { for j in 0..<outc { var s = bias[j]; for c in 0..<MC { s += MA[i*MC+c]*weights[c*outc+j] }; w.append(s) } }; cmp("matrixFullyConnected", mval(o), w, 2e-3) }
test("matrixSoftMaxGradient") { let k = MPSMatrixSoftMaxGradient(device: dev); let p = softmaxCPU(MA, MC, false), g = r.array(MR*MC); let o = mat([Float](repeating: 0, count: MR*MC), MR, MC)
  run("smg") { k.encode(to: $0, gradientMatrix: mat(g,MR,MC), forwardOutputMatrix: mat(p,MR,MC), resultMatrix: o) }
  var w = [Float](); for i in 0..<MR { var d: Float = 0; for c in 0..<MC { d += g[i*MC+c]*p[i*MC+c] }; for c in 0..<MC { w.append(p[i*MC+c]*(g[i*MC+c]-d)) } }; cmp("matrixSoftMaxGradient", mval(o), w, 2e-3) }
// ---- NDArray
func nd(_ shape: [Int], _ v: [Float]? = nil) -> MPSNDArray { // shape slowest first
  let d = MPSNDArrayDescriptor(dataType: .float32, shape: shape.map { NSNumber(value: $0) }); let a = MPSNDArray(device: dev, descriptor: d)
  var x = v ?? [Float](repeating: -777, count: shape.reduce(1,*)); x.withUnsafeMutableBytes { a.writeBytes($0.baseAddress!, strideBytes: nil) }; return a }
func ndread(_ a: MPSNDArray) -> [Float] { var n = 1; for i in 0..<a.numberOfDimensions { n *= a.length(ofDimension: i) }; var v = [Float](repeating: -888, count: n); v.withUnsafeMutableBytes { a.readBytes($0.baseAddress!, strideBytes: nil) }; return v }
for (rr, kk, cc) in [(4,4,4), (33,65,17), (128,256,64)] { test("ndMatMul\(rr)x\(kk)x\(cc)") {
  let a = r.array(rr*kk), b = r.array(kk*cc); let k = MPSNDArrayMatrixMultiplication(device: dev, sourceCount: 2); let o = nd([rr,cc])
  run("mm") { k.encode(to: $0, sourceArrays: [nd([rr,kk],a), nd([kk,cc],b)], destinationArray: o) }
  var w = [Float](repeating: 0, count: rr*cc); for i in 0..<rr { for j in 0..<cc { var s: Float = 0; for t in 0..<kk { s += a[i*kk+t]*b[t*cc+j] }; w[i*cc+j] = s } }; cmp("ndMatMul\(rr)x\(kk)x\(cc)", ndread(o), w, 1e-3) } }
test("ndIdentity") { let k = MPSNDArrayIdentity(device: dev); let v = r.array(120); let s = nd([4,5,6], v)
  var res: MPSNDArray? = nil; run("id") { res = k.reshape(with: $0, sourceArray: s, shape: [6,5,4].map { NSNumber(value: $0) }, destinationArray: nd([6,5,4])) }
  cmp("ndReshape", ndread(res!), v)
}
test("ndGather") { let k = MPSNDArrayGather(device: dev); k.axis = 1; let v = r.array(3*5*4); let ids: [Int32] = [4,0,2,2]
  let idd = MPSNDArray(device: dev, descriptor: MPSNDArrayDescriptor(dataType: .int32, shape: [4])); var i2 = ids; i2.withUnsafeMutableBytes { idd.writeBytes($0.baseAddress!, strideBytes: nil) }
  let o = nd([3,4,4]); run("ga") { k.encode(to: $0, sourceArrays: [nd([3,5,4],v), idd], destinationArray: o) }
  var w = [Float](); for a in 0..<3 { for i in ids { for c in 0..<4 { w.append(v[(a*5+Int(i))*4+c]) } } }; let got = ndread(o); cmp("ndGather_axis1", got, w)
  if ProcessInfo.processInfo.environment["DBG"] != nil { say("src \(v)"); say("got \(got)"); say("want \(w)") }
  for ax in [0,2] { let shape = ax == 0 ? [3,5,4] : [4,5,4]; let o = nd(shape); k.axis = ax; let v3 = r.array(3*5*4)
    let ids2: [Int32] = ax == 0 ? [3,0,2,2] : [2,0,1,1]; var i3 = ids2; i3.withUnsafeMutableBytes { idd.writeBytes($0.baseAddress!, strideBytes: nil) }
    run("ga\(ax)") { k.encode(to: $0, sourceArrays: [nd([3,5,4],v3), idd], destinationArray: o) }
    var w3 = [Float](); if ax == 0 { for p in 0..<15 { for i in ids2 { w3.append(v3[p*4+Int(i)]) } } } else { for i in ids2 { for p in 0..<20 { w3.append(v3[Int(i)*20+p]) } } }
    cmp("ndGather_dim\(ax)", ndread(o), w3) } }
test("ndStridedSlice") { let k = MPSNDArrayStridedSlice(device: dev); let v = r.array(6*8*10)
  k.strides = MPSNDArrayOffsets(dimensions: (2,3,1,1,1,1,1,1,1,1,1,1,1,1,1,1))
  let o = nd([6,3,5]); run("ss") { k.encode(to: $0, sourceArrays: [nd([6,8,10],v)], destinationArray: o) }
  var w = [Float](); for z in 0..<6 { for y in [0,3,6] { for x in [0,2,4,6,8] { w.append(v[(z*8+y)*10+x]) } } }; cmp("ndStridedSlice", ndread(o), w) }
// ---- RNN single gate: h' = relu(W x + U h + b)
class RW: NSObject, MPSCNNConvolutionDataSource {
  let ic: Int, oc: Int, w: UnsafeMutablePointer<Float>, b: UnsafeMutablePointer<Float>
  init(_ ic: Int, _ oc: Int, _ wv: [Float], _ bv: [Float]) { self.ic = ic; self.oc = oc; w = .allocate(capacity: wv.count); w.initialize(from: wv, count: wv.count); b = .allocate(capacity: oc); b.initialize(from: bv, count: oc) }
  func dataType() -> MPSDataType { .float32 }
  func descriptor() -> MPSCNNConvolutionDescriptor { MPSCNNConvolutionDescriptor(kernelWidth: 1, kernelHeight: 1, inputFeatureChannels: ic, outputFeatureChannels: oc) }
  func weights() -> UnsafeMutableRawPointer { UnsafeMutableRawPointer(w) }
  func biasTerms() -> UnsafeMutablePointer<Float>? { b }
  func load() -> Bool { true }; func purge() {}; func label() -> String? { "rw" }
  func copy(with z: NSZone? = nil) -> Any { self } }
test("rnnMatrix") { let ic = 6, oc = 4, steps = 5, batch = 3
  let wv = r.array(oc*ic, -0.7, 0.7), uv = r.array(oc*oc, -0.5, 0.5), bv = r.array(oc, -0.2, 0.5)
  let d = MPSRNNSingleGateDescriptor(); d.inputFeatureChannels = ic; d.outputFeatureChannels = oc
  d.inputWeights = RW(ic,oc,wv,bv); d.recurrentWeights = RW(oc,oc,uv,[Float](repeating: 0, count: oc))
  let lay = MPSRNNMatrixInferenceLayer(device: dev, rnnDescriptor: d)
  let xs = (0..<steps).map { _ in r.array(batch*ic) }
  let inm = xs.map { mat($0,batch,ic) }, outm = (0..<steps).map { _ in mat([Float](repeating: 0, count: batch*oc), batch, oc) }
  run("rnn") { lay.encodeSequence(commandBuffer: $0, sourceMatrices: inm, destinationMatrices: outm, recurrentInputState: nil, recurrentOutputStates: nil) }
  var h = [Float](repeating: 0, count: batch*oc), got = [Float](), w = [Float]()
  for t in 0..<steps { var nh = h; for n in 0..<batch { for o in 0..<oc { var s = bv[o]; for i in 0..<ic { s += wv[o*ic+i]*xs[t][n*ic+i] }; for i in 0..<oc { s += uv[o*oc+i]*h[n*oc+i] }; nh[n*oc+o] = s } }; h = nh; w += h; got += mval(outm[t]) }
  cmp("rnnMatrix", got, w, 2e-3) }
// ---- MPSNNGraph: inference chain and training of one linear layer
test("nngraphInfer") { let s = MPSNNImageNode(handle: nil); let a = MPSCNNNeuronLinearNode(source: s, a: 2, b: 1); let b = MPSCNNPoolingMaxNode(source: a.resultImage, filterSize: 2, stride: 2); let c = MPSCNNSoftMaxNode(source: b.resultImage)
  let last = MPSCNNNeuronLinearNode(source: c.resultImage, a: 1, b: 0); let g = MPSNNGraph(device: dev, resultImage: last.resultImage, resultImageIsNeeded: true)!
  let src = img(PW,PH,8,PA); let shared = img(PW/2,PH/2,8); let cp = MPSCNNNeuron(device: dev, neuronDescriptor: MPSNNNeuronDescriptor.cnnNeuronDescriptor(with: .linear, a: 1, b: 0))
  run("g") { let res = g.encode(to: $0, sourceImages: [src])!; cp.encode(commandBuffer: $0, sourceImage: res, destinationImage: shared) }
  let got = read(shared)
  var w = [Float](); for y in 0..<PH/2 { for x in 0..<PW/2 { var v = [Float](); for c in 0..<8 { var m = -Float.infinity; for dy in 0..<2 { for dx in 0..<2 { m = max(m, 2*PA[((y*2+dy)*PW+x*2+dx)*8+c]+1) } }; v.append(m) }; w += softmaxCPU(v,8,false) } }
  cmp("nngraphInfer", got, w, 3e-3) }
class TW: NSObject, MPSCNNConvolutionDataSource {
  let w: UnsafeMutablePointer<Float>
  init(_ v: [Float]) { w = .allocate(capacity: 4); w.initialize(from: v, count: 4) }
  func dataType() -> MPSDataType { .float32 }
  func descriptor() -> MPSCNNConvolutionDescriptor { MPSCNNConvolutionDescriptor(kernelWidth: 1, kernelHeight: 1, inputFeatureChannels: 4, outputFeatureChannels: 1) }
  func weights() -> UnsafeMutableRawPointer { UnsafeMutableRawPointer(w) }; func biasTerms() -> UnsafeMutablePointer<Float>? { nil }
  func load() -> Bool { true }; func purge() {}; func label() -> String? { "tw" }; func copy(with z: NSZone? = nil) -> Any { self }
  var state: MPSCNNConvolutionWeightsAndBiasesState? = nil
  let out = dev.makeBuffer(length: 16, options: .storageModeShared)!
  var opt: MPSNNOptimizerStochasticGradientDescent? = nil; var vec: MPSVector? = nil
  func update(with commandBuffer: MTLCommandBuffer, gradientState: MPSCNNConvolutionGradientState, sourceState: MPSCNNConvolutionWeightsAndBiasesState) -> MPSCNNConvolutionWeightsAndBiasesState? {
    if opt == nil { opt = MPSNNOptimizerStochasticGradientDescent(device: dev, learningRate: 0.1) }
    sourceState.readCount += 1
    opt!.encode(commandBuffer: commandBuffer, convolutionGradientState: gradientState, convolutionSourceState: sourceState, inputMomentumVectors: nil, resultState: sourceState); let bl = commandBuffer.makeBlitCommandEncoder()!; bl.copy(from: sourceState.weights, sourceOffset: 0, to: out, destinationOffset: 0, size: 16); bl.endEncoding(); state = sourceState; return sourceState }
}
test("nngraphTrain") {
  // 1x1 conv 4->1, loss MSE (mean over all), SGD: compare with the same steps on the CPU
  let n = 64
  let x: [Float] = r.array(256)
  var target: [Float] = []
  let tw: [Float] = [0.5,-0.25,0.75,0.1]
  for i in 0..<64 { var s: Float = 0; for c in 0..<4 { s += tw[c]*x[4*i+c] }; target.append(s) }
  let ds = TW([0,0,0,0])
  let s = MPSNNImageNode(handle: nil)
  let conv = MPSCNNConvolutionNode(source: s, weights: ds)
  let ld = MPSCNNLossDescriptor(type: .meanSquaredError, reductionType: .mean)
  let loss = MPSCNNLossNode(source: conv.resultImage, lossDescriptor: ld)
  let cg = conv.gradientFilter(withSource: loss.resultImage)
  let g = MPSNNGraph(device: dev, resultImage: cg.resultImage, resultImageIsNeeded: false)!
  let src = img(8,8,4,x); let lab = MPSCNNLossLabels(device: dev, labelsDescriptor: MPSCNNLossDataDescriptor(data: Data(bytes: target, count: 64*4), layout: .HeightxWidthxFeatureChannels, size: MTLSize(width: 8, height: 8, depth: 1))!)
  var wv: [Float] = [0,0,0,0]
  for _ in 0..<5 {
    run("train") { cb in _ = g.encodeBatch(to: cb, sourceImages: [[src]], sourceStates: [[lab]]) }
    var gr = [Float](repeating: 0, count: 4); for i in 0..<n { var y: Float = 0; for c in 0..<4 { y += wv[c]*x[4*i+c] }; for c in 0..<4 { gr[c] += 2*(y-target[i])*x[4*i+c]/Float(n) } }
    for c in 0..<4 { wv[c] -= 0.1*gr[c] }
    say("it cpu \(wv) gpu \(floats(ds.out,4))")
  }
  guard ds.state != nil else { report("nngraphTrain", false, "update never called"); return }
  cmp("nngraphTrain", floats(ds.out, 4), wv, 1e-3)
}
done()
