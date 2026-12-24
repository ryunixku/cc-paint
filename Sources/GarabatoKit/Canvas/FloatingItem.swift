import AppKit
import PixelCore

/// Something placed on the page that can still be moved, stretched and turned before it becomes paint:
/// a shape, a sticker, a pasted picture or a piece cut out of the drawing.
final class FloatingItem {
    enum Body: Equatable {
        case image(CGImage)
        case shape(ShapeKind)
        /// Line, arrow or curve, given by its points on the page.
        case points(ShapeKind, [CGPoint])
        /// Corners placed by hand, stored relative to the frame (0...1).
        case polygon([CGPoint])
    }

    enum Handle: Equatable {
        case inside, rotate
        case resize(x: Int, y: Int)      // -1, 0 or 1 on each axis
        case point(Int)
    }

    struct Hole {
        let area: IRect
        /// Paper in the shape of a freehand cut, made from the very pixels that were taken. `nil` for a whole rectangle.
        let paper: CGImage?

        func fill(_ c: CGContext, _ color: PixelColor) {
            c.saveGState()
            c.setShouldAntialias(false)
            c.interpolationQuality = .none
            if let paper { c.drawUpright(paper, in: area.cgRect) } else { c.setFillColor(color.cgColor); c.fill(area.cgRect) }
            c.restoreGState()
        }
    }

    struct Look: Equatable {
        var paint: ShapePaint
        var color1: PixelColor
        var color2: PixelColor
        var width: CGFloat

        init(_ b: Toolbox) { paint = b.shapePaint; color1 = b.color1; color2 = b.color2; width = b.size }

        /// Takes over what was chosen just now, and nothing else.
        mutating func follow(_ b: Toolbox, _ c: Toolbox.Change) {
            switch c {
            case .size: width = b.size
            case .color1: color1 = b.color1
            case .color2: color2 = b.color2
            case .bothColors: color1 = b.color1; color2 = b.color2
            case .shapePaint: paint = b.shapePaint
            default: break
            }
        }
    }

    var body: Body
    /// Position and size before turning.
    var frame: CGRect
    var angle: CGFloat = 0
    var flipX = false, flipY = false
    var look: Look
    /// What this item left behind where it was cut out. It is shown as blank paper while the item floats.
    var hole: Hole?
    /// The unprocessed picture, kept so "see-through white" can be switched on and off.
    var source: CGImage?
    /// Which sticker this is, if it is one.
    var sticker: String?

    init(_ body: Body, frame: CGRect, look: Look) {
        self.body = body; self.frame = frame; self.look = look
    }

    /// Everything about the item that can change while it is being placed.
    struct Pose: Equatable {
        let body: Body, frame: CGRect, angle: CGFloat, flipX: Bool, flipY: Bool, look: Look, sticker: String?
    }

    var pose: Pose {
        get { Pose(body: body, frame: frame, angle: angle, flipX: flipX, flipY: flipY, look: look, sticker: sticker) }
        set {
            body = newValue.body; frame = newValue.frame; angle = newValue.angle
            flipX = newValue.flipX; flipY = newValue.flipY; look = newValue.look; sticker = newValue.sticker
        }
    }

    var isPoints: Bool { if case .points = body { return true } else { return false } }
    var isImage: Bool { if case .image = body { return true } else { return false } }
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    // MARK: Drawing

    /// `standIn` is a smaller version of a big picture, for following the hand.
    func draw(in c: CGContext, standIn: CGImage? = nil) {
        c.saveGState()
        defer { c.restoreGState() }
        if angle != 0 || flipX || flipY {
            c.translateBy(x: center.x, y: center.y)
            c.rotate(by: angle)
            c.scaleBy(x: flipX ? -1 : 1, y: flipY ? -1 : 1)
            c.translateBy(x: -center.x, y: -center.y)
        }
        switch body {
        case .image(let i):
            // Untouched pieces keep their exact pixels; only stretched or turned ones are smoothed.
            let untouched = angle == 0 && frame.width == CGFloat(i.width) && frame.height == CGFloat(i.height)
            c.interpolationQuality = untouched ? .none : .high
            c.drawUpright(standIn ?? i, in: untouched ? CGRect(x: frame.minX.rounded(), y: frame.minY.rounded(), width: frame.width, height: frame.height) : frame)
        case .shape(let k):
            paint(k.path(in: frame), in: c)
        case .polygon(let pts):
            let p = CGMutablePath()
            p.addLines(between: pts.map { CGPoint(x: frame.minX + $0.x * frame.width, y: frame.minY + $0.y * frame.height) })
            p.closeSubpath()
            paint(p, in: c)
        case .points(let k, let pts):
            c.setLineWidth(look.width); c.setLineCap(.round); c.setLineJoin(.round)
            c.setStrokeColor(look.color1.cgColor); c.setFillColor(look.color1.cgColor)
            let (path, head) = FloatingItem.openPath(k, pts, width: look.width)
            c.addPath(path); c.strokePath()
            if let head { c.addPath(head); c.fillPath(); c.addPath(head); c.setLineWidth(min(look.width, 6)); c.strokePath() }
        }
    }

    private var small: (source: CGImage, image: CGImage)?
    private var isMakingSmall = false

    /// A smaller version of a very big picture, if one is ready: stretching the original takes too long to follow the hand.
    var standIn: CGImage? {
        guard case .image(let i) = body, let s = small, s.source === i, CGFloat(s.image.width) >= frame.width, CGFloat(s.image.height) >= frame.height else { return nil }
        return s.image
    }

    /// Makes the smaller version in the background, long before anybody can pull at a corner.
    func prepareStandIn() {
        guard case .image(let i) = body, i.width * i.height > 2_000_000, standIn == nil, !isMakingSmall else { return }
        // With some room to grow, so it stays useful for a while.
        let k = 1.5 * max(frame.width / CGFloat(i.width), frame.height / CGFloat(i.height))
        guard k < 0.75 else { return }
        isMakingSmall = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let s = Raster(image: i, width: Int((CGFloat(i.width) * k).rounded(.up)), height: Int((CGFloat(i.height) * k).rounded(.up))).makeImage()
            DispatchQueue.main.async { self?.small = (i, s); self?.isMakingSmall = false }
        }
    }

    private func paint(_ p: CGPath, in c: CGContext) {
        c.setLineWidth(look.width); c.setLineJoin(.round); c.setLineCap(.round)
        switch look.paint {
        case .outline:
            c.setStrokeColor(look.color1.cgColor); c.addPath(p); c.strokePath()
        case .filled:
            c.setFillColor(look.color1.cgColor); c.addPath(p); c.fillPath()
        case .both:
            c.setFillColor(look.color2.cgColor); c.addPath(p); c.fillPath()
            c.setStrokeColor(look.color1.cgColor); c.addPath(p); c.strokePath()
        }
    }

    static func openPath(_ k: ShapeKind, _ pts: [CGPoint], width: CGFloat) -> (CGPath, CGPath?) {
        let p = CGMutablePath()
        guard let a = pts.first, let b = pts.last, pts.count > 1 else { return (p, nil) }
        p.move(to: a)
        if k == .curve, pts.count == 4 {
            p.addCurve(to: b, control1: pts[1], control2: pts[2])
            return (p, nil)
        }
        guard k == .arrowLine else { p.addLine(to: b); return (p, nil) }
        let len = a.distance(to: b)
        guard len > 1 else { return (p, nil) }
        let size = min(len * 0.6, 12 + width * 3), u = CGPoint(x: (b.x - a.x) / len, y: (b.y - a.y) / len)
        let neck = CGPoint(x: b.x - u.x * size * 0.8, y: b.y - u.y * size * 0.8)
        p.addLine(to: neck)
        let h = CGMutablePath(), back = CGPoint(x: b.x - u.x * size, y: b.y - u.y * size), half = size * 0.52
        h.move(to: b)
        h.addLine(to: CGPoint(x: back.x - u.y * half, y: back.y + u.x * half))
        h.addLine(to: CGPoint(x: back.x + u.y * half, y: back.y - u.x * half))
        h.closeSubpath()
        return (p, h)
    }

    /// Everything the item can touch, including line width and rotation.
    var paintedBounds: IRect {
        var r = frame
        switch body {
        case .points(let k, let pts):
            let (p, h) = FloatingItem.openPath(k, pts, width: look.width)
            r = p.boundingBoxOfPath
            if let h { r = r.union(h.boundingBoxOfPath) }
            r = r.insetBy(dx: -look.width / 2 - 4, dy: -look.width / 2 - 4)
        case .image: r = r.insetBy(dx: -2, dy: -2)
        default:
            // Pointed corners reach past the frame by more than half the line width.
            r = r.insetBy(dx: -look.width - 2, dy: -look.width - 2)
        }
        if angle != 0 {
            let c = center
            r = r.applying(CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle).translatedBy(x: -c.x, y: -c.y))
        }
        return IRect(covering: r)
    }

    // MARK: Handles

    /// Page position of a handle. `reach` is how far the turn handle sits from the frame.
    func position(of h: Handle, reach: CGFloat) -> CGPoint {
        switch h {
        case .inside: return center
        case .point(let i):
            if case .points(_, let pts) = body, pts.indices.contains(i) { return pts[i] }
            return center
        case .rotate: return turned(CGPoint(x: frame.midX, y: frame.minY - reach))
        case .resize(let x, let y):
            return turned(CGPoint(x: frame.midX + CGFloat(x) * frame.width / 2, y: frame.midY + CGFloat(y) * frame.height / 2))
        }
    }

    func handles(zoom: CGFloat) -> [Handle] {
        if case .points(_, let pts) = body { return pts.indices.map { .point($0) } }
        var all: [Handle] = []
        for y in -1...1 { for x in -1...1 where !(x == 0 && y == 0) {
            // Side handles would overlap the corners on small items.
            if x == 0 && frame.width * zoom < 44 { continue }
            if y == 0 && frame.height * zoom < 44 { continue }
            all.append(.resize(x: x, y: y))
        } }
        all.append(.rotate)
        return all
    }

    func handle(at p: CGPoint, zoom: CGFloat) -> Handle? {
        let grab = 13 / zoom, reach = FloatingItem.turnReach / zoom
        var best: (Handle, CGFloat)?
        for h in handles(zoom: zoom) {
            let d = position(of: h, reach: reach).distance(to: p)
            if d <= grab, d < best?.1 ?? .infinity { best = (h, d) }
        }
        if let best { return best.0 }
        if case .points(let k, let pts) = body {
            let (path, _) = FloatingItem.openPath(k, pts, width: look.width)
            let near = path.copy(strokingWithWidth: max(look.width, 16 / zoom), lineCap: .round, lineJoin: .round, miterLimit: 10)
            return near.contains(p) ? .inside : nil
        }
        return frame.insetBy(dx: -4 / zoom, dy: -4 / zoom).contains(unturned(p)) ? .inside : nil
    }

    static let turnReach: CGFloat = 30

    /// The outline of the frame as four page points.
    var corners: [CGPoint] {
        [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
         CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)].map(turned)
    }

    func turned(_ p: CGPoint) -> CGPoint { rotate(p, angle) }
    func unturned(_ p: CGPoint) -> CGPoint { rotate(p, -angle) }
    private func rotate(_ p: CGPoint, _ a: CGFloat) -> CGPoint {
        guard a != 0 else { return p }
        let c = center, x = p.x - c.x, y = p.y - c.y
        return CGPoint(x: c.x + x * cos(a) - y * sin(a), y: c.y + x * sin(a) + y * cos(a))
    }

    // MARK: Changing

    struct Grab {
        let handle: Handle, start: CGPoint, frame: CGRect, angle: CGFloat, points: [CGPoint]
    }

    func grab(_ h: Handle, at p: CGPoint) -> Grab {
        var pts: [CGPoint] = []
        if case .points(_, let q) = body { pts = q }
        return Grab(handle: h, start: p, frame: frame, angle: angle, points: pts)
    }

    func drag(_ g: Grab, to p: CGPoint, shift: Bool) {
        let dx = p.x - g.start.x, dy = p.y - g.start.y
        switch g.handle {
        case .inside:
            var mx = dx.rounded(), my = dy.rounded()
            if shift { if abs(mx) > abs(my) { my = 0 } else { mx = 0 } }
            frame = g.frame.offsetBy(dx: mx, dy: my)
            if case .points(let k, _) = body { body = .points(k, g.points.map { CGPoint(x: $0.x + mx, y: $0.y + my) }) }
        case .point(let i):
            guard case .points(let k, _) = body else { return }
            var q = g.points
            q[i] = p
            if k != .curve, shift { q[i] = p.snapped(around: q[i == 0 ? q.count - 1 : 0]) }
            // The bends of a curve follow the end they belong to.
            if k == .curve, q.count == 4 {
                if i == 0 { q[1] = g.points[1] + (p - g.points[0]) }
                if i == 3 { q[2] = g.points[2] + (p - g.points[3]) }
            }
            body = .points(k, q)
        case .rotate:
            let c = CGPoint(x: g.frame.midX, y: g.frame.midY)
            var a = atan2(p.y - c.y, p.x - c.x) + .pi / 2
            let step = CGFloat.pi / (shift ? 12 : 4), near = (a / step).rounded() * step
            if shift || abs(a - near) < 0.06 { a = near }
            angle = a.truncatingRemainder(dividingBy: 2 * .pi)
            if abs(angle) < 0.0001 { angle = 0 }
        case .resize(let hx, let hy):
            // Work in the item's own directions, and keep the opposite side where it is.
            let ca = cos(-g.angle), sa = sin(-g.angle)
            let lx = dx * ca - dy * sa, ly = dx * sa + dy * ca
            var w = g.frame.width + CGFloat(hx) * lx, h = g.frame.height + CGFloat(hy) * ly
            // Pictures keep their proportions from the corners; Shift swaps the behaviour.
            let keep = hx != 0 && hy != 0 && (isImage != shift)
            if keep {
                let s = max(w / g.frame.width, h / g.frame.height)
                w = g.frame.width * s; h = g.frame.height * s
            }
            w = min(max(w, 2), 20_000); h = min(max(h, 2), 20_000)
            if g.angle == 0 { w = w.rounded(); h = h.rounded() }
            let ox = CGFloat(hx) * (w - g.frame.width) / 2, oy = CGFloat(hy) * (h - g.frame.height) / 2
            let cx = g.frame.midX + ox * cos(g.angle) - oy * sin(g.angle), cy = g.frame.midY + ox * sin(g.angle) + oy * cos(g.angle)
            frame = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
        }
    }

    func move(by d: CGPoint) {
        frame = frame.offsetBy(dx: d.x, dy: d.y)
        if case .points(let k, let q) = body { body = .points(k, q.map { $0 + d }) }
    }

    func turnQuarter(clockwise: Bool) { angle = (angle + (clockwise ? .pi / 2 : -.pi / 2)).truncatingRemainder(dividingBy: 2 * .pi) }

    /// Switches white areas between solid and clear.
    func applySeeThrough(_ on: Bool) {
        guard case .image = body, let source else { return }
        body = .image(on ? FloatingItem.withoutPaper(source) : source)
    }

    static func withoutPaper(_ i: CGImage) -> CGImage {
        let r = Raster(image: i)
        pc_paper_to_clear(r.pixels, Int32(r.bytesPerRow), Int32(r.width), Int32(r.height), PixelColor.white.bgra, 10)
        return r.makeImage()
    }
}

extension CGPoint {
    /// The nearest point that lies in one of eight directions from `a`.
    func snapped(around a: CGPoint) -> CGPoint {
        let d = distance(to: a)
        guard d > 0 else { return self }
        let t = (atan2(y - a.y, x - a.x) / (.pi / 4)).rounded() * .pi / 4
        return CGPoint(x: a.x + cos(t) * d, y: a.y + sin(t) * d)
    }
}
