// swift scripts/Icon.swift <output.iconset>
import AppKit

let output = URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red:CGFloat(hex >> 16)/255,green:CGFloat((hex >> 8)&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha)
}
func render(_ size: Int) throws -> Data {
    let space = CGColorSpace(name:CGColorSpace.sRGB)!
    let c = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:space,
                      bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size)/1024
    c.scaleBy(x:scale,y:scale)
    let tile = CGPath(roundedRect:CGRect(x:100,y:100,width:824,height:824),cornerWidth:190,cornerHeight:190,transform:nil)
    c.saveGState()
    c.setShadow(offset:CGSize(width:0,height:-14*scale),blur:21*scale,color:color(0x51211e,0.28))
    c.addPath(tile); c.setFillColor(color(0xdb3624)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
    func gradient(_ colors:[CGColor],_ from:CGPoint,_ to:CGPoint){
        let g = CGGradient(colorsSpace:space,colors:colors as CFArray,locations:nil)!
        c.drawLinearGradient(g,start:from,end:to,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    gradient([color(0xff9f42),color(0xff5729),color(0xe12545)],CGPoint(x:340,y:935),CGPoint(x:660,y:100))
    c.setLineWidth(9); c.addPath(tile); c.setStrokeColor(color(0xffffff,0.3)); c.strokePath()
    let path = CGMutablePath()
    path.move(to:CGPoint(x:208,y:489))
    for (x,y) in [(349,489),(421,738),(554,286),(636,580),(680,489),(816,489)] {
        path.addLine(to:CGPoint(x:x,y:y))
    }
    c.setLineCap(.round); c.setLineJoin(.round); c.setLineWidth(size<=32 ? 82 : 71)
    c.setShadow(offset:CGSize(width:0,height:-10*scale),blur:14*scale,color:color(0x9f1618,0.34))
    c.addPath(path); c.setStrokeColor(color(0xfffdf9)); c.strokePath()
    return NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!
}
for width in [16,32,128,256,512] {
    for scale in [1,2] {
        let suffix = scale == 2 ? "@2x" : ""
        try render(width*scale).write(to:output.appendingPathComponent("icon_\(width)x\(width)\(suffix).png"))
    }
}
