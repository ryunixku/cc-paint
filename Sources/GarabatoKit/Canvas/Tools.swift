import AppKit
import PixelCore

/// What every tool can do. Tools override only what they need.
class CanvasTool: NSObject {
    unowned let view: CanvasView
    let kind: ToolKind
    var canvas: PaintCanvas { view.canvas }
    var box: Toolbox { view.toolbox }

    init(_ v: CanvasView) {
        view = v
        kind = v.toolbox.tool
        super.init()
    }

    func down(_ q: Pointer) {}
    func drag(_ q: Pointer) {}
    func up(_ q: Pointer) {}
    func hover(_ q: Pointer) {}
    func left() {}
    func tick() {}
    func key(_ e: NSEvent) -> Bool { e.keyCode == 53 ? cancel() : false }
    func toolboxChanged(_ c: Toolbox.Change) {}
    func viewMoved() {}
    /// Makes pending work part of the picture.
    func finish() {}
    /// Takes pending work off the page. Returns false when there was none.
    @discardableResult func cancel() -> Bool { false }
    /// Draws pending work that is not in the picture yet, such as text being typed, on a copy of it.
    func addPending(to copy: Raster) {}
    /// True while something is being placed or typed that is not part of the picture yet.
    var isUnfinished: Bool { false }
    /// True if finishing now would leave an undo step behind, and with that nothing to redo.
    var leavesSteps: Bool { isUnfinished }
    /// True while something is selected but not picked up, so the picture has not changed.
    var isOutlineOnly: Bool { false }
    /// Where keys go while something is being typed.
    var writing: NSView? { nil }
    /// True while something is open that Undo closes before it goes back any further.
    var isBusy: Bool { hasSelection || isUnfinished }

    /// Takes back the last small step inside pending work: a typed word, a corner, the last move of a photo.
    func undoInside() -> Bool { false }
    func redoInside() -> Bool { false }
    var canRedoInside: Bool { false }
    func handle(at p: CGPoint) -> FloatingItem.Handle? { nil }
    func cursor(at p: CGPoint) -> NSCursor { Cursors.cross }
    func drawOverlay(_ c: CGContext, phase: CGFloat) {}
    var hasMovingOutline: Bool { false }
    var outlineArea: CGRect { .zero }
    var hint: String { kind.hint }

    // Commands that work on a selection.
    var hasSelection: Bool { false }
    var selectionSize: CGSize? { nil }
    func copyImage() -> CGImage? { nil }
    func deleteSelection() {}
    func duplicate() {}
    /// Returns false when there is nothing selected, so the command applies to the whole page.
    func turn(_ t: PageMaker.Turn) -> Bool { false }
}

// MARK: - Brush, pencil, eraser

final class StrokeTool: CanvasTool {
    private var stroke: StrokeSession?
    private var start = CGPoint.zero

    override func down(_ q: Pointer) {
        guard let b = box.strokeBrush else { return }
        var s = StrokeSession.Settings(brush: b, color: b == .eraser ? canvas.paper : q.secondary ? box.color2 : box.color1, size: box.size)
        s.mirror = b == .eraser ? .off : box.mirror
        s.mirrorCenter = CGPoint(x: CGFloat(canvas.width) / 2, y: CGFloat(canvas.height) / 2)
        s.steady = box.steady && b != .eraser && b != .pixel
        start = q.p
        let session = StrokeSession(canvas: canvas, buffer: view.strokeBuffer, settings: s, name: L("edit.\(kind.rawValue)"))
        session.begin(at: q.p, pressure: q.pressure)
        stroke = session
    }

    override func drag(_ q: Pointer) {
        if q.shift { stroke?.straight(from: start, to: q.p.snapped(around: start)) } else { stroke?.move(to: q.p, pressure: q.pressure) }
    }

    override func up(_ q: Pointer) {
        stroke?.end()
        stroke = nil
        view.stateChanged()
    }

    override func tick() { stroke?.tick() }
    override func finish() { stroke?.end(); stroke = nil }
    override func cancel() -> Bool {
        guard let s = stroke else { return false }
        s.cancel(); stroke = nil
        return true
    }

    override func toolboxChanged(_ c: Toolbox.Change) { if c.isOption { view.overlay.needsDisplay = true } }

    override func cursor(at p: CGPoint) -> NSCursor { Cursors.ring(box.size * view.zoom) }

    override func drawOverlay(_ c: CGContext, phase: CGFloat) {
        guard box.mirror != .off, kind != .eraser else { return }
        // Shows where the mirror lines are.
        let r = view.pageRect, m = CGPoint(x: r.midX, y: r.midY), far = hypot(r.width, r.height)
        let angles: [CGFloat] = box.mirror == .sideways ? [.pi / 2] : box.mirror == .fourWay ? [0, .pi / 2] : (0..<8).map { CGFloat($0) * .pi / 8 }
        c.saveGState()
        c.clip(to: r)
        c.setStrokeColor(Theme.handle.withAlphaComponent(0.55).cgColor); c.setLineWidth(1.2); c.setLineDash(phase: 0, lengths: [6, 6])
        for a in angles { c.move(to: CGPoint(x: m.x - cos(a) * far, y: m.y - sin(a) * far)); c.addLine(to: CGPoint(x: m.x + cos(a) * far, y: m.y + sin(a) * far)) }
        c.strokePath()
        c.restoreGState()
    }
}

// MARK: - Fill

final class FillTool: CanvasTool {
    private var fill: FillSession?
    private var swapped = false

    private func paint(_ p: CGPoint) {
        fill?.paint(style: box.fillStyle, color: swapped ? box.color2 : box.color1, second: swapped ? box.color1 : box.color2, end: p)
    }

    override func down(_ q: Pointer) {
        guard canvas.bounds.cgRect.contains(q.p) else { return }
        swapped = q.secondary
        fill = FillSession(canvas: canvas, at: q.p, stopAtGaps: box.stopAtGaps, name: L("edit.fill"))
        paint(q.p)
    }

    override func drag(_ q: Pointer) { if box.fillStyle != .solid { paint(q.p) } }
    override func up(_ q: Pointer) { finish(); view.stateChanged() }
    override func finish() { fill?.finish(); fill = nil }
    override func cancel() -> Bool {
        guard let f = fill else { return false }
        f.cancel(); fill = nil
        return true
    }
    override func cursor(at p: CGPoint) -> NSCursor { Cursors.tool(.fill, tint: box.color1) }
    override var hint: String { box.fillStyle == .solid ? L("hint.fill") : L("hint.fill.aim") }
}

// MARK: - Colour picker and magnifier

final class PickerTool: CanvasTool {
    private var at: CGPoint?
    private var second = false

    private func color(_ p: CGPoint) -> PixelColor? {
        canvas.bounds.cgRect.contains(p) ? canvas.raster.color(at: Int(p.x), Int(p.y)) : nil
    }

    override func down(_ q: Pointer) { second = q.secondary; drag(q) }
    override func drag(_ q: Pointer) {
        at = q.p
        if let c = color(q.p) { box.pick(c, second: second ? true : nil) }
        view.overlay.needsDisplay = true
    }
    override func up(_ q: Pointer) {
        guard let c = color(q.p) else { return }
        box.remember(c)
        // The next thing anyone wants to do is draw with it.
        box.select(box.previousTool)
    }
    override func hover(_ q: Pointer) { at = q.p; view.overlay.needsDisplay = true }
    override func left() { at = nil; view.overlay.needsDisplay = true }
    override func cursor(at p: CGPoint) -> NSCursor { Cursors.tool(.picker, tint: color(p) ?? box.color1) }

    override func drawOverlay(_ c: CGContext, phase: CGFloat) {
        guard let at, let k = color(at) else { return }
        let v = view.toView(at), r = CGRect(x: v.x + 16, y: v.y - 58, width: 44, height: 44)
        c.setShadow(offset: CGSize(width: 0, height: 1), blur: 5, color: CGColor(gray: 0, alpha: 0.4))
        c.setFillColor(.white); c.fillEllipse(in: r.insetBy(dx: -3.5, dy: -3.5))
        c.setShadow(offset: .zero, blur: 0, color: nil)
        c.setFillColor(k.cgColor); c.fillEllipse(in: r)
    }
}

final class ZoomTool: CanvasTool {
    private var start: (view: CGPoint, moved: Bool)?

    override func down(_ q: Pointer) { start = (view.toView(q.p), false) }
    override func up(_ q: Pointer) {
        guard let s = start else { return }
        view.zoomStep(q.secondary || q.option ? -1 : 1, around: s.view)
        start = nil
    }
    override func cursor(at p: CGPoint) -> NSCursor { Cursors.tool(.zoom, tint: .white) }
}

// MARK: - Items that can be moved, stretched and turned

class ItemTool: CanvasTool {
    private(set) var item: FloatingItem?
    private var grab: FloatingItem.Grab?
    private var shown = IRect.empty
    private var holeShown = false
    /// The page shows a quick version of the item. It is drawn properly before it is kept.
    private var isRough = false
    private(set) var isDragging = false

    enum Change { case look, nudge, turn }
    /// How the item was placed before each change, and after the ones that were taken back.
    private var past: [FloatingItem.Pose] = [], future: [FloatingItem.Pose] = []
    /// How it was placed when the current drag began.
    private var held: FloatingItem.Pose?
    private var lastChange: (kind: Change, at: TimeInterval)?

    var look: FloatingItem.Look { .init(box) }

    func show(_ i: FloatingItem, name: String) {
        canvas.beginEdit(name)
        item = i
        shown = .empty; holeShown = false
        forgetSteps()
        redraw()
        i.prepareStandIn()
        view.stateChanged()
    }

    /// Repaints the item on the untouched page. What is on screen when it is let go is exactly what will be kept.
    func redraw(rough: Bool = false) {
        guard let item else { return }
        let quick = rough ? item.standIn : nil
        isRough = quick != nil
        let next = item.paintedBounds.intersection(canvas.bounds)
        var area = shown.union(next)
        if let h = item.hole, !holeShown { area = area.union(h.area); holeShown = true }
        area = area.intersection(canvas.bounds)
        if !area.isEmpty {
            canvas.touch(area)
            canvas.revert(in: area)
            let c = canvas.raster.context
            c.saveGState()
            c.clip(to: area.cgRect)
            item.hole?.fill(c, canvas.paper)
            item.draw(in: c, standIn: quick)
            c.restoreGState()
            canvas.raster.makeSolid(in: area)
            canvas.changed(area)
        }
        shown = next
        view.overlay.needsDisplay = true
        view.workChanged()
    }

    override func finish() {
        guard item != nil else { return }
        // Pushed off the page, it is gone from the picture, but in a way that Undo can reverse.
        if returnToSight() { remove(L("edit.delete")); return }
        canvas.commitEdit()
        forgetItem()
    }

    /// Left beside the page, an item leaves nothing behind, so there would be nothing for Undo to bring back.
    /// In that case it is shown where it was last seen. Returns false if there is no need for that.
    private func returnToSight() -> Bool {
        letGo()
        // A piece cut out of the page has not gone anywhere if nothing has changed: it is back in its own gap.
        guard let i = item, i.hole == nil, !canvas.hasChange else { return false }
        for p in past.reversed() {
            i.pose = p
            redraw()
            if canvas.hasChange { return true }
        }
        return false
    }

    /// What the page shows by now is all that remains of the item.
    private func forgetItem() {
        item = nil
        forgetSteps()
        view.stateChanged()
        view.workChanged()
    }

    /// Nobody loses a photo to a stray key: whatever is taken away here, Undo brings back.
    override func cancel() -> Bool {
        guard let i = item else { return false }
        remove(L(i.hole == nil ? "edit.delete" : "edit.move"))
        return true
    }

    func remove(_ name: String, _ more: ((Raster) -> Void)? = nil) {
        _ = returnToSight()
        canvas.commitRemoval(name, more)
        forgetItem()
    }

    // MARK: Small steps

    func forgetSteps() { past = []; future = []; held = nil; lastChange = nil }

    private func remember(_ p: FloatingItem.Pose) {
        past.append(p)
        if past.count > 500 { past.removeFirst() }
        future = []
    }

    /// Changes the item as a step that can be undone. A slider being dragged counts as one step, not a hundred.
    func change(_ kind: Change, _ body: (FloatingItem) -> Void) {
        guard let i = item else { return }
        let before = i.pose
        body(i)
        guard i.pose != before else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let h = held {
            // In the middle of a drag: what came before is a step of its own.
            if h != before { remember(h); lastChange = nil }
            held = i.pose
        }
        if kind == .turn || lastChange?.kind != kind || now - (lastChange?.at ?? 0) > 0.8 { remember(before) } else { future = [] }
        lastChange = (kind, now)
        redraw()
        view.stateChanged()
    }

    /// Ends a drag, wherever the item is by now.
    private func letGo() {
        if let i = item, let h = held, h != i.pose { remember(h); lastChange = nil }
        held = nil; grab = nil; isDragging = false
        if isRough { redraw() }
    }

    override func undoInside() -> Bool {
        letGo()
        guard let i = item else { return false }
        guard let p = past.popLast() else {
            // Next the item itself goes. All the small steps are made again first, so that Redo returns it the way it was in the end.
            if !future.isEmpty {
                while let p = future.popLast() { past.append(i.pose); i.pose = p }
                redraw()
            }
            return false
        }
        future.append(i.pose)
        i.pose = p
        lastChange = nil
        redraw()
        i.prepareStandIn()
        view.stateChanged()
        return true
    }

    override func redoInside() -> Bool {
        letGo()
        guard let i = item, let p = future.popLast() else { return false }
        past.append(i.pose)
        i.pose = p
        lastChange = nil
        redraw()
        i.prepareStandIn()
        view.stateChanged()
        return true
    }

    override var canRedoInside: Bool { !future.isEmpty }

    override func handle(at p: CGPoint) -> FloatingItem.Handle? { item?.handle(at: p, zoom: view.zoom) }

    /// Starts moving or resizing when the press lands on the item.
    func takeHold(_ q: Pointer) -> Bool {
        guard let item, let h = item.handle(at: q.p, zoom: view.zoom) else { return false }
        grab = item.grab(h, at: q.p)
        held = item.pose
        isDragging = true
        return true
    }

    /// The first drag belongs to putting the item down, so Undo does not stop in between.
    func countAsPlacing() { held = nil }

    override func drag(_ q: Pointer) {
        guard let item, let g = grab else { return }
        item.drag(g, to: q.p, shift: q.shift)
        // Moving is quick anyway, because the system remembers the picture at its current size.
        if case .resize = g.handle { redraw(rough: true) } else { redraw() }
    }

    override func up(_ q: Pointer) {
        letGo()
        item?.prepareStandIn()
        view.stateChanged()
    }

    override func key(_ e: NSEvent) -> Bool {
        guard item != nil else { return false }
        switch e.keyCode {
        case 36, 76: finish(); return true
        case 53: return cancel()
        case 51, 117: deleteSelection(); return true
        case 123, 124, 125, 126:
            let d: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            change(.nudge) { $0.move(by: CGPoint(x: e.keyCode == 123 ? -d : e.keyCode == 124 ? d : 0, y: e.keyCode == 126 ? -d : e.keyCode == 125 ? d : 0)) }
            return true
        default: return false
        }
    }

    override var hasSelection: Bool { item != nil }
    override var isUnfinished: Bool { item != nil }
    override var selectionSize: CGSize? { item?.frame.size }
    override func deleteSelection() { _ = cancel() }

    override func copyImage() -> CGImage? { item.map(render) }

    private func render(_ i: FloatingItem) -> CGImage {
        let b = i.paintedBounds, w = CGFloat(b.width), h = CGFloat(b.height)
        // Something stretched far beyond the page is copied smaller, not as a picture of a gigabyte.
        let room = CGFloat(max(canvas.width * canvas.height, 16_000_000)), side = CGFloat(Raster.maxSide)
        let k = min(1, (room / max(1, w * h)).squareRoot(), side / max(1, w), side / max(1, h))
        let r = Raster(width: Int((w * k).rounded(.up)), height: Int((h * k).rounded(.up)), fill: nil)
        r.context.scaleBy(x: k, y: k)
        r.context.translateBy(x: -CGFloat(b.x0), y: -CGFloat(b.y0))
        i.draw(in: r.context)
        return r.makeImage()
    }

    override func duplicate() {
        guard let i = item else { return }
        let n = FloatingItem(i.body, frame: i.frame, look: i.look)
        n.angle = i.angle; n.flipX = i.flipX; n.flipY = i.flipY; n.source = i.source; n.sticker = i.sticker
        let name = canvasEditName
        finish()
        n.move(by: CGPoint(x: 24, y: 24))
        show(n, name: name)
    }

    var canvasEditName: String { L("edit.paste") }

    override func turn(_ t: PageMaker.Turn) -> Bool {
        guard item != nil else { return false }
        change(.turn) { Self.turn($0, t) }
        return true
    }

    private static func turn(_ i: FloatingItem, _ t: PageMaker.Turn) {
        if case .points(let k, let q) = i.body {
            let c = CGPoint(x: q.map(\.x).reduce(0, +) / CGFloat(q.count), y: q.map(\.y).reduce(0, +) / CGFloat(q.count))
            i.body = .points(k, q.map { p in
                let d = p - c
                switch t {
                case .left: return CGPoint(x: c.x + d.y, y: c.y - d.x)
                case .right: return CGPoint(x: c.x - d.y, y: c.y + d.x)
                case .half: return CGPoint(x: c.x - d.x, y: c.y - d.y)
                case .flipX: return CGPoint(x: c.x - d.x, y: p.y)
                case .flipY: return CGPoint(x: p.x, y: c.y - d.y)
                }
            })
        } else {
            switch t {
            case .left: i.turnQuarter(clockwise: false)
            case .right: i.turnQuarter(clockwise: true)
            case .half: i.turnQuarter(clockwise: true); i.turnQuarter(clockwise: true)
            case .flipX: i.flipX.toggle(); i.angle = -i.angle
            case .flipY: i.flipY.toggle(); i.angle = -i.angle
            }
        }
    }

    override func cursor(at p: CGPoint) -> NSCursor {
        guard let item, let h = item.handle(at: p, zoom: view.zoom) else { return Cursors.cross }
        switch h {
        case .inside: return Cursors.move
        case .rotate, .point: return .pointingHand
        case .resize(let x, let y): return Cursors.resize(atan2(CGFloat(y), CGFloat(x)) + item.angle)
        }
    }

    override var hint: String { item == nil ? super.hint : L("hint.floating") }

    override func drawOverlay(_ c: CGContext, phase: CGFloat) {
        if let item { drawHandles(of: item, phase: phase) }
    }

    func drawHandles(of i: FloatingItem, phase: CGFloat) {
        let z = view.zoom
        if !i.isPoints {
            let p = CGMutablePath()
            p.addLines(between: i.corners.map(view.toView)); p.closeSubpath()
            Ants.draw(p, phase: phase)
        } else if case .points(.curve, let q) = i.body, q.count == 4 {
            // Thin arms from each end to its bend.
            let l = NSBezierPath()
            for (a, b) in [(q[0], q[1]), (q[3], q[2])] { l.move(to: view.toView(a)); l.line(to: view.toView(b)) }
            Theme.handle.withAlphaComponent(0.6).setStroke(); l.lineWidth = 1.2; l.stroke()
        }
        for h in i.handles(zoom: z) {
            let v = view.toView(i.position(of: h, reach: FloatingItem.turnReach / z))
            if h == .rotate { HandleArt.turn(v, from: view.toView(i.position(of: .resize(x: 0, y: -1), reach: 0))) } else { HandleArt.dot(v) }
        }
        if isDragging, !i.isPoints {
            let k = i.corners.map(view.toView)
            Badge.draw("\(Int(i.frame.width.rounded())) × \(Int(i.frame.height.rounded()))", at: CGPoint(x: k.map(\.x).max()!, y: k.map(\.y).max()!))
        }
    }

    override var hasMovingOutline: Bool { item.map { !$0.isPoints } ?? false }
    override var outlineArea: CGRect {
        guard let item else { return .zero }
        let k = item.corners.map(view.toView)
        let x0 = k.map(\.x).min()!, y0 = k.map(\.y).min()!
        return CGRect(x: x0, y: y0, width: k.map(\.x).max()! - x0, height: k.map(\.y).max()! - y0)
    }
}

// MARK: - Shapes

final class ShapeTool: ItemTool {
    private var start: CGPoint?
    private var corners: [CGPoint] = []      // polygon being placed
    private var takenBack: [CGPoint] = []    // corners Undo has removed, for Redo
    private lazy var cornerLook = look
    private var pointer: CGPoint?
    private var didDrag = false
    /// The press put down the previous shape. On its own that means "done"; only dragging starts another one.
    private var wasDone = false

    override var canvasEditName: String { L("edit.shape") }

    override func down(_ q: Pointer) {
        if takeHold(q) { return }
        if !corners.isEmpty {
            if box.shape == .polygon { addCorner(q); return }
            finish()
        }
        wasDone = item != nil
        finish()
        if box.shape == .polygon { if !wasDone { addCorner(q) }; return }
        start = q.p; didDrag = false
    }

    override func drag(_ q: Pointer) {
        if let s = start {
            guard didDrag || s.distance(to: q.p) * view.zoom > 3 else { return }
            didDrag = true
            grow(from: s, to: q)
        } else if !corners.isEmpty {
            pointer = q.p; view.overlay.needsDisplay = true
        } else { super.drag(q) }
    }

    private func grow(from s: CGPoint, to q: Pointer) {
        var e = q.p
        let k = box.shape
        let new: FloatingItem
        if k.isOpen {
            if q.shift { e = e.snapped(around: s) }
            let pts = k == .curve ? [s, s.lerp(e, 1 / 3), s.lerp(e, 2 / 3), e] : [s, e]
            new = FloatingItem(.points(k, pts), frame: .zero, look: look)
        } else {
            if q.shift {
                let d = max(abs(e.x - s.x), abs(e.y - s.y))
                e = CGPoint(x: s.x + (e.x < s.x ? -d : d), y: s.y + (e.y < s.y ? -d : d))
            }
            var r = CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(e.x - s.x), height: abs(e.y - s.y))
            if q.option { r = CGRect(x: s.x - r.width, y: s.y - r.height, width: r.width * 2, height: r.height * 2) }
            r = CGRect(x: r.minX.rounded(), y: r.minY.rounded(), width: max(1, r.width.rounded()), height: max(1, r.height.rounded()))
            new = FloatingItem(.shape(k), frame: r, look: look)
        }
        if let i = item { i.body = new.body; i.frame = new.frame; redraw() } else { show(new, name: L("edit.shape")) }
    }

    override func up(_ q: Pointer) {
        if let s = start {
            start = nil
            if !didDrag && !wasDone && !box.shape.isOpen {
                // A plain click still gives a shape, at a size that is easy to see.
                let side = (150 / view.zoom).rounded()
                show(FloatingItem(.shape(box.shape), frame: CGRect(x: (s.x - side / 2).rounded(), y: (s.y - side / 2).rounded(), width: side, height: side), look: look), name: L("edit.shape"))
            }
            // A new line is ready to be bent straight away.
            if case .points(.curve, let p)? = item?.body, p.count == 4 {
                let n = CGPoint(x: -(p[3].y - p[0].y) * 0.22, y: (p[3].x - p[0].x) * 0.22)
                item?.body = .points(.curve, [p[0], p[1] - n, p[2] + n, p[3]])
                redraw()
            }
            forgetSteps()          // drawing the shape was one step, whatever was pressed meanwhile
            view.stateChanged()
        } else if !corners.isEmpty {
            // The first side may be drawn by dragging.
            if corners.count == 1, corners[0].distance(to: q.p) * view.zoom > 8 { corners.append(q.p) }
            view.stateChanged(); view.workChanged()
        } else { super.up(q) }
    }

    private func addCorner(_ q: Pointer) {
        if corners.count > 2, corners[0].distance(to: q.p) * view.zoom < 12 || q.clicks > 1 { closePolygon(); return }
        if corners.isEmpty { cornerLook = look }
        corners.append(q.shift && !corners.isEmpty ? q.p.snapped(around: corners.last!) : q.p)
        takenBack = []
        pointer = q.p
        view.stateChanged(); view.workChanged()
    }

    /// The shape the corners make so far. Two of them are a line.
    private func polygon(_ pts: [CGPoint]) -> FloatingItem? {
        guard pts.count > 1 else { return nil }
        if pts.count == 2 { return FloatingItem(.points(.line, pts), frame: .zero, look: cornerLook) }
        let x0 = pts.map(\.x).min()!, x1 = pts.map(\.x).max()!, y0 = pts.map(\.y).min()!, y1 = pts.map(\.y).max()!
        let r = CGRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
        return FloatingItem(.polygon(pts.map { CGPoint(x: ($0.x - r.minX) / r.width, y: ($0.y - r.minY) / r.height) }), frame: r, look: cornerLook)
    }

    private func closePolygon() {
        let shape = polygon(corners)
        corners = []; takenBack = []; pointer = nil
        if let shape { show(shape, name: L("edit.shape")) } else { view.stateChanged() }
    }

    override func addPending(to copy: Raster) {
        guard let shape = polygon(corners) else { return }
        shape.draw(in: copy.context)
        copy.makeSolid()
    }

    override var isUnfinished: Bool { super.isUnfinished || corners.count > 1 }

    override func finish() {
        if !corners.isEmpty { closePolygon() }
        start = nil
        super.finish()
    }

    override func cancel() -> Bool {
        let hadCorners = !corners.isEmpty
        if hadCorners { closePolygon() }
        start = nil
        return super.cancel() || hadCorners
    }

    override var isBusy: Bool { super.isBusy || !corners.isEmpty }
    override var canRedoInside: Bool { super.canRedoInside || !takenBack.isEmpty }

    override func undoInside() -> Bool {
        guard let c = corners.last else { return super.undoInside() }
        if corners.count == 1 {
            // With its first corner the whole polygon goes. The others return first, so Redo brings all of it back.
            corners += takenBack.reversed(); takenBack = []
            return false
        }
        corners.removeLast()
        takenBack.append(c)
        view.stateChanged(); view.workChanged()
        return true
    }

    override func redoInside() -> Bool {
        guard let c = takenBack.popLast() else { return super.redoInside() }
        corners.append(c)
        view.stateChanged(); view.workChanged()
        return true
    }

    override func hover(_ q: Pointer) {
        guard !corners.isEmpty else { return }
        pointer = q.shift ? q.p.snapped(around: corners.last!) : q.p
        view.overlay.needsDisplay = true
    }

    override func key(_ e: NSEvent) -> Bool {
        if !corners.isEmpty {
            if e.keyCode == 36 || e.keyCode == 76 { closePolygon(); return true }
            if e.keyCode == 53 { return cancel() }
            if e.keyCode == 51 {
                if corners.count > 1 { return undoInside() }
                corners = []; takenBack = []
                view.stateChanged(); view.workChanged()
                return true
            }
        }
        return super.key(e)
    }

    override func toolboxChanged(_ c: Toolbox.Change) {
        view.overlay.needsDisplay = true
        if c == .shape {
            // The next shape is an additional one: a roof must not turn the house into a triangle.
            if corners.isEmpty || box.shape != .polygon { finish() }
            return
        }
        if !corners.isEmpty {
            cornerLook.follow(box, c)
            view.workChanged()
        }
        change(.look) { $0.look.follow(box, c) }
    }

    override func drawOverlay(_ c: CGContext, phase: CGFloat) {
        super.drawOverlay(c, phase: phase)
        guard !corners.isEmpty else { return }
        let p = CGMutablePath()
        p.addLines(between: (corners + (pointer.map { [$0] } ?? [])).map(view.toView))
        c.setStrokeColor(cornerLook.color1.cgColor); c.setLineWidth(max(1, cornerLook.width * view.zoom)); c.setLineJoin(.round); c.setLineCap(.round)
        c.addPath(p); c.strokePath()
        for (i, q) in corners.enumerated() { HandleArt.dot(view.toView(q), radius: i == 0 && corners.count > 2 ? 8 : 4.5) }
    }

    override var hint: String {
        if item != nil { return super.hint }
        return box.shape == .polygon ? L("hint.shapes.polygon") : box.shape.isOpen ? L("hint.shapes.line") : L("hint.shapes")
    }
}

// MARK: - Stickers

final class StickerTool: ItemTool {
    override var canvasEditName: String { L("edit.sticker") }
    override var hint: String { L(item == nil ? "hint.stickers" : "hint.stickers.placed") }

    /// True while the item sets the slider. That must not change the item in turn.
    private var isTelling = false

    /// Drawn for the size it is needed at, so a sticker stays crisp however far it is stretched.
    private func picture(_ id: String, _ frame: CGRect) -> FloatingItem.Body {
        .image(Sticker.named(id).image(size: Int(min(2048, max(256, max(frame.width, frame.height) * 1.5)))))
    }

    override func down(_ q: Pointer) {
        if takeHold(q) { return }
        finish()
        let s = box.size, f = CGRect(x: (q.p.x - s / 2).rounded(), y: (q.p.y - s / 2).rounded(), width: s, height: s)
        let n = FloatingItem(picture(box.sticker, f), frame: f, look: look)
        n.sticker = box.sticker
        show(n, name: L("edit.sticker"))
        _ = takeHold(q)
        countAsPlacing()
    }

    override func up(_ q: Pointer) {
        let was = item?.frame.size, side = max(was?.width ?? 0, was?.height ?? 0)
        super.up(q)
        if let i = item, let id = i.sticker, case .image(let shown) = i.body, side > CGFloat(shown.width), shown.width < 2048 {
            i.body = picture(id, i.frame)
            redraw()
        }
        tellToolbox()
    }

    /// Stretching a sticker sets the size of the next one too.
    private func tellToolbox() {
        guard let i = item else { return }
        isTelling = true
        box.size = max(i.frame.width, i.frame.height)
        isTelling = false
    }

    override func undoInside() -> Bool { let done = super.undoInside(); if done { tellToolbox() }; return done }
    override func redoInside() -> Bool { let done = super.redoInside(); if done { tellToolbox() }; return done }

    override func toolboxChanged(_ c: Toolbox.Change) {
        guard !isDragging, !isTelling else { return }
        if c == .sticker { return finish() }        // the next one is an additional one
        guard c == .size else { return }
        change(.look) { i in
            let k = box.size / max(i.frame.width, i.frame.height)
            guard abs(k - 1) > 0.004, let id = i.sticker else { return }
            let w = i.frame.width * k, h = i.frame.height * k
            i.frame = CGRect(x: i.center.x - w / 2, y: i.center.y - h / 2, width: w, height: h)
            i.body = picture(id, i.frame)
        }
    }
}

// MARK: - Selecting

final class SelectTool: ItemTool {
    /// Chosen but not picked up yet: the page is still unchanged.
    private var region: CGPath?
    private var isBox = true
    private var start: CGPoint?
    private var trail: [CGPoint] = []

    override var canvasEditName: String { L("edit.paste") }

    private var regionBounds: IRect {
        region.map { IRect(covering: $0.boundingBox).intersection(canvas.bounds) } ?? .empty
    }

    /// Stands in for the unlifted region so its handles look and work the same.
    private var ghost: FloatingItem? { region == nil ? nil : FloatingItem(.shape(.rectangle), frame: regionBounds.cgRect, look: look) }

    override var hasSelection: Bool { item != nil || region != nil }
    override var isOutlineOnly: Bool { item == nil && region != nil }
    override var selectionSize: CGSize? { item?.frame.size ?? (region == nil ? nil : regionBounds.cgRect.size) }

    override func handle(at p: CGPoint) -> FloatingItem.Handle? { super.handle(at: p) ?? ghost?.handle(at: p, zoom: view.zoom) }

    override func down(_ q: Pointer) {
        if takeHold(q) { return }
        if ghost?.handle(at: q.p, zoom: view.zoom) != nil {
            lift(leaveCopy: q.option)
            _ = takeHold(q)
            return
        }
        finish()
        region = nil
        start = q.p
        trail = [q.p]
        view.stateChanged()
    }

    private func clamp(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), CGFloat(canvas.width)), y: min(max(p.y, 0), CGFloat(canvas.height))) }

    override func drag(_ q: Pointer) {
        guard let s = start else { super.drag(q); return }
        if box.selectShape == .box {
            var e = clamp(q.p)
            let a = clamp(s)
            if q.shift { let d = min(abs(e.x - a.x), abs(e.y - a.y)); e = CGPoint(x: a.x + (e.x < a.x ? -d : d), y: a.y + (e.y < a.y ? -d : d)) }
            let r = CGRect(x: min(a.x, e.x).rounded(), y: min(a.y, e.y).rounded(), width: 0, height: 0)
                .union(CGRect(x: max(a.x, e.x).rounded(), y: max(a.y, e.y).rounded(), width: 0, height: 0))
            region = r.width >= 1 && r.height >= 1 ? CGPath(rect: r, transform: nil) : nil
            isBox = true
        } else {
            let p = clamp(q.p)
            if let l = trail.last, l.distance(to: p) * view.zoom >= 1.5 { trail.append(p) }
        }
        view.overlay.needsDisplay = true
    }

    override func up(_ q: Pointer) {
        guard start != nil else { super.up(q); return }
        start = nil
        if box.selectShape == .lasso {
            let p = CGMutablePath()
            p.addLines(between: trail); p.closeSubpath()
            let b = p.boundingBox
            region = trail.count > 2 && b.width >= 2 && b.height >= 2 ? p : nil
            isBox = false
        }
        trail = []
        view.stateChanged()
    }

    /// The selected pixels, with everything outside a freehand outline left clear.
    private func regionImage() -> CGImage? {
        let b = regionBounds
        guard let region, !b.isEmpty else { return nil }
        let i = canvas.raster.makeImage(b)
        if isBox { return i }
        let r = Raster(width: b.width, height: b.height, fill: nil), c = r.context
        c.translateBy(x: -CGFloat(b.x0), y: -CGFloat(b.y0))
        c.setShouldAntialias(false)
        c.addPath(region); c.clip()
        c.interpolationQuality = .none
        c.drawUpright(i, in: b.cgRect)
        return r.makeImage()
    }

    /// What taking out these pixels leaves behind.
    private func hole(of piece: CGImage) -> FloatingItem.Hole {
        if isBox { return .init(area: regionBounds, paper: nil) }
        let r = Raster(image: piece), paper = canvas.paper.bgra
        for y in 0..<r.height { let row = r.row(y); for x in 0..<r.width where row[x] >> 24 != 0 { row[x] = paper } }
        return .init(area: regionBounds, paper: r.makeImage())
    }

    private func lift(leaveCopy: Bool) {
        guard let i = regionImage() else { return }
        let n = FloatingItem(.image(i), frame: regionBounds.cgRect, look: look)
        n.source = i
        n.hole = leaveCopy ? nil : hole(of: i)
        n.applySeeThrough(box.seeThrough)
        isSeeThrough = box.seeThrough
        region = nil
        show(n, name: L("edit.move"))
    }

    func place(_ i: CGImage, name: String, at p: CGPoint?) {
        region = nil
        let page = canvas.bounds.cgRect, seen = view.visiblePage.intersection(page)
        // Big pictures shrink to fit the page; the full detail is kept until the picture is set down.
        let s = min(1, page.width / CGFloat(i.width), page.height / CGFloat(i.height))
        let w = max(1, (CGFloat(i.width) * s).rounded()), h = max(1, (CGFloat(i.height) * s).rounded())
        // Dropped next to the page, it still lands on it.
        let c = p.map { CGPoint(x: min(max($0.x, 0), page.width), y: min(max($0.y, 0), page.height)) } ?? CGPoint(x: seen.midX, y: seen.midY)
        let n = FloatingItem(.image(i), frame: CGRect(x: (c.x - w / 2).rounded(), y: (c.y - h / 2).rounded(), width: w, height: h), look: look)
        n.source = i
        n.applySeeThrough(box.seeThrough)
        isSeeThrough = box.seeThrough
        show(n, name: name)
    }

    func selectAll() {
        finish()
        region = CGPath(rect: canvas.bounds.cgRect, transform: nil); isBox = true
        view.stateChanged()
    }

    override func finish() { region = nil; start = nil; trail = []; super.finish(); view.overlay.needsDisplay = true }

    override func cancel() -> Bool {
        if super.cancel() { return true }
        guard region != nil else { return false }
        region = nil
        view.stateChanged()
        return true
    }

    override func copyImage() -> CGImage? { super.copyImage() ?? regionImage() }

    override func deleteSelection() {
        if let i = item {
            // The piece goes, the gap it came from stays.
            let paper = canvas.paper
            remove(L("edit.delete")) { i.hole?.fill($0.context, paper) }
        } else if let i = regionImage() {
            let gap = hole(of: i), paper = canvas.paper
            canvas.edit(L("edit.delete"), in: gap.area) { gap.fill($0.context, paper) }
            region = nil
            view.stateChanged()
        }
    }

    override func duplicate() {
        if item == nil { lift(leaveCopy: true); change(.nudge) { $0.move(by: CGPoint(x: 24, y: 24)) } } else { super.duplicate() }
    }

    override func turn(_ t: PageMaker.Turn) -> Bool {
        if item == nil && region != nil { lift(leaveCopy: false) }
        return super.turn(t)
    }

    func crop() -> Bool {
        let area: IRect
        if let i = item { area = i.paintedBounds.insetBy(i.isImage && i.angle == 0 ? 2 : 0).intersection(canvas.bounds); finish() }
        else { area = regionBounds; region = nil }
        guard !area.isEmpty else { return false }
        canvas.replace(with: PageMaker.crop(canvas.raster, to: area), name: L("edit.crop"))
        view.fit()
        view.stateChanged()
        return true
    }

    override func key(_ e: NSEvent) -> Bool {
        if item == nil && region != nil {
            switch e.keyCode {
            case 123, 124, 125, 126: lift(leaveCopy: false)
            case 51, 117: deleteSelection(); return true
            case 53: return cancel()
            default: break
            }
        }
        return super.key(e)
    }

    override func toolboxChanged(_ c: Toolbox.Change) {
        guard c == .seeThrough, box.seeThrough != isSeeThrough else { return }
        isSeeThrough = box.seeThrough
        change(.look) { $0.applySeeThrough(box.seeThrough) }
    }

    override func undoInside() -> Bool { let done = super.undoInside(); noteSeeThrough(); return done }
    override func redoInside() -> Bool { let done = super.redoInside(); noteSeeThrough(); return done }

    /// Whether white areas of the current piece are clear right now.
    private var isSeeThrough = false
    private func noteSeeThrough() {
        guard let i = item, let s = i.source, case .image(let shown) = i.body else { return }
        isSeeThrough = shown !== s
        if box.seeThrough != isSeeThrough { box.seeThrough = isSeeThrough }
    }

    override func cursor(at p: CGPoint) -> NSCursor {
        if item == nil, let h = ghost?.handle(at: p, zoom: view.zoom) {
            if case .resize(let x, let y) = h { return Cursors.resize(atan2(CGFloat(y), CGFloat(x))) }
            return h == .rotate ? .pointingHand : Cursors.move
        }
        return super.cursor(at: p)
    }

    private func onScreen(_ p: CGPath) -> CGPath {
        var t = CGAffineTransform(a: view.zoom, b: 0, c: 0, d: view.zoom, tx: view.origin.x, ty: view.origin.y)
        return p.copy(using: &t) ?? p
    }

    override func drawOverlay(_ c: CGContext, phase: CGFloat) {
        super.drawOverlay(c, phase: phase)
        if start != nil, box.selectShape == .lasso, trail.count > 1 {
            let p = CGMutablePath(); p.addLines(between: trail.map(view.toView)); Ants.draw(p, phase: phase)
        }
        guard item == nil, let r = region else { return }
        if start != nil {
            Ants.draw(onScreen(r), phase: phase)
            let b = r.boundingBox
            Badge.draw("\(Int(b.width)) × \(Int(b.height))", at: view.toView(CGPoint(x: b.maxX, y: b.maxY)))
        } else if let g = ghost {
            if isBox { drawHandles(of: g, phase: phase) } else { Ants.draw(onScreen(r), phase: phase); for h in g.handles(zoom: view.zoom) where h != .rotate { HandleArt.dot(view.toView(g.position(of: h, reach: 0))) } }
        }
    }

    override var hasMovingOutline: Bool { super.hasMovingOutline || region != nil }
    override var outlineArea: CGRect { item != nil ? super.outlineArea : region.map { onScreen($0).boundingBox } ?? .zero }
    override var hint: String { hasSelection ? L("hint.floating") : kind.hint }
}
