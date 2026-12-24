import AppKit

/// Small helper for drawing flat vector art in code. Coordinates run from the top left, y down.
struct Art {
    let c: CGContext

    private static var cache: [String: CGPath] = [:]

    /// Turns SVG path text (absolute M, L, H, V, C, Q, Z) into a path.
    static func path(_ d: String) -> CGPath {
        if let p = cache[d] { return p }
        let p = CGMutablePath()
        let s = Scanner(string: d)
        s.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
        var op: Character = "M"
        func n() -> CGFloat { CGFloat(s.scanDouble() ?? 0) }
        func pt() -> CGPoint { let x = n(); return CGPoint(x: x, y: n()) }
        while !s.isAtEnd {
            let before = s.currentIndex
            if let l = s.scanCharacters(from: .letters)?.first { op = l }
            switch op {
            case "M": p.move(to: pt()); op = "L"
            case "L": p.addLine(to: pt())
            case "H": p.addLine(to: CGPoint(x: n(), y: p.currentPoint.y))
            case "V": p.addLine(to: CGPoint(x: p.currentPoint.x, y: n()))
            case "C": let a = pt(), b = pt(); p.addCurve(to: pt(), control1: a, control2: b)
            case "Q": let a = pt(); p.addQuadCurve(to: pt(), control: a)
            default: p.closeSubpath()
            }
            if s.currentIndex == before { break }
        }
        cache[d] = p
        return p
    }

    func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor { PixelColor(hex: hex).cgColor.copy(alpha: a)! }

    func fill(_ p: CGPath, _ col: CGColor) { c.setFillColor(col); c.addPath(p); c.fillPath() }
    func fill(_ d: String, _ hex: UInt32, _ a: CGFloat = 1) { fill(Art.path(d), color(hex, a)) }
    func fill(_ p: CGPath, _ hex: UInt32, _ a: CGFloat = 1) { fill(p, color(hex, a)) }

    func line(_ p: CGPath, _ col: CGColor, _ w: CGFloat) {
        c.setStrokeColor(col); c.setLineWidth(w); c.setLineCap(.round); c.setLineJoin(.round)
        c.addPath(p); c.strokePath()
    }
    func line(_ d: String, _ hex: UInt32, _ w: CGFloat, _ a: CGFloat = 1) { line(Art.path(d), color(hex, a), w) }
    func line(_ p: CGPath, _ hex: UInt32, _ w: CGFloat, _ a: CGFloat = 1) { line(p, color(hex, a), w) }

    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat? = nil) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - rx, y: y - (ry ?? rx), width: rx * 2, height: (ry ?? rx) * 2), transform: nil)
    }
    func dot(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat? = nil, _ hex: UInt32, _ a: CGFloat = 1) { fill(oval(x, y, rx, ry), hex, a) }
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, r: CGFloat = 0) -> CGPath {
        let k = min(r, w / 2, h / 2)
        return CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: k, cornerHeight: k, transform: nil)
    }

    func turned(_ degrees: CGFloat, around x: CGFloat, _ y: CGFloat, _ body: () -> Void) {
        c.saveGState()
        c.translateBy(x: x, y: y); c.rotate(by: degrees * .pi / 180); c.translateBy(x: -x, y: -y)
        body()
        c.restoreGState()
    }

    func clipped(_ p: CGPath, _ body: () -> Void) {
        c.saveGState(); c.addPath(p); c.clip(); body(); c.restoreGState()
    }
}

// MARK: - Stickers

/// Garabato's own set of stickers, drawn in a 100 by 100 box.
public struct Sticker {
    public let id: String
    let names: (en: String, es: String)
    let draw: (Art) -> Void
    var name: String { Language.current == .es ? names.es : names.en }

    static func named(_ id: String) -> Sticker { all.first { $0.id == id } ?? all[0] }

    func image(size: Int) -> CGImage {
        let r = Raster(width: size, height: size, fill: nil)
        r.context.scaleBy(x: CGFloat(size) / 100, y: CGFloat(size) / 100)
        draw(Art(c: r.context))
        return r.makeImage()
    }

    private static let ink: UInt32 = 0x2B2F4A

    private static func face(_ a: Art, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat = 1, cheeks: UInt32 = 0xFF7A8A) {
        a.dot(x - 10 * s, y, 3.3 * s, 4.6 * s, ink); a.dot(x + 10 * s, y, 3.3 * s, 4.6 * s, ink)
        a.dot(x - 9 * s, y - 1.6 * s, 1.2 * s, nil, 0xFFFFFF); a.dot(x + 11 * s, y - 1.6 * s, 1.2 * s, nil, 0xFFFFFF)
        a.dot(x - 17 * s, y + 8 * s, 4 * s, 2.8 * s, cheeks, 0.65); a.dot(x + 17 * s, y + 8 * s, 4 * s, 2.8 * s, cheeks, 0.65)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x - 7 * s, y: y + 8 * s))
        p.addQuadCurve(to: CGPoint(x: x + 7 * s, y: y + 8 * s), control: CGPoint(x: x, y: y + 17 * s))
        a.line(p, ink, 3 * s)
    }

    public static let all: [Sticker] = [
        Sticker(id: "star", names: ("Star", "Estrella")) { a in
            let p = ShapeKind.star5.path(in: CGRect(x: 9, y: 9, width: 82, height: 78))
            a.line(p, 0xFFB300, 12); a.fill(p, 0xFFD23E); a.line(p, 0xFFD23E, 4)
            face(a, 50, 50)
        },
        Sticker(id: "heart", names: ("Heart", "Corazón")) { a in
            a.fill(ShapeKind.heart.path(in: CGRect(x: 8, y: 13, width: 84, height: 76)), 0xF0405E)
            a.line("M20 42 C18 28 28 22 34 22", 0xFFFFFF, 6, 0.75)
        },
        Sticker(id: "sun", names: ("Sun", "Sol")) { a in
            for i in 0..<12 {
                a.turned(CGFloat(i) * 30, around: 50, 50) { a.fill(i % 2 == 0 ? "M43 20 L50 2 L57 20 Z" : "M45 20 L50 8 L55 20 Z", 0xFF9F1C) }
            }
            a.dot(50, 50, 31, nil, 0xFFC928); a.dot(50, 50, 26, nil, 0xFFD95A)
            face(a, 50, 47)
        },
        Sticker(id: "cloud", names: ("Cloud", "Nube")) { a in
            let p = ShapeKind.cloud.path(in: CGRect(x: 5, y: 20, width: 90, height: 60))
            a.fill(p, 0x9CCBF5)
            a.c.saveGState(); a.c.translateBy(x: 0, y: -4); a.clipped(p) { a.fill(p, 0xCBE6FF) }; a.c.restoreGState()
            face(a, 50, 46)
        },
        Sticker(id: "rainbow", names: ("Rainbow", "Arcoíris")) { a in
            for (i, h) in [0xE8303A, 0xFF8A1F, 0xFFD23E, 0x35B45A, 0x2A8CEE, 0x8A4AE0].enumerated() {
                let r = 43 - CGFloat(i) * 6, p = CGMutablePath()
                p.addArc(center: CGPoint(x: 50, y: 70), radius: r, startAngle: .pi, endAngle: 0, clockwise: false)
                a.c.setLineCap(.butt); a.c.setStrokeColor(a.color(UInt32(h))); a.c.setLineWidth(6.4); a.c.addPath(p); a.c.strokePath()
            }
            for x in [CGFloat(21), 79] {
                a.dot(x - 9, 74, 10, nil, 0xBFDDF7); a.dot(x + 9, 74, 10, nil, 0xBFDDF7); a.dot(x, 69, 12, nil, 0xD8ECFF); a.dot(x, 76, 13, 8, 0xD8ECFF)
            }
        },
        Sticker(id: "flower", names: ("Flower", "Flor")) { a in
            a.line("M50 40 C52 60 48 76 50 96", 0x2F9E4F, 5)
            a.fill("M50 80 C36 80 26 72 22 60 C38 58 48 66 50 80 Z", 0x43B862); a.fill("M50 88 C64 88 74 80 78 68 C62 66 52 74 50 88 Z", 0x43B862)
            for i in 0..<7 { a.turned(CGFloat(i) * 360 / 7, around: 50, 34) { a.dot(50, 16, 9.5, 14, 0xFF6FAE); a.dot(50, 13, 4.5, 7, 0xFF9CC8) } }
            a.dot(50, 34, 11.5, nil, 0xFFC928); a.dot(47, 31, 4, nil, 0xFFE27A)
        },
        Sticker(id: "tree", names: ("Tree", "Árbol")) { a in
            a.fill("M44 96 L46 60 L54 60 L56 96 Z", 0x8A5A34)
            a.dot(30, 52, 20, nil, 0x2E9450); a.dot(70, 52, 20, nil, 0x2E9450); a.dot(50, 32, 27, nil, 0x37A85C); a.dot(50, 56, 22, nil, 0x37A85C)
            a.dot(40, 26, 10, nil, 0x5CC47C); a.dot(64, 42, 6, nil, 0x5CC47C)
            a.dot(34, 50, 4, nil, 0xE8303A); a.dot(56, 58, 4, nil, 0xE8303A); a.dot(62, 26, 4, nil, 0xE8303A)
        },
        Sticker(id: "palm", names: ("Palm tree", "Palmera")) { a in
            a.fill("M46 97 C52 74 54 56 50 34 L56 33 C62 56 62 76 58 97 Z", 0xA06A3C)
            for y in stride(from: CGFloat(46), to: 94, by: 10) { a.line("M51 \(y) L59 \(y - 2)", 0x7A4C28, 2) }
            for d in ["M52 34 C38 14 20 14 6 28 C22 24 36 28 52 34 Z", "M52 34 C36 30 18 38 12 56 C26 42 38 38 52 34 Z",
                      "M54 34 C66 12 84 12 96 24 C80 22 68 26 54 34 Z", "M54 34 C70 30 86 40 90 56 C78 44 68 38 54 34 Z", "M53 34 C48 18 54 6 66 2 C62 12 58 22 53 34 Z"] {
                a.fill(d, 0x2FA254); a.line(d, 0x23843F, 1.2)
            }
            a.dot(49, 38, 5, nil, 0x6B4226); a.dot(58, 39, 5, nil, 0x6B4226)
        },
        Sticker(id: "house", names: ("House", "Casa")) { a in
            a.fill(a.box(66, 14, 10, 24), 0xB5523B)
            a.fill(a.box(18, 44, 64, 48, r: 3), 0xFFE0A8)
            a.fill("M8 50 L50 12 L92 50 Z", 0xE8483F); a.line("M8 50 L50 12 L92 50", 0xC23A32, 4)
            a.fill(a.box(42, 62, 17, 30, r: 3), 0x2A6FD6); a.dot(55, 78, 1.8, nil, 0xFFD23E)
            for x in [CGFloat(24), 64] { a.fill(a.box(x, 58, 13, 13, r: 2), 0x9FD8FF); a.line(a.box(x, 58, 13, 13, r: 2), 0xFFFFFF, 2) }
        },
        Sticker(id: "cat", names: ("Cat", "Gato")) { a in
            a.fill("M16 46 L18 10 L44 26 Z M84 46 L82 10 L56 26 Z", 0xF29A3E); a.fill("M22 36 L23 20 L36 28 Z M78 36 L77 20 L64 28 Z", 0xFFB9A8)
            a.dot(50, 56, 38, 34, 0xF7A94E); a.line("M50 23 V36 M40 25 V34 M60 25 V34", 0xD97F26, 4)
            a.dot(50, 70, 17, 13, 0xFFE6C7)
            a.dot(34, 52, 5, 7, ink); a.dot(66, 52, 5, 7, ink); a.dot(35.5, 49, 1.8, nil, 0xFFFFFF); a.dot(67.5, 49, 1.8, nil, 0xFFFFFF)
            a.fill("M45 63 H55 L50 69 Z", 0xE86A7A); a.line("M50 69 V72 M50 72 Q44 78 40 73 M50 72 Q56 78 60 73", ink, 2.4)
            a.line("M10 58 L28 62 M10 70 L28 68 M90 58 L72 62 M90 70 L72 68", 0x9C6A3C, 2)
        },
        Sticker(id: "dog", names: ("Dog", "Perro")) { a in
            a.dot(50, 52, 35, 37, 0xC98B55); a.dot(50, 68, 21, 18, 0xF5E1C8); a.fill("M42 16 C46 30 54 30 58 16 C54 13 46 13 42 16 Z", 0xF5E1C8)
            a.fill("M24 22 C4 22 2 58 14 68 C24 66 30 44 30 28 Z M76 22 C96 22 98 58 86 68 C76 66 70 44 70 28 Z", 0x7B4C2A)
            a.dot(36, 48, 4.6, 6, ink); a.dot(64, 48, 4.6, 6, ink); a.dot(37.5, 46, 1.6, nil, 0xFFFFFF); a.dot(65.5, 46, 1.6, nil, 0xFFFFFF)
            a.dot(50, 61, 7, 5, ink); a.fill("M44 73 H56 V80 C56 88 44 88 44 80 Z", 0xF0637A); a.line("M50 66 V72 M38 72 Q50 78 62 72", ink, 2.4)
        },
        Sticker(id: "fish", names: ("Fish", "Pez")) { a in
            a.fill("M68 50 C80 30 90 28 97 30 C91 44 91 56 97 70 C90 72 80 70 68 50 Z", 0xF5C52E)
            a.fill("M30 28 C36 10 58 8 66 32 Z M40 72 C44 88 58 88 62 70 Z", 0xF5C52E)
            let body = a.oval(42, 50, 36, 25); a.fill(body, 0x18AFA2)
            a.clipped(body) {
                a.dot(40, 76, 40, 16, 0x7FE0D6)
                for (x, y, r) in [(52, 38, 4.5), (64, 46, 3.6), (52, 52, 3.4), (41, 44, 3.2), (63, 57, 2.8)] as [(CGFloat, CGFloat, CGFloat)] { a.dot(x, y, r, nil, 0x0D857B) }
            }
            a.dot(21, 44, 6.5, nil, 0xFFFFFF); a.dot(20, 44, 3.6, nil, ink); a.line("M10 58 Q16 63 22 59", 0x0A5F58, 2.6)
            a.dot(5, 28, 3.4, nil, 0x9FD8FF); a.dot(12, 17, 2.4, nil, 0x9FD8FF)
        },
        Sticker(id: "butterfly", names: ("Butterfly", "Mariposa")) { a in
            for flip in [CGFloat(1), -1] {
                a.c.saveGState(); a.c.translateBy(x: 50, y: 0); a.c.scaleBy(x: flip, y: 1)
                a.fill("M2 48 C10 10 44 4 46 28 C47 46 24 54 2 52 Z", 0x8A4AE0); a.fill("M2 52 C24 52 38 64 32 80 C24 96 6 80 2 56 Z", 0xC65AD8)
                a.dot(30, 27, 8, 7, 0xFFC928); a.dot(20, 70, 5.5, nil, 0xFFE27A); a.dot(17, 40, 4, nil, 0xB58CF5)
                a.line("M1 32 C4 20 10 14 16 11", ink, 2.2); a.dot(16.5, 11, 2.4, nil, ink)
                a.c.restoreGState()
            }
            a.fill(a.box(46.5, 30, 7, 50, r: 3.5), ink)
        },
        Sticker(id: "bird", names: ("Bird", "Pájaro")) { a in
            a.fill("M66 58 L96 44 L92 70 Z", 0x1E6FC4); a.dot(46, 54, 31, 27, 0x3D9BEE); a.dot(40, 64, 20, 15, 0xD9EEFF)
            a.fill("M48 46 C66 36 82 48 78 66 C66 72 50 64 48 46 Z", 0x1E6FC4)
            a.fill("M18 44 L2 51 L18 57 Z", 0xFFA11F); a.dot(29, 43, 6, nil, 0xFFFFFF); a.dot(28, 43, 3.4, nil, ink)
            a.line("M42 80 V92 M52 80 V92 M36 93 H46 M46 93 H56", 0xFFA11F, 3); a.line("M40 27 Q38 16 46 13 M46 27 Q50 18 56 19", 0x1E6FC4, 3.4)
        },
        Sticker(id: "rocket", names: ("Rocket", "Cohete")) { a in
            a.turned(32, around: 50, 50) {
                a.fill("M41 76 C38 88 50 99 50 99 C50 99 62 88 59 76 Z", 0xFF8A1F); a.fill("M45 76 C44 84 50 91 50 91 C50 91 56 84 55 76 Z", 0xFFE27A)
                a.fill("M34 50 C20 58 20 72 22 80 L38 70 Z M66 50 C80 58 80 72 78 80 L62 70 Z", 0xE8303A)
                a.fill("M50 2 C68 16 70 50 62 77 H38 C30 50 32 16 50 2 Z", 0xEDF1F8); a.clipped(Art.path("M50 2 C68 16 70 50 62 77 H38 C30 50 32 16 50 2 Z")) {
                    a.fill(a.box(20, 0, 60, 22), 0xE8303A); a.fill(a.box(56, 0, 30, 90), 0x2B2F4A, 0.08)
                }
                a.dot(50, 40, 10, nil, 0x5A6B8C); a.dot(50, 40, 7, nil, 0x6CC4FF); a.dot(47.5, 37.5, 2.2, nil, 0xFFFFFF); a.fill(a.box(40, 62, 20, 5, r: 2), 0xB8C2D6)
            }
        },
        Sticker(id: "boat", names: ("Sailboat", "Velero")) { a in
            a.line("M50 8 V72", 0x8A5A34, 4); a.fill("M54 12 C74 30 82 48 84 62 H54 Z", 0xE8483F); a.fill("M46 20 C32 34 22 48 18 62 H46 Z", 0xFFD23E)
            a.fill("M8 70 H92 C88 84 80 92 70 92 H30 C20 92 12 84 8 70 Z", 0x2A6FD6); a.fill("M8 70 H92 L90 76 H10 Z", 0xFFFFFF)
            a.line("M2 95 Q14 88 26 95 Q38 102 50 95 Q62 88 74 95 Q86 102 98 95", 0x6CC4FF, 4)
        },
        Sticker(id: "car", names: ("Car", "Coche")) { a in
            a.fill("M24 46 C28 28 34 24 48 24 H58 C70 24 76 32 82 46 Z", 0xE8483F); a.fill("M31 45 C34 34 37 31 46 31 V45 Z M52 31 H57 C65 31 70 36 74 45 H52 Z", 0xBFE6FF)
            a.fill("M6 58 C6 46 14 44 24 44 H82 C92 44 96 52 96 62 V68 C96 72 94 74 90 74 H10 C7 74 6 72 6 68 Z", 0xF0554B)
            a.dot(90, 55, 4.5, nil, 0xFFE27A); a.fill(a.box(5, 62, 12, 6, r: 3), 0xFFFFFF, 0.7)
            for x in [CGFloat(27), 74] { a.dot(x, 74, 11, nil, ink); a.dot(x, 74, 5, nil, 0xC6CEDD) }
        },
        Sticker(id: "balloon", names: ("Balloon", "Globo")) { a in
            a.line("M50 68 C40 78 60 86 50 98", 0x7A8298, 2.4); a.fill("M44 72 L50 62 L56 72 Z", 0xC2304A)
            a.fill("M50 4 C72 4 82 20 80 36 C78 54 62 67 50 67 C38 67 22 54 20 36 C18 20 28 4 50 4 Z", 0xF0405E); a.line("M32 34 C31 24 36 17 43 15", 0xFFFFFF, 6, 0.75)
        },
        Sticker(id: "icecream", names: ("Ice cream", "Helado")) { a in
            let cone = Art.path("M27 50 H73 L50 98 Z"); a.fill(cone, 0xE8A85C)
            a.clipped(cone) { a.line("M20 40 L64 100 M36 40 L74 92 M52 40 L84 84 M80 40 L36 100 M64 40 L26 92 M48 40 L16 84", 0xC98240, 2.4) }
            a.dot(36, 40, 17, nil, 0xFF9CC8); a.dot(64, 40, 17, nil, 0x9FE3C4); a.dot(50, 25, 17, nil, 0xFFF0C9)
            a.fill(a.box(24, 44, 52, 11, r: 5.5), 0xF7BE78); a.dot(50, 7, 5.5, nil, 0xE8303A); a.line("M42 18 L46 21 M56 15 L58 20 M60 28 L56 30", 0xE8303A, 2.4)
        },
        Sticker(id: "apple", names: ("Apple", "Manzana")) { a in
            a.fill("M50 30 C36 18 10 24 12 54 C14 80 32 96 44 92 C48 90 52 90 56 92 C68 96 86 80 88 54 C90 24 64 18 50 30 Z", 0xE8303A)
            a.line("M50 30 C49 20 52 12 58 6", 0x7A4C28, 4.5); a.fill("M56 20 C62 8 76 6 84 12 C80 24 66 28 56 20 Z", 0x43B862); a.line("M24 46 C25 38 30 34 36 33", 0xFFFFFF, 5.5, 0.7)
        },
        Sticker(id: "ball", names: ("Ball", "Balón")) { a in
            let ball = a.oval(50, 50, 42); a.fill(ball, 0xF7F9FC)
            func pentagon(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ turn: CGFloat) -> CGPath {
                let p = CGMutablePath()
                for i in 0..<5 {
                    let t = turn + CGFloat(i) * .pi * 0.4 - .pi / 2, q = CGPoint(x: x + cos(t) * r, y: y + sin(t) * r)
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                p.closeSubpath(); return p
            }
            a.clipped(ball) {
                for i in 0..<5 {
                    let t = CGFloat(i) * .pi * 0.4 - .pi / 2
                    let p = CGMutablePath(); p.move(to: CGPoint(x: 50 + cos(t) * 14, y: 50 + sin(t) * 14)); p.addLine(to: CGPoint(x: 50 + cos(t) * 32, y: 50 + sin(t) * 32))
                    a.line(p, ink, 3); a.fill(pentagon(50 + cos(t) * 42, 50 + sin(t) * 42, 15, t + .pi * 1.5), ink)
                }
                a.fill(pentagon(50, 50, 15, 0), ink)
            }
            a.line(ball, ink, 3.5)
        },
        Sticker(id: "crown", names: ("Crown", "Corona")) { a in
            a.fill("M12 78 L6 30 L30 50 L50 16 L70 50 L94 30 L88 78 Z", 0xFFC928); a.fill(a.box(12, 74, 76, 13, r: 3), 0xF5A300)
            a.dot(6, 28, 5, nil, 0xE8303A); a.dot(50, 14, 5.5, nil, 0x2A8CEE); a.dot(94, 28, 5, nil, 0xE8303A)
            a.dot(30, 80.5, 3.6, nil, 0x35B45A); a.dot(50, 80.5, 3.6, nil, 0xE8303A); a.dot(70, 80.5, 3.6, nil, 0x35B45A)
        },
        Sticker(id: "check", names: ("Check mark", "Palomita")) { a in
            a.dot(50, 50, 42, nil, 0x21A657); a.line("M28 52 L44 67 L73 35", 0xFFFFFF, 11)
        },
        Sticker(id: "question", names: ("Question mark", "Signo de pregunta")) { a in
            a.dot(50, 50, 42, nil, 0x2A6FD6); a.line("M36 39 C36 22 65 22 64 40 C63 51 50 50 50 62", 0xFFFFFF, 9.5); a.dot(50, 76, 5.6, nil, 0xFFFFFF)
        },
    ]
}

// MARK: - Tool icons

/// Colourful tool icons in a 40 by 40 box. `tint` is the colour in use, shown on the tip of each tool.
enum ToolArt {
    static func draw(_ t: ToolKind, in rect: CGRect, tint: PixelColor, second: PixelColor, dark: Bool, context c: CGContext) {
        c.saveGState()
        let s = min(rect.width, rect.height) / 40
        c.translateBy(x: rect.midX - 20 * s, y: rect.midY - 20 * s)
        c.scaleBy(x: s, y: s)
        let a = Art(c: c), ink: UInt32 = dark ? 0xE6EAF5 : 0x2B2F4A
        let paint = tint.cgColor
        // A thin rim keeps very light or very dark paint visible against the panel.
        let rim = a.color(dark ? 0xFFFFFF : 0x2B2F4A, dark ? 0.55 : 0.32)

        switch t {
        case .brush:
            a.turned(45, around: 20, 20) {
                a.fill(a.box(17.2, -2, 5.6, 21, r: 2.8), 0xF08A3C); a.fill(a.box(17.2, -2, 2.2, 21, r: 1.1), 0xFFB26E)
                a.fill("M16 18 H24 L25 25 H15 Z", 0x9AA6BE); a.fill("M16 18 H18.6 L18 25 H15 Z", 0xC6CFE0)
                let tip = Art.path("M15 25 H25 C27 31 23 35 19 41 C18.6 36 13 32 15 25 Z")
                a.fill(tip, paint); a.line(tip, rim, 1)
            }
        case .pencil:
            a.turned(45, around: 20, 20) {
                a.fill(a.box(16, -3, 8, 6, r: 2.4), 0xFF8A9C); a.fill(a.box(16, 1.6, 8, 3.2), 0xAEB9CE)
                a.fill(a.box(16, 4.6, 8, 23), 0x2F7BE8); a.fill(a.box(16, 4.6, 2.7, 23), 0x6AA6FF); a.fill(a.box(21.3, 4.6, 2.7, 23), 0x1F5DBE)
                a.fill("M16 27.6 H24 L20 39 Z", 0xF6CFA0)
                let lead = Art.path("M18.1 33.6 H21.9 L20 39 Z"); a.fill(lead, paint); a.line(lead, rim, 0.8)
            }
        case .eraser:
            a.turned(-38, around: 20, 20) {
                a.fill(a.box(4, 12.5, 32, 15, r: 4), 0xFF8FA3); a.fill(a.box(4, 12.5, 32, 5, r: 2.5), 0xFFB6C2)
                a.clipped(a.box(4, 12.5, 32, 15, r: 4)) { a.fill(a.box(17, 12, 20, 16), 0x3E62D8); a.fill(a.box(17, 12, 20, 5), 0x6A8BF0); a.fill(a.box(17, 12, 2.6, 16), 0xFFFFFF, 0.85) }
            }
            a.line("M4 36.5 H13", ink, 2, 0.35)
        case .fill:
            a.turned(-32, around: 21, 18) {
                a.line("M11 13 C11 0 31 0 31 13", ink, 2.2, 0.55)
                a.fill("M10 13 H32 L30 32 C30 34 12 34 12 32 Z", 0x18AFA2); a.fill("M10 13 H16 L16.6 33 C13.5 33 12 32.6 12 32 Z", 0x5CD6CB)
                let top = a.oval(21, 13, 11, 3.6); a.fill(top, paint); a.line(top, 0x0E857B, 1.4)
            }
            let pour = Art.path("M10.5 17.5 C5 19 4.4 25 4.6 30 C4.7 33 9 33 9.2 30 C9.4 26.5 11 23.5 14 21.5 Z")
            a.fill(pour, paint); a.line(pour, rim, 1)
            let drop = Art.path("M31.5 27 C34 31 35.6 32.8 35.6 35 C35.6 37.6 33.8 39 31.5 39 C29.2 39 27.4 37.6 27.4 35 C27.4 32.8 29 31 31.5 27 Z")
            a.fill(drop, paint); a.line(drop, rim, 1)
        case .shapes:
            a.fill(a.box(3, 17.5, 19, 19, r: 3), 0x3E7BF0); a.dot(28, 26.5, 9.8, nil, 0xF0506A)
            a.fill("M20 2.5 L31.4 21 H8.6 Z", 0xFFC22E); a.line("M20 2.5 L31.4 21 H8.6 Z", 0xFFC22E, 2)
        case .text:
            let p = Art.path("M16.4 4 H23.6 L35 36 H27.6 L25.2 28.8 H14.8 L12.4 36 H5 Z M20 12.4 L16.8 22.6 H23.2 Z")
            c.addPath(p); c.setFillColor(paint); c.fillPath(using: .evenOdd); a.line(p, rim, 1)
        case .stickers:
            let p = Art.path("M20 3 C30 3 37 10 37 20 C37 21.6 36.8 23 36.4 24.4 L24.4 36.4 C23 36.8 21.6 37 20 37 C10 37 3 30 3 20 C3 10 10 3 20 3 Z")
            a.fill(p, 0xFFC928); a.fill("M36.4 24.4 L24.4 36.4 C23 31 25 23 36.4 24.4 Z", 0xE99A00)
            a.dot(14.5, 16, 2, 2.8, 0x2B2F4A); a.dot(25, 16, 2, 2.8, 0x2B2F4A); a.line("M13 23 Q19 29.5 26 23", 0x2B2F4A, 2.2)
        case .select:
            c.saveGState(); c.setLineDash(phase: 2.3, lengths: [4.6, 3.6]); c.setLineCap(.butt); c.setStrokeColor(a.color(ink)); c.setLineWidth(2.4)
            c.addPath(a.box(4, 5, 28, 25, r: 2)); c.strokePath(); c.restoreGState()
            let arrow = Art.path("M20 17 L37 24.4 L29.8 27.2 L33.6 34.4 L29.8 36.4 L26 29 L20.8 34 Z")
            a.line(arrow, dark ? 0x262938 : 0xFFFFFF, 4); a.fill(arrow, 0x3E7BF0)
        case .picker:
            a.turned(45, around: 20, 20) {
                a.fill(a.box(15.4, -3, 9.2, 14, r: 4.6), 0x4A5478); a.fill(a.box(16.8, -1.4, 2.6, 10, r: 1.3), 0x8A95B8); a.fill(a.box(12.6, 10, 14.8, 4.6, r: 2.3), 0x4A5478)
                let tube = Art.path("M16.6 14.6 H23.4 V30 L21 35 H19 L16.6 30 Z"); a.fill(tube, dark ? 0x4B5270 : 0xE7ECF6)
                a.clipped(tube) { a.fill(a.box(14, 21, 12, 20), paint) }
                a.line(tube, 0x8D98B4, 1.5); a.fill(a.oval(20, 39.4, 2.1, 2.7), paint); a.line(a.oval(20, 39.4, 2.1, 2.7), rim, 0.8)
            }
        case .zoom:
            a.line("M27 27 L35.5 35.5", 0xF08A3C, 6.4); a.line("M27.5 26.6 L35 34", 0xFFB26E, 1.8)
            a.dot(16.5, 16.5, 12.6, nil, 0xBFE4FF, dark ? 0.35 : 1); a.line(a.oval(16.5, 16.5, 12.6), 0x4A5478, 3.4)
            if dark { a.line(a.oval(16.5, 16.5, 12.6), 0x9AA6C8, 3.4) }
            a.line("M9.6 15 C10.4 11.8 12.6 10 15.4 9.6", 0xFFFFFF, 2.4, 0.95)
        }
        c.restoreGState()
    }
}
