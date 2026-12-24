import AppKit

/// Commands the panels can ask the window to carry out.
protocol WorkspaceActions: AnyObject {
    func newDrawing(); func openDrawing(); func saveDrawing()
    func undoDrawing(); func redoDrawing()
    func insertPicture(); func printDrawing(); func share(from v: NSView)
    func showPictureMenu(from v: NSView); func showLanguageMenu(from v: NSView)
    func clearPage()
    func copySelection(); func cutSelection(); func pasteClipboard(); func duplicateSelection(); func deleteSelection()
    func cropSelection(); func selectEverything()
    func resizePage(); func fitPage(); func zoom(_ direction: Int); func setZoom(_ z: CGFloat)
}

class Panel: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func draw(_ dirty: NSRect) { Theme.panel.setFill(); bounds.fill() }

    func separator(x: CGFloat, inset: CGFloat = 10) {
        Theme.line.setFill()
        CGRect(x: x, y: inset, width: 1, height: bounds.height - 2 * inset).fill()
    }
}

// MARK: - Top bar

final class ActionBar: Panel {
    static let height: CGFloat = 46
    private let undo: Tile, redo: Tile
    private var leading: [[Tile]] = []
    private var trailing: [Tile] = []
    private var lines: [CGFloat] = []

    init(actions: WorkspaceActions) {
        func b(_ id: String, _ symbol: String, _ key: String, _ shortcut: String, _ run: @escaping () -> Void) -> Tile {
            let t = Tile.bar(id: "action.\(id)", symbol: symbol, title: L(key), help: shortcut.isEmpty ? L(key) : "\(L(key))  \(shortcut)")
            t.onPress = run
            return t
        }
        undo = b("undo", "arrow.uturn.backward", "bar.undo", "⌘Z") { [weak actions] in actions?.undoDrawing() }
        redo = b("redo", "arrow.uturn.forward", "bar.redo", "⇧⌘Z") { [weak actions] in actions?.redoDrawing() }
        super.init(frame: .zero)
        leading = [
            [b("new", "plus.square", "bar.new", "⌘N") { [weak actions] in actions?.newDrawing() },
             b("open", "folder", "bar.open", "⌘O") { [weak actions] in actions?.openDrawing() },
             b("save", "square.and.arrow.down", "bar.save", "⌘S") { [weak actions] in actions?.saveDrawing() }],
            [undo, redo],
        ]
        let picture = b("picture", "slider.horizontal.3", "bar.picture", "") {}
        picture.onPress = { [weak actions, weak picture] in if let picture { actions?.showPictureMenu(from: picture) } }
        leading.append([b("insert", "photo.on.rectangle", "bar.insert", "") { [weak actions] in actions?.insertPicture() }, picture])
        let share = b("share", "square.and.arrow.up", "bar.share", "") {}
        share.onPress = { [weak actions, weak share] in if let share { actions?.share(from: share) } }
        let language = Tile.symbol(id: "action.language", symbol: "globe", title: L("menu.language"), size: 15)
        language.onPress = { [weak actions, weak language] in if let language { actions?.showLanguageMenu(from: language) } }
        trailing = [b("print", "printer", "bar.print", "⌘P") { [weak actions] in actions?.printDrawing() }, share, language]
        (leading.flatMap { $0 } + trailing).forEach(addSubview)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func update(canUndo: Bool, canRedo: Bool) { undo.isEnabled = canUndo; redo.isEnabled = canRedo }

    override func layout() {
        super.layout()
        // In a narrow window names give way one by one, the least needed first. Symbols and tooltips stay.
        let all = leading.flatMap { $0 } + trailing
        var short = Set(all.filter { $0.identifier?.rawValue == "action.language" }.map(ObjectIdentifier.init))
        var wanted = all.reduce(CGFloat(30 + leading.count * 17)) { $0 + (short.contains(ObjectIdentifier($1)) ? 40 : $1.barWidth) + 4 }
        for id in ["share", "print", "redo", "picture", "insert", "undo", "open", "new", "save"] where wanted > bounds.width {
            guard let t = all.first(where: { $0.identifier?.rawValue == "action.\(id)" }) else { continue }
            short.insert(ObjectIdentifier(t)); wanted -= t.barWidth - 40
        }
        func room(_ t: Tile) -> CGFloat { short.contains(ObjectIdentifier(t)) ? 40 : t.barWidth }
        var x: CGFloat = 10
        lines = []
        for (i, group) in leading.enumerated() {
            for t in group {
                let w = room(t)
                t.frame = CGRect(x: x, y: 5, width: w, height: bounds.height - 10); x += w + 4
            }
            if i < leading.count - 1 { lines.append(x + 4); x += 13 }
        }
        var r = bounds.width - 10
        for t in trailing.reversed() {
            let w = room(t)
            r -= w; t.frame = CGRect(x: r, y: 5, width: w, height: bounds.height - 10); r -= 4
        }
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) { super.draw(dirty); lines.forEach { separator(x: $0) } }
}

// MARK: - Tools

final class ToolRack: Panel {
    static let width: CGFloat = 152
    private let toolbox: Toolbox
    private var tiles: [(ToolKind, Tile)] = []

    init(toolbox: Toolbox) {
        self.toolbox = toolbox
        super.init(frame: .zero)
        for k in ToolKind.allCases {
            let t = Tile.stacked(id: "tool.\(k.rawValue)", title: k.title, help: "\(k.title)  (\(k.key.uppercased()))\n\(k.hint)", role: .radioButton) { r, t in
                guard let c = NSGraphicsContext.current?.cgContext else { return }
                ToolArt.draw(k, in: r.insetBy(dx: 0, dy: 1), tint: toolbox.color1, second: toolbox.color2, dark: t.isDark, context: c)
            }
            t.onPress = { toolbox.select(k) }
            tiles.append((k, t))
            addSubview(t)
        }
        setAccessibilityElement(true); setAccessibilityRole(.radioGroup); setAccessibilityLabel(L("menu.tools"))
        toolbox.observe(self) { [weak self] c in if c == .tool || c.isColor { self?.refresh() } }
        refresh()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func refresh() { for (k, t) in tiles { t.isOn = k == toolbox.tool; t.needsDisplay = true } }

    override func layout() {
        super.layout()
        let rows = CGFloat((tiles.count + 1) / 2), gap: CGFloat = 6
        let h = min(74, (bounds.height - 16 - gap * (rows - 1)) / rows), w = (bounds.width - 20 - gap) / 2
        for (i, (_, t)) in tiles.enumerated() {
            t.frame = CGRect(x: 10 + CGFloat(i % 2) * (w + gap), y: 8 + CGFloat(i / 2) * (h + gap), width: w, height: h)
        }
    }

    override func draw(_ dirty: NSRect) { super.draw(dirty); Theme.line.setFill(); CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill() }
}

// MARK: - Options for the current tool

final class OptionsStrip: Panel {
    static let height: CGFloat = 74
    private let toolbox: Toolbox
    private weak var actions: WorkspaceActions?
    private let slider = SizeSlider()
    /// Groups of controls, each with its preferred and smallest width per item.
    private var groups: [[(view: NSView, width: CGFloat, min: CGFloat)]] = []
    private var refreshers: [() -> Void] = []
    private var lines: [CGFloat] = []
    private var previews: [String: (key: String, image: CGImage)] = [:]

    init(toolbox: Toolbox, actions: WorkspaceActions) {
        self.toolbox = toolbox
        self.actions = actions
        super.init(frame: .zero)
        slider.onChange = { [weak toolbox] v in toolbox?.size = v }
        toolbox.observe(self) { [weak self] c in
            if c == .tool { self?.rebuild() } else { self?.refresh() }
        }
        rebuild()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        refreshers.forEach { $0() }
        if toolbox.hasSize { slider.minValue = toolbox.minSize; slider.maxValue = toolbox.maxSize; slider.value = toolbox.size; slider.needsDisplay = true }
    }

    // MARK: Building blocks

    private func choice(_ id: String, _ title: String, help: String? = nil, isOn: @escaping () -> Bool, press: @escaping () -> Void,
                        picture: @escaping (CGRect, Tile) -> Void) -> Tile {
        let t = Tile.stacked(id: id, title: title, help: help, role: .radioButton, fontSize: 10.5, picture)
        t.onPress = press
        refreshers.append { [weak t] in t?.isOn = isOn(); t?.needsDisplay = true }
        return t
    }

    private func symbolChoice(_ id: String, _ title: String, _ symbol: String, help: String? = nil, isOn: @escaping () -> Bool = { false },
                              isEnabled: (() -> Bool)? = nil, press: @escaping () -> Void) -> Tile {
        let image = Theme.symbol(symbol, 18, .medium)
        let t = choice(id, title, help: help, isOn: isOn, press: press) { r, _ in Theme.draw(symbol: image, color: Theme.ink, in: r) }
        if let isEnabled { refreshers.append { [weak t] in t?.isEnabled = isEnabled() } }
        return t
    }

    private func brushChoice(_ b: BrushKind, isOn: @escaping () -> Bool, press: @escaping () -> Void) -> Tile {
        choice("brush.\(b.rawValue)", L("brush.\(b.rawValue)"), isOn: isOn, press: press) { [weak self] r, _ in
            guard let self, let c = NSGraphicsContext.current?.cgContext else { return }
            // The sample is painted by the real brush on a slip of paper.
            let slip = r.insetBy(dx: 5, dy: 1)
            let p = NSBezierPath.rounded(slip, 6)
            self.slipColor.nsColor.setFill(); p.fill()
            NSGraphicsContext.saveGraphicsState(); p.addClip()
            c.drawUpright(self.preview(b, slip.size), in: slip)
            NSGraphicsContext.restoreGraphicsState()
            Theme.line.setStroke(); p.lineWidth = 1; p.stroke()
        }
    }

    /// White paper for the samples, or dark paper when the colour is too light to be seen on white.
    private var slipColor: PixelColor {
        let c = toolbox.color1
        return min(c.r, c.g, c.b) > 195 ? PixelColor(hex: 0x4A5268) : .white
    }

    /// A short stroke made by the real brush in the current colour.
    private func preview(_ b: BrushKind, _ size: CGSize) -> CGImage {
        let w = max(8, Int(size.width * 2)), h = max(8, Int(size.height * 2))
        let color = toolbox.color1, key = "\(color.hexString) \(w) \(h)"
        if let p = previews[b.rawValue], p.key == key { return p.image }
        let page = Raster(width: w, height: h)
        page.fill(slipColor, in: page.bounds)
        let canvas = PaintCanvas(page)
        let thickness: [BrushKind: CGFloat] = [.paint: 13, .marker: 24, .crayon: 18, .watercolor: 30, .spray: 44, .oil: 24, .ink: 17, .glow: 10,
                                               .rainbow: 14, .sparkle: 46, .pencil: 6, .pixel: 6]
        let s = StrokeSession(canvas: canvas, buffer: StrokeBuffer(width: w, height: h),
                              settings: .init(brush: b, color: color, size: thickness[b] ?? 12), name: "", seed: 21)
        let W = CGFloat(w), H = CGFloat(h)
        func at(_ t: CGFloat) -> CGPoint { CGPoint(x: W * (0.15 + 0.70 * t), y: H / 2 - sin(t * 2 * .pi) * H * 0.20) }
        s.begin(at: at(0))
        for i in 1...40 { s.move(to: at(CGFloat(i) / 40)) }
        s.end()
        let image = canvas.raster.makeImage()
        previews[b.rawValue] = (key, image)
        return image
    }

    private func toggle(_ id: String, _ title: String, _ symbol: String, help: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) -> Tile {
        let t = symbolChoice(id, title, symbol, help: help, isOn: get) { set(!get()) }
        t.setAccessibilityRole(.checkBox)
        return t
    }

    // MARK: Contents

    func rebuild() {
        subviews.forEach { $0.removeFromSuperview() }
        groups = []; refreshers = []
        let box = toolbox
        let size: (NSView, CGFloat, CGFloat) = (slider, 210, 110)

        switch box.tool {
        case .brush:
            groups.append(BrushKind.brushes.map { b in (brushChoice(b, isOn: { box.brush == b }, press: { box.brush = b; box.size = box.size }), 74, 48) })
            groups.append([size])
            groups.append(mirrorChoices().map { ($0, 64, 49) } + [(steady(), 84, 58)])
        case .pencil:
            groups.append(BrushKind.pencils.map { b in (brushChoice(b, isOn: { box.pencil == b }, press: { box.pencil = b }), 92, 70) })
            groups.append([size])
            groups.append(mirrorChoices().map { ($0, 64, 49) } + [(steady(), 84, 58)])
        case .eraser:
            groups.append([size])
            groups.append([(symbolChoice("option.clear", L("option.clearPage"), "trash") { [weak self] in self?.actions?.clearPage() }, 92, 74)])
        case .fill:
            groups.append(FillStyle.allCases.map { f in
                (choice("fill.\(f.rawValue)", L("fill.\(f.rawValue)"), isOn: { box.fillStyle == f }, press: { box.fillStyle = f }) { r, _ in
                    let slip = CGRect(x: r.midX - 24, y: r.minY + 2, width: 48, height: r.height - 4), p = NSBezierPath.rounded(slip, 6)
                    switch f {
                    case .solid: box.color1.nsColor.setFill(); p.fill()
                    case .blend: NSGradient(starting: box.color1.nsColor, ending: box.color2.nsColor)?.draw(in: p, angle: 90)
                    case .glow: NSGradient(starting: box.color1.nsColor, ending: box.color2.nsColor)?.draw(in: p, relativeCenterPosition: .zero)
                    }
                    Theme.line.setStroke(); p.lineWidth = 1; p.stroke()
                }, 96, 80)
            })
            groups.append([(toggle("option.gaps", L("option.gaps"), "shield.lefthalf.filled", help: L("option.gaps.help"), get: { box.stopAtGaps }, set: { box.stopAtGaps = $0 }), 138, 118)])
        case .shapes:
            groups.append([(ShapeGrid(toolbox: box), 570, 384)])
            groups.append(ShapePaint.allCases.map { p in
                (choice("paint.\(p.rawValue)", L("paint.\(p.rawValue)"), isOn: { box.shapePaint == p }, press: { box.shapePaint = p }) { r, _ in
                    let b = NSBezierPath.rounded(CGRect(x: r.midX - 14, y: r.midY - 10, width: 28, height: 20), 4)
                    b.lineWidth = 3.5
                    if p == .filled { box.color1.nsColor.setFill(); b.fill(); Theme.line.setStroke(); b.lineWidth = 1; b.stroke(); return }
                    if p == .both { box.color2.nsColor.setFill(); b.fill() }
                    Theme.softInk.setStroke(); b.lineWidth = 5; b.stroke()
                    box.color1.nsColor.setStroke(); b.lineWidth = 3.5; b.stroke()
                }, 66, 56)
            })
            groups.append([size])
        case .text:
            groups.append([(FontButton(toolbox: box), 190, 140)])
            groups.append([size])
            groups.append([(toggle("text.bold", L("text.bold"), "bold", help: L("text.bold") + "  ⌘B", get: { box.bold }, set: { box.bold = $0 }), 66, 54),
                           (toggle("text.italic", L("text.italic"), "italic", help: L("text.italic") + "  ⌘I", get: { box.italic }, set: { box.italic = $0 }), 66, 54),
                           (toggle("text.underline", L("text.underline"), "underline", help: L("text.underline") + "  ⌘U", get: { box.underline }, set: { box.underline = $0 }), 76, 62),
                           (choiceForTextBackground(), 86, 72)])
        case .stickers:
            groups.append([(StickerStrip(toolbox: box), 1200, 430)])
            groups.append([size])
        case .select:
            groups.append([(symbolChoice("select.box", L("select.box"), "rectangle.dashed", isOn: { box.selectShape == .box }) { box.selectShape = .box }, 70, 58),
                           (symbolChoice("select.lasso", L("select.lasso"), "lasso", isOn: { box.selectShape == .lasso }) { box.selectShape = .lasso }, 70, 58),
                           (symbolChoice("select.all", L("action.selectAll"), "square.dashed.inset.filled", help: L("menu.selectAll") + "  ⌘A") { [weak self] in self?.actions?.selectEverything() }, 62, 50)])
            func act(_ id: String, _ symbol: String, _ key: String, _ shortcut: String, _ run: @escaping (WorkspaceActions) -> Void) -> Tile {
                symbolChoice("select.\(id)", L(key), symbol, help: "\(L(key))  \(shortcut)", isEnabled: { [weak self] in self?.hasSelection ?? false }) { [weak self] in self?.actions.map(run) }
            }
            let paste = symbolChoice("select.paste", L("action.paste"), "doc.on.clipboard", help: L("action.paste") + "  ⌘V") { [weak self] in self?.actions?.pasteClipboard() }
            groups.append([(act("copy", "doc.on.doc", "action.copy", "⌘C") { $0.copySelection() }, 62, 52), (act("cut", "scissors", "action.cut", "⌘X") { $0.cutSelection() }, 62, 52), (paste, 62, 52),
                           (act("duplicate", "plus.square.on.square", "action.duplicate", "⌘D") { $0.duplicateSelection() }, 76, 64), (act("crop", "crop", "action.crop", "") { $0.cropSelection() }, 70, 58),
                           (act("delete", "trash", "action.delete", "⌫") { $0.deleteSelection() }, 62, 52)])
            groups.append([(toggle("option.seeThrough", L("option.seeThrough"), "square.on.square.dashed", help: L("option.seeThrough.help"), get: { box.seeThrough }, set: { box.seeThrough = $0 }), 132, 114)])
        case .picker:
            groups.append([(symbolChoice("picker.screen", L("color.screen"), "eyedropper.halffull") { ScreenPicker.start(box) }, 140, 120)])
        case .zoom:
            groups.append([(symbolChoice("zoom.out", L("status.zoomOut"), "minus.magnifyingglass", help: L("status.zoomOut") + "  ⌘−") { [weak self] in self?.actions?.zoom(-1) }, 70, 58),
                           (symbolChoice("zoom.in", L("status.zoomIn"), "plus.magnifyingglass", help: L("status.zoomIn") + "  ⌘+") { [weak self] in self?.actions?.zoom(1) }, 70, 58),
                           (symbolChoice("zoom.actual", "100%", "1.magnifyingglass", help: L("menu.actual") + "  ⌘1") { [weak self] in self?.actions?.setZoom(1) }, 70, 58),
                           (symbolChoice("zoom.fit", L("status.fit"), "arrow.up.left.and.arrow.down.right", help: L("status.fit") + "  ⌘0") { [weak self] in self?.actions?.fitPage() }, 76, 62)])
        }
        groups.flatMap { $0 }.forEach { addSubview($0.view) }
        refresh()
        needsLayout = true
        needsDisplay = true
    }

    var hasSelection = false { didSet { if hasSelection != oldValue { refresh() } } }

    private func choiceForTextBackground() -> Tile {
        let box = toolbox
        let t = choice("text.background", L("text.background"), isOn: { box.textBackground }, press: { box.textBackground.toggle() }) { r, _ in
            let b = NSBezierPath.rounded(CGRect(x: r.midX - 15, y: r.midY - 10, width: 30, height: 20), 4)
            box.color2.nsColor.setFill(); b.fill(); Theme.line.setStroke(); b.lineWidth = 1; b.stroke()
            Theme.draw("A", font: Theme.font(14, .heavy), color: box.color1.nsColor, in: CGRect(x: r.midX - 15, y: r.midY - 10, width: 30, height: 20))
        }
        t.setAccessibilityRole(.checkBox)
        return t
    }

    private func steady() -> Tile {
        let box = toolbox
        return toggle("option.steady", L("option.steady"), "scribble.variable", help: L("option.steady.help"), get: { box.steady }, set: { box.steady = $0 })
    }

    private func mirrorChoices() -> [Tile] {
        let box = toolbox
        return MirrorMode.allCases.map { m in
            choice("mirror.\(m.rawValue)", L("mirror.\(m.rawValue)"),
                   help: m == .off ? L("mirror.off") : "\(L("option.mirror")): \(L("mirror.\(m.rawValue)"))", isOn: { box.mirror == m }, press: { box.mirror = m }) { r, _ in
                guard let c = NSGraphicsContext.current?.cgContext else { return }
                let o = CGPoint(x: r.midX, y: r.midY), a = Art(c: c)
                let ink = Theme.ink.cgColor, dash = Theme.softInk.withAlphaComponent(0.7).cgColor
                func leaf(_ turn: CGFloat, _ flip: Bool, _ far: CGFloat = 1) {
                    c.saveGState(); c.translateBy(x: o.x, y: o.y); c.rotate(by: turn); c.scaleBy(x: flip ? -far : far, y: far)
                    a.fill(Art.path("M3 -2 C3 -10 9 -13 13 -11 C14 -6 10 -1 3 -2 Z"), ink); c.restoreGState()
                }
                switch m {
                case .off: c.saveGState(); c.translateBy(x: -8, y: 7); leaf(0, false, 1.15); c.restoreGState()
                case .sideways:
                    c.setStrokeColor(dash); c.setLineWidth(1.4); c.setLineDash(phase: 0, lengths: [3, 2.5]); c.move(to: CGPoint(x: o.x, y: o.y - 13)); c.addLine(to: CGPoint(x: o.x, y: o.y + 13)); c.strokePath(); c.setLineDash(phase: 0, lengths: [])
                    c.saveGState(); c.translateBy(x: 0, y: 6); leaf(0, false); leaf(0, true); c.restoreGState()
                case .fourWay: for t in [CGFloat(0), .pi] { leaf(t, false, 0.92); leaf(t, true, 0.92) }
                case .kaleidoscope: for i in 0..<8 { leaf(CGFloat(i) * .pi / 4, false, 0.92) }
                }
            }
        }
    }

    override func layout() {
        super.layout()
        // Give every control its preferred width, or squeeze all of them evenly when space is short.
        let gap: CGFloat = 4, between: CGFloat = 19, side: CGFloat = 10
        let items = groups.flatMap { $0 }
        let fixed = side * 2 + between * CGFloat(max(0, groups.count - 1)) + gap * CGFloat(items.count - groups.count)
        let want = items.reduce(0) { $0 + $1.width }, least = items.reduce(0) { $0 + $1.min }
        let k = want > least ? min(max((bounds.width - fixed - least) / (want - least), 0), 1) : 1
        var x = side
        lines = []
        for (i, g) in groups.enumerated() {
            for (n, it) in g.enumerated() {
                let w = (it.min + (it.width - it.min) * k).rounded(.down)
                it.view.frame = CGRect(x: x, y: 6, width: w, height: bounds.height - 12)
                x += w + (n < g.count - 1 ? gap : 0)
            }
            if i < groups.count - 1 { lines.append(x + between / 2); x += between }
        }
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        lines.forEach { separator(x: $0) }
        Theme.line.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }
}

/// All shapes in two rows.
final class ShapeGrid: NSView {
    private let toolbox: Toolbox
    private var tiles: [(ShapeKind, Tile)] = []

    init(toolbox: Toolbox) {
        self.toolbox = toolbox
        super.init(frame: .zero)
        for k in ShapeKind.allCases {
            let t = Tile(id: "shape.\(k.rawValue)", title: ShapeNames.name(k), role: .radioButton)
            t.cornerRadius = 6
            t.content = { r, _ in
                guard let c = NSGraphicsContext.current?.cgContext else { return }
                let s = min(r.width, r.height) - 10
                let b = CGRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s)
                c.setStrokeColor(Theme.ink.cgColor); c.setFillColor(Theme.ink.cgColor); c.setLineWidth(1.7); c.setLineJoin(.round); c.setLineCap(.round)
                if k == .arrowLine {
                    let (p, h) = FloatingItem.openPath(k, [CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.minY)], width: 0.2)
                    c.addPath(p); c.strokePath()
                    if let h { c.addPath(h); c.fillPath() }
                } else { c.addPath(k.path(in: b)); c.strokePath() }
            }
            t.onPress = { toolbox.shape = k }
            tiles.append((k, t)); addSubview(t)
        }
        toolbox.observe(self) { [weak self] _ in self?.refresh() }
        refresh()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private func refresh() { for (k, t) in tiles { t.isOn = k == toolbox.shape } }

    override func layout() {
        super.layout()
        let cols = (tiles.count + 1) / 2, w = bounds.width / CGFloat(cols), h = bounds.height / 2
        for (i, (_, t)) in tiles.enumerated() { t.frame = CGRect(x: CGFloat(i % cols) * w, y: CGFloat(i / cols) * h, width: w, height: h) }
    }
}

enum ShapeNames {
    private static let names: [ShapeKind: (String, String)] = [
        .line: ("Line", "Línea"), .curve: ("Curve", "Curva"), .arrowLine: ("Line with arrow", "Línea con flecha"), .rectangle: ("Rectangle", "Rectángulo"),
        .roundedRectangle: ("Rounded rectangle", "Rectángulo redondeado"), .ellipse: ("Circle", "Círculo"), .triangle: ("Triangle", "Triángulo"),
        .rightTriangle: ("Right triangle", "Triángulo rectángulo"), .diamond: ("Diamond", "Rombo"), .pentagon: ("Pentagon", "Pentágono"), .hexagon: ("Hexagon", "Hexágono"),
        .octagon: ("Octagon", "Octágono"), .trapezoid: ("Trapezoid", "Trapecio"), .parallelogram: ("Parallelogram", "Paralelogramo"), .polygon: ("Corner by corner", "Esquina por esquina"),
        .arrowRight: ("Arrow right", "Flecha derecha"), .arrowLeft: ("Arrow left", "Flecha izquierda"), .arrowUp: ("Arrow up", "Flecha arriba"), .arrowDown: ("Arrow down", "Flecha abajo"),
        .arrowBoth: ("Double arrow", "Flecha doble"), .star4: ("Star, 4 points", "Estrella de 4 puntas"), .star5: ("Star", "Estrella"), .star6: ("Star, 6 points", "Estrella de 6 puntas"),
        .burst: ("Burst", "Explosión"), .heart: ("Heart", "Corazón"), .bolt: ("Lightning", "Rayo"), .moon: ("Moon", "Luna"), .cloud: ("Cloud", "Nube"), .drop: ("Drop", "Gota"),
        .cross: ("Plus", "Cruz"), .speechRound: ("Speech bubble", "Globo de diálogo"), .speechBox: ("Speech box", "Cuadro de diálogo"), .thought: ("Thought bubble", "Globo de pensamiento"),
    ]
    static func name(_ k: ShapeKind) -> String { names[k].map { Language.current == .es ? $0.1 : $0.0 } ?? k.rawValue }
}

/// All stickers at once: in one row when there is room, otherwise in two.
final class StickerStrip: NSView {
    private var tiles: [(String, Tile)] = []

    init(toolbox: Toolbox) {
        super.init(frame: .zero)
        for s in Sticker.all {
            let t = Tile(id: "sticker.\(s.id)", title: s.name, role: .radioButton)
            let image = s.image(size: 108)
            t.content = { r, _ in
                let k = min(r.width, r.height) - (r.height < 40 ? 3 : 7)
                NSGraphicsContext.current?.cgContext.drawUpright(image, in: CGRect(x: r.midX - k / 2, y: r.midY - k / 2, width: k, height: k))
            }
            t.onPress = { toolbox.sticker = s.id }
            tiles.append((s.id, t)); addSubview(t)
        }
        toolbox.observe(self) { [weak self, weak toolbox] _ in if let toolbox { self?.refresh(toolbox) } }
        refresh(toolbox)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    private func refresh(_ b: Toolbox) { for (id, t) in tiles { t.isOn = id == b.sticker } }

    override func layout() {
        super.layout()
        let rows = bounds.width / CGFloat(tiles.count) >= 42 ? 1 : 2, cols = (tiles.count + rows - 1) / rows
        let w = bounds.width / CGFloat(cols), h = rows == 1 ? min(bounds.height, 56) : bounds.height / 2, y = rows == 1 ? (bounds.height - h) / 2 : 0
        for (i, (_, t)) in tiles.enumerated() {
            t.cornerRadius = rows == 1 ? 10 : 7
            t.frame = CGRect(x: CGFloat(i % cols) * w, y: y + CGFloat(i / cols) * h, width: w, height: h)
        }
    }
}

/// Shows the current typeface in its own style and opens a list of them.
final class FontButton: Tile {
    private let toolbox: Toolbox

    init(toolbox: Toolbox) {
        self.toolbox = toolbox
        super.init(id: "text.font", title: L("text.font"), role: .popUpButton)
        content = { r, _ in
            let b = NSBezierPath.rounded(r.insetBy(dx: 2, dy: 10), 8)
            Theme.panelRaised.setFill(); b.fill(); Theme.line.setStroke(); b.stroke()
            Theme.draw(FontButton.label(toolbox.fontName), font: TextFonts.font(toolbox.fontName, size: 17, bold: false, italic: false), color: Theme.ink,
                       in: CGRect(x: r.minX + 14, y: r.minY, width: r.width - 46, height: r.height), align: .left)
            Theme.draw(symbol: FontButton.chevron, color: Theme.softInk, in: CGRect(x: r.maxX - 32, y: r.minY, width: 22, height: r.height))
        }
        onPress = { [weak self] in self?.open() }
        toolbox.observe(self) { [weak self] c in if c == .font { self?.needsDisplay = true } }
    }

    private static let chevron = Theme.symbol("chevron.down", 12, .bold)
    static func label(_ n: String) -> String { n == TextFonts.rounded ? L("text.rounded") : n }

    private func open() {
        let m = NSMenu()
        func item(_ n: String) -> NSMenuItem {
            let i = NSMenuItem(title: FontButton.label(n), action: #selector(pick(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = n; i.state = n == toolbox.fontName ? .on : .off
            i.attributedTitle = NSAttributedString(string: FontButton.label(n), attributes: [.font: TextFonts.font(n, size: 16, bold: false, italic: false)])
            return i
        }
        TextFonts.friendly.forEach { m.addItem(item($0)) }
        m.addItem(.separator())
        let all = NSMenuItem(title: L("text.allFonts"), action: nil, keyEquivalent: ""), sub = NSMenu()
        for n in NSFontManager.shared.availableFontFamilies.sorted() where !n.hasPrefix(".") {
            let i = NSMenuItem(title: n, action: #selector(pick(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = n; i.state = n == toolbox.fontName ? .on : .off
            sub.addItem(i)
        }
        all.submenu = sub
        m.addItem(all)
        m.popUp(positioning: nil, at: CGPoint(x: 4, y: bounds.maxY - 6), in: self)
    }

    @objc private func pick(_ i: NSMenuItem) { if let n = i.representedObject as? String { toolbox.fontName = n } }
}

// MARK: - Status bar

final class StatusBar: Panel {
    static let height: CGFloat = 32
    private weak var actions: WorkspaceActions?
    private let size = Tile(id: "status.size", title: "", help: L("status.pageSize"))
    private let out = Tile.symbol(id: "status.zoomOut", symbol: "minus", title: L("status.zoomOut"), help: L("status.zoomOut") + "  ⌘−")
    private let into = Tile.symbol(id: "status.zoomIn", symbol: "plus", title: L("status.zoomIn"), help: L("status.zoomIn") + "  ⌘+")
    private let percent = Tile(id: "status.percent", title: "100%", help: L("menu.actual") + "  ⌘1")
    private let fit = Tile(id: "status.fit", title: L("status.fit"), help: L("status.fit") + "  ⌘0")
    var hint = "" { didSet { if hint != oldValue { needsDisplay = true } } }
    var place = "" { didSet { if place != oldValue { needsDisplay = true } } }

    init(actions: WorkspaceActions) {
        self.actions = actions
        super.init(frame: .zero)
        for t in [size, percent, fit] {
            t.cornerRadius = 7
            t.content = { r, t in Theme.draw(t.title, font: Theme.font(11.5), color: Theme.ink, in: r) }
        }
        for t in [out, into] { t.cornerRadius = 7 }
        size.onPress = { [weak actions] in actions?.resizePage() }
        out.onPress = { [weak actions] in actions?.zoom(-1) }
        into.onPress = { [weak actions] in actions?.zoom(1) }
        percent.onPress = { [weak actions] in actions?.setZoom(1) }
        fit.onPress = { [weak actions] in actions?.fitPage() }
        [size, out, percent, into, fit].forEach(addSubview)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func update(width: Int, height: Int, zoom: CGFloat, fitted: Bool) {
        size.title = "\(width) × \(height)"; size.needsDisplay = true
        percent.title = "\(Int((zoom * 100).rounded()))%"; percent.needsDisplay = true
        fit.isOn = fitted
    }

    override func layout() {
        super.layout()
        var x = bounds.width - 8
        for (t, w) in [(fit, max(70, Theme.width(fit.title, Theme.font(11.5)) + 22)), (into, 28), (percent, 54), (out, 28), (size, 104)] as [(Tile, CGFloat)] {
            x -= w; t.frame = CGRect(x: x, y: 4, width: w, height: bounds.height - 8); x -= t === into || t === percent ? 1 : 8
        }
        needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        Theme.line.setFill(); CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let right = size.frame.minX - 96
        Theme.draw(hint, font: Theme.font(12, .medium), color: Theme.ink, in: CGRect(x: 14, y: 1, width: max(0, right - 24), height: bounds.height - 1), align: .left)
        Theme.draw(place, font: Theme.font(11.5, .medium), color: Theme.softInk, in: CGRect(x: right, y: 1, width: 88, height: bounds.height - 1), align: .right)
    }
}
