import Foundation
import CoreGraphics
import ImageIO
let base="Stack.iconset"
try FileManager.default.createDirectory(atPath:base,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
 for scale in [1,2] {
 let n=size*scale, space=CGColorSpaceCreateDeviceRGB()
 let c=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
 c.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
 func rgb(_ r:CGFloat,_ g:CGFloat,_ b:CGFloat,_ a:CGFloat=1)->CGColor { CGColor(red:r/255,green:g/255,blue:b/255,alpha:a) }
 func pill(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat)->CGPath {CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)}
 func gradient(_ color:[CGColor],_ a:CGPoint,_ b:CGPoint) {
    let g=CGGradient(colorsSpace:space,colors:color as CFArray,locations:nil)!
    c.drawLinearGradient(g,start:a,end:b,options:[.drawsAfterEndLocation,.drawsBeforeStartLocation])
 }
 func shadow(_ p:CGPath,_ y:CGFloat,_ blur:CGFloat,_ a:CGFloat){
    c.saveGState();let f=CGFloat(n)/1024
    c.setShadow(offset:CGSize(width:0,height:-y*f),blur:blur*f,color:rgb(120,12,5,a));c.addPath(p);c.setFillColor(rgb(255,100,42));c.fillPath();c.restoreGState()
 }
 func face(_ p:CGPath,_ colors:[CGColor],_ x:CGFloat,_ y:CGFloat,_ dx:CGFloat,_ dy:CGFloat) {
    c.saveGState();c.addPath(p);c.clip();gradient(colors,CGPoint(x:x,y:y),CGPoint(x:x+dx,y:y+dy));c.restoreGState()
 }
 let bg=pill(100,100,824,824,189)
 shadow(bg,10,21,0.23)
 face(bg,[rgb(255,196,58),rgb(255,112,21),rgb(255,64,54),rgb(223,29,74)],320,944,360,-898)
 c.saveGState();c.addPath(bg);c.clip()
 let glow=CGGradient(colorsSpace:space,colors:[rgb(255,243,143,0.55),rgb(255,212,50,0)] as CFArray,locations:nil)!
 c.drawRadialGradient(glow,startCenter:CGPoint(x:220,y:924),startRadius:0,endCenter:CGPoint(x:220,y:924),endRadius:580,options:[])
 c.setStrokeColor(rgb(255,252,211,0.36));c.setLineWidth(8);c.addPath(bg);c.strokePath()
 func tile(_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ radius:CGFloat)->CGPath{
    var t=CGAffineTransform(a:0.5,b:0.295,c:-0.5,d:0.295,tx:x,ty:y)
    return pill(-width/2,-width/2,width,width,radius).copy(using:&t)!
 }
 let white=rgb(255,255,255)
 for y:CGFloat in [394,502] {
    let plate=tile(512,y,604,84)
    shadow(plate,27,38,0.42)
    face(tile(512,y-13,604,84),[rgb(255,215,146),rgb(255,139,88),rgb(255,185,123)],218,y,588,0)
    face(plate,[rgb(255,249,206),rgb(255,162,100),rgb(255,246,216)],512,y+120,0,-273)
 }
 let d:CGFloat=n<=32 ? 168:161
 let w:CGFloat=604-2*d
 for (x,y) in [(512.0,616+0.59*d),(512-d,616),(512+d,616),(512,616-0.59*d)] {
    let cap=tile(x,y,w,62)
    shadow(tile(x,y-17,w,62),22,29,0.4)
    for k in stride(from:18,through:1,by:-2) {
        face(tile(x,y-CGFloat(k),w,62),[rgb(255,246,217),rgb(255,179,123),rgb(255,218,171)],x-w*0.5,y,w,0)
    }
    face(cap,[white,white,rgb(255,241,216)],x-30,y+80,42,-157)
 }
 c.restoreGState()
 let file=base+"/icon_\(size)x\(size)"+(scale==2 ? "@2x":"")+".png"
 let dest=CGImageDestinationCreateWithURL(URL(fileURLWithPath:file) as CFURL,"public.png" as CFString,1,nil)!
 CGImageDestinationAddImage(dest,c.makeImage()!,nil);CGImageDestinationFinalize(dest)
 }
}
