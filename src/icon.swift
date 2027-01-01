import AppKit

// Two hand-drawn arrows, with no external icon, fonts or network requests.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n=size*scale, side=CGFloat(n)
        let canvas=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,
            colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:canvas)
        NSColor(white:0.08,alpha:1).setFill()
        NSBezierPath(roundedRect:NSRect(x:0.065*side,y:0.065*side,width:0.87*side,height:0.87*side),
                     xRadius:0.208*side,yRadius:0.208*side).fill()
        for flipped in [false,true] {
            func pt(_ x:CGFloat,_ y:CGFloat)->NSPoint {
                NSPoint(x:(flipped ? 1-x:x)*side,y:(flipped ? 1-y:y)*side)
            }
            NSColor(white:0.98,alpha:1).setStroke()
            let p=NSBezierPath()
            p.move(to:pt(0.25,0.57))
            p.curve(to:pt(0.74,0.59),controlPoint1:pt(0.27,0.78),controlPoint2:pt(0.6,0.78))
            p.move(to:pt(0.56,0.565))
            p.line(to:pt(0.75,0.575))
            p.line(to:pt(0.764,0.765))
            p.lineJoinStyle = .round
            p.lineCapStyle = .round
            p.lineWidth=side*0.067
            p.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name="icon_\(size)x\(size)\(scale==2 ? "@2x" : "").png"
        try canvas.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    }
}
