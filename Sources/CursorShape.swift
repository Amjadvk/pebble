import CoreGraphics
import Foundation

/// The pointer outline, fitted to the reference image: three equal rounded corners
/// joined by straight tangents, with a soft inner notch. Coordinates are y-down.
enum CursorShape {
    private static let radius: CGFloat = 47.7
    private static let topLeft = CGPoint(x: 88.9, y: 63.4)
    private static let right = CGPoint(x: 221.8, y: 109.5)
    private static let bottom = CGPoint(x: 132.1, y: 206.6)
    private static let notch = CGPoint(x: 191.0, y: 170.8)
    private static let notchRadius: CGFloat = 19.3

    static let path: CGPath = {
        let p = CGMutablePath()
        // Outer tangent between equal circles: both centres offset by the same normal.
        func normal(_ a: CGPoint, _ b: CGPoint) -> CGFloat { atan2(b.y - a.y, b.x - a.x) - .pi / 2 }
        // Angle on circle `c` where the line from the notch touches it.
        func touch(_ c: CGPoint, _ sign: CGFloat) -> CGFloat {
            let dx = notch.x - c.x, dy = notch.y - c.y
            return atan2(dy, dx) + sign * acos(radius / hypot(dx, dy))
        }
        func on(_ c: CGPoint, _ angle: CGFloat) -> CGPoint {
            CGPoint(x: c.x + radius * cos(angle), y: c.y + radius * sin(angle))
        }
        let top = normal(topLeft, right), left = normal(bottom, topLeft)
        p.addArc(center: topLeft, radius: radius, startAngle: left, endAngle: top, clockwise: false)
        p.addArc(center: right, radius: radius, startAngle: top, endAngle: touch(right, -1), clockwise: false)
        p.addArc(tangent1End: notch, tangent2End: on(bottom, touch(bottom, 1)), radius: notchRadius)
        p.addArc(center: bottom, radius: radius, startAngle: touch(bottom, 1), endAngle: left, clockwise: false)
        p.closeSubpath()
        return p.copy()!
    }()

    static let bounds = path.boundingBoxOfPath

    /// The click point: the up-left extremity of the top-left corner.
    static let tip = CGPoint(x: topLeft.x - radius * sqrt(0.5), y: topLeft.y - radius * sqrt(0.5))
}
