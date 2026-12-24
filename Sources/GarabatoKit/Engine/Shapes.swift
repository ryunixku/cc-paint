import CoreGraphics
import Foundation

public enum ShapeKind: String, CaseIterable, Codable {
    case line, curve, arrowLine
    case rectangle, roundedRectangle, ellipse, triangle, rightTriangle, diamond
    case pentagon, hexagon, octagon, trapezoid, parallelogram, polygon
    case arrowRight, arrowLeft, arrowUp, arrowDown, arrowBoth
    case star4, star5, star6, burst
    case heart, bolt, moon, cloud, drop, cross
    case speechRound, speechBox, thought

    /// Drawn from point to point instead of inside a box.
    public var isOpen: Bool { self == .line || self == .curve || self == .arrowLine }

    /// The outline, filling `r` exactly: the dots for resizing sit on the frame, so that is where the shape has to end.
    public func path(in r: CGRect) -> CGPath {
        let p = outline(in: r), b = p.boundingBoxOfPath
        guard !isOpen, b.width > 0, b.height > 0, abs(b.minX - r.minX) + abs(b.maxX - r.maxX) + abs(b.minY - r.minY) + abs(b.maxY - r.maxY) > 0.001 else { return p }
        var t = CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width / b.width, y: r.height / b.height).translatedBy(x: -b.minX, y: -b.minY)
        return p.copy(using: &t) ?? p
    }

    private func outline(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        func poly(_ pts: [(CGFloat, CGFloat)]) {
            p.addLines(between: pts.map { at($0.0, $0.1) })
            p.closeSubpath()
        }
        /// A ring of points stretched to fill the box exactly.
        func ring(_ radii: [CGFloat], from start: CGFloat) {
            var pts: [CGPoint] = []
            for (i, d) in radii.enumerated() {
                let a = start + CGFloat(i) / CGFloat(radii.count) * 2 * .pi
                pts.append(CGPoint(x: cos(a) * d, y: sin(a) * d))
            }
            let x0 = pts.map(\.x).min()!, x1 = pts.map(\.x).max()!, y0 = pts.map(\.y).min()!, y1 = pts.map(\.y).max()!
            poly(pts.map { (($0.x - x0) / (x1 - x0), ($0.y - y0) / (y1 - y0)) })
        }
        func star(_ points: Int, _ inner: CGFloat) {
            ring((0..<points * 2).map { $0 % 2 == 0 ? 1 : inner }, from: -.pi / 2)
        }

        switch self {
        case .line, .arrowLine:
            p.move(to: at(0, 1)); p.addLine(to: at(1, 0))
        case .curve:
            p.move(to: at(0, 0.85)); p.addCurve(to: at(1, 0.15), control1: at(0.35, -0.35), control2: at(0.65, 1.35))
        case .rectangle: p.addRect(r)
        case .roundedRectangle:
            let c = min(r.width, r.height) * 0.22
            p.addRoundedRect(in: r, cornerWidth: c, cornerHeight: c)
        case .ellipse: p.addEllipse(in: r)
        case .triangle: poly([(0.5, 0), (1, 1), (0, 1)])
        case .rightTriangle: poly([(0, 0), (1, 1), (0, 1)])
        case .diamond: poly([(0.5, 0), (1, 0.5), (0.5, 1), (0, 0.5)])
        case .pentagon: ring(Array(repeating: 1, count: 5), from: -.pi / 2)
        case .hexagon: poly([(0.25, 0), (0.75, 0), (1, 0.5), (0.75, 1), (0.25, 1), (0, 0.5)])
        case .octagon: ring(Array(repeating: 1, count: 8), from: -.pi / 8)
        case .trapezoid: poly([(0.22, 0), (0.78, 0), (1, 1), (0, 1)])
        case .parallelogram: poly([(0.25, 0), (1, 0), (0.75, 1), (0, 1)])
        case .polygon: poly([(0.30, 0), (0.86, 0.12), (1, 0.62), (0.58, 1), (0.42, 0.60), (0, 0.72)])
        case .arrowRight: poly([(0, 0.28), (0.55, 0.28), (0.55, 0), (1, 0.5), (0.55, 1), (0.55, 0.72), (0, 0.72)])
        case .arrowLeft: poly([(1, 0.28), (0.45, 0.28), (0.45, 0), (0, 0.5), (0.45, 1), (0.45, 0.72), (1, 0.72)])
        case .arrowUp: poly([(0.28, 1), (0.28, 0.45), (0, 0.45), (0.5, 0), (1, 0.45), (0.72, 0.45), (0.72, 1)])
        case .arrowDown: poly([(0.28, 0), (0.28, 0.55), (0, 0.55), (0.5, 1), (1, 0.55), (0.72, 0.55), (0.72, 0)])
        case .arrowBoth: poly([(0, 0.5), (0.28, 0), (0.28, 0.28), (0.72, 0.28), (0.72, 0), (1, 0.5), (0.72, 1), (0.72, 0.72), (0.28, 0.72), (0.28, 1)])
        case .star4: star(4, 0.40)
        case .star5: star(5, 0.42)
        case .star6: star(6, 0.56)
        case .burst: star(12, 0.72)
        case .heart:
            p.move(to: at(0.5, 1))
            p.addCurve(to: at(0, 0.30), control1: at(0.36, 0.86), control2: at(0, 0.62))
            p.addCurve(to: at(0.5, 0.20), control1: at(0, -0.06), control2: at(0.40, -0.10))
            p.addCurve(to: at(1, 0.30), control1: at(0.60, -0.10), control2: at(1, -0.06))
            p.addCurve(to: at(0.5, 1), control1: at(1, 0.62), control2: at(0.64, 0.86))
            p.closeSubpath()
        case .bolt: poly([(0.62, 0), (0.08, 0.56), (0.42, 0.56), (0.28, 1), (0.92, 0.38), (0.55, 0.38)])
        case .moon:
            // A disc with a smaller one taken out of its right side. Both circles meet at the tips.
            let t = CGAffineTransform(translationX: r.minX, y: r.minY).scaledBy(x: r.width, y: r.height)
            p.addArc(center: CGPoint(x: 0.5, y: 0.5), radius: 0.5, startAngle: -.pi / 6, endAngle: .pi / 6, clockwise: true, transform: t)
            p.addArc(center: CGPoint(x: 0.7374, y: 0.5), radius: 0.3174, startAngle: 0.9068, endAngle: -0.9068, clockwise: false, transform: t)
            p.closeSubpath()
        case .cloud:
            // Puffs of different sizes around an oval, so it reads as a cloud at any proportion.
            let turns: [CGFloat] = [168, 212, 258, 305, 348, 32, 78, 124]
            func rim(_ degrees: CGFloat, _ d: CGFloat) -> CGPoint {
                let a = degrees * .pi / 180
                return at(0.5 + cos(a) * d, 0.5 + sin(a) * d)
            }
            p.move(to: rim(turns[0], 0.40))
            for i in turns.indices {
                let from = turns[i]
                var to = turns[(i + 1) % turns.count]
                if to < from { to += 360 }
                let third = (to - from) * 0.16
                p.addCurve(to: rim(to, 0.40), control1: rim(from + third, 0.60), control2: rim(to - third, 0.60))
            }
            p.closeSubpath()
        case .drop:
            p.move(to: at(0.5, 0))
            p.addCurve(to: at(0.96, 0.66), control1: at(0.64, 0.24), control2: at(0.96, 0.44))
            p.addCurve(to: at(0.5, 1), control1: at(0.96, 0.86), control2: at(0.76, 1))
            p.addCurve(to: at(0.04, 0.66), control1: at(0.24, 1), control2: at(0.04, 0.86))
            p.addCurve(to: at(0.5, 0), control1: at(0.04, 0.44), control2: at(0.36, 0.24))
            p.closeSubpath()
        case .cross: poly([(0.34, 0), (0.66, 0), (0.66, 0.34), (1, 0.34), (1, 0.66), (0.66, 0.66), (0.66, 1), (0.34, 1), (0.34, 0.66), (0, 0.66), (0, 0.34), (0.34, 0.34)])
        case .speechRound:
            // An oval with a tail at the lower left.
            let e = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.82)
            let n = 48, from = CGFloat.pi * 0.70, to = CGFloat.pi * 0.70 + 2 * .pi - 0.36
            p.move(to: at(0.16, 1))
            for i in 0...n {
                let a = from + (to - from) * CGFloat(i) / CGFloat(n)
                p.addLine(to: CGPoint(x: e.midX + cos(a) * e.width / 2, y: e.midY + sin(a) * e.height / 2))
            }
            p.closeSubpath()
        case .speechBox:
            let b = r.height * 0.80, c = min(r.width, b) * 0.18
            let x0 = r.minX, x1 = r.maxX, y0 = r.minY, y1 = r.minY + b
            p.move(to: CGPoint(x: x0 + c, y: y0))
            p.addArc(tangent1End: CGPoint(x: x1, y: y0), tangent2End: CGPoint(x: x1, y: y1), radius: c)
            p.addArc(tangent1End: CGPoint(x: x1, y: y1), tangent2End: CGPoint(x: x0, y: y1), radius: c)
            p.addLine(to: at(0.46, 0.80)); p.addLine(to: at(0.20, 1)); p.addLine(to: at(0.26, 0.80))
            p.addArc(tangent1End: CGPoint(x: x0, y: y1), tangent2End: CGPoint(x: x0, y: y0), radius: c)
            p.addArc(tangent1End: CGPoint(x: x0, y: y0), tangent2End: CGPoint(x: x1, y: y0), radius: c)
            p.closeSubpath()
        case .thought:
            p.addPath(ShapeKind.cloud.path(in: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.80)))
            p.addEllipse(in: CGRect(x: r.minX + r.width * 0.20, y: r.minY + r.height * 0.78, width: r.width * 0.13, height: r.height * 0.12))
            p.addEllipse(in: CGRect(x: r.minX + r.width * 0.09, y: r.minY + r.height * 0.92, width: r.width * 0.07, height: r.height * 0.07))
        }
        return p
    }
}

public enum ShapePaint: String, CaseIterable, Codable {
    /// Just the border, in colour 1.
    case outline
    /// Solid, in colour 1.
    case filled
    /// Border in colour 1, inside in colour 2.
    case both
}
