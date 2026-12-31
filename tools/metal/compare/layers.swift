import Foundation
import OpenGL.GL3
import Metal
import QuartzCore
import AppKit
import PDFKit
import GLKit
import MetalKit
import ModelIO
import GameplayKit
import Quartz
let W = 128
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: cs, components: [r,g,b,a])! }
let td: MTLTexture = { let x = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: W, height: W, mipmapped: false); x.usage = [.renderTarget, .shaderRead, .shaderWrite]; return dev.makeTexture(descriptor: x)! }()
// CARenderer into a Metal texture; returns RGBA rows, row 0 = TOP of the layer tree
func ca(_ l: CALayer, _ frames: Int = 2, _ dt: Double = 0.05) -> [UInt8] {
  let root = CALayer(); root.frame = CGRect(x: 0, y: 0, width: W, height: W); root.backgroundColor = rgb(0,0,0); root.addSublayer(l)
  let r = CARenderer(mtlTexture: td, options: [kCARendererColorSpace: cs, kCARendererMetalCommandQueue: q]); r.bounds = root.frame; r.layer = root
  CATransaction.flush()
  var t = CACurrentMediaTime()
  for _ in 0..<frames { r.beginFrame(atTime: t, timeStamp: nil); r.addUpdate(r.bounds); r.render(); r.endFrame(); CATransaction.flush(); RunLoop.current.run(until: Date().addingTimeInterval(dt)); t = CACurrentMediaTime() }
  let cb = q.makeCommandBuffer()!; cb.commit(); cb.waitUntilCompleted()
  CATransaction.setDisableActions(true)  // the next change of a layer shall not animate: the picture is taken at once
  var a = [UInt8](repeating: 0, count: W*W*4); td.getBytes(&a, bytesPerRow: W*4, from: MTLRegionMake2D(0,0,W,W), mipmapLevel: 0)
  var o = a; for y in 0..<W { o[y*W*4..<(y+1)*W*4] = a[(W-1-y)*W*4..<(W-y)*W*4] }; return o
}
// y is in layer coordinates (bottom-up on macOS), after the flip row 0 = top
func at(_ a: [UInt8], _ x: Int, _ y: Int) -> [Int] { let o = ((W-1-y)*W+x)*4; return [Int(a[o]),Int(a[o+1]),Int(a[o+2])] }
func near(_ a: [Int], _ b: [Int], _ t: Int) -> Bool { zip(a,b).allSatisfy { abs($0-$1) <= t } }
func px(_ n: String, _ a: [UInt8], _ x: Int, _ y: Int, _ w: [Int], _ t: Int = 3) { report(n, near(at(a,x,y),w,t), "got \(at(a,x,y)) want \(w)") }
func count(_ a: [UInt8], _ f: ([Int])->Bool) -> Int { var n = 0; for i in stride(from: 0, to: a.count, by: 4) { if f([Int(a[i]),Int(a[i+1]),Int(a[i+2])]) { n += 1 } }; return n }
func full<T: CALayer>(_ l: T) -> T { l.frame = CGRect(x: 0, y: 0, width: W, height: W); return l }
func clamp(_ v: Double) -> Int { Int(min(max(v,0),255).rounded()) }
MainActor.assumeIsolated {
_ = NSApplication.shared; CATransaction.setDisableActions(true)
test("ca_solid") { let l = CALayer(); l.frame = CGRect(x: 16, y: 16, width: 32, height: 32); l.backgroundColor = rgb(1,0,0); let a = ca(l); px("ca_solid_in", a, 20, 20, [255,0,0]); px("ca_solid_out", a, 100, 100, [0,0,0]) }
for (n, type) in [("axial", CAGradientLayerType.axial), ("radial", .radial), ("conic", .conic)] { test("gradient_" + n) {
  let l = full(CAGradientLayer()); l.type = type; l.colors = [rgb(0,0,0), rgb(1,1,1)]
  l.startPoint = type == .axial ? CGPoint(x: 0, y: 0.5) : CGPoint(x: 0.5, y: 0.5); l.endPoint = type == .axial ? CGPoint(x: 1, y: 0.5) : type == .radial ? CGPoint(x: 1, y: 1) : CGPoint(x: 1, y: 0.5)
  let a = ca(l); var bad = 0, info = "", tot = 0
  for y in stride(from: 1, to: W, by: 3) { for x in stride(from: 1, to: W, by: 3) { let dx = Double(x)+0.5-64, dy = Double(y)+0.5-64; var t: Double
    switch n { case "axial": t = (Double(x)+0.5)/128; case "radial": t = min(1, (dx*dx+dy*dy).squareRoot()/64); default: t = atan2(dy,dx)/(2 * .pi); if t < 0 { t += 1 }; if (dx*dx+dy*dy).squareRoot() < 16 || t < 0.03 || t > 0.97 { continue } }
    tot += 1; let w = clamp(t*255); if abs(at(a,x,y)[0]-w) > 4 { if bad == 0 { info = "at \(x),\(y) got \(at(a,x,y)) want \(w)" }; bad += 1 } } }
  report("gradient_" + n, bad == 0 && tot > 100, "\(bad)/\(tot) \(info)") } }
test("shape") { let l = full(CAShapeLayer()); l.path = CGPath(ellipseIn: CGRect(x: 24, y: 24, width: 80, height: 80), transform: nil); l.fillColor = rgb(0,1,0); let a = ca(l); let k = count(a) { $0[1] > 127 }; report("shape_fill_area", abs(k-5027) < 120, "\(k) want 5027")
  l.fillColor = nil; l.strokeColor = rgb(0,0,1); l.lineWidth = 8; let b = ca(l); let k2 = count(b) { $0[2] > 127 }; report("shape_stroke_area", abs(k2-2011) < 120, "\(k2) want 2011")
  l.strokeEnd = 0.5; let c = ca(l); let k3 = count(c) { $0[2] > 127 }; report("shape_strokeEnd", abs(k3-1005) < 90, "\(k3) want 1005")
  l.strokeEnd = 1; l.lineDashPattern = [10, 10]; let d = ca(l); let k4 = count(d) { $0[2] > 127 }; report("shape_dash", abs(k4-1040) < 100, "\(k4) want 1040")
  let e = full(CAShapeLayer()); let p = CGMutablePath(); p.addRect(CGRect(x: 16, y: 16, width: 96, height: 96)); p.addRect(CGRect(x: 48, y: 48, width: 32, height: 32)); e.path = p; e.fillRule = .evenOdd; e.fillColor = rgb(1,0,0); let f = ca(e); px("shape_evenodd_hole", f, 64, 64, [0,0,0]); px("shape_evenodd_ring", f, 24, 24, [255,0,0]) }
test("replicator") { let r = full(CAReplicatorLayer()); let d = CALayer(); d.frame = CGRect(x: 0, y: 0, width: 8, height: 8); d.backgroundColor = rgb(1,1,1); r.addSublayer(d); r.instanceCount = 8; r.instanceTransform = CATransform3DMakeTranslation(16, 0, 0); let a = ca(r); let k = count(a) { $0[0] > 127 }; report("replicator", k == 512, "\(k) want 512") }
test("emitter") { let e = full(CAEmitterLayer()); e.emitterPosition = CGPoint(x: 64, y: 64); e.emitterSize = CGSize(width: 80, height: 80); e.emitterShape = .rectangle
  let c = CAEmitterCell(); c.birthRate = 500; c.lifetime = 10; c.velocity = 5; c.emissionRange = .pi*2; var p = [UInt8](repeating: 255, count: 64); c.contents = p.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()! }
  e.emitterCells = [c]; e.beginTime = CACurrentMediaTime() - 3; let a = ca(e, 8, 0.1); let k = count(a) { $0[0] > 127 }; report("emitter", k > 2000, "\(k) lit pixels") }
test("transform3d") { let l = CALayer(); l.frame = CGRect(x: 32, y: 32, width: 64, height: 64); l.backgroundColor = rgb(1,1,1); l.transform = CATransform3DMakeRotation(.pi/3, 0, 1, 0); let a = ca(l); let k = count(a) { $0[0] > 127 }; report("transform_rotY60", abs(k-2048) <= 70, "\(k) want 2048") }
test("mask_corner_shadow") { let l = CALayer(); l.frame = CGRect(x: 24, y: 24, width: 80, height: 80); l.backgroundColor = rgb(1,0,0); l.cornerRadius = 40; l.masksToBounds = true; let a = ca(l); let k = count(a) { $0[0] > 127 }; report("cornerRadius_circle", abs(k-5027) < 120, "\(k)")
  l.masksToBounds = false; l.cornerRadius = 0; l.backgroundColor = rgb(1,1,1); l.shadowColor = rgb(0,0,1); l.shadowOpacity = 1; l.shadowRadius = 0; l.shadowOffset = CGSize(width: 16, height: 0); let b = ca(l); px("shadow_offset", b, 112, 64, [0,0,255]); px("shadow_fg", b, 64, 64, [255,255,255]) }
test("tiled") { let t = full(CATiledLayer()); t.tileSize = CGSize(width: 64, height: 64)
  class D: NSObject, CALayerDelegate { var n = 0; func draw(_ layer: CALayer, in c: CGContext) { n += 1; c.setFillColor(rgb(0,1,1)); c.fill(c.boundingBoxOfClipPath) } }
  let d = D(); t.delegate = d; t.setNeedsDisplay(); let a = ca(t, 20, 0.1); px("tiled_layer", a, 40, 40, [0,255,255]); say("tiles drawn \(d.n)") }
test("layer_contents_formats") { for (n, info, bpc, bpp) in [("bgra", CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue, 8, 4), ("rgba16", CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue, 16, 8), ("float", CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue, 32, 16)] {
    let c = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: bpc, bytesPerRow: 16*bpp, space: cs, bitmapInfo: info)!; c.setFillColor(rgb(0.25,0.5,0.75)); c.fill(CGRect(x: 0, y: 0, width: 16, height: 16)); let l = full(CALayer()); l.contents = c.makeImage()!; px("contents_"+n, ca(l), 64, 64, [64,128,191], 2) } }
// ---- PDFKit
test("pdf") {
  let data = NSMutableData(); var box = CGRect(x: 0, y: 0, width: 128, height: 128)
  let c = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
  c.beginPDFPage(nil); c.setFillColor(rgb(1,0,0)); c.fill(CGRect(x: 0, y: 0, width: 64, height: 64)); c.setFillColor(rgb(0,1,0)); c.fill(CGRect(x: 64, y: 64, width: 64, height: 64))
  c.setFillColor(rgb(0,0,1, 0.5)); c.fill(CGRect(x: 0, y: 64, width: 64, height: 64))
  c.saveGState(); c.clip(to: CGRect(x: 64, y: 0, width: 64, height: 64)); c.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [rgb(0,0,0), rgb(1,1,1)] as CFArray, locations: [0,1])!, start: CGPoint(x: 64, y: 0), end: CGPoint(x: 128, y: 0), options: []); c.restoreGState(); c.setFillColor(rgb(1,1,1,0)); c.endPDFPage(); c.closePDF()
  let doc = PDFDocument(data: data as Data)!; let page = doc.page(at: 0)!
  func checkImg(_ n: String, _ cg: CGImage, _ t: Int) { var a = [UInt8](repeating: 0, count: W*W*4); let x = CGContext(data: &a, width: W, height: W, bitsPerComponent: 8, bytesPerRow: W*4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; x.draw(cg, in: box)
    let pts: [(Int,Int,[Int])] = [(32,32,[255,0,0]), (96,96,[0,255,0]), (32,96,[128,128,255]), (96,32,[128,128,128])]
    for (i,(px,py,w)) in pts.enumerated() { let o = ((W-1-py)*W+px)*4; let g = [Int(a[o]),Int(a[o+1]),Int(a[o+2])]; report("\(n)_\(i)", near(g,w,t), "got \(g) want \(w)") } }
  let th = page.thumbnail(of: NSSize(width: 128, height: 128), for: .mediaBox); checkImg("pdf_thumbnail", th.cgImage(forProposedRect: nil, context: nil, hints: nil)!, 4)
  let v = PDFView(frame: NSRect(x: 0, y: 0, width: 128, height: 128)); v.document = doc; v.autoScales = false; v.scaleFactor = 1; v.displayMode = .singlePage; v.displaysPageBreaks = false
  let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.contentView = v; v.layoutDocumentView(); RunLoop.current.run(until: Date().addingTimeInterval(1))
  if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) { v.cacheDisplay(in: v.bounds, to: rep); checkImg("pdfview_cache", rep.cgImage!, 6) } else { report("pdfview_cache", false, "no rep") }
  if let l = v.layer { CATransaction.flush(); let a = ca(l, 10, 0.1); say("pdfview layer via CARenderer: \(at(a,32,32)) \(at(a,96,96)) \(at(a,32,96))") }
}
// ---- MetalKit / ModelIO
test("mtk_mesh_shapes") { let al = MTKMeshBufferAllocator(device: dev)
  for (n, m) in [("sphere", MDLMesh(sphereWithExtent: [1,1,1], segments: [32,32], inwardNormals: false, geometryType: .triangles, allocator: al)), ("box", MDLMesh(boxWithExtent: [2,2,2], segments: [3,3,3], inwardNormals: false, geometryType: .triangles, allocator: al)), ("plane", MDLMesh(planeWithExtent: [2,2,0], segments: [4,4], geometryType: .triangles, allocator: al)), ("cylinder", MDLMesh(cylinderWithExtent: [1,1,1], segments: [24,4], inwardNormals: false, topCap: true, bottomCap: true, geometryType: .triangles, allocator: al)), ("ico", MDLMesh(icosahedronWithExtent: [1,1,1], inwardNormals: false, geometryType: .triangles, allocator: al))] {
    let k = try? MTKMesh(mesh: m, device: dev); let idx = k?.submeshes.reduce(0) { $0 + $1.indexCount } ?? 0; report("mtkmesh_"+n, k != nil && k!.vertexCount > 8 && idx % 3 == 0 && idx > 0, "v \(k?.vertexCount ?? 0) i \(idx)") } }
test("mdl_voxel_noise") { let t = MDLNoiseTexture(vectorNoiseWithSmoothness: 0.5, name: nil, textureDimensions: [64,64], channelEncoding: .uInt8); let l = MTKTextureLoader(device: dev); let x = try? l.newTexture(texture: t, options: nil); report("mdlTexture_load", x != nil && x!.width == 64, "\(x?.pixelFormat.rawValue ?? 0)")
  let s = MDLSkyCubeTexture(name: nil, channelEncoding: .uInt8, textureDimensions: [32,32], turbidity: 0.3, sunElevation: 0.6, upperAtmosphereScattering: 0.4, groundAlbedo: 0.2); let c = try? l.newTexture(texture: s, options: nil); report("skycube_load", c != nil && c!.textureType == .typeCube, "\(c?.textureType.rawValue ?? 0)") }
// ---- GameplayKit: noise maps into textures (CPU), agents, pathfinding
test("gameplaykit") { let n = GKNoise(GKConstantNoiseSource(value: 0.5)); let m = GKNoiseMap(n); report("gk_noise_constant", abs(m.value(at: [3,3]) - 0.5) < 1e-6)
  let g = GKGridGraph(fromGridStartingAt: [0,0], width: 10, height: 10, diagonalsAllowed: false); let p = g.findPath(from: g.node(atGridPosition: [0,0])!, to: g.node(atGridPosition: [9,9])!); report("gk_path", p.count == 19, "\(p.count)")
  let a = GKARC4RandomSource(seed: Data([1,2,3])), b = GKARC4RandomSource(seed: Data([1,2,3])); report("gk_random", (0..<20).allSatisfy { _ in a.nextInt() == b.nextInt() }) }
// ---- GLKit
test("glkit") { let attrs: [NSOpenGLPixelFormatAttribute] = [UInt32(NSOpenGLPFAOpenGLProfile), UInt32(NSOpenGLProfileVersion3_2Core), UInt32(NSOpenGLPFAAccelerated), UInt32(NSOpenGLPFAColorSize), 32, 0]
  guard let pf = NSOpenGLPixelFormat(attributes: attrs), let ctx = NSOpenGLContext(format: pf, share: nil) else { report("glkit_context", false); return }; ctx.makeCurrentContext()
  var fbo: GLuint = 0, col: GLuint = 0, vao: GLuint = 0, vbo: GLuint = 0; glGenFramebuffers(1, &fbo); glBindFramebuffer(GLenum(GL_FRAMEBUFFER), fbo); glGenTextures(1, &col); glBindTexture(GLenum(GL_TEXTURE_2D), col); glTexImage2D(GLenum(GL_TEXTURE_2D), 0, GL_RGBA8, 64, 64, 0, GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), nil); glFramebufferTexture2D(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), col, 0); glViewport(0,0,64,64)
  glGenVertexArrays(1, &vao); glBindVertexArray(vao); let v: [Float] = [-1,-1, 3,-1, -1,3]; glGenBuffers(1, &vbo); glBindBuffer(GLenum(GL_ARRAY_BUFFER), vbo); glBufferData(GLenum(GL_ARRAY_BUFFER), 24, v, GLenum(GL_STATIC_DRAW)); glEnableVertexAttribArray(GLuint(GLKVertexAttrib.position.rawValue)); glVertexAttribPointer(GLuint(GLKVertexAttrib.position.rawValue), 2, GLenum(GL_FLOAT), 0, 8, nil)
  func rd() -> [Int] { var p = [UInt8](repeating: 0, count: 4); glReadPixels(32,32,1,1,GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), &p); return [Int(p[0]),Int(p[1]),Int(p[2])] }
  let e = GLKBaseEffect(); e.useConstantColor = GLboolean(GL_TRUE); e.constantColor = GLKVector4Make(0.25,0.5,0.75,1); e.prepareToDraw(); glDrawArrays(GLenum(GL_TRIANGLES),0,3); report("glkit_constant", near(rd(), [64,128,191], 2), "\(rd()) err \(glGetError())")
  e.useConstantColor = GLboolean(GL_TRUE); e.light0.enabled = GLboolean(GL_TRUE); e.light0.diffuseColor = GLKVector4Make(1,0,0,1); e.light0.position = GLKVector4Make(0,0,1,0); e.material.diffuseColor = GLKVector4Make(1,1,1,1); e.material.ambientColor = GLKVector4Make(0,0,0,1); e.lightModelAmbientColor = GLKVector4Make(0,0,0,1)
  glVertexAttrib3f(GLuint(GLKVertexAttrib.normal.rawValue), 0,0,1); glVertexAttrib4f(GLuint(GLKVertexAttrib.color.rawValue), 1,1,1,1); e.prepareToDraw(); glDrawArrays(GLenum(GL_TRIANGLES),0,3); report("glkit_light", near(rd(), [255,0,0], 3), "\(rd()) err \(glGetError())")
  var px: [UInt8] = [10,200,30,255, 10,200,30,255, 10,200,30,255, 10,200,30,255]; let cg = CGContext(data: &px, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
  if let ti = try? GLKTextureLoader.texture(with: cg, options: nil) { let f = GLKBaseEffect(); f.texture2d0.name = ti.name; f.texture2d0.enabled = GLboolean(GL_TRUE); glVertexAttrib2f(GLuint(GLKVertexAttrib.texCoord0.rawValue), 0.5, 0.5); f.prepareToDraw(); glDrawArrays(GLenum(GL_TRIANGLES),0,3); report("glkit_texture", near(rd(), [10,200,30], 2), "\(rd())") } else { report("glkit_texture", false, "load") }
  let sb = GLKSkyboxEffect(); sb.prepareToDraw(); sb.draw(); report("glkit_skybox_noerror", glGetError() == 0)
}
// ---- Quartz Composer
test("quartzcomposer") { let p = "/System/Library/Screen Savers/Flurry.saver"; _ = p
  guard let comp = QCComposition(file: "/System/Library/Compositions/Gradient.qtz") ?? (QCCompositionRepository.shared().allCompositions()?.first as? QCComposition) else { say("SKIP no composition on this system"); return }
  guard let r = QCRenderer(offScreenWith: NSSize(width: 128, height: 128), colorSpace: cs, composition: comp) else { report("qc_renderer", false); return }
  let ok = r.render(atTime: 0, arguments: nil); let i = r.snapshotImage(); report("qc_render", ok && i != nil, "\(String(describing: i?.size))") }
}
done()
