import Foundation
import Metal
import MetalPerformanceShaders
import MetalPerformanceShadersGraph
var r = RNG(5)
func nd(_ shape: [Int], _ v: [Float]) -> MPSNDArray { let a = MPSNDArray(device: dev, descriptor: MPSNDArrayDescriptor(dataType: .float32, shape: shape.map { NSNumber(value: $0) })); var x = v; x.withUnsafeMutableBytes { a.writeBytes($0.baseAddress!, strideBytes: nil) }; return a }
// shape slowest first; axis counted from the slowest (TF order); CPU gather
func cpu(_ v: [Float], _ shape: [Int], _ ax: Int, _ ids: [Int32]) -> [Float] { let outer = shape[0..<ax].reduce(1,*), n = shape[ax], inner = shape[(ax+1)...].reduce(1,*); var o: [Float] = []
  for a in 0..<outer { for i in ids { for p in 0..<inner { o.append(v[(a*n+Int(i))*inner+p]) } } }; return o }
for shape in [[3,5,4], [2,6,8], [5,7], [2,3,5,4]] { for ax in 0..<shape.count {
  let v: [Float] = r.array(shape.reduce(1,*)); let ids: [Int32] = [1, 0, Int32(shape[ax]-1), 1]
  var os = shape; os[ax] = 4; let want = cpu(v, shape, ax, ids)
  let name = shape.map { "\($0)" }.joined(separator: "x") + "_ax\(ax)"
  test("nd_"+name) {
    let idd = MPSNDArray(device: dev, descriptor: MPSNDArrayDescriptor(dataType: .int32, shape: [4])); var i2 = ids; i2.withUnsafeMutableBytes { idd.writeBytes($0.baseAddress!, strideBytes: nil) }
    let o = nd(os, [Float](repeating: -7, count: want.count)); let k = MPSNDArrayGather(device: dev); k.axis = shape.count-1-ax
    run("ga") { k.encode(to: $0, sourceArrays: [nd(shape,v), idd], destinationArray: o) }
    var got = [Float](repeating: -8, count: want.count); got.withUnsafeMutableBytes { o.readBytes($0.baseAddress!, strideBytes: nil) }; cmp("nd_"+name, got, want) }
  test("graph_"+name) {
    let g = MPSGraph(); let s = g.placeholder(shape: shape.map { NSNumber(value: $0) }, dataType: .float32, name: nil); let ix = g.placeholder(shape: [4], dataType: .int32, name: nil)
    let out = g.gather(withUpdatesTensor: s, indicesTensor: ix, axis: ax, batchDimensions: 0, name: nil)
    let sd = MPSGraphTensorData(device: MPSGraphDevice(mtlDevice: dev), data: Data(bytes: v, count: v.count*4), shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
    let id = MPSGraphTensorData(device: MPSGraphDevice(mtlDevice: dev), data: Data(bytes: ids, count: 16), shape: [4], dataType: .int32)
    let res = g.run(with: q, feeds: [s: sd, ix: id], targetTensors: [out], targetOperations: nil)
    var got = [Float](repeating: -8, count: want.count); got.withUnsafeMutableBytes { res[out]!.mpsndarray().readBytes($0.baseAddress!, strideBytes: nil) }; cmp("graph_"+name, got, want) }
} }
done()
