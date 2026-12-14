import SwiftUI

struct GyeotLogo: Shape {
    func path(in box: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 6, y: 25))
        p.addCurve(to: CGPoint(x: 28, y: 5), control1: CGPoint(x: 4, y: 13), control2: CGPoint(x: 15, y: 3))
        p.addCurve(to: CGPoint(x: 17, y: 19), control1: CGPoint(x: 24, y: 11), control2: CGPoint(x: 21, y: 18))
        p.addQuadCurve(to: CGPoint(x: 6, y: 25), control: CGPoint(x: 10, y: 20))
        p.move(to: CGPoint(x: 7, y: 35))
        p.addCurve(to: CGPoint(x: 22, y: 21), control1: CGPoint(x: 9, y: 24), control2: CGPoint(x: 15, y: 24))
        p.addCurve(to: CGPoint(x: 35, y: 9), control1: CGPoint(x: 28, y: 18), control2: CGPoint(x: 29, y: 11))
        p.addCurve(to: CGPoint(x: 23, y: 32), control1: CGPoint(x: 46, y: 20), control2: CGPoint(x: 35, y: 32))
        p.addQuadCurve(to: CGPoint(x: 7, y: 35), control: CGPoint(x: 12, y: 32))
        p.move(to: CGPoint(x: 13, y: 38))
        p.addCurve(to: CGPoint(x: 35, y: 32), control1: CGPoint(x: 20, y: 33), control2: CGPoint(x: 29, y: 37))
        p.addCurve(to: CGPoint(x: 13, y: 38), control1: CGPoint(x: 32, y: 39), control2: CGPoint(x: 21, y: 42))
        return p.applying(
            CGAffineTransform(scaleX: box.width / 44, y: box.height / 44).translatedBy(x: box.minX, y: box.minY))
    }
}
