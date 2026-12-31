import SceneKit
import AppKit
import SpriteKit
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
func scene(_ bg:NSColor = .black)->(SCNScene,SCNNode){ let s=SCNScene(); s.background.contents=bg; let c=SCNNode(); c.camera=SCNCamera(); c.camera!.usesOrthographicProjection=true; c.camera!.orthographicScale=1; c.position=SCNVector3(0,0,5); s.rootNode.addChildNode(c); return (s,c) }
func snap(_ s:SCNScene,_ cam:SCNNode,_ aa:SCNAntialiasingMode = .none,t:Double=0,setup:((SCNRenderer)->Void)?=nil)->Img{
  let r=SCNRenderer(device:dev,options:nil); r.scene=s; r.pointOfView=cam; setup?(r)
  let i=r.snapshot(atTime:t,with:CGSize(width:128,height:128),antialiasingMode:aa); return img(i.cgImage(forProposedRect:nil,context:nil,hints:nil)!) }
func mat(_ model:SCNMaterial.LightingModel,_ c:Any)->SCNMaterial{ let m=SCNMaterial(); m.lightingModel=model; m.diffuse.contents=c; return m }
func plane(_ m:SCNMaterial,_ w:CGFloat=2,_ h:CGFloat?=nil)->SCNNode{ let p=SCNPlane(width:w,height:h ?? w); p.materials=[m]; return SCNNode(geometry:p) }
func light(_ t:SCNLight.LightType,_ i:CGFloat=1000)->SCNNode{ let n=SCNNode(); n.light=SCNLight(); n.light!.type=t; n.light!.intensity=i; n.light!.color=NSColor.white; return n }
let white=NSColor.white
func px(_ n:String,_ i:Img,_ x:Double,_ y:Double,_ want:[Int],_ tol:Int=3){ ok(n,close(i.at(x,y),want,tol),"got \(i.at(x,y)) want \(want)") }
func srgbImg(_ w:Int,_ h:Int,_ f:(Int,Int)->(UInt8,UInt8,UInt8,UInt8))->CGImage{ var p=[UInt8](repeating:0,count:w*h*4); for y in 0..<h{ for x in 0..<w{ let c=f(x,y); p[(y*w+x)*4]=c.0; p[(y*w+x)*4+1]=c.1; p[(y*w+x)*4+2]=c.2; p[(y*w+x)*4+3]=c.3 } }
  return p.withUnsafeMutableBytes{ CGContext(data:$0.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()! } }
let checker=srgbImg(2,2){ x,y in [(255,0,0,255),(0,255,0,255),(0,0,255,255),(255,255,255,255)][y*2+x] }
func texm(_ c:Any,_ f:((SCNMaterialProperty)->Void)?=nil)->SCNMaterial{ let m=mat(.constant,c); m.diffuse.magnificationFilter = .nearest; m.diffuse.minificationFilter = .nearest; m.diffuse.mipFilter = .none; f?(m.diffuse); return m }
func quadCheck(_ n:String,_ i:Img,_ want:[[Int]]){ let g=[i.at(0.25,0.25),i.at(0.75,0.25),i.at(0.25,0.75),i.at(0.75,0.75)]; ok(n,(0..<4).allSatisfy{close(g[$0],want[$0],3)},"got \(g.map{Array($0[0..<3])}) want \(want)") }
let R=[255,0,0],G=[0,255,0],Bl=[0,0,255],Wh=[255,255,255],K=[0,0,0]
func nsimg(_ c:(UInt8,UInt8,UInt8))->NSImage{ NSImage(cgImage:srgbImg(8,8){_,_ in (c.0,c.1,c.2,255)},size:NSSize(width:8,height:8)) }
func multi(_ s:SCNScene,_ cam:SCNNode,_ n:Int,_ st:Double? = nil)->Img{ let r=SCNRenderer(device:dev,options:nil); r.scene=s; r.pointOfView=cam; var i=Img(w:1,h:1,p:[0,0,0,0]); for t in 0..<n { if let st=st { r.sceneTime=st }; let x=r.snapshot(atTime:Double(t)/60,with:CGSize(width:128,height:128),antialiasingMode:.none); i=img(x.cgImage(forProposedRect:nil,context:nil,hints:nil)!); usleep(20000) }; return i }
test("probe2"){ for (n,w,h) in [("2x1",64,32),("strip6",96,16)] { let gi=NSImage(cgImage:srgbImg(w,h){_,_ in (128,128,128,255)},size:NSSize(width:w,height:h)); let (s,c)=scene(); let m=mat(.physicallyBased,white); m.roughness.contents=1.0; m.metalness.contents=0.0; s.rootNode.addChildNode(plane(m)); s.lightingEnvironment.contents=gi; say("probe \(n) \(snap(s,c).at(0.5,0.5)) multi \(multi(s,c,4).at(0.5,0.5))") } }
test("layer"){ let l=CALayer(); l.frame=CGRect(x:0,y:0,width:64,height:64); l.backgroundColor=col(0,1,1).cgColor; let sub=CALayer(); sub.frame=CGRect(x:0,y:0,width:64,height:64); sub.backgroundColor=col(1,0,1).cgColor; let root=CALayer(); root.frame=l.frame; root.addSublayer(sub)
  for (n,ly) in [("plain",l),("sub",root)] { CATransaction.flush(); let (s,c)=scene(col(0,0,1)); s.rootNode.addChildNode(plane(texm(ly),1)); let r=SCNRenderer(device:dev,options:nil); r.scene=s; r.pointOfView=c; var g:[Int]=[]; for t in 0..<10 { let x=r.snapshot(atTime:Double(t)/60,with:CGSize(width:128,height:128),antialiasingMode:.none); g=img(x.cgImage(forProposedRect:nil,context:nil,hints:nil)!).at(0.5,0.5); CATransaction.flush(); RunLoop.current.run(until:Date().addingTimeInterval(0.05)) }; say("layer \(n) \(g)") }
  let ti=NSImage(cgImage:checker,size:NSSize(width:2,height:2)); let (s,c)=scene(); s.rootNode.addChildNode(plane(texm(ti))); say("nsimage \(snap(s,c).at(0.25,0.25))") }
done()
