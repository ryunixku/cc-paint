import AppKit

/// Colours on the right: the two in use, the palette, and recent ones.
final class ColorPanel: Panel, NSPopoverDelegate {
    static let width: CGFloat = 138
    private let toolbox: Toolbox
    private let wells: (first: Tile, second: Tile), swap: Tile, more: Tile
    private var swatches: [Tile] = []
    private var recents: [Tile] = []
    private var popover: NSPopover?
    private var closedBy: TimeInterval = -1

    init(toolbox: Toolbox) {
        self.toolbox = toolbox
        func well(_ id: String, _ key: String, _ get: @escaping () -> PixelColor, _ active: @escaping () -> Bool) -> Tile {
            let t = Tile(id: id, title: L(key), role: .radioButton)
            t.showsBackground = false
            t.content = { r, t in
                let k = min(r.width, r.height - 15), c = CGRect(x: r.midX - k / 2, y: r.minY, width: k, height: k)
                if active() { Theme.chosenEdge.setStroke(); let ring = NSBezierPath(ovalIn: c.insetBy(dx: 1.5, dy: 1.5)); ring.lineWidth = 3; ring.stroke() }
                let dot = NSBezierPath(ovalIn: c.insetBy(dx: 5, dy: 5))
                get().nsColor.setFill(); dot.fill(); Theme.line.setStroke(); dot.lineWidth = 1; dot.stroke()
                Theme.draw(t.title, font: Theme.font(10.5, active() ? .bold : .medium), color: active() ? Theme.ink : Theme.softInk, in: CGRect(x: r.minX, y: r.maxY - 14, width: r.width, height: 14))
            }
            return t
        }
        wells = (well("color.first", "color.first", { toolbox.color1 }, { !toolbox.editsSecond }),
                 well("color.second", "color.second", { toolbox.color2 }, { toolbox.editsSecond }))
        swap = .symbol(id: "color.swap", symbol: "arrow.left.arrow.right", title: L("color.swap"), size: 11, help: L("color.swap") + "  (X)")
        more = Tile(id: "color.more", title: L("color.more"))
        super.init(frame: .zero)
        wells.first.onPress = { toolbox.editsSecond = false }
        wells.second.onPress = { toolbox.editsSecond = true }
        swap.onPress = { toolbox.swapColors() }
        [wells.first, wells.second, swap, more].forEach(addSubview)

        for (name, colors) in Palette.rows {
            for (i, c) in colors.enumerated() {
                let shade = i == 0 ? L("color.light") : i == 2 ? L("color.dark") : ""
                let label = c == .white ? L("color.white.name") : c == .black ? L("color.black.name") : [L("color.\(name)"), shade].filter { !$0.isEmpty }.joined(separator: " ")
                swatches.append(swatch(c, id: "color.\(c.hexString)", title: label))
            }
        }
        swatches.forEach(addSubview)

        more.content = { r, t in
            let b = NSBezierPath.rounded(r.insetBy(dx: 1, dy: 1), 9)
            Theme.panelRaised.setFill(); b.fill(); Theme.line.setStroke(); b.stroke()
            // A small colour ring says "all colours" without words.
            guard let c = NSGraphicsContext.current?.cgContext else { return }
            let o = CGPoint(x: r.minX + 16, y: r.midY)
            for i in 0..<12 {
                c.setFillColor(PixelColor(hue: CGFloat(i) / 12, saturation: 0.8, brightness: 1).cgColor)
                c.move(to: o); c.addArc(center: o, radius: 7.5, startAngle: CGFloat(i) * .pi / 6, endAngle: CGFloat(i + 1) * .pi / 6 + 0.05, clockwise: false); c.fillPath()
            }
            Theme.draw(t.title, font: Theme.font(11), color: Theme.ink, in: CGRect(x: r.minX + 27, y: r.minY, width: r.width - 31, height: r.height), align: .left)
        }
        more.onPress = { [weak self] in self?.openMixer() }
        toolbox.observe(self) { [weak self] c in if c.isColor { self?.refresh() } }
        refresh()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func swatch(_ c: PixelColor, id: String, title: String) -> Tile {
        let t = Tile(id: id, title: title, role: .radioButton)
        t.showsBackground = false
        let box = toolbox
        t.content = { r, t in
            let chosen = box.activeColor == c
            let p = NSBezierPath.rounded(r.insetBy(dx: chosen ? 4 : t.isHovered ? 0.5 : 1.5, dy: chosen ? 4 : t.isHovered ? 0.5 : 1.5), 6)
            c.nsColor.setFill(); p.fill()
            Theme.line.setStroke(); p.lineWidth = 1; p.stroke()
            if chosen { let ring = NSBezierPath.rounded(r.insetBy(dx: 1.25, dy: 1.25), 8); Theme.chosenEdge.setStroke(); ring.lineWidth = 2.5; ring.stroke() }
        }
        t.onPress = { box.pick(c) }
        t.onSecondaryPress = { box.pick(c, second: true) }
        return t
    }

    private func refresh() {
        for t in swatches + [wells.first, wells.second] { t.needsDisplay = true }
        wells.first.isOn = !toolbox.editsSecond; wells.second.isOn = toolbox.editsSecond
        recents.forEach { $0.removeFromSuperview() }
        recents = toolbox.recent.map { swatch($0, id: "recent.\($0.hexString)", title: $0.hexString) }
        recents.forEach(addSubview)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let side: CGFloat = 12, gap: CGFloat = 4
        wells.first.frame = CGRect(x: side - 4, y: 8, width: 56, height: 62)
        wells.second.frame = CGRect(x: bounds.width - side - 52, y: 8, width: 56, height: 62)
        swap.frame = CGRect(x: bounds.midX - 11, y: 22, width: 22, height: 22)

        let rows = CGFloat(Palette.rows.count), w = (bounds.width - 2 * side - 2 * gap) / 3
        let top: CGFloat = 80, bottom: CGFloat = 34 + 8 + 2 * 26 + 24
        let h = min(max((bounds.height - top - bottom - gap * (rows - 1)) / rows, 15), 32)
        for (i, t) in swatches.enumerated() { t.frame = CGRect(x: side + CGFloat(i % 3) * (w + gap), y: top + CGFloat(i / 3) * (h + gap), width: w, height: h) }
        var y = top + rows * (h + gap) + 4
        more.frame = CGRect(x: side - 2, y: y, width: bounds.width - 2 * side + 4, height: 32)
        y += 32 + 20
        recentTitleY = y - 16
        for (i, t) in recents.enumerated() { t.frame = CGRect(x: side + CGFloat(i % 3) * (w + gap), y: y + CGFloat(i / 3) * 26, width: w, height: 22) }
    }
    private var recentTitleY: CGFloat = 0

    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        Theme.line.setFill(); CGRect(x: 0, y: 0, width: 1, height: bounds.height).fill()
        if !recents.isEmpty {
            Theme.draw(L("color.recent"), font: Theme.font(10.5, .medium), color: Theme.softInk, in: CGRect(x: 12, y: recentTitleY, width: 100, height: 14), align: .left)
        }
    }

    private func openMixer() {
        if let p = popover { p.close(); return }
        if more.pressedAt == closedBy { return }          // this very click closed it, so leave it closed
        let p = NSPopover(), c = NSViewController()
        c.view = ColorMixer(toolbox: toolbox) { [weak p] in p?.close() }
        p.contentViewController = c
        p.behavior = .transient
        p.delegate = self
        p.show(relativeTo: more.bounds, of: more, preferredEdge: .minX)
        popover = p
    }

    func popoverWillClose(_ n: Notification) {
        popover = nil
        closedBy = NSApp.currentEvent.map { $0.type == .leftMouseDown ? $0.timestamp : -1 } ?? -1
    }
}

/// Any colour at all: a big field, a rainbow bar and the colour's code.
final class ColorMixer: NSView, NSTextFieldDelegate {
    private let toolbox: Toolbox
    private let close: () -> Void
    private var h: CGFloat, s: CGFloat, b: CGFloat
    private let code = NSTextField()
    private var part = 0
    private let field = CGRect(x: 14, y: 14, width: 232, height: 160), bar = CGRect(x: 14, y: 186, width: 232, height: 20)

    init(toolbox: Toolbox, close: @escaping () -> Void) {
        self.toolbox = toolbox
        self.close = close
        (h, s, b) = toolbox.activeColor.hsb
        super.init(frame: CGRect(x: 0, y: 0, width: 260, height: 256))
        identifier = NSUserInterfaceItemIdentifier("mixer")
        code.frame = CGRect(x: 58, y: 218, width: 78, height: 24)
        code.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        code.delegate = self
        code.target = self; code.action = #selector(typed)
        code.stringValue = toolbox.activeColor.hexString
        code.setAccessibilityLabel(L("color.more"))
        addSubview(code)
        let pick = Tile.symbol(id: "mixer.screen", symbol: "eyedropper.halffull", title: L("color.screen"), size: 15)
        pick.frame = CGRect(x: 214, y: 214, width: 32, height: 32)
        pick.onPress = { close(); ScreenPicker.start(toolbox) }
        addSubview(pick)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Whoever goes on typing is done with the colours, and the letters belong on the page.
    override func keyDown(with e: NSEvent) {
        guard let page = window?.parent, let c = e.characters?.unicodeScalars.first, !"\t\u{19}\u{1b}".unicodeScalars.contains(c), c.value < 0xF700 else { return super.keyDown(with: e) }
        close()
        if let r = page.firstResponder, r !== self { r.keyDown(with: e) }
    }

    private var color: PixelColor { PixelColor(hue: h, saturation: s, brightness: b) }

    /// Gives the little window around the mixer, arrow included, the colour of the other panels.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let frame = superview else { return }
        let back = Backdrop(frame: frame.bounds)
        back.autoresizingMask = [.width, .height]
        frame.addSubview(back, positioned: .below, relativeTo: self)
    }
    private final class Backdrop: NSView { override func draw(_ dirty: NSRect) { Theme.panel.setFill(); dirty.fill() } }

    private func follow(_ e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if part == 1 {
            s = min(max((p.x - field.minX) / field.width, 0), 1); b = 1 - min(max((p.y - field.minY) / field.height, 0), 1)
        } else if part == 2 { h = min(max((p.x - bar.minX) / bar.width, 0), 0.9999) } else { return }
        code.stringValue = color.hexString
        toolbox.pick(color)
        needsDisplay = true
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        part = field.insetBy(dx: -6, dy: -6).contains(p) ? 1 : bar.insetBy(dx: -6, dy: -4).contains(p) ? 2 : 0
        follow(e)
    }
    override func mouseDragged(with e: NSEvent) { follow(e) }
    override func mouseUp(with e: NSEvent) { if part != 0 { toolbox.remember(color) }; part = 0 }

    @objc private func typed() {
        guard let c = PixelColor(hexString: code.stringValue) else { code.stringValue = color.hexString; return }
        (h, s, b) = c.hsb
        toolbox.pick(c); toolbox.remember(c)
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let round = NSBezierPath.rounded(field, 8)
        NSGraphicsContext.saveGraphicsState(); round.addClip()
        PixelColor(hue: h, saturation: 1, brightness: 1).nsColor.setFill(); field.fill()
        NSGradient(starting: .white, ending: .white.withAlphaComponent(0))?.draw(in: field, angle: 0)
        NSGradient(starting: .black.withAlphaComponent(0), ending: .black)?.draw(in: field, angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState(); NSBezierPath.rounded(bar, 10).addClip()
        for i in 0..<Int(bar.width) { c.setFillColor(PixelColor(hue: CGFloat(i) / bar.width, saturation: 1, brightness: 1).cgColor); c.fill(CGRect(x: bar.minX + CGFloat(i), y: bar.minY, width: 1.5, height: bar.height)) }
        NSGraphicsContext.restoreGraphicsState()
        func knob(_ p: CGPoint, _ k: PixelColor) {
            let o = NSBezierPath(ovalIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
            k.nsColor.setFill(); o.fill()
            NSColor.white.setStroke(); o.lineWidth = 3; o.stroke()
            NSColor.black.withAlphaComponent(0.35).setStroke(); let r = NSBezierPath(ovalIn: CGRect(x: p.x - 10.5, y: p.y - 10.5, width: 21, height: 21)); r.lineWidth = 1; r.stroke()
        }
        knob(CGPoint(x: field.minX + s * field.width, y: field.minY + (1 - b) * field.height), color)
        knob(CGPoint(x: bar.minX + h * bar.width, y: bar.midY), PixelColor(hue: h, saturation: 1, brightness: 1))
        let chip = NSBezierPath.rounded(CGRect(x: 14, y: 215, width: 34, height: 30), 7)
        color.nsColor.setFill(); chip.fill(); Theme.line.setStroke(); chip.stroke()
    }
}

/// Picks a colour from anywhere on the screen, with the system's own magnifier.
enum ScreenPicker {
    private static var sampler: NSColorSampler?
    static func start(_ box: Toolbox) {
        let s = NSColorSampler()
        sampler = s
        s.show { c in
            sampler = nil
            guard let c else { return }
            let p = PixelColor(c)
            box.pick(p); box.remember(p)
        }
    }
}
