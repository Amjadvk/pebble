import AppKit
import CoreGraphics

struct RGBA: Codable, Equatable {
    var r, g, b, a: Double
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { (self.r, self.g, self.b, self.a) = (r, g, b, a) }
    init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .systemBlue
        self.init(c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }
    func cg(_ alpha: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a * alpha) }
    var ns: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    /// Turns the hue and scales the brightness, for a gradient partner that belongs with this colour.
    func shifted(hue: Double, brightness: Double) -> RGBA {
        let c = ns
        return RGBA(NSColor(hue: (c.hueComponent + hue + 1).truncatingRemainder(dividingBy: 1),
                            saturation: c.saturationComponent, brightness: min(1, c.brightnessComponent * brightness),
                            alpha: c.alphaComponent))
    }
}

/// Everything about how the cursor looks. Saved looks are just stored copies of this.
struct Look: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable { case pebble, arrow, dart, drop, dot, image }
    enum Fill: String, Codable, CaseIterable { case solid, gradient, glass }

    var shape = Shape.pebble
    var fill = Fill.gradient
    var color = RGBA(0.42, 0.84, 0.98)
    var color2 = RGBA(0.20, 0.38, 0.93)
    var outline = true
    var outlineColor = RGBA(1, 1, 1)
    var shadow = true
    var height = 18.0
    /// File name inside Pebble's Images folder, and the click point as a fraction of the image (y-down).
    var image: String?
    var clickX = 0.0, clickY = 0.0
}

struct SavedLook: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var look: Look
}

enum CursorKind: String, CaseIterable { case arrow, beam, hand }

/// An outline with its click point. Coordinates are y-down; `unit` is how many of them make one point
/// when the cursor is at its standard 18-point height.
struct Glyph {
    var path: CGPath
    var tip: CGPoint
    var unit: CGFloat

    static func of(_ kind: CursorKind, _ look: Look) -> Glyph {
        switch kind {
        case .beam: return beam
        case .hand: return hand
        case .arrow:
            switch look.shape {
            case .pebble, .image: return pebble
            case .arrow: return arrow
            case .dart: return dart
            case .drop: return drop
            case .dot: return dot
            }
        }
    }

    private static let pebble = Glyph(path: CursorShape.path, tip: CursorShape.tip, unit: CursorShape.bounds.height / 18)
    private static let arrow = pointed(rounded([(0, 0, 5), (0, 94, 6), (22, 75, 3), (37, 110, 7), (56, 102, 7),
                                                (41, 67, 3), (70, 65, 6)]), height: 20)
    private static let dart = pointed(rounded([(0, 0, 4), (96, 34, 5), (45, 46, 4), (34, 96, 5)]), height: 18)
    private static let drop: Glyph = {
        let c = CGPoint(x: 58, y: 58), r: CGFloat = 37, d = hypot(c.x, c.y)
        let a = CGFloat.pi / 4, b = acos(r / d)
        func on(_ t: CGFloat) -> CGPoint { CGPoint(x: c.x + r * cos(t), y: c.y + r * sin(t)) }
        let p = CGMutablePath()
        p.addArc(center: c, radius: r, startAngle: a + .pi + b, endAngle: a + .pi - b, clockwise: false)
        p.addArc(tangent1End: .zero, tangent2End: on(a + .pi + b), radius: 7)
        p.closeSubpath()
        return pointed(p, height: 18)
    }()
    private static let dot = Glyph(path: CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 100, height: 100), transform: nil),
                                   tip: CGPoint(x: 50, y: 50), unit: 100 / 13)

    /// A pointing hand built from the same soft, rounded pieces as the pebble.
    private static let hand: Glyph = {
        let parts: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (11.9, 8.4, 12.9, 19, 2.1),                                       // pointing finger
            (16.4, 16.2, 16.6, 20, 1.95), (19.5, 16.9, 19.5, 20, 1.85), (22.3, 18.0, 22.0, 21, 1.7),  // knuckles
            (8.6, 18.2, 13.4, 23.4, 2.0),                                      // thumb
            (15.8, 21.8, 18.8, 21.8, 5.0)]                                     // palm
        let joined = parts.map { capsule($0.0, $0.1, $0.2, $0.3, $0.4) }.reduce(CGMutablePath() as CGPath) { $0.union($1) }
        return Glyph(path: soften(joined, by: 0.55), tip: CGPoint(x: 11.9, y: 6.9), unit: 1)
    }()

    private static let beam: Glyph = {
        let line = CGMutablePath()
        line.move(to: CGPoint(x: 0, y: -7)); line.addLine(to: CGPoint(x: 0, y: 7))
        for y in [-1.0, 1.0] {
            for x in [-1.0, 1.0] {
                line.move(to: CGPoint(x: 0, y: 6.4 * y))
                line.addQuadCurve(to: CGPoint(x: 2.7 * x, y: 8.6 * y), control: CGPoint(x: 0.3 * x, y: 8.4 * y))
            }
        }
        let p = line.copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 1).normalized(using: .winding)
        return Glyph(path: soften(p, by: 0.4), tip: .zero, unit: 1)
    }()

    // MARK: Path helpers

    private static func rounded(_ corners: [(CGFloat, CGFloat, CGFloat)]) -> CGPath {
        let p = CGMutablePath(), n = corners.count
        func at(_ i: Int) -> CGPoint { CGPoint(x: corners[i % n].0, y: corners[i % n].1) }
        p.move(to: CGPoint(x: (at(n - 1).x + at(0).x) / 2, y: (at(n - 1).y + at(0).y) / 2))
        for i in 0..<n { p.addArc(tangent1End: at(i), tangent2End: at(i + 1), radius: corners[i].2) }
        p.closeSubpath()
        return p
    }
    /// The click point is where the up-left corner of the drawn shape really is after rounding.
    private static func pointed(_ path: CGPath, height: CGFloat) -> Glyph {
        var t: CGFloat = 0
        while t < 50, !path.contains(CGPoint(x: t, y: t)) { t += 0.25 }
        return Glyph(path: path, tip: CGPoint(x: t, y: t), unit: path.boundingBoxOfPath.height / height)
    }
    private static func capsule(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ r: CGFloat) -> CGPath {
        let l = CGMutablePath()
        l.move(to: CGPoint(x: x, y: y)); l.addLine(to: CGPoint(x: x2, y: y2))
        return l.copy(strokingWithWidth: r * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).normalized(using: .winding)
    }
    /// Rounds inner corners by growing the shape and shrinking it back.
    private static func soften(_ p: CGPath, by d: CGFloat) -> CGPath {
        func edge(_ q: CGPath) -> CGPath {
            q.copy(strokingWithWidth: d * 2, lineCap: .round, lineJoin: .round, miterLimit: 1).normalized(using: .winding)
        }
        let grown = p.union(edge(p))
        return grown.subtracting(edge(grown))
    }
}

/// Draws a look. The real cursors, the preview and the menu icons all come from here.
enum Artwork {
    struct Layout { var size: CGSize; var hotSpot: CGPoint }
    private static let outlineWidth: CGFloat = 1.15, shadowBlur: CGFloat = 2.6, shadowDrop: CGFloat = 1

    private static func scale(_ kind: CursorKind, _ look: Look) -> CGFloat {
        let s = CGFloat(look.height) / 18
        // Below about this size a hand or text beam stops being readable.
        return kind == .arrow ? s : max(s, 0.8)
    }
    private static func padding(_ look: Look) -> CGFloat {
        1 + (look.outline ? outlineWidth : 0) + (look.shadow ? shadowBlur + shadowDrop : 0)
    }
    private static func usesImage(_ kind: CursorKind, _ look: Look) -> CGImage? {
        kind == .arrow && look.shape == .image ? look.image.flatMap(ImageStore.load) : nil
    }

    static func layout(_ kind: CursorKind, _ look: Look) -> Layout {
        let pad = padding(look)
        if let image = usesImage(kind, look) {
            let k = CGFloat(look.height) * 1.2 / CGFloat(max(image.width, image.height))
            let w = CGFloat(image.width) * k, h = CGFloat(image.height) * k
            return Layout(size: CGSize(width: ceil(w + pad * 2), height: ceil(h + pad * 2)),
                          hotSpot: CGPoint(x: pad + w * look.clickX, y: pad + h * look.clickY))
        }
        let g = Glyph.of(kind, look), k = scale(kind, look) / g.unit, b = g.path.boundingBoxOfPath
        return Layout(size: CGSize(width: ceil(b.width * k + pad * 2), height: ceil(b.height * k + pad * 2)),
                      hotSpot: CGPoint(x: (g.tip.x - b.minX) * k + pad, y: (g.tip.y - b.minY) * k + pad))
    }

    /// `rep` is pixels per point.
    static func draw(_ kind: CursorKind, _ look: Look, rep: CGFloat) -> CGImage {
        let layout = layout(kind, look), pad = padding(look)
        let w = max(1, Int((layout.size.width * rep).rounded())), h = max(1, Int((layout.size.height * rep).rounded()))
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.interpolationQuality = .high
        // Shadows ignore the drawing scale, so size them in pixels.
        func shadow() {
            ctx.setShadow(offset: CGSize(width: 0, height: -shadowDrop * rep), blur: shadowBlur * rep,
                          color: CGColor(gray: 0, alpha: 0.42))
        }

        if let image = usesImage(kind, look) {
            if look.shadow { shadow() }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: pad * rep, dy: pad * rep))
            return ctx.makeImage()!
        }

        let g = Glyph.of(kind, look), k = scale(kind, look) / g.unit, b = g.path.boundingBoxOfPath
        var toPoints = CGAffineTransform(translationX: pad, y: pad).scaledBy(x: k, y: k).translatedBy(x: -b.minX, y: -b.minY)
        let body = g.path.copy(using: &toPoints)!
        let outer = look.outline ? body.union(body.copy(strokingWithWidth: outlineWidth * 2, lineCap: .round,
                                                        lineJoin: .round, miterLimit: 1).normalized(using: .winding)) : body
        let canvas = CGRect(origin: .zero, size: layout.size)
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: rep, y: -rep)

        /// Limits drawing to outside `path`, so nothing shows through a see-through body.
        func outside(_ path: CGPath, _ draw: () -> Void) {
            ctx.saveGState()
            ctx.addRect(canvas.insetBy(dx: -50, dy: -50)); ctx.addPath(path); ctx.clip(using: .evenOdd)
            draw()
            ctx.restoreGState()
        }
        if look.shadow {
            outside(outer) { shadow(); ctx.addPath(outer); ctx.setFillColor(.black); ctx.fillPath() }
        }
        let opaque = look.fill != .glass && look.color.a > 0.99 && (look.fill == .solid || look.color2.a > 0.99)
        if look.outline {
            ctx.setFillColor(look.outlineColor.cg())
            if opaque { ctx.addPath(outer); ctx.fillPath() } else { outside(body) { ctx.addPath(outer); ctx.fillPath() } }
        }

        ctx.saveGState()
        ctx.addPath(body); ctx.clip()
        let box = body.boundingBoxOfPath
        func gradient(_ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors as CFArray, locations: nil)!
            ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        let start = CGPoint(x: box.minX + box.width * 0.15, y: box.minY), end = CGPoint(x: box.maxX - box.width * 0.15, y: box.maxY)
        switch look.fill {
        case .solid:
            ctx.setFillColor(look.color.cg()); ctx.fill(canvas)
        case .gradient:
            gradient([look.color.cg(), look.color2.cg()], start, end)
        case .glass:
            gradient([look.color.cg(0.5), look.color2.cg(0.68)], start, end)
            // Light catching the top, and a thin bright rim.
            gradient([CGColor(gray: 1, alpha: 0.5), CGColor(gray: 1, alpha: 0)],
                     CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.midX, y: box.minY + box.height * 0.5))
            ctx.addPath(body); ctx.setLineWidth(1.1); ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.6)); ctx.strokePath()
        }
        ctx.restoreGState()
        return ctx.makeImage()!
    }

    /// The four sizes macOS keeps for its own cursors, so ours stays sharp when enlarged.
    static func cursor(_ kind: CursorKind, _ look: Look) -> CursorImage {
        let l = layout(kind, look)
        return CursorImage(size: l.size, hotSpot: l.hotSpot, frames: 1, duration: 0,
                           images: [1, 2, 5, 10].map { draw(kind, look, rep: $0) })
    }

    static func image(_ kind: CursorKind, _ look: Look, zoom: CGFloat) -> NSImage {
        let l = layout(kind, look)
        return NSImage(cgImage: draw(kind, look, rep: zoom * 2),
                       size: NSSize(width: l.size.width * zoom, height: l.size.height * zoom))
    }
}

/// Pictures people import, kept in Pebble's own folder so moving the original doesn't break the cursor.
enum ImageStore {
    private static var cache: [String: CGImage] = [:]
    private static var folder: URL { CursorEngine.folder.appendingPathComponent("Images") }

    static func load(_ name: String) -> CGImage? {
        if let hit = cache[name] { return hit }
        guard let image = NSBitmapImageRep(data: (try? Data(contentsOf: folder.appendingPathComponent(name))) ?? Data())?.cgImage
        else { return nil }
        cache[name] = image
        return image
    }

    /// Trims empty edges, limits the size, saves a PNG and returns its name.
    static func add(_ url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let trimmed = image.cropping(to: visibleBounds(image)) ?? image
        let name = UUID().uuidString + ".png"
        guard let png = NSBitmapImageRep(cgImage: trimmed).representation(using: .png, properties: [:]) else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: folder.appendingPathComponent(name), options: .atomic)
            return name
        } catch { return nil }
    }

    private static func visibleBounds(_ image: CGImage) -> CGRect {
        let w = image.width, h = image.height
        var alpha = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &alpha, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return CGRect(x: 0, y: 0, width: w, height: h) }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h { for x in 0..<w where alpha[y * w + x] > 8 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? CGRect(x: 0, y: 0, width: w, height: h) : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }
}
