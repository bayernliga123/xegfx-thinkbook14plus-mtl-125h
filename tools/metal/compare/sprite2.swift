import SpriteKit
import AppKit
import CoreImage
import Metal
struct Img { var w:Int; var h:Int; var p:[UInt8]
  func at(_ x:Double,_ y:Double)->[Int]{ let i=(min(h-1,Int(y*Double(h)))*w+min(w-1,Int(x*Double(w))))*4; return [Int(p[i]),Int(p[i+1]),Int(p[i+2]),Int(p[i+3])] }
  func count(_ f:([Int])->Bool)->Int{ var n=0; for i in stride(from:0,to:p.count,by:4){ if f([Int(p[i]),Int(p[i+1]),Int(p[i+2]),Int(p[i+3])]) {n+=1} }; return n } }
func img(_ cg:CGImage)->Img{ let w=cg.width,h=cg.height; var p=[UInt8](repeating:0,count:w*h*4)
  p.withUnsafeMutableBytes{ b in let c=CGContext(data:b.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!; c.draw(cg,in:CGRect(x:0,y:0,width:w,height:h)) }
  return Img(w:w,h:h,p:p) }
func close(_ a:[Int],_ b:[Int],_ t:Int)->Bool{ for i in 0..<b.count { if abs(a[i]-b[i])>t {return false} }; return true }
func lin(_ c:Double)->Double{ c<=0.04045 ? c/12.92 : pow((c+0.055)/1.055,2.4) }
func srgb(_ c:Double)->Double{ c<=0.0031308 ? c*12.92 : 1.055*pow(c,1/2.4)-0.055 }
func u8(_ v:Double)->Int{ Int((max(0,min(1,v))*255).rounded()) }
func ok(_ n:String,_ c:Bool,_ d:String=""){ report(n,c,d) }
func col(_ r:CGFloat,_ g:CGFloat,_ bb:CGFloat,_ a:CGFloat=1)->NSColor{ NSColor(srgbRed:r,green:g,blue:bb,alpha:a) }
let W=128
func mk(_ bg:NSColor = .black)->SKScene{ let s=SKScene(size:CGSize(width:W,height:W)); s.backgroundColor=bg; s.scaleMode = .fill; return s }
let sr=SKRenderer(device:dev)
let tdesc:MTLTextureDescriptor={ let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:W,height:W,mipmapped:false); d.usage=[.renderTarget,.shaderRead]; d.storageMode = .shared; return d }()
// render with SKRenderer into a Metal texture
func shot(_ s:SKScene,_ times:[Double]=[0],aa:Bool=false)->Img{ let r=SKRenderer(device:dev); r.scene=s; let t=dev.makeTexture(descriptor:tdesc)!
  let sd=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.stencil8,width:W,height:W,mipmapped:false); sd.usage = .renderTarget; sd.storageMode = .private; let st=dev.makeTexture(descriptor:sd)!
  for tm in times { r.update(atTime:tm); let cb=q.makeCommandBuffer()!; let p=MTLRenderPassDescriptor(); p.colorAttachments[0].texture=t; p.colorAttachments[0].loadAction = .clear; if let c=s.backgroundColor.usingColorSpace(.sRGB) { p.colorAttachments[0].clearColor=MTLClearColor(red:c.redComponent,green:c.greenComponent,blue:c.blueComponent,alpha:c.alphaComponent) }; p.colorAttachments[0].storeAction = .store; p.stencilAttachment.texture=st
    r.render(withViewport:CGRect(x:0,y:0,width:W,height:W),commandBuffer:cb,renderPassDescriptor:p); cb.commit(); cb.waitUntilCompleted() }
  var px=[UInt8](repeating:0,count:W*W*4); t.getBytes(&px,bytesPerRow:W*4,from:MTLRegionMake2D(0,0,W,W),mipmapLevel:0); return Img(w:W,h:W,p:px) }
func box(_ c:NSColor,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat)->SKSpriteNode{ let n=SKSpriteNode(color:c,size:CGSize(width:w,height:h)); n.position=CGPoint(x:x,y:y); return n }
func srgbImg(_ w:Int,_ h:Int,_ f:(Int,Int)->(UInt8,UInt8,UInt8,UInt8))->CGImage{ var p=[UInt8](repeating:0,count:w*h*4); for y in 0..<h{ for x in 0..<w{ let c=f(x,y); p[(y*w+x)*4]=c.0; p[(y*w+x)*4+1]=c.1; p[(y*w+x)*4+2]=c.2; p[(y*w+x)*4+3]=c.3 } }
  return p.withUnsafeMutableBytes{ CGContext(data:$0.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()! } }
let checker=srgbImg(2,2){ x,y in [(255,0,0,255),(0,255,0,255),(0,0,255,255),(255,255,255,255)][y*2+x] }
func chk(_ s:CGFloat)->SKSpriteNode{ let t=SKTexture(cgImage:checker); t.filteringMode = .nearest; let n=SKSpriteNode(texture:t,size:CGSize(width:s,height:s)); n.position=CGPoint(x:64,y:64); return n }
let R=[255,0,0],G=[0,255,0],Bl=[0,0,255],Wh=[255,255,255],K=[0,0,0]
func px(_ n:String,_ i:Img,_ x:Int,_ y:Int,_ want:[Int],_ tol:Int=3){ let g=i.at((Double(x)+0.5)/128,(Double(y)+0.5)/128); ok(n,close(g,want,tol),"got \(Array(g[0..<3])) want \(want)") }
func quads(_ n:String,_ i:Img,_ w:[[Int]]){ let g=[i.at(0.25,0.25),i.at(0.75,0.25),i.at(0.25,0.75),i.at(0.75,0.75)]; ok(n,(0..<4).allSatisfy{close(g[$0],w[$0],4)},"got \(g.map{Array($0[0..<3])}) want \(w)") }
let raw=SKTexture(data:Data(repeating:255,count:64),size:CGSize(width:4,height:4))
func emit(_ n:String,_ tex:SKTexture?,adv:Bool,range:Bool,speed:CGFloat){ let e=SKEmitterNode(); e.particleBirthRate=300; e.particleLifetime=3; e.particleSize=CGSize(width:4,height:4); e.particleColor = .white; e.particleColorBlendFactor=1; e.particleSpeed=speed; e.emissionAngleRange = .pi*2; if range { e.particlePositionRange=CGVector(dx:100,dy:100) }; e.position=CGPoint(x:64,y:64); e.particleTexture=tex; if adv { e.advanceSimulationTime(2) }; let s=mk(); s.addChild(e); let a=shot(s).count{$0[2]>60}; let b=shot(s,(0..<30).map{1+Double($0)/30}).count{$0[2]>60}; say("emit \(n) adv \(adv) range \(range) speed \(speed): first \(a) after30 \(b)") }
test("emit2"){ for sp in [CGFloat(2),30] { let e=SKEmitterNode(); e.particleBirthRate=300; e.particleLifetime=3; e.particleSize=CGSize(width:4,height:4); e.particleColor = .white; e.particleColorBlendFactor=1; e.particleSpeed=sp; e.emissionAngleRange = .pi*2; e.position=CGPoint(x:64,y:64); e.particleTexture=raw
  let s=mk(); s.addChild(e); let r=SKRenderer(device:dev); r.scene=s; let t=dev.makeTexture(descriptor:tdesc)!
  for k in 0..<12 { let tm=100+Double(k)*0.1; r.update(atTime:tm); let cb=q.makeCommandBuffer()!; let p=MTLRenderPassDescriptor(); p.colorAttachments[0].texture=t; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store; r.render(withViewport:CGRect(x:0,y:0,width:128,height:128),commandBuffer:cb,renderPassDescriptor:p); cb.commit(); cb.waitUntilCompleted(); var px=[UInt8](repeating:0,count:128*128*4); t.getBytes(&px,bytesPerRow:512,from:MTLRegionMake2D(0,0,128,128),mipmapLevel:0); var n=0,mx=0; for y in 0..<128 { for x in 0..<128 where px[(y*128+x)*4+2]>60 { n+=1; mx=max(mx,abs(x-64),abs(y-64)) } }; say("speed \(sp) t \(k) lit \(n) radius \(mx) err \(cb.error == nil)") } } }
test("utime2"){ for src in ["void main(){ gl_FragColor=vec4(fract(u_time*0.25),step(0.001,u_time),0.5,1.0); }"] { let s=mk(); let n=chk(128); n.shader=SKShader(source:src); s.addChild(n); let r=SKRenderer(device:dev); r.scene=s; let t=dev.makeTexture(descriptor:tdesc)!
  for tm in [100.0,101,102,103] { r.update(atTime:tm); let cb=q.makeCommandBuffer()!; let p=MTLRenderPassDescriptor(); p.colorAttachments[0].texture=t; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .store; r.render(withViewport:CGRect(x:0,y:0,width:128,height:128),commandBuffer:cb,renderPassDescriptor:p); cb.commit(); cb.waitUntilCompleted(); var px=[UInt8](repeating:0,count:128*128*4); t.getBytes(&px,bytesPerRow:512,from:MTLRegionMake2D(0,0,128,128),mipmapLevel:0); say("utime \(tm): \(px[0]) \(px[1]) \(px[2])") } } }
done()
