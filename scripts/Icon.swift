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
    c.setShadow(offset:CGSize(width:0,height:-14*scale),blur:21*scale,color:color(0x07332d,0.28))
    c.addPath(tile); c.setFillColor(color(0x09594e)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
    func gradient(_ colors:[CGColor],_ from:CGPoint,_ to:CGPoint){
        let g = CGGradient(colorsSpace:space,colors:colors as CFArray,locations:nil)!
        c.drawLinearGradient(g,start:from,end:to,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    gradient([color(0x15a599),color(0x08776e),color(0x00413f)],CGPoint(x:370,y:960),CGPoint(x:650,y:95))
    c.setLineWidth(10)
    c.addPath(tile)
    c.setStrokeColor(color(0xffffff,0.24))
    c.strokePath()

    // One continuous line from a pulse to a checkmark.
    let path = CGMutablePath()
    path.move(to:CGPoint(x:226,y:465))
    path.addLine(to:CGPoint(x:326,y:465))
    path.addLine(to:CGPoint(x:406,y:679))
    path.addLine(to:CGPoint(x:527,y:333))
    path.addLine(to:CGPoint(x:792,y:669))
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.setLineWidth(size<=32 ? 96 : 84)
    c.setShadow(offset:CGSize(width:0,height:-10*scale),blur:16*scale,color:color(0x003730,0.32))
    c.addPath(path)
    c.setStrokeColor(color(0xffffff))
    c.strokePath()
    c.setFillColor(color(0x9bf6c0))
    c.fillEllipse(in:CGRect(x:734,y:611,width:116,height:116))
    return NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!
}
for width in [16,32,128,256,512] {
    for scale in [1,2] {
        let suffix = scale == 2 ? "@2x" : ""
        try render(width*scale).write(to:output.appendingPathComponent("icon_\(width)x\(width)\(suffix).png"))
    }
}
