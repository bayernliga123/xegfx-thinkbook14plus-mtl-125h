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
test("tex_uv"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(texm(checker))); quadCheck("tex_uv",snap(s,c),[R,G,Bl,Wh]) }
test("tex_mtltexture"){ let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm_srgb,width:2,height:2,mipmapped:false); let t=dev.makeTexture(descriptor:d)!; let p:[UInt8]=[255,0,0,255, 0,255,0,255, 0,0,255,255, 255,255,255,255]; p.withUnsafeBytes{ t.replace(region:MTLRegionMake2D(0,0,2,2),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:8) }
  let (s,c)=scene(); s.rootNode.addChildNode(plane(texm(t))); quadCheck("tex_mtltexture",snap(s,c),[R,G,Bl,Wh]) }
test("tex_transform_repeat"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(texm(checker){ $0.contentsTransform=SCNMatrix4MakeScale(2,2,1); $0.wrapS = .repeat; $0.wrapT = .repeat })); let i=snap(s,c); ok("tex_transform_repeat",close(i.at(0.125,0.125),R,3)&&close(i.at(0.375,0.125),G,3)&&close(i.at(0.625,0.125),R,3)&&close(i.at(0.875,0.875),Wh,3),"\(i.at(0.125,0.125)) \(i.at(0.375,0.125)) \(i.at(0.625,0.125))") }
test("tex_clampToBorder"){ let (s,c)=scene(col(0,1,0)); s.rootNode.addChildNode(plane(texm(checker){ $0.contentsTransform=SCNMatrix4MakeTranslation(0.5,0,0); $0.wrapS = .clampToBorder })); let i=snap(s,c); ok("tex_clampToBorder",close(i.at(0.25,0.25),G,3),"left \(i.at(0.25,0.25)) right \(i.at(0.75,0.25))") }
test("tex_multiply_slot"){ let (s,c)=scene(); let m=mat(.constant,col(1,1,1)); m.multiply.contents=col(1,0.5,0); s.rootNode.addChildNode(plane(m)); px("tex_multiply_slot",snap(s,c),0.5,0.5,[255,128,0]) }
test("light_ambient"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.lambert,white))); s.rootNode.addChildNode(light(.ambient,500)); let e=u8(srgb(0.5)); px("light_ambient",snap(s,c),0.5,0.5,[e,e,e]) }
test("light_colored_two"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.lambert,white))); let a=light(.directional); a.light!.color=col(1,0,0); let bb=light(.directional); bb.light!.color=col(0,0,1); s.rootNode.addChildNode(a); s.rootNode.addChildNode(bb); px("light_colored_two",snap(s,c),0.5,0.5,[255,0,255]) }
test("light_omni_falloff"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.lambert,white))); let l=light(.omni); l.position=SCNVector3(0,0,1); l.light!.attenuationStartDistance=0; l.light!.attenuationEndDistance=1.2; l.light!.attenuationFalloffExponent=1; s.rootNode.addChildNode(l); let i=snap(s,c); ok("light_omni_falloff",i.at(0.5,0.5)[0]>i.at(0.75,0.5)[0] && i.at(0.99,0.5)[0]<10,"centre \(i.at(0.5,0.5)[0]) mid \(i.at(0.75,0.5)[0]) edge \(i.at(0.99,0.5)[0])") }
test("light_spot"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.lambert,white))); let l=light(.spot); l.position=SCNVector3(0,0,1); l.light!.spotInnerAngle=60; l.light!.spotOuterAngle=62; s.rootNode.addChildNode(l); let i=snap(s,c)
  // cone half angle 30..31 deg at distance 1: radius 0.58..0.60; pixel x of radius r = 0.5+r/2
  ok("light_spot",i.at(0.5+0.50/2,0.5)[0]>150 && i.at(0.5+0.70/2,0.5)[0]<10,"inside \(i.at(0.75,0.5)[0]) outside \(i.at(0.85,0.5)[0])") }
test("light_category"){ let (s,c)=scene(); let a=plane(mat(.lambert,white),0.8); a.position.x = -0.5; a.categoryBitMask=2; let bb=plane(mat(.lambert,white),0.8); bb.position.x=0.5; bb.categoryBitMask=4; let l=light(.directional); l.light!.categoryBitMask=2; s.rootNode.addChildNode(a); s.rootNode.addChildNode(bb); s.rootNode.addChildNode(l); let am=light(.ambient,0); s.rootNode.addChildNode(am); let i=snap(s,c); ok("light_category",i.at(0.25,0.5)[0]>240 && i.at(0.75,0.5)[0]<10,"\(i.at(0.25,0.5)[0]) \(i.at(0.75,0.5)[0])") }
test("light_many"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.lambert,white))); for _ in 0..<8 { let l=light(.directional,100); s.rootNode.addChildNode(l) }; let e=u8(srgb(0.8)); px("light_many",snap(s,c),0.5,0.5,[e,e,e],4) }
test("light_ies_area"){ if #available(macOS 10.15,*) { let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.physicallyBased,white))); let l=light(.area,1000); l.position=SCNVector3(0,0,1); s.rootNode.addChildNode(l); let i=snap(s,c); ok("light_area",i.at(0.5,0.5)[0]>40 && i.at(0.5,0.5)[0]>=i.at(0.02,0.02)[0],"centre \(i.at(0.5,0.5)) corner \(i.at(0.02,0.02))") } }
test("light_gobo"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.lambert,white))); let l=light(.spot); l.position=SCNVector3(0,0,1); l.light!.spotInnerAngle=100; l.light!.spotOuterAngle=101; l.light!.gobo!.contents=col(0,1,0); s.rootNode.addChildNode(l); let g=snap(s,c).at(0.5,0.5); ok("light_gobo",g[1]>200&&g[0]<20,"\(g)") }
test("light_probe_sh"){ let (s,c)=scene(); let m=mat(.physicallyBased,white); m.roughness.contents=1.0; m.metalness.contents=0.0; s.rootNode.addChildNode(plane(m)); s.lightingEnvironment.contents=col(0.5,0.5,0.5); s.lightingEnvironment.intensity=1; let g=snap(s,c).at(0.5,0.5); ok("light_probe_sh",g[0]>90&&g[0]<160&&abs(g[0]-g[2])<6,"\(g)") }
test("normal_map"){ let (s,c)=scene(); let m=mat(.lambert,white); m.normal.contents=NSColor(deviceRed:128/255.0+0.866/2,green:128/255.0,blue:0.75,alpha:1); s.rootNode.addChildNode(plane(m)); s.rootNode.addChildNode(light(.directional)); let g=snap(s,c).at(0.5,0.5); let e=u8(srgb(0.5)); ok("normal_map",abs(g[0]-e)<14,"got \(g) want about \(e)") }
test("fog_linear"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.constant,col(1,0,0)))); s.fogColor=col(0,0,1); s.fogStartDistance=0; s.fogEndDistance=10; s.fogDensityExponent=1; let e=u8(srgb(0.5)); px("fog_linear",snap(s,c),0.5,0.5,[e,0,e],4) }
for (n,bm,want) in [("alpha",SCNBlendMode.alpha,[255,128,0]),("add",.add,[255,128,0]),("subtract",.subtract,[0,128,0]),("multiply",.multiply,[0,0,0]),("screen",.screen,[255,128,0]),("replace",.replace,[255,0,0])] {
  test("blend_"+n){ let (s,c)=scene(col(0,u8(srgb(0.0))==0 ? 0 : 0,0)); s.background.contents=col(0,128.0/255,0); let m=mat(.constant,col(1,0,0)); m.blendMode=bm; s.rootNode.addChildNode(plane(m,1)); px("blend_"+n,snap(s,c),0.5,0.5,want,4) } }
test("transparent_order"){ let (s,c)=scene(); for (z,cl) in [(0.0,col(1,0,0,1)),(1.0,col(0,1,0,0.5))] { let p=plane(mat(.constant,cl),1); p.position.z=CGFloat(z); s.rootNode.addChildNode(p) }; let e=u8(srgb(0.5)); let g=snap(s,c).at(0.5,0.5); ok("transparent_order",close(g,[e,e,0],5)||close(g,[128,128,0],5),"\(g)") }
test("rendering_order"){ let (s,c)=scene(); let a=plane(mat(.constant,col(1,0,0)),1); a.geometry!.materials[0].writesToDepthBuffer=false; a.geometry!.materials[0].readsFromDepthBuffer=false; a.renderingOrder=10; let bb=plane(mat(.constant,col(0,1,0)),1); bb.position.z=1; s.rootNode.addChildNode(a); s.rootNode.addChildNode(bb); px("rendering_order",snap(s,c),0.5,0.5,R) }
test("depth_order"){ let (s,c)=scene(); for (z,cl) in [(1.0,col(0,1,0)),(0.0,col(1,0,0)),(-1.0,col(0,0,1))] { let p=plane(mat(.constant,cl),1); p.position.z=CGFloat(z); s.rootNode.addChildNode(p) }; px("depth_order",snap(s,c),0.5,0.5,G) }
test("cull_doublesided"){ let (s,c)=scene(col(0,0,1)); let m=mat(.constant,col(1,0,0)); let p=plane(m,1); p.eulerAngles.y = .pi; s.rootNode.addChildNode(p); px("cull_back",snap(s,c),0.5,0.5,Bl); m.isDoubleSided=true; px("doublesided",snap(s,c),0.5,0.5,R) }
test("fill_lines"){ let (s,c)=scene(); let m=mat(.constant,white); m.fillMode = .lines; s.rootNode.addChildNode(plane(m,1)); let i=snap(s,c); let n=i.count{$0[0]>128}; ok("fill_lines",n>200&&n<900,"\(n) pixels") }
test("primitives"){ for (n,pt) in [("point",SCNGeometryPrimitiveType.point),("line",.line),("strip",.triangleStrip),("polygon",.polygon)] {
  let v:[SCNVector3]=[SCNVector3(-0.5,-0.5,0),SCNVector3(0.5,-0.5,0),SCNVector3(-0.5,0.5,0),SCNVector3(0.5,0.5,0)]
  let e:SCNGeometryElement
  switch pt { case .point: e=SCNGeometryElement(indices:[UInt16(0),1,2,3],primitiveType:.point); e.pointSize=10; e.minimumPointScreenSpaceRadius=5; e.maximumPointScreenSpaceRadius=5
    case .line: e=SCNGeometryElement(indices:[UInt16(0),1,2,3],primitiveType:.line)
    case .triangleStrip: e=SCNGeometryElement(indices:[UInt16(0),1,2,3],primitiveType:.triangleStrip)
    default: var d=[UInt16(4),0,1,3,2]; e=SCNGeometryElement(data:Data(bytes:&d,count:10),primitiveType:.polygon,primitiveCount:1,bytesPerIndex:2) }
  let g=SCNGeometry(sources:[SCNGeometrySource(vertices:v)],elements:[e]); g.materials=[mat(.constant,white)]; g.materials[0].isDoubleSided=true; let (s,c)=scene(); s.rootNode.addChildNode(SCNNode(geometry:g)); let i=snap(s,c); let k=i.count{$0[0]>128}
  let good = n=="point" ? k>200&&k<500 : n=="line" ? k>=100&&k<=300 : abs(k-4096)<=260
  ok("prim_"+n,good,"\(k) pixels") } }
test("vertex_colors"){ let v:[SCNVector3]=[SCNVector3(-1,-1,0),SCNVector3(1,-1,0),SCNVector3(1,1,0),SCNVector3(-1,1,0)]; let cl:[SIMD3<Float>]=[[1,0,0],[1,0,0],[0,0,1],[0,0,1]]
  let cs=SCNGeometrySource(data:cl.withUnsafeBufferPointer{Data(buffer:$0)},semantic:.color,vectorCount:4,usesFloatComponents:true,componentsPerVector:3,bytesPerComponent:4,dataOffset:0,dataStride:16)
  let g=SCNGeometry(sources:[SCNGeometrySource(vertices:v),cs],elements:[SCNGeometryElement(indices:[UInt16(0),1,2,0,2,3],primitiveType:.triangles)]); g.materials=[mat(.constant,white)]; let (s,c)=scene(); s.rootNode.addChildNode(SCNNode(geometry:g)); let i=snap(s,c); let m=i.at(0.5,0.5); ok("vertex_colors",i.at(0.5,0.02)[2]>240 && i.at(0.5,0.98)[0]>240 && abs(m[0]-m[2])<12,"top \(i.at(0.5,0.02)) mid \(m) bottom \(i.at(0.5,0.98))") }
test("uint32_indices_big"){ // 200x200 quad grid with 32-bit indices
  var v:[SCNVector3]=[]; var idx:[UInt32]=[]; let n=300; for y in 0...n { for x in 0...n { v.append(SCNVector3(Float(x)/Float(n)*2-1,Float(y)/Float(n)*2-1,0)) } }
  for y in 0..<n { for x in 0..<n { let a=UInt32(y*(n+1)+x); idx += [a,a+1,a+UInt32(n)+2,a,a+UInt32(n)+2,a+UInt32(n)+1] } }
  let g=SCNGeometry(sources:[SCNGeometrySource(vertices:v)],elements:[SCNGeometryElement(indices:idx,primitiveType:.triangles)]); g.materials=[mat(.constant,white)]; let (s,c)=scene(); s.rootNode.addChildNode(SCNNode(geometry:g)); let k=snap(s,c).count{$0[0]>250}; ok("uint32_indices_big",k==128*128,"\(k)") }
test("instancing_2000_nodes"){ let (s,c)=scene(); let p=SCNPlane(width:2.0/40,height:2.0/50); p.materials=[mat(.constant,white)]; for i in 0..<2000 { let n=SCNNode(geometry:p); n.position=SCNVector3(-1+2.0/40*(Double(i%40)+0.5), -1+2.0/50*(Double(i/40)+0.5), 0); s.rootNode.addChildNode(n) }; let k=snap(s,c).count{$0[0]>250}; ok("instancing_2000_nodes",abs(k-16384)<=200,"\(k)") }
test("lod"){ let near=SCNPlane(width:1,height:1); near.materials=[mat(.constant,col(1,0,0))]; let far=SCNPlane(width:1,height:1); far.materials=[mat(.constant,col(0,1,0))]; near.levelsOfDetail=[SCNLevelOfDetail(geometry:far,worldSpaceDistance:3)]; let (s,c)=scene(); s.rootNode.addChildNode(SCNNode(geometry:near)); c.camera!.usesOrthographicProjection=false; c.position=SCNVector3(0,0,2); px("lod_near",snap(s,c),0.5,0.5,R); c.position=SCNVector3(0,0,5); px("lod_far",snap(s,c),0.5,0.5,G) }
test("subdivision"){ let bx=SCNBox(width:1,height:1,length:1,chamferRadius:0); bx.materials=[mat(.constant,white)]; bx.subdivisionLevel=3; let (s,c)=scene(); s.rootNode.addChildNode(SCNNode(geometry:bx)); let k=snap(s,c).count{$0[0]>128}; ok("subdivision",k>800&&k<=4200,"\(k) pixels (smoothed cube, smaller than 4096)") }
test("tessellator"){ let p=SCNPlane(width:1,height:1); p.materials=[mat(.constant,white)]; let t=SCNGeometryTessellator(); t.edgeTessellationFactor=8; t.insideTessellationFactor=8; p.tessellator=t; let (s,c)=scene(); s.rootNode.addChildNode(SCNNode(geometry:p)); let k=snap(s,c).count{$0[0]>128}; ok("tessellator",abs(k-4096)<=200,"\(k)")
  p.materials[0].fillMode = .lines; let l=snap(s,c).count{$0[0]>128}; ok("tessellator_lines",l>600&&l<3500,"\(l)") }
test("text_shape"){ let path=NSBezierPath(ovalIn:NSRect(x:-0.5,y:-0.5,width:1,height:1)); path.flatness=0.001; let sh=SCNShape(path:path,extrusionDepth:0.1); sh.materials=[mat(.constant,white)]; let (s,c)=scene(); s.rootNode.addChildNode(SCNNode(geometry:sh)); let k=snap(s,c).count{$0[0]>128}; ok("shape_circle",abs(k-3217)<=150,"\(k) want 3217")
  let t=SCNText(string:"I",extrusionDepth:0); t.font=NSFont.boldSystemFont(ofSize:1); t.flatness=0.01; t.materials=[mat(.constant,white)]; let (s2,c2)=scene(); let n=SCNNode(geometry:t); n.position=SCNVector3(-0.1,-0.5,0); s2.rootNode.addChildNode(n); let k2=snap(s2,c2).count{$0[0]>128}; ok("text_I",k2>200&&k2<2000,"\(k2)") }
test("clone_hierarchy"){ let (s,c)=scene(); let parent=SCNNode(); parent.position.x=0.5; parent.scale=SCNVector3(0.5,0.5,0.5); let ch=plane(mat(.constant,white),1); ch.position.y=1; parent.addChildNode(ch); s.rootNode.addChildNode(parent); let i=snap(s,c); ok("clone_hierarchy",i.at(0.75,0.25)[0]>240&&i.at(0.25,0.25)[0]<10&&i.count{$0[0]>128}>900,"\(i.count{$0[0]>128}) pixels") }
test("constraint_lookat_billboard"){ let (s,c)=scene(); let p=plane(mat(.constant,white),1); p.eulerAngles.y=1.3; p.constraints=[SCNBillboardConstraint()]; s.rootNode.addChildNode(p); let r=SCNRenderer(device:dev,options:nil); r.scene=s; r.pointOfView=c; var k=0; for t in 0..<3 { let i=r.snapshot(atTime:Double(t),with:CGSize(width:128,height:128),antialiasingMode:.none); k=img(i.cgImage(forProposedRect:nil,context:nil,hints:nil)!).count{$0[0]>128} }; ok("billboard",abs(k-4096)<=200,"\(k)") }
test("animation_time"){ let (s,c)=scene(); let p=plane(mat(.constant,white),0.5); let a=CABasicAnimation(keyPath:"position.x"); a.fromValue=0; a.toValue=1; a.duration=10; a.usesSceneTimeBase=true; p.addAnimation(a,forKey:"m"); s.rootNode.addChildNode(p); let i=snap(s,c,t:5); ok("animation_time",i.at(0.75,0.5)[0]>240&&i.at(0.45,0.5)[0]<10,"\(i.at(0.75,0.5)[0]) \(i.at(0.45,0.5)[0])") }
test("physics"){ let (s,c)=scene(); let p=plane(mat(.constant,white),0.25); p.position.y=0.75; p.physicsBody=SCNPhysicsBody(type:.dynamic,shape:nil); p.physicsBody!.damping=0; s.rootNode.addChildNode(p); s.physicsWorld.gravity=SCNVector3(0,-2,0); s.physicsWorld.timeStep=1.0/600; let r=SCNRenderer(device:dev,options:nil); r.scene=s; r.pointOfView=c; var i=Img(w:1,h:1,p:[0,0,0,0]); for k in 0...60 { let x=r.snapshot(atTime:1+Double(k)/60,with:CGSize(width:128,height:128),antialiasingMode:.none); if k==60 { i=img(x.cgImage(forProposedRect:nil,context:nil,hints:nil)!) } }; let y=p.presentation.position.y; ok("physics_fall",abs(y - (-0.25))<0.08,"y \(y) want -0.25") }
test("morpher_normals_many"){ func geo(_ dx:Float)->SCNGeometry{ let v=[SCNVector3(-0.25+dx,-0.25,0),SCNVector3(0.25+dx,-0.25,0),SCNVector3(0.25+dx,0.25,0),SCNVector3(-0.25+dx,0.25,0)]; return SCNGeometry(sources:[SCNGeometrySource(vertices:v)],elements:[SCNGeometryElement(indices:[UInt16(0),1,2,0,2,3],primitiveType:.triangles)]) }
  for mode in [SCNMorpherCalculationMode.normalized,.additive] { let base=geo(0); base.materials=[mat(.constant,white)]; let n=SCNNode(geometry:base); let m=SCNMorpher(); m.calculationMode=mode; m.targets=(0..<12).map{ geo($0==7 ? 0.5 : ($0==9 ? -0.5 : 0)) }; if mode == .additive { m.targets=(0..<12).map{ geo($0==7 ? 0.5 : 0) } }; n.morpher=m; m.setWeight(1,forTargetAt:7); let (s,c)=scene(); s.rootNode.addChildNode(n); let i=snap(s,c)
    let x = mode == .normalized ? 0.75 : 0.75; ok("morph12_\(mode.rawValue)",i.at(x,0.5)[0]>240&&i.at(0.45,0.5)[0]<10,"at moved \(i.at(x,0.5)[0]) at base \(i.at(0.45,0.5)[0])") } }
test("skin_two_bones"){ let v=[SCNVector3(-0.75,-0.25,0),SCNVector3(-0.25,-0.25,0),SCNVector3(-0.25,0.25,0),SCNVector3(-0.75,0.25,0), SCNVector3(0.25,-0.25,0),SCNVector3(0.75,-0.25,0),SCNVector3(0.75,0.25,0),SCNVector3(0.25,0.25,0)]
  let g=SCNGeometry(sources:[SCNGeometrySource(vertices:v)],elements:[SCNGeometryElement(indices:[UInt16(0),1,2,0,2,3,4,5,6,4,6,7],primitiveType:.triangles)]); g.materials=[mat(.constant,white)]
  let wt:[Float]=(0..<8).flatMap{_ in [Float(0.5),0.5]}; let bi:[UInt16]=(0..<8).flatMap{ $0<4 ? [UInt16(0),0] : [1,1] }
  let ws=SCNGeometrySource(data:wt.withUnsafeBufferPointer{Data(buffer:$0)},semantic:.boneWeights,vectorCount:8,usesFloatComponents:true,componentsPerVector:2,bytesPerComponent:4,dataOffset:0,dataStride:8)
  let isv=SCNGeometrySource(data:bi.withUnsafeBufferPointer{Data(buffer:$0)},semantic:.boneIndices,vectorCount:8,usesFloatComponents:false,componentsPerVector:2,bytesPerComponent:2,dataOffset:0,dataStride:4)
  let (s,c)=scene(); let b0=SCNNode(), b1=SCNNode(); s.rootNode.addChildNode(b0); s.rootNode.addChildNode(b1); let n=SCNNode(geometry:g); n.skinner=SCNSkinner(baseGeometry:g,bones:[b0,b1],boneInverseBindTransforms:[NSValue(scnMatrix4:SCNMatrix4Identity),NSValue(scnMatrix4:SCNMatrix4Identity)],boneWeights:ws,boneIndices:isv); s.rootNode.addChildNode(n); b0.position.y=0.5; b1.position.y = -0.5; let i=snap(s,c); ok("skin_two_bones",i.at(0.25,0.25)[0]>240&&i.at(0.75,0.75)[0]>240&&i.at(0.25,0.5)[0]<10,"\(i.at(0.25,0.25)[0]) \(i.at(0.75,0.75)[0]) \(i.at(0.25,0.5)[0])") }
test("shader_modifier_lighting_args"){ let (s,c)=scene(); let m=mat(.lambert,white); m.shaderModifiers=[.lightingModel:"_lightingContribution.diffuse = float3(0.0, 0.0, 1.0);"]; s.rootNode.addChildNode(plane(m)); s.rootNode.addChildNode(light(.directional)); px("modifier_lighting",snap(s,c),0.5,0.5,Bl)
  let m2=mat(.constant,white); m2.shaderModifiers=[.fragment:"#pragma arguments\nfloat level;\nfloat3 tint;\n#pragma body\n_output.color = float4(tint * level, 1.0);"]; m2.setValue(NSNumber(value:1.0),forKey:"level"); m2.setValue(NSValue(scnVector3:SCNVector3(1,0,1)),forKey:"tint"); let (s2,c2)=scene(); s2.rootNode.addChildNode(plane(m2)); px("modifier_args",snap(s2,c2),0.5,0.5,[255,0,255]) }
let msl="""
#include <metal_stdlib>
using namespace metal;
#include <SceneKit/scn_metal>
"""
let prog="""
#include <metal_stdlib>
using namespace metal;
struct VI{ float3 position [[attribute(0)]]; float2 uv [[attribute(3)]]; };
struct VO{ float4 p [[position]]; float2 uv; };
struct Node{ float4x4 modelViewProjectionTransform; };
struct U{ float4 tint; };
vertex VO pv(VI in [[stage_in]], constant Node& scn_node [[buffer(1)]]){ VO o; o.p=scn_node.modelViewProjectionTransform*float4(in.position,1); o.uv=in.position.xy; return o; }
fragment float4 pf(VO in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> t [[texture(0)]]){ constexpr sampler s(filter::nearest); return u.tint * t.sample(s,float2(0.25,0.25)); }
struct QI{ float4 position [[attribute(0)]]; };
struct QO{ float4 p [[position]]; float2 uv; };
vertex QO qv(QI in [[stage_in]]){ QO o; o.p=float4(in.position.xy,0,1); o.uv=in.position.xy*float2(.5,-.5)+.5; return o; }
fragment float4 add(QO in [[stage_in]], texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]]){ constexpr sampler s(filter::nearest); return a.sample(s,in.uv)+b.sample(s,in.uv); }
fragment float4 half_(QO in [[stage_in]], texture2d<float> a [[texture(0)]]){ constexpr sampler s(filter::linear); return float4(a.sample(s,in.uv).rgb*0.5,1); }
"""
test("program_uniform_texture"){ let lib=try! dev.makeLibrary(source:prog,options:nil); let (s,c)=scene(); let pr=SCNProgram(); pr.library=lib; pr.vertexFunctionName="pv"; pr.fragmentFunctionName="pf"; let m=SCNMaterial(); m.program=pr
  var tint=SIMD4<Float>(1,1,1,1); m.setValue(Data(bytes:&tint,count:16),forKey:"u"); m.setValue(SCNMaterialProperty(contents:checker),forKey:"t"); s.rootNode.addChildNode(plane(m,1)); px("program_uniform_texture",snap(s,c),0.5,0.5,R)
  var hb=false; pr.handleBinding(ofBufferNamed:"u", frequency: .perFrame, handler: { (st: any SCNBufferStream, node: SCNNode, shd: any SCNShadable, r: SCNRenderer) in var v=SIMD4<Float>(1,1,1,1); st.writeBytes(&v,count:16); hb=true }); px("program_handlebinding",snap(s,c),0.5,0.5,R); ok("program_handler_called",hb) }
test("technique_two_pass"){ let lib=try! dev.makeLibrary(source:prog,options:nil)
  let d:[String:Any]=["passes":["p1":["draw":"DRAW_QUAD","metalVertexShader":"qv","metalFragmentShader":"half_","inputs":["a":"COLOR"],"outputs":["color":"tmp"]],"p2":["draw":"DRAW_QUAD","metalVertexShader":"qv","metalFragmentShader":"add","inputs":["a":"tmp","b":"tmp"],"outputs":["color":"COLOR"]]],"sequence":["p1","p2"],"targets":["tmp":["type":"color","size":"64x64"]],"symbols":[:]]
  if let t=SCNTechnique(dictionary:d){ t.library=lib; let (s,c)=scene(col(1,0.5,0)); let g=snap(s,c,setup:{$0.technique=t}).at(0.5,0.5); ok("technique_two_pass",close(g,[255,128,0],6),"\(g)") } else { ok("technique_two_pass",false,"refused") } }
func hdr(_ f:@escaping (SCNCamera)->Void,_ color:NSColor=NSColor(srgbRed:0.5,green:0.25,blue:0.75,alpha:1))->[Int]{ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.constant,color))); c.camera!.wantsHDR=true; c.camera!.wantsExposureAdaptation=false; c.camera!.minimumExposure=0; c.camera!.maximumExposure=0; f(c.camera!); return snap(s,c).at(0.5,0.5) }
test("camera_hdr"){ let base=hdr{_ in}; say("base \(base)")
  let sat=hdr{ $0.saturation=0 }; ok("camera_saturation0",abs(sat[0]-sat[1])<4&&abs(sat[1]-sat[2])<4,"\(sat)")
  let up=hdr{ $0.exposureOffset=1 }; ok("camera_exposure_up",up[1]>base[1]+20,"\(up) base \(base)")
  let vg=hdr{ $0.vignettingIntensity=1; $0.vignettingPower=1 }; ok("camera_vignette_centre",close(vg,Array(base[0..<3]),6),"\(vg)")
  let gr=hdr({ (cm: SCNCamera) in cm.colorGrading.contents=srgbImg(16*16,16){ x,y in (UInt8(255-(x%16)*17),UInt8(255-y*17),UInt8(255-(x/16)*17),255) } }); ok("camera_colorgrading_invert",gr[0]>gr[2]-200 && abs(gr[1]-(255-base[1]))<30,"\(gr) base \(base)") }
test("wireframe_debug_stats"){ let (s,c)=scene(); s.rootNode.addChildNode(plane(mat(.constant,white),1)); let i=snap(s,c,setup:{ $0.debugOptions=[.renderAsWireframe]; $0.showsStatistics=true }); let n=i.count{$0[0]>128}; ok("debug_wireframe",n<1500&&n>100,"\(n)") }
test("video_and_layer_contents"){ let l=CALayer(); l.frame=CGRect(x:0,y:0,width:64,height:64); l.backgroundColor=col(0,1,1).cgColor; let (s,c)=scene(); s.rootNode.addChildNode(plane(texm(l))); px("layer_contents",snap(s,c),0.5,0.5,[0,255,255],4) }
test("spritekit_contents"){ let sk=SKScene(size:CGSize(width:64,height:64)); sk.backgroundColor=col(1,1,0); let (s,c)=scene(); s.rootNode.addChildNode(plane(texm(sk))); px("skscene_contents",snap(s,c),0.5,0.5,[255,255,0],4)
  let ov=SKScene(size:CGSize(width:128,height:128)); ov.backgroundColor = .clear; let n=SKSpriteNode(color:col(0,1,0),size:CGSize(width:40,height:40)); n.position=CGPoint(x:20,y:20); ov.addChild(n); let (s2,c2)=scene(col(0,0,1)); let i=snap(s2,c2,setup:{$0.overlaySKScene=ov}); ok("overlay_skscene",close(i.at(0.1,0.9),G,4)&&close(i.at(0.5,0.5),Bl,4),"\(i.at(0.1,0.9)) \(i.at(0.5,0.5))") }
done()
