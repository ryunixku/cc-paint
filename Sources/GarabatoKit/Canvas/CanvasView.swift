import AppKit

/// What the pointer did, in page coordinates.
struct Pointer {
    var p: CGPoint
    var shift = false, option = false
    var secondary = false
    var pressure: CGFloat = 1
    var clicks = 1
}

protocol CanvasViewDelegate: AnyObject {
    func canvasView(_ v: CanvasView, pointerAt p: CGPoint?)
    func canvasViewChangedLayout(_ v: CanvasView)
    func canvasViewChangedState(_ v: CanvasView)
    /// Something that is still being typed or placed has changed.
    func canvasViewChangedWork(_ v: CanvasView)
    func canvasView(_ v: CanvasView, dropped pictures: [URL], at p: CGPoint?)
}

/// The page on its desk. Handles zooming and moving around, and passes everything else to the current tool.
final class CanvasView: NSView {
    let canvas: PaintCanvas
    let toolbox: Toolbox
    let surface: CanvasSurface
    let overlay = OverlayView()
    weak var delegate: CanvasViewDelegate?

    private(set) var zoom: CGFloat = 1
    private(set) var origin = CGPoint.zero
    /// Keeps the whole page in view when the window changes size, until the user zooms.
    private(set) var isFitted = true
    static let margin: CGFloat = 26
    static let minZoom: CGFloat = 0.05, maxZoom: CGFloat = 40

    private(set) var tool: CanvasTool!
    private(set) var strokeBuffer: StrokeBuffer
    /// The drawing being worked on. Colours and sizes chosen in the toolbox only reach unfinished items there.
    static weak var current: CanvasView?
    private var isPressed = false
    /// The mouse button that started what is going on. The others are ignored until it is released.
    private var button: Int?
    private var isSecondary = false
    private var panStart: (mouse: CGPoint, origin: CGPoint)?
    private var spaceDown = false
    /// The click that brought the window to the front. It only draws once it turns into a stroke,
    /// so no stroke is ever lost and no stray dot is left behind.
    private var waking: (number: Int, event: NSEvent?)?
    private var pageGrab: PageGrab?
    private var ticker: Timer?
    private let scrollers = (h: PageScroller(vertical: false), v: PageScroller(vertical: true))
    var showsGrid = false { didSet { updateGrid() } }

    private struct PageGrab { let x: Bool, y: Bool; let start: CGPoint; var size: CGSize }

    init(canvas: PaintCanvas, toolbox: Toolbox) {
        self.canvas = canvas
        self.toolbox = toolbox
        surface = CanvasSurfaces.make()
        strokeBuffer = StrokeBuffer(width: canvas.width, height: canvas.height)
        super.init(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        wantsLayer = true
        layer?.masksToBounds = true
        overlay.owner = self
        for v in [surface, overlay, scrollers.h, scrollers.v] as [NSView] { addSubview(v) }
        for s in [scrollers.h, scrollers.v] {
            s.onScroll = { [weak self, weak s] t in
                guard let self, let s else { return }
                let span = self.scrollSpan
                if s.isVertical { self.move(to: CGPoint(x: self.origin.x, y: span.y.upperBound - t * (span.y.upperBound - span.y.lowerBound))) }
                else { self.move(to: CGPoint(x: span.x.upperBound - t * (span.x.upperBound - span.x.lowerBound), y: self.origin.y)) }
            }
        }
        surface.show(canvas.raster)
        canvas.onPixels = { [weak self] r in self?.surface.changed(r) }
        canvas.onResize = { [weak self] in self?.pageChangedSize() }
        tool = makeTool(toolbox.tool)
        toolbox.observe(self) { [weak self] c in self?.toolboxChanged(c) }
        registerForDraggedTypes([.fileURL] + PictureFile.pasteboardTypes)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("doc.untitled"))
        setAccessibilityIdentifier("canvas")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { ticker?.invalidate() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { waking = e.map { ($0.eventNumber, nil) }; return true }

    // MARK: Geometry

    func toPage(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - origin.x) / zoom, y: (p.y - origin.y) / zoom) }
    func toView(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * zoom, y: origin.y + p.y * zoom) }
    var pageRect: CGRect { CGRect(x: origin.x, y: origin.y, width: CGFloat(canvas.width) * zoom, height: CGFloat(canvas.height) * zoom) }
    /// The part of the page that can be seen, in page coordinates.
    var visiblePage: CGRect {
        let r = pageRect.intersection(bounds)
        guard !r.isNull, r.width > 0, r.height > 0 else { return canvas.bounds.cgRect }
        return CGRect(x: (r.minX - origin.x) / zoom, y: (r.minY - origin.y) / zoom, width: r.width / zoom, height: r.height / zoom)
    }

    private var scrollSpan: (x: ClosedRange<CGFloat>, y: ClosedRange<CGFloat>) {
        func span(_ view: CGFloat, _ page: CGFloat) -> ClosedRange<CGFloat> {
            let room = view - 2 * Self.margin
            if page <= room { let c = (view - page) / 2; return c...c }
            return (view - Self.margin - page)...Self.margin
        }
        return (span(bounds.width, CGFloat(canvas.width) * zoom), span(bounds.height, CGFloat(canvas.height) * zoom))
    }

    private func move(to o: CGPoint) {
        let s = scrollSpan
        origin = CGPoint(x: min(max(o.x, s.x.lowerBound), s.x.upperBound), y: min(max(o.y, s.y.lowerBound), s.y.upperBound))
        placed()
    }

    private func placed() {
        surface.place(origin: origin, zoom: zoom)
        let s = scrollSpan
        func share(_ v: CGFloat, _ r: ClosedRange<CGFloat>) -> CGFloat { r.upperBound > r.lowerBound ? (r.upperBound - v) / (r.upperBound - r.lowerBound) : 0 }
        scrollers.h.update(position: share(origin.x, s.x), size: min(1, bounds.width / (pageRect.width + 2 * Self.margin)))
        scrollers.v.update(position: share(origin.y, s.y), size: min(1, bounds.height / (pageRect.height + 2 * Self.margin)))
        updateGrid()
        overlay.needsDisplay = true
        tool?.viewMoved()
        delegate?.canvasViewChangedLayout(self)
        refreshCursor()
    }

    private func updateGrid() {
        // Single pixels become visible when zoomed in far enough; otherwise the grid is every 50 pixels.
        surface.grid = zoom >= 10 && (showsGrid || toolbox.strokeBrush == .pixel) ? 1 : showsGrid ? (zoom * 50 >= 12 ? 50 : 200) : 0
    }

    func fit() {
        isFitted = true
        let w = max(40, bounds.width - 2 * Self.margin), h = max(40, bounds.height - 2 * Self.margin)
        zoom = min(max(min(w / CGFloat(canvas.width), h / CGFloat(canvas.height)), Self.minZoom), Self.maxZoom)
        move(to: .zero)
    }

    /// Zooms while keeping the point under the pointer still.
    func setZoom(_ z: CGFloat, around v: CGPoint? = nil) {
        guard z.isFinite else { return }
        let at = v ?? CGPoint(x: bounds.midX, y: bounds.midY), page = toPage(at)
        isFitted = false
        zoom = min(max(z, Self.minZoom), Self.maxZoom)
        move(to: CGPoint(x: at.x - page.x * zoom, y: at.y - page.y * zoom))
    }

    func zoomStep(_ direction: Int, around v: CGPoint? = nil) {
        // Round numbers, but every step must make a clearly visible difference.
        let stops: [CGFloat] = [0.05, 0.1, 0.25, 0.33, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8, 12, 16, 24, 32, 40]
        if direction > 0 { setZoom(stops.first { $0 > zoom * 1.24 } ?? Self.maxZoom, around: v) }
        else { setZoom(stops.last { $0 < zoom * 0.81 } ?? Self.minZoom, around: v) }
    }

    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        surface.frame = bounds
        overlay.frame = bounds
        scrollers.h.frame = CGRect(x: 4, y: bounds.height - 13, width: max(0, bounds.width - 20), height: 11)
        scrollers.v.frame = CGRect(x: bounds.width - 13, y: 4, width: 11, height: max(0, bounds.height - 20))
        if isFitted { fit() } else { move(to: origin) }
    }

    private func pageChangedSize() {
        if strokeBuffer.width != canvas.width || strokeBuffer.height != canvas.height {
            strokeBuffer = StrokeBuffer(width: canvas.width, height: canvas.height)
        }
        surface.show(canvas.raster)
        if isFitted { fit() } else { move(to: origin) }
        delegate?.canvasViewChangedState(self)
    }

    // MARK: Tools

    private func makeTool(_ k: ToolKind) -> CanvasTool {
        switch k {
        case .brush, .pencil, .eraser: return StrokeTool(self)
        case .fill: return FillTool(self)
        case .shapes: return ShapeTool(self)
        case .stickers: return StickerTool(self)
        case .select: return SelectTool(self)
        case .text: return TextTool(self)
        case .picker: return PickerTool(self)
        case .zoom: return ZoomTool(self)
        }
    }

    private func toolboxChanged(_ c: Toolbox.Change) {
        if c == .tool {
            if tool.kind != toolbox.tool {
                tool.finish()
                tool = makeTool(toolbox.tool)
                overlay.needsDisplay = true
            }
            updateGrid()
            delegate?.canvasViewChangedState(self)
        } else {
            if Self.current == nil || Self.current === self { tool.toolboxChanged(c) }
            if c.isOption { updateGrid(); delegate?.canvasViewChangedState(self) }
        }
        refreshCursor()
    }

    /// Turns whatever is still movable into paint. Called before saving, printing and similar.
    func settle() { tool.finish() }

    /// Hands a picture to the select tool so it can be moved into place.
    func place(_ image: CGImage, name: String, at p: CGPoint? = nil) {
        tool.finish()
        toolbox.select(.select)
        (tool as? SelectTool)?.place(image, name: name, at: p)
        window?.makeFirstResponder(self)
    }

    func workChanged() { delegate?.canvasViewChangedWork(self) }

    /// The picture as it would be if everything unfinished were set down right now.
    func pictureWithPendingWork() -> Raster {
        let copy = canvas.raster.copy()
        tool.addPending(to: copy)
        return copy
    }

    /// True between press and release, when even a short pause would be felt.
    var isBeingDrawnOn: Bool { isPressed }

    func stateChanged() {
        overlay.needsDisplay = true
        delegate?.canvasViewChangedState(self)
        refreshCursor()
    }

    // MARK: Pointer

    private func pointer(_ e: NSEvent) -> Pointer {
        let v = convert(e.locationInWindow, from: nil)
        let f = e.modifierFlags
        var q = Pointer(p: toPage(v), shift: f.contains(.shift), option: f.contains(.option))
        q.secondary = isSecondary
        // Only drawing tablets report real pen pressure. A mouse or trackpad always draws at full width.
        if e.subtype == .tabletPoint { q.pressure = CGFloat(min(max(e.pressure, 0.02), 0.999)) }
        if e.type == .leftMouseDown || e.type == .leftMouseUp || e.type == .rightMouseDown { q.clicks = e.clickCount }
        return q
    }

    private static func button(of e: NSEvent) -> Int {
        switch e.type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: return 0
        case .rightMouseDown, .rightMouseDragged, .rightMouseUp: return 1
        default: return max(2, e.buttonNumber)
        }
    }

    private func begin(_ e: NSEvent) {
        let new = Self.button(of: e)
        if let old = button {
            // A second button while drawing changes nothing, unless the release of the first one got lost.
            let down = NSEvent.pressedMouseButtons
            guard old == new || (down != 0 && down & (1 << old) == 0) else { return }
            release(e)
        }
        window?.makeFirstResponder(self)
        button = new
        // Control and a click is the Mac's other way to say "right click".
        isSecondary = new == 1 || (new == 0 && e.modifierFlags.contains(.control))
        let v = convert(e.locationInWindow, from: nil)
        if spaceDown || new >= 2 { panStart = (v, origin); refreshCursor(); return }
        if new == 0, tool.handle(at: toPage(v)) == nil, let g = pageHandle(at: v) {
            tool.finish()
            pageGrab = PageGrab(x: g.x, y: g.y, start: v, size: CGSize(width: canvas.width, height: canvas.height))
            return
        }
        isPressed = true
        // Every position counts for a brush. Anything else only needs to know where the pointer is now.
        NSEvent.isMouseCoalescingEnabled = !(tool is StrokeTool)
        tool.down(pointer(e))
        ticker?.invalidate()
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            guard let self, self.isPressed else { return }
            self.tool.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func drag(_ e: NSEvent) {
        let v = convert(e.locationInWindow, from: nil)
        if let first = waking?.event, Self.button(of: e) == 0 {
            guard first.locationInWindow.distance(to: e.locationInWindow) >= 3 else { return }
            waking = nil
            begin(first)
        }
        guard button == Self.button(of: e) else { return }
        if let s = panStart { isFitted = false; move(to: CGPoint(x: s.origin.x + v.x - s.mouse.x, y: s.origin.y + v.y - s.mouse.y)); return }
        if var g = pageGrab {
            if g.x { g.size.width = min(max(CGFloat(canvas.width) + ((v.x - g.start.x) / zoom).rounded(), 1), CGFloat(Raster.maxSide)) }
            if g.y { g.size.height = min(max(CGFloat(canvas.height) + ((v.y - g.start.y) / zoom).rounded(), 1), CGFloat(Raster.maxSide)) }
            pageGrab = g
            overlay.needsDisplay = true
            return
        }
        guard isPressed else { return }
        tool.drag(pointer(e))
        delegate?.canvasView(self, pointerAt: toPage(v))
    }

    private func end(_ e: NSEvent) {
        if waking?.event != nil, Self.button(of: e) == 0 { waking = nil; returnKeyboard(); return }
        if button == Self.button(of: e) { release(e) }
    }

    /// A click always gives the keyboard to the page. If a text box is still open afterwards, it goes on typing there.
    private func returnKeyboard() { window?.makeFirstResponder(tool.writing ?? self) }

    /// Ends whatever the last press started.
    private func release(_ e: NSEvent) {
        button = nil
        NSEvent.isMouseCoalescingEnabled = true
        defer { isSecondary = false; returnKeyboard() }
        if panStart != nil { panStart = nil; refreshCursor(); return }
        if let g = pageGrab {
            pageGrab = nil
            overlay.needsDisplay = true
            let w = Int(g.size.width), h = Int(g.size.height)
            if (w != canvas.width || h != canvas.height) && w * h <= Raster.maxPixels {
                tool.finish()           // something may have been pasted meanwhile
                canvas.replace(with: PageMaker.repaper(canvas.raster, width: w, height: h), name: L("edit.resize"))
            }
            return
        }
        guard isPressed else { return }
        ticker?.invalidate(); ticker = nil
        isPressed = false
        tool.up(pointer(e))
    }

    override func mouseDown(with e: NSEvent) {
        if waking?.number == e.eventNumber { waking = (e.eventNumber, e) } else { waking = nil; begin(e) }
    }
    override func mouseDragged(with e: NSEvent) { drag(e) }
    override func mouseUp(with e: NSEvent) { end(e) }
    override func rightMouseDown(with e: NSEvent) { begin(e) }
    override func rightMouseDragged(with e: NSEvent) { drag(e) }
    override func rightMouseUp(with e: NSEvent) { end(e) }
    override func otherMouseDown(with e: NSEvent) { begin(e) }
    override func otherMouseDragged(with e: NSEvent) { drag(e) }
    override func otherMouseUp(with e: NSEvent) { end(e) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with e: NSEvent) {
        let v = convert(e.locationInWindow, from: nil), p = toPage(v)
        delegate?.canvasView(self, pointerAt: canvas.bounds.cgRect.contains(p) ? p : nil)
        tool.hover(pointer(e))
        cursor(at: v).set()
    }

    override func mouseExited(with e: NSEvent) {
        delegate?.canvasView(self, pointerAt: nil)
        tool.left()
    }

    override func cursorUpdate(with e: NSEvent) { cursor(at: convert(e.locationInWindow, from: nil)).set() }

    func refreshCursor() {
        guard let w = window, w.isKeyWindow else { return }
        let v = convert(w.mouseLocationOutsideOfEventStream, from: nil)
        if bounds.contains(v), hitTest(convert(v, to: superview)) === self { cursor(at: v).set() }
    }

    private func cursor(at v: CGPoint) -> NSCursor {
        if panStart != nil { return .closedHand }
        if spaceDown { return .openHand }
        if tool.handle(at: toPage(v)) == nil, let g = pageHandle(at: v) {
            return g.x && g.y ? Cursors.diagonal(down: true) : g.x ? .resizeLeftRight : .resizeUpDown
        }
        return tool.cursor(at: toPage(v))
    }

    // MARK: Scrolling and zooming

    override func scrollWheel(with e: NSEvent) {
        let v = convert(e.locationInWindow, from: nil)
        if e.modifierFlags.contains(.command) {
            let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.01 : e.scrollingDeltaY * 0.12
            setZoom(zoom * exp(min(max(d, -0.6), 0.6)), around: v)
            return
        }
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
        var dx = e.scrollingDeltaX * k, dy = e.scrollingDeltaY * k
        if e.modifierFlags.contains(.shift) && dx == 0 { swap(&dx, &dy) }
        guard dx != 0 || dy != 0 else { return }
        let before = origin
        move(to: CGPoint(x: origin.x + dx, y: origin.y + dy))
        if origin != before { isFitted = false }
    }

    override func magnify(with e: NSEvent) { setZoom(zoom * (1 + e.magnification), around: convert(e.locationInWindow, from: nil)) }

    override func smartMagnify(with e: NSEvent) {
        if isFitted { setZoom(zoom * 2.5, around: convert(e.locationInWindow, from: nil)) } else { fit() }
    }

    // MARK: Page edges

    static let pageHandleSize: CGFloat = 9

    private var pageHandles: [(x: Bool, y: Bool, at: CGPoint)] {
        let r = pageRect, o: CGFloat = 8
        return [(true, false, CGPoint(x: r.maxX + o, y: r.midY)), (false, true, CGPoint(x: r.midX, y: r.maxY + o)), (true, true, CGPoint(x: r.maxX + o, y: r.maxY + o))]
    }

    private func pageHandle(at v: CGPoint) -> (x: Bool, y: Bool)? {
        pageHandles.first { $0.at.distance(to: v) <= 9 }.map { ($0.x, $0.y) }
    }

    /// Small tabs on the right and bottom edge make the paper bigger or smaller.
    func drawPageHandles() {
        for h in pageHandles {
            let r = CGRect(x: h.at.x - 4.5, y: h.at.y - 4.5, width: 9, height: 9)
            let p = NSBezierPath.rounded(r, 2.5)
            NSColor.white.setFill(); p.fill()
            Theme.softInk.setStroke(); p.lineWidth = 1.2; p.stroke()
        }
        if let g = pageGrab {
            let r = CGRect(origin: origin, size: CGSize(width: g.size.width * zoom, height: g.size.height * zoom))
            Ants.draw(CGPath(rect: r, transform: nil), phase: 0)
            Badge.draw("\(Int(g.size.width)) × \(Int(g.size.height))", at: CGPoint(x: min(r.maxX, bounds.maxX - 70), y: min(r.maxY, bounds.maxY - 24)))
        }
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        // Space repeats while it is held, even after Command has been pressed. From then on nobody reports its release.
        if e.keyCode == 49 { if !spaceDown, !e.modifierFlags.contains(.command) { spaceDown = true; refreshCursor() }; return }
        if tool.key(e) { return }
        let flags = e.modifierFlags.intersection([.command, .control, .option])
        if flags.isEmpty, let ch = e.charactersIgnoringModifiers?.lowercased() {
            if let t = ToolKind.allCases.first(where: { $0.key == ch }) { toolbox.select(t); return }
            switch ch {
            // The brackets are what other paint programs use, but a Spanish keyboard only has them behind Option.
            case "-", "[": toolbox.stepSize(-1); return
            case "+", "=", "]": toolbox.stepSize(1); return
            case "x": toolbox.swapColors(); return
            default: break
            }
        }
        super.keyDown(with: e)
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 { letGoOfSpace() } else { super.keyUp(with: e) }
    }

    override func flagsChanged(with e: NSEvent) {
        // The system never reports the release of a key while Command is down.
        if e.modifierFlags.contains(.command) { letGoOfSpace() }
        super.flagsChanged(with: e)
    }

    override func resignFirstResponder() -> Bool { letGoOfSpace(); return true }

    func letGoOfSpace() {
        guard spaceDown else { return }
        spaceDown = false
        refreshCursor()
    }

    // MARK: Dropping pictures in

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let pb = s.draggingPasteboard, at = toPage(convert(s.draggingLocation, from: nil))
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            delegate?.canvasView(self, dropped: urls, at: at)
            return true
        }
        guard let i = PictureFile.picture(on: pb) else { return false }
        place(i, name: L("edit.paste"), at: at)
        return true
    }
}

/// Changes to the whole page.
enum PageMaker {
    /// The same drawing on a bigger or smaller sheet, anchored at the top left.
    static func repaper(_ r: Raster, width: Int, height: Int) -> Raster {
        let n = Raster(width: width, height: height)
        for y in 0..<min(r.height, n.height) { memcpy(n.row(y), r.row(y), min(r.width, n.width) * 4) }
        return n
    }

    static func stretch(_ r: Raster, width: Int, height: Int) -> Raster {
        let n = Raster(width: width, height: height)
        n.context.drawUpright(r.makeImage(), in: CGRect(x: 0, y: 0, width: n.width, height: n.height))
        n.makeSolid()
        return n
    }

    static func crop(_ r: Raster, to a: IRect) -> Raster {
        let q = a.intersection(r.bounds)
        let n = Raster(width: q.width, height: q.height)
        for y in 0..<q.height { memcpy(n.row(y), r.row(Int(q.y0) + y) + Int(q.x0), q.width * 4) }
        return n
    }

    enum Turn { case left, right, half, flipX, flipY }

    /// Turns and flips move whole pixels, so they never soften the picture.
    static func turn(_ r: Raster, _ t: Turn) -> Raster {
        let w = r.width, h = r.height, swap = t == .left || t == .right
        let n = Raster(width: swap ? h : w, height: swap ? w : h, fill: nil)
        for y in 0..<n.height {
            let out = n.row(y)
            switch t {
            case .right: for x in 0..<n.width { out[x] = r.row(h - 1 - x)[y] }
            case .left: for x in 0..<n.width { out[x] = r.row(x)[w - 1 - y] }
            case .half: let s = r.row(h - 1 - y); for x in 0..<w { out[x] = s[w - 1 - x] }
            case .flipX: let s = r.row(y); for x in 0..<w { out[x] = s[w - 1 - x] }
            case .flipY: memcpy(out, r.row(h - 1 - y), w * 4)
            }
        }
        return n
    }
}
