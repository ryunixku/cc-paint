import AppKit

/// Handles, guides and outlines drawn above the page. Never part of the picture.
final class OverlayView: NSView {
    weak var owner: CanvasView?
    private var phase: CGFloat = 0
    private var timer: Timer?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirty: NSRect) {
        guard let v = owner, let c = NSGraphicsContext.current?.cgContext else { return }
        v.drawPageHandles()
        v.tool.drawOverlay(c, phase: phase)
        animate(v.tool.hasMovingOutline)
    }

    /// The dashed selection outline crawls slowly so it stands out on any background.
    private func animate(_ on: Bool) {
        if on, timer == nil {
            let t = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                guard let self, let v = self.owner, v.tool.hasMovingOutline, self.window?.isVisible == true else { self?.timer?.invalidate(); self?.timer = nil; return }
                self.phase = (self.phase + 1).truncatingRemainder(dividingBy: 10)
                self.setNeedsDisplay(v.tool.outlineArea.insetBy(dx: -16, dy: -16))
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !on { timer?.invalidate(); timer = nil }
    }

    deinit { timer?.invalidate() }
}

enum Ants {
    /// A dashed line that is visible on light and dark drawings alike.
    static func draw(_ path: CGPath, phase: CGFloat, width: CGFloat = 1.5) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        c.setLineWidth(width); c.setLineJoin(.round)
        c.setStrokeColor(CGColor(gray: 1, alpha: 0.95)); c.addPath(path); c.strokePath()
        c.setStrokeColor(PixelColor(hex: 0x2B2F4A).cgColor); c.setLineDash(phase: phase, lengths: [5, 5])
        c.addPath(path); c.strokePath()
        c.restoreGState()
    }
}

enum Badge {
    static func draw(_ text: String, at p: CGPoint) {
        let f = Theme.font(11.5, .bold), w = Theme.width(text, f) + 16
        let r = CGRect(x: p.x + 12, y: p.y + 12, width: w, height: 21)
        PixelColor(hex: 0x2B2F4A).nsColor.withAlphaComponent(0.92).setFill()
        NSBezierPath.rounded(r, 10.5).fill()
        Theme.draw(text, font: f, color: .white, in: r)
    }
}

enum HandleArt {
    static func dot(_ p: CGPoint, radius: CGFloat = 5.5) {
        let b = NSBezierPath(ovalIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
        NSColor.white.setFill(); b.fill()
        Theme.handle.setStroke(); b.lineWidth = 2; b.stroke()
    }

    static func turn(_ p: CGPoint, from a: CGPoint) {
        let l = NSBezierPath(); l.move(to: a); l.line(to: p); l.lineWidth = 1.5
        Theme.handle.setStroke(); l.stroke()
        let b = NSBezierPath(ovalIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
        Theme.handle.setFill(); b.fill()
        NSColor.white.setStroke(); b.lineWidth = 1.5; b.stroke()
        Theme.draw(symbol: turnSymbol, color: .white, in: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
    }
    private static let turnSymbol = Theme.symbol("arrow.clockwise", 10, .bold)
}

enum Cursors {
    private static var cache: [String: NSCursor] = [:]

    private static func make(_ key: String, _ size: CGFloat, hot: CGPoint, _ draw: @escaping (CGContext) -> Void) -> NSCursor {
        if let c = cache[key] { return c }
        if cache.count > 80 { cache.removeAll() }
        let i = NSImage(size: CGSize(width: size, height: size), flipped: true) { _ in
            if let c = NSGraphicsContext.current?.cgContext { draw(c) }
            return true
        }
        let c = NSCursor(image: i, hotSpot: hot)
        cache[key] = c
        return c
    }

    /// A ring exactly as big as the brush.
    static func ring(_ diameter: CGFloat) -> NSCursor {
        guard diameter >= 5, diameter <= 240 else { return cross }
        let d = diameter.rounded(), s = d + 6
        return make("ring\(Int(d))", s, hot: CGPoint(x: s / 2, y: s / 2)) { c in
            let r = CGRect(x: 3, y: 3, width: d, height: d)
            c.setStrokeColor(CGColor(gray: 1, alpha: 0.95)); c.setLineWidth(3); c.strokeEllipse(in: r)
            c.setStrokeColor(CGColor(gray: 0.1, alpha: 1)); c.setLineWidth(1.2); c.strokeEllipse(in: r)
            if d > 30 { c.setFillColor(CGColor(gray: 0.1, alpha: 0.8)); c.fillEllipse(in: CGRect(x: s / 2 - 1, y: s / 2 - 1, width: 2, height: 2)) }
        }
    }

    static var cross: NSCursor {
        make("cross", 25, hot: CGPoint(x: 12.5, y: 12.5)) { c in
            for (w, g) in [(CGFloat(3.4), CGFloat(1)), (1.3, 0.1)] {
                c.setStrokeColor(CGColor(gray: g, alpha: 1)); c.setLineWidth(w); c.setLineCap(.round)
                for (a, b) in [((12.5, 2.5), (12.5, 9)), ((12.5, 16), (12.5, 22.5)), ((2.5, 12.5), (9, 12.5)), ((16, 12.5), (22.5, 12.5))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                    c.move(to: CGPoint(x: a.0, y: a.1)); c.addLine(to: CGPoint(x: b.0, y: b.1))
                }
                c.strokePath()
            }
        }
    }

    /// The tool's own icon, with the hot spot on its tip.
    static func tool(_ t: ToolKind, tint: PixelColor) -> NSCursor {
        let s: CGFloat = 34, k = s / 40
        let hot = t == .fill ? CGPoint(x: 7 * k, y: 33 * k) : t == .picker ? CGPoint(x: 5.6 * k, y: 34.4 * k) : CGPoint(x: 16.5 * k, y: 16.5 * k)
        return make("\(t.rawValue)\(tint.hexString)", s, hot: hot) { c in
            c.setShadow(offset: .zero, blur: 2.5, color: CGColor(gray: 1, alpha: 1))
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            ToolArt.draw(t, in: CGRect(x: 0, y: 0, width: s, height: s), tint: tint, second: tint, dark: false, context: c)
            c.endTransparencyLayer()
        }
    }

    /// A double arrow pointing along `angle`.
    static func resize(_ angle: CGFloat) -> NSCursor {
        let steps = Int((angle / (.pi / 8)).rounded())
        let n = ((steps % 8) + 8) % 8
        return make("resize\(n)", 24, hot: CGPoint(x: 12, y: 12)) { c in
            c.translateBy(x: 12, y: 12); c.rotate(by: CGFloat(n) * .pi / 8)
            for (w, g) in [(CGFloat(4), CGFloat(1)), (1.8, 0.1)] {
                c.setStrokeColor(CGColor(gray: g, alpha: 1)); c.setLineWidth(w); c.setLineCap(.round); c.setLineJoin(.round)
                c.move(to: CGPoint(x: -8, y: 0)); c.addLine(to: CGPoint(x: 8, y: 0))
                for s in [CGFloat(-1), 1] { c.move(to: CGPoint(x: s * 4.6, y: -3.6)); c.addLine(to: CGPoint(x: s * 8.4, y: 0)); c.addLine(to: CGPoint(x: s * 4.6, y: 3.6)) }
                c.strokePath()
            }
        }
    }

    static func diagonal(down: Bool) -> NSCursor { resize(down ? .pi / 4 : -.pi / 4) }

    static var move: NSCursor {
        make("move", 26, hot: CGPoint(x: 13, y: 13)) { c in
            c.translateBy(x: 13, y: 13)
            for (w, g) in [(CGFloat(4), CGFloat(1)), (1.8, 0.1)] {
                c.setStrokeColor(CGColor(gray: g, alpha: 1)); c.setLineWidth(w); c.setLineCap(.round); c.setLineJoin(.round)
                for i in 0..<4 {
                    c.saveGState(); c.rotate(by: CGFloat(i) * .pi / 2)
                    c.move(to: .zero); c.addLine(to: CGPoint(x: 9.6, y: 0)); c.move(to: CGPoint(x: 6.8, y: -2.9)); c.addLine(to: CGPoint(x: 9.8, y: 0)); c.addLine(to: CGPoint(x: 6.8, y: 2.9))
                    c.strokePath(); c.restoreGState()
                }
            }
        }
    }
}

/// A slim scroll bar that shows up only when the page is bigger than the window.
final class PageScroller: NSView {
    let isVertical: Bool
    var onScroll: ((CGFloat) -> Void)?
    private var position: CGFloat = 0, size: CGFloat = 1
    private var grabOffset: CGFloat = 0
    private var isActive = false { didSet { needsDisplay = true } }

    init(vertical: Bool) { isVertical = vertical; super.init(frame: .zero); isHidden = true }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func update(position p: CGFloat, size s: CGFloat) {
        position = p; size = s
        isHidden = s >= 0.999
        needsDisplay = true
    }

    private var length: CGFloat { isVertical ? bounds.height : bounds.width }
    private var knob: (start: CGFloat, length: CGFloat) {
        let l = max(36, length * size)
        return ((length - l) * position, l)
    }

    override func draw(_ dirty: NSRect) {
        let k = knob
        let r = isVertical ? CGRect(x: 1, y: k.start, width: 8, height: k.length) : CGRect(x: k.start, y: 1, width: k.length, height: 8)
        Theme.softInk.withAlphaComponent(isActive ? 0.9 : 0.55).setFill()
        NSBezierPath.rounded(r, 4).fill()
    }

    private func at(_ e: NSEvent) -> CGFloat { let p = convert(e.locationInWindow, from: nil); return isVertical ? p.y : p.x }

    override func mouseDown(with e: NSEvent) {
        let k = knob, a = at(e)
        grabOffset = a >= k.start && a <= k.start + k.length ? a - k.start : k.length / 2
        isActive = true
        mouseDragged(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        let room = length - knob.length
        if room > 0 { onScroll?(min(max((at(e) - grabOffset) / room, 0), 1)) }
    }
    override func mouseUp(with e: NSEvent) { isActive = false }
}
