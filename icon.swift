import AppKit
// Draws the app icon at the size given: `icon <pixels> <out.png>`
@main struct Icon {
    static func main() {
        let n = Int(CommandLine.arguments[1])!, s = CGFloat(n) / 1024
        let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(n)); ctx.scaleBy(x: s, y: -s)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                           cornerWidth: 185, cornerHeight: 185, transform: nil))
        ctx.setFillColor(CGColor(srgbRed: 0.23, green: 0.50, blue: 0.96, alpha: 1)); ctx.fillPath()
        let b = CursorShape.bounds, k = 460 / b.height
        ctx.translateBy(x: 512, y: 512); ctx.scaleBy(x: k, y: k); ctx.translateBy(x: -b.midX, y: -b.midY)
        ctx.addPath(CursorShape.path); ctx.setFillColor(.white); ctx.fillPath()
        try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    }
}
