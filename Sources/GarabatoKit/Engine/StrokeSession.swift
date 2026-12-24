import Foundation
import PixelCore

/// Memory for collecting a stroke. One per canvas, reused from stroke to stroke.
final class StrokeBuffer {
    let width: Int, height: Int
    private let mask: UnsafeMutablePointer<UInt8>
    private var tint: UnsafeMutablePointer<UInt32>?

    init(width: Int, height: Int) {
        self.width = width; self.height = height
        mask = .cleared(width * height)
    }

    deinit { free(mask); free(tint) }

    func stroke(tinted: Bool) -> PCStroke {
        if tinted && tint == nil { tint = .cleared(width * height) }
        return PCStroke(mask: mask, tint: tinted ? tint : nil, width: Int32(width), height: Int32(height),
                        maskStride: Int32(width), tintStride: Int32(width * 4))
    }
}

/// One press-drag-release of a brush.
public final class StrokeSession {
    public struct Settings {
        public var brush: BrushKind
        public var color: PixelColor
        public var size: CGFloat
        public var mirror: MirrorMode = .off
        public var mirrorCenter: CGPoint = .zero
        /// Evens out a shaky hand by letting the brush trail slightly behind the pointer.
        public var steady = false

        public init(brush: BrushKind, color: PixelColor, size: CGFloat) {
            self.brush = brush; self.color = color; self.size = size
        }
    }

    private struct Sample { var p: CGPoint; var pressure: CGFloat }

    private let canvas: PaintCanvas
    private let settings: Settings
    private let brush: BrushKind
    private var buffer: PCStroke
    private let keepAlive: StrokeBuffer
    private var style: PCStyle
    private let copies: [(angle: CGFloat, flip: Bool)]

    private var target = Sample(p: .zero, pressure: 1)
    private var last = Sample(p: .zero, pressure: 1)      // latest smoothed point
    private var middle = Sample(p: .zero, pressure: 1)    // where the drawn curve currently ends
    private var travelled: CGFloat = 0
    /// Touches of the brush that are not on the page yet.
    private var marks: [PCMark] = []
    private var tiles: Tiles
    private var nextFlush: TimeInterval = 0
    private var hasMoved = false
    private var random: SeededRandom
    private var bristles: [(x: CGFloat, y: CGFloat, r: CGFloat, color: PixelColor, phase: CGFloat)] = []
    private var straightFrom: CGPoint?
    private var sprinkleDebt: CGFloat = 0

    init(canvas: PaintCanvas, buffer: StrokeBuffer, settings: Settings, name: String, seed: UInt64 = .random(in: 1...UInt64.max)) {
        self.canvas = canvas
        self.settings = settings
        brush = settings.brush
        keepAlive = buffer
        self.buffer = buffer.stroke(tinted: settings.brush.isMultiColored)
        style = settings.brush.style
        copies = settings.mirror.copies
        random = SeededRandom(seed: seed)
        tiles = Tiles(width: buffer.width, height: buffer.height)
        if brush == .oil { makeBristles() }
        canvas.beginEdit(name)
    }

    private var radius: CGFloat { max(0.5, settings.size / 2) }
    /// Short enough that neighbouring pieces of a rainbow differ by less than the eye can see.
    private var rainbowStep: CGFloat { max(1.5, radius / 18) }

    // MARK: Input

    public func begin(at p: CGPoint, pressure: CGFloat = 1) {
        target = Sample(p: p.finite, pressure: pressure)
        last = target
        middle = target
        if brush == .pixel { pixelLine(from: p, to: p) }
        else if brush.flowsWhenStill { sprinkle(at: target.p, amount: 1) }
        else { segment(target, target) }
        flush(now: true)
    }

    public func move(to p: CGPoint, pressure: CGFloat = 1) {
        straightFrom = nil
        target = Sample(p: p.finite, pressure: pressure)
        hasMoved = true
        advance(settings.steady ? 0.35 : 1)
        flush()
    }

    /// Draws one straight line from `a` to `p`, replacing whatever this stroke has drawn so far.
    public func straight(from a: CGPoint, to p: CGPoint) {
        clearSoFar()
        straightFrom = a
        travelled = 0
        let s = Sample(p: a.finite, pressure: 1), e = Sample(p: p.finite, pressure: 1)
        if brush == .pixel { pixelLine(from: s.p, to: e.p) }
        else if brush.flowsWhenStill { sprinkleAlong(s.p, e.p) }
        else { line(s, e) }
        target = e; last = e; middle = e
        flush()
    }

    /// Called about 60 times a second while the button is down.
    public func tick() {
        if straightFrom == nil {
            if settings.steady && last.p.distance(to: target.p) > 0.3 { advance(0.35) }
            else if !hasMoved && !brush.flowsWhenStill && brush != .pixel && middle.p != last.p {
                // The pointer rests, so let the paint reach it.
                line(middle, last)
                middle = last
            }
            if brush.flowsWhenStill { sprinkle(at: last.p, amount: 1) }
            hasMoved = false
        }
        flush(now: true)
    }

    public func end() {
        if straightFrom == nil {
            if settings.steady {
                // Glide the rest of the way to where the pointer was released.
                for _ in 0..<40 where last.p.distance(to: target.p) > 0.5 { advance(0.35) }
            }
            if brush == .pixel { pixelLine(from: last.p, to: target.p) }
            else if !brush.flowsWhenStill && middle.p != target.p { line(middle, target) }
        }
        flush(now: true)
        canvas.commitEdit()
        finish()
    }

    public func cancel() {
        canvas.cancelEdit()
        finish()
    }

    private func finish() {
        for i in tiles.used { pc_stroke_clear(&buffer, tiles.rect(i)) }
        tiles.forget()
        marks.removeAll()
    }

    private func clearSoFar() {
        for i in tiles.used {
            pc_stroke_clear(&buffer, tiles.rect(i))
            canvas.revert(in: tiles.rect(i))
        }
        tiles.expireUsed()
        marks.removeAll(keepingCapacity: true)
        random = SeededRandom(seed: 7)
    }

    // MARK: Path

    /// Moves the brush towards the pointer and draws the curve in between.
    private func advance(_ share: CGFloat) {
        let next = Sample(p: last.p.lerp(target.p, share), pressure: last.pressure + (target.pressure - last.pressure) * share)
        if next.p.distance(to: last.p) < 0.05 { return }
        if brush == .pixel {
            pixelLine(from: last.p, to: next.p)
            last = next
            return
        }
        if brush.flowsWhenStill {
            sprinkleAlong(last.p, next.p)
            last = next
            return
        }
        // Quadratic curve through the midpoints: smooth, and never more than half a step behind the pointer.
        let mid = Sample(p: last.p.lerp(next.p, 0.5), pressure: (last.pressure + next.pressure) / 2)
        curve(from: middle, control: last, to: mid)
        middle = mid
        last = next
    }

    private func curve(from a: Sample, control c: Sample, to b: Sample) {
        let length = a.p.distance(to: c.p) + c.p.distance(to: b.p)
        // Flat curves need few pieces, sharp bends need more.
        let bend = c.p.distance(to: a.p.lerp(b.p, 0.5))
        let n = max(1, min(brush == .rainbow ? 400 : 64, Int((bend * 2).squareRoot().rounded(.up)) + (brush == .rainbow ? Int(length / rainbowStep) : 0)))
        var prev = a
        for i in 1...n {
            let t = CGFloat(i) / CGFloat(n), u = 1 - t
            let p = CGPoint(x: u * u * a.p.x + 2 * u * t * c.p.x + t * t * b.p.x,
                            y: u * u * a.p.y + 2 * u * t * c.p.y + t * t * b.p.y)
            let s = Sample(p: p, pressure: u * u * a.pressure + 2 * u * t * c.pressure + t * t * b.pressure)
            segment(prev, s)
            prev = s
        }
    }

    private func line(_ a: Sample, _ b: Sample) {
        let n = brush == .rainbow ? max(1, min(4000, Int(a.p.distance(to: b.p) / rainbowStep))) : 1
        var prev = a
        for i in 1...n {
            let t = CGFloat(i) / CGFloat(n)
            let s = Sample(p: a.p.lerp(b.p, t), pressure: a.pressure + (b.pressure - a.pressure) * t)
            segment(prev, s)
            prev = s
        }
    }

    // MARK: Marks

    private func segment(_ a: Sample, _ b: Sample) {
        let before = travelled
        travelled += a.p.distance(to: b.p)
        let width = max(radius, 60)
        let color = brush == .rainbow
            ? PixelColor(hue: travelled / (width * 8), saturation: 0.82, brightness: 1)
            : settings.color
        for c in copies {
            let p = place(a.p, c), q = place(b.p, c)
            switch brush {
            case .ink:
                let nib: CGFloat = c.flip ? .pi / 4 - c.angle : -.pi / 4 + c.angle
                let r = Float(radius * scale(b))
                mark(PCMarkNib, p, r, q, r, a: 0.18, b: Float(nib), color: color)
            case .oil:
                for (n, h) in bristles.enumerated() {
                    let o = CGPoint(x: h.x * radius, y: h.y * radius)
                    // Each hair runs dry now and then, which leaves the streaks of real oil paint.
                    func hair(_ s: Sample, _ along: CGFloat) -> Float {
                        Float(max(0.5, h.r * radius * (0.76 + 0.24 * sin(along / 70 + h.phase)) * scale(s)))
                    }
                    mark(PCMarkHair, p + o, hair(a, before), q + o, hair(b, travelled), number: Int32(n + 1), color: h.color)
                }
            default:
                let r = radius * brush.reach
                mark(PCMarkLine, p, Float(r * scale(a)), q, Float(r * scale(b)), a: brush.hardness, color: color)
            }
        }
    }

    private func scale(_ s: Sample) -> CGFloat { s.pressure >= 1 ? 1 : 0.25 + 0.75 * max(0, s.pressure) }

    private func pixelLine(from a: CGPoint, to b: CGPoint) {
        for c in copies {
            let p = place(a, c), q = place(b, c)
            let size = Int32(max(1, settings.size.rounded()))
            mark(PCMarkPixels, CGPoint(x: Int(p.x.pixel), y: Int(p.y.pixel)), Float(size), CGPoint(x: Int(q.x.pixel), y: Int(q.y.pixel)), Float(size), number: size, color: settings.color)
        }
    }

    private func sprinkleAlong(_ a: CGPoint, _ b: CGPoint) {
        let d = a.distance(to: b), step = max(2, radius * 0.25)
        let n = max(1, min(400, Int(d / step)))
        for i in 1...n { sprinkle(at: a.lerp(b, CGFloat(i) / CGFloat(n)), amount: 0.6) }
    }

    /// Scatters droplets or sparkles around a point.
    private func sprinkle(at p: CGPoint, amount: CGFloat) {
        if brush == .spray {
            let count = Int((4 + radius * 0.9) * amount)
            for _ in 0..<max(1, count) {
                let a = random.unit() * 2 * .pi
                // The product of two random numbers crowds droplets towards the middle, like a real can.
                let d = radius * (random.unit() * 0.55 + random.unit() * 0.45) * random.unit().squareRoot()
                let r = 0.5 + random.unit() * max(0.5, radius * 0.022)
                let s = 0.35 + random.unit() * 0.5
                let q = CGPoint(x: p.x + cos(a) * d, y: p.y + sin(a) * d)
                for c in copies {
                    let t = place(q, c)
                    mark(PCMarkDot, t, Float(r), t, Float(r), a: Float(s), color: settings.color)
                }
            }
        } else {
            sprinkleDebt += amount * 0.8
            while sprinkleDebt >= 1 {
                sprinkleDebt -= 1
                let a = random.unit() * 2 * .pi, d = radius * random.unit().squareRoot()
                let big = random.unit()
                let r = max(2, radius * (0.10 + 0.34 * big * big))
                let turn = random.unit() * .pi / 2
                let color: PixelColor
                switch random.unit() {
                case ..<0.5: color = settings.color
                case ..<0.8: color = settings.color.mixed(with: .white, 0.45)
                default:
                    let (h, s, b) = settings.color.hsb
                    color = PixelColor(hue: h + 0.09, saturation: max(s, 0.35), brightness: max(b, 0.75))
                }
                let q = CGPoint(x: p.x + cos(a) * d, y: p.y + sin(a) * d)
                for c in copies {
                    let t = place(q, c)
                    mark(PCMarkSparkle, t, Float(r), t, Float(r), a: Float(turn), color: color)
                }
            }
        }
    }

    private func makeBristles() {
        let n = min(44, max(9, Int(radius * 1.4)))
        for i in 0..<n {
            // Spread the hairs evenly with a sunflower pattern, then jitter them a little.
            let d = ((CGFloat(i) + 0.5) / CGFloat(n)).squareRoot() * 0.86
            let a = CGFloat(i) * 2.399963 + random.unit() * 0.5
            let light = random.unit()
            let color = light > 0.5 ? settings.color.mixed(with: .white, (light - 0.5) * 0.44)
                                    : settings.color.mixed(with: .black, (0.5 - light) * 0.40)
            bristles.append((cos(a) * d, sin(a) * d, 0.13 + random.unit() * 0.12, color, random.unit() * 6.28))
        }
    }

    private func place(_ p: CGPoint, _ c: (angle: CGFloat, flip: Bool)) -> CGPoint {
        if c.angle == 0 && !c.flip { return p }
        let m = settings.mirrorCenter
        var x = p.x - m.x
        let y = p.y - m.y
        if c.flip { x = -x }
        let (s, k) = (sin(c.angle), cos(c.angle))
        return CGPoint(x: m.x + x * k - y * s, y: m.y + x * s + y * k)
    }

    // MARK: Showing the result

    private func mark(_ kind: PCMarkKind, _ p: CGPoint, _ r0: Float, _ q: CGPoint, _ r1: Float, a: Float = 0, b: Float = 0, number: Int32 = 0, color: PixelColor) {
        let (x0, y0, x1, y1) = (Float(p.x), Float(p.y), Float(q.x), Float(q.y)), pad = max(r0, r1) + 2
        let box = pc_box(min(x0, x1) - pad, min(y0, y1) - pad, max(x0, x1) + pad, max(y0, y1) + pad, buffer.width, buffer.height)
        guard !box.isEmpty else { return }
        marks.append(PCMark(box: box, x0: x0, y0: y0, r0: r0, x1: x1, y1: y1, r1: r1, a: a, b: b, kind: Int32(kind.rawValue), number: number, color: color.bgra))
    }

    /// Lays the waiting marks on the page. Only the tiles they reach are worked on, and big jobs are shared
    /// by all processor cores.
    private func flush(now: Bool = false) {
        guard !marks.isEmpty || !tiles.expired.isEmpty else { return }
        // Something else may have closed the edit or changed the page. This stroke is over then.
        guard canvas.isEditing, canvas.width == keepAlive.width, canvas.height == keepAlive.height else { marks.removeAll(); return }
        // When the pointer reports faster than the page can be painted, take several reports in one go,
        // so the paint never falls behind the hand.
        let began = ProcessInfo.processInfo.systemUptime
        guard now || began >= nextFlush else { return }

        let work = tiles.reached(by: marks)
        for t in work { canvas.touch(t.rect) }
        var changed = [IRect](repeating: .empty, count: work.count)
        let (page, original, stride) = (canvas.raster.pixels, canvas.originalPixels, Int32(canvas.raster.bytesPerRow))
        changed.withUnsafeMutableBufferPointer { changed in
            marks.withUnsafeBufferPointer { marks in
                withUnsafePointer(to: buffer) { buffer in
                    withUnsafePointer(to: style) { style in
                        let color = settings.color.bgra, out = changed.baseAddress!
                        func paint(_ n: Int) {
                            let tile = work[n]
                            let r = pc_lay_marks(buffer, tile.rect, marks.baseAddress, Int32(marks.count))
                            if !r.isEmpty { pc_composite(page, original, stride, buffer, r, color, 1, style) }
                            out[n] = tile.isExpired ? tile.rect : r
                        }
                        if work.isEmpty { return }
                        if work.count > 1 && work.count * marks.count > 5 { DispatchQueue.concurrentPerform(iterations: work.count, execute: paint) }
                        else { for n in work.indices { paint(n) } }
                    }
                }
            }
        }
        for r in changed where !r.isEmpty { canvas.changed(r) }
        marks.removeAll(keepingCapacity: true)
        let done = ProcessInfo.processInfo.systemUptime
        nextFlush = done + min(0.012, max(0.002, done - began))
    }
}

/// Keeps track of which parts of the page a stroke has reached.
private struct Tiles {
    struct Job { let rect: IRect, isExpired: Bool }

    private static let side = 128
    private let columns: Int, width: Int, height: Int
    private var isUsed: [Bool], isListed: [Bool]
    /// Tiles with paint of this stroke in them.
    private(set) var used: [Int] = []
    /// Tiles that were wiped and have to be shown again.
    private(set) var expired: [Int] = []

    init(width: Int, height: Int) {
        self.width = width; self.height = height
        columns = (width + Self.side - 1) / Self.side
        isUsed = Array(repeating: false, count: columns * ((height + Self.side - 1) / Self.side))
        isListed = isUsed
    }

    func rect(_ i: Int) -> IRect {
        IRect(x: i % columns * Self.side, y: i / columns * Self.side, width: Self.side, height: Self.side).intersection(IRect(x: 0, y: 0, width: width, height: height))
    }

    mutating func reached(by marks: [PCMark]) -> [Job] {
        var list = expired
        for i in expired { isListed[i] = true }
        for var m in marks {
            for y in Int(m.box.y0) / Self.side...(Int(m.box.y1) - 1) / Self.side {
                for x in Int(m.box.x0) / Self.side...(Int(m.box.x1) - 1) / Self.side {
                    let i = y * columns + x
                    if !isListed[i], pc_mark_reaches(&m, rect(i)) { isListed[i] = true; list.append(i) }
                }
            }
        }
        let old = expired.count
        expired.removeAll(keepingCapacity: true)
        return list.enumerated().map { n, i in
            isListed[i] = false
            if !isUsed[i] { isUsed[i] = true; used.append(i) }
            return Job(rect: rect(i), isExpired: n < old)
        }
    }

    mutating func expireUsed() {
        // Tiles that were wiped earlier but not shown yet still have to be.
        for i in expired { isListed[i] = true }
        for i in used { isUsed[i] = false; if !isListed[i] { expired.append(i) } }
        for i in expired { isListed[i] = false }
        used.removeAll(keepingCapacity: true)
    }

    mutating func forget() {
        for i in used { isUsed[i] = false }
        used.removeAll(); expired.removeAll()
    }
}

/// Small repeatable random generator, so tests and brush previews always look the same.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
    mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
}

extension CGPoint {
    func distance(to o: CGPoint) -> CGFloat { hypot(x - o.x, y - o.y) }
    func lerp(_ o: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: x + (o.x - x) * t, y: y + (o.y - y) * t) }
    var finite: CGPoint { CGPoint(x: x.isFinite ? x : 0, y: y.isFinite ? y : 0) }
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
}

extension CGFloat {
    /// The pixel this coordinate falls in, limited to a range that is always safe to convert.
    var pixel: Int32 { isFinite ? Int32(Swift.min(Swift.max(self.rounded(.down), -100_000), 100_000)) : 0 }
}
