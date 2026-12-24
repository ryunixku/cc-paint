import AppKit

/// A kind of page to start from.
public struct Paper {
    let key: String
    public let width: Int, height: Int
    public let dpi: Double
    var isPixelArt = false

    public static let wide = Paper(key: "wide", width: 1920, height: 1080, dpi: 96)

    /// Letter or A4, whichever this Mac prints on, at a size that prints sharply.
    static var sheet: (portrait: Paper, landscape: Paper) {
        var s = NSPrintInfo.shared.paperSize
        if s.width > s.height { swap(&s.width, &s.height) }
        if s.width < 300 || s.height < 400 { s = CGSize(width: 612, height: 792) }
        let w = Int((s.width * 150 / 72).rounded()), h = Int((s.height * 150 / 72).rounded())
        return (Paper(key: "letter", width: w, height: h, dpi: 150), Paper(key: "letterWide", width: h, height: w, dpi: 150))
    }

    static var choices: [Paper] {
        [wide, sheet.portrait, sheet.landscape, Paper(key: "square", width: 1200, height: 1200, dpi: 96), Paper(key: "pixel", width: 64, height: 64, dpi: 96, isPixelArt: true)]
    }
}

/// A plain push button in the app's style.
final class PillButton: Tile {
    init(id: String, title: String, primary: Bool) {
        super.init(id: id, title: title)
        cornerRadius = 10
        showsBackground = false
        content = { r, t in
            let p = NSBezierPath.rounded(r.insetBy(dx: 1, dy: 1), 10)
            (primary ? Theme.chosenEdge : Theme.panelRaised).setFill(); p.fill()
            if t.isPressed || t.isHovered { (t.isPressed ? Theme.press : Theme.hover).setFill(); p.fill() }
            Theme.line.setStroke(); p.lineWidth = 1; p.stroke()
            Theme.draw(t.title, font: Theme.font(13.5, .bold), color: primary ? PixelColor(hex: 0x2B2F4A).nsColor : Theme.ink, in: r)
        }
    }
}

/// Number box for a width or height.
final class NumberField: NSTextField {
    var onEdit: (() -> Void)?
    convenience init(_ v: Int, label: String) {
        self.init(string: "\(v)")
        alignment = .right
        font = .monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        setAccessibilityLabel(label)
    }
    var number: Int { Int(stringValue.filter(\.isNumber).prefix(6)) ?? 0 }
    override func textDidChange(_ n: Notification) { super.textDidChange(n); onEdit?() }
}

class SheetView: Panel {
    var onAccept: (() -> Void)?
    let heading: String
    private var dismiss: (() -> Void)?
    /// Keeps dialogs alive that stand on their own instead of hanging from a drawing.
    private static var standing: [NSWindow] = []

    init(heading: String, size: CGSize) { self.heading = heading; super.init(frame: CGRect(origin: .zero, size: size)) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirty: NSRect) {
        super.draw(dirty)
        Theme.draw(heading, font: Theme.font(20, .bold), color: Theme.ink, in: CGRect(x: 28, y: 22, width: bounds.width - 56, height: 28), align: .left)
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.keyCode == 53 { close(); return true }
        if e.keyCode == 36 || e.keyCode == 76 { onAccept?(); return true }
        return super.performKeyEquivalent(with: e)
    }

    /// Shows the view as a sheet, or in its own window when there is none to attach it to.
    func run(over parent: NSWindow?) {
        let w = NSWindow(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: false)
        w.contentView = self
        w.backgroundColor = Theme.panel
        w.isReleasedWhenClosed = false
        w.identifier = NSUserInterfaceItemIdentifier("sheet")
        if let parent, parent.attachedSheet == nil, parent.isVisible {
            parent.beginSheet(w)
            dismiss = { [weak parent, weak w] in if let w { parent?.endSheet(w) } }
            return
        }
        w.title = heading
        w.center()
        w.makeKeyAndOrderFront(nil)
        Self.standing.append(w)
        dismiss = { [weak w] in w?.close(); SheetView.standing.removeAll { $0 === w } }
    }

    func close() {
        let d = dismiss
        dismiss = nil; onAccept = nil
        d?()
    }
}

final class NewDrawingSheet: SheetView {
    private var cards: [(Paper?, Tile)] = []
    private var chosen = 0 { didSet { refresh() } }
    private let w = NumberField(1000, label: L("sheet.width")), h = NumberField(800, label: L("sheet.height"))
    private let times = NSTextField(labelWithString: "×"), unit = NSTextField(labelWithString: L("sheet.pixels"))

    static func run(over parent: NSWindow?, done: @escaping (Paper) -> Void) {
        let v = NewDrawingSheet()
        v.onAccept = { [weak v] in
            guard let v, let p = v.paper else { NSSound.beep(); return }
            v.close()
            done(p)
        }
        v.run(over: parent)
    }

    init() {
        super.init(heading: L("sheet.new.title"), size: CGSize(width: 716, height: 330))
        let papers: [Paper?] = Paper.choices + [nil]
        for (i, p) in papers.enumerated() {
            let key = p?.key ?? "custom"
            let t = Tile.stacked(id: "paper.\(key)", title: L("sheet.new.\(key)"), role: .radioButton, fontSize: 12) { r, _ in
                let s = CGSize(width: p?.width ?? 5, height: p?.height ?? 4), k = min(78 / CGFloat(s.width), 78 / CGFloat(s.height))
                let page = CGRect(x: r.midX - s.width * k / 2, y: r.midY - s.height * k / 2, width: s.width * k, height: s.height * k)
                NSGraphicsContext.saveGraphicsState()
                let sh = NSShadow(); sh.shadowBlurRadius = 4; sh.shadowOffset = CGSize(width: 0, height: -1); sh.shadowColor = .black.withAlphaComponent(0.25); sh.set()
                NSColor.white.setFill(); page.fill()
                NSGraphicsContext.restoreGraphicsState()
                if p?.isPixelArt == true {
                    PixelColor(hex: 0x3E7BF0).nsColor.setFill()
                    for (x, y) in [(2, 1), (3, 1), (1, 2), (4, 2), (1, 3), (4, 3), (2, 4), (3, 4)] { CGRect(x: page.minX + CGFloat(x) * 13, y: page.minY + CGFloat(y) * 13, width: 13, height: 13).fill() }
                }
                if p == nil { Theme.draw("?", font: Theme.font(30, .bold), color: PixelColor(hex: 0x98A0AE).nsColor, in: page) }
            }
            t.onPress = { [weak self] in self?.chosen = i }
            cards.append((p, t)); addSubview(t)
            t.frame = CGRect(x: 24 + CGFloat(i) * 112, y: 66, width: 108, height: 138)
        }
        let cancel = PillButton(id: "sheet.cancel", title: L("sheet.cancel"), primary: false), ok = PillButton(id: "sheet.ok", title: L("sheet.create"), primary: true)
        cancel.onPress = { [weak self] in self?.close() }
        ok.onPress = { [weak self] in self?.onAccept?() }
        ok.frame = CGRect(x: 716 - 24 - 170, y: 272, width: 170, height: 38); cancel.frame = CGRect(x: ok.frame.minX - 118, y: 272, width: 110, height: 38)
        w.frame = CGRect(x: 28, y: 222, width: 78, height: 26); times.frame = CGRect(x: 110, y: 225, width: 16, height: 20); h.frame = CGRect(x: 128, y: 222, width: 78, height: 26)
        unit.frame = CGRect(x: 212, y: 225, width: 90, height: 20)
        [cancel, ok, w, times, h, unit].forEach(addSubview)
        refresh()
    }

    private func refresh() {
        for (i, c) in cards.enumerated() { c.1.isOn = i == chosen }
        let custom = cards[chosen].0 == nil
        w.isEnabled = custom; h.isEnabled = custom
        if let p = cards[chosen].0 { w.stringValue = "\(p.width)"; h.stringValue = "\(p.height)" }
    }

    private var paper: Paper? {
        if let p = cards[chosen].0 { return p }
        guard w.number > 0, h.number > 0, w.number <= Raster.maxSide, h.number <= Raster.maxSide, w.number * h.number <= Raster.maxPixels else { return nil }
        return Paper(key: "custom", width: w.number, height: h.number, dpi: 96)
    }
}

/// Changes the size of the drawing or just of the paper it is on.
final class ResizeSheet: SheetView {
    enum Mode { case stretch, paper }
    private let old: CGSize
    private var mode = Mode.stretch { didSet { refresh() } }
    private var keep = true { didSet { refresh() } }
    private let w: NumberField, h: NumberField
    private var tiles: [(Mode, Tile)] = []
    private let lock: Tile

    static func run(over parent: NSWindow?, size: CGSize, done: @escaping (Mode, Int, Int) -> Void) {
        let v = ResizeSheet(size: size)
        v.onAccept = { [weak v] in
            guard let v else { return }
            let a = v.w.number, b = v.h.number, mode = v.mode
            guard a > 0, b > 0, a <= Raster.maxSide, b <= Raster.maxSide, a * b <= Raster.maxPixels else { NSSound.beep(); return }
            v.close()
            done(mode, a, b)
        }
        v.run(over: parent)
    }

    init(size: CGSize) {
        old = size
        w = NumberField(Int(size.width), label: L("sheet.width")); h = NumberField(Int(size.height), label: L("sheet.height"))
        lock = Tile(id: "resize.keep", title: L("sheet.resize.keep"), role: .checkBox)
        super.init(heading: L("sheet.resize.title"), size: CGSize(width: 520, height: 372))
        for (i, m) in [Mode.stretch, .paper].enumerated() {
            let t = Tile.stacked(id: m == .stretch ? "resize.stretch" : "resize.paper", title: L(m == .stretch ? "sheet.resize.stretch" : "sheet.resize.paper"), role: .radioButton, fontSize: 12) { r, _ in
                // Left: the flower grows with the page. Right: the page grows, the flower stays.
                guard let c = NSGraphicsContext.current?.cgContext else { return }
                let small = CGRect(x: r.midX - 82, y: r.midY - 21, width: 50, height: 42), big = CGRect(x: r.midX + 2, y: r.midY - 34, width: 80, height: 68)
                for b in [small, big] { NSColor.white.setFill(); let p = NSBezierPath.rounded(b, 3); p.fill(); Theme.softInk.setStroke(); p.lineWidth = 1; p.stroke() }
                let f = Sticker.named("flower").image(size: 120)
                c.drawUpright(f, in: CGRect(x: small.minX + 8, y: small.minY + 4, width: 34, height: 34))
                c.drawUpright(f, in: m == .stretch ? CGRect(x: big.minX + 13, y: big.minY + 6, width: 55, height: 55) : CGRect(x: big.minX + 8, y: big.minY + 4, width: 34, height: 34))
                Theme.draw(symbol: Self.arrow, color: Theme.softInk, in: CGRect(x: r.midX - 27, y: r.midY - 10, width: 24, height: 20))
            }
            t.onPress = { [weak self] in self?.mode = m; if m == .paper { self?.keep = false } else { self?.keep = true } }
            t.frame = CGRect(x: 24 + CGFloat(i) * 238, y: 66, width: 234, height: 116)
            tiles.append((m, t)); addSubview(t)
        }
        func label(_ s: String, _ r: CGRect) { let l = NSTextField(labelWithString: s); l.frame = r; l.font = Theme.font(13); l.textColor = Theme.ink; addSubview(l) }
        label(L("sheet.width"), CGRect(x: 30, y: 203, width: 70, height: 20)); label(L("sheet.height"), CGRect(x: 196, y: 203, width: 60, height: 20)); label(L("sheet.pixels"), CGRect(x: 350, y: 203, width: 90, height: 20))
        w.frame = CGRect(x: 98, y: 200, width: 84, height: 26); h.frame = CGRect(x: 258, y: 200, width: 84, height: 26)
        addSubview(w); addSubview(h)
        w.onEdit = { [weak self] in guard let self, self.keep, self.w.number > 0 else { return }; self.h.stringValue = "\(max(1, Int((CGFloat(self.w.number) * self.old.height / self.old.width).rounded())))" }
        h.onEdit = { [weak self] in guard let self, self.keep, self.h.number > 0 else { return }; self.w.stringValue = "\(max(1, Int((CGFloat(self.h.number) * self.old.width / self.old.height).rounded())))" }

        for (i, p) in [25, 50, 75, 150, 200].enumerated() {
            let t = PillButton(id: "resize.\(p)", title: "\(p)%", primary: false)
            t.onPress = { [weak self] in
                guard let self else { return }
                self.w.stringValue = "\(max(1, Int((self.old.width * CGFloat(p) / 100).rounded())))"; self.h.stringValue = "\(max(1, Int((self.old.height * CGFloat(p) / 100).rounded())))"
            }
            t.frame = CGRect(x: 24 + CGFloat(i) * 64, y: 242, width: 60, height: 32); addSubview(t)
        }
        lock.content = { r, t in
            let b = CGRect(x: r.minX + 8, y: r.midY - 9, width: 18, height: 18), p = NSBezierPath.rounded(b, 5)
            (t.isOn ? Theme.chosenEdge : Theme.panelRaised).setFill(); p.fill(); Theme.softInk.setStroke(); p.lineWidth = 1; p.stroke()
            if t.isOn { Theme.draw(symbol: Self.check, color: PixelColor(hex: 0x2B2F4A).nsColor, in: b) }
            Theme.draw(t.title, font: Theme.font(12), color: Theme.ink, in: CGRect(x: r.minX + 32, y: r.minY, width: r.width - 34, height: r.height), align: .left)
        }
        lock.showsBackground = false
        lock.onPress = { [weak self] in self?.keep.toggle() }
        lock.frame = CGRect(x: 346, y: 242, width: 166, height: 32); addSubview(lock)

        let cancel = PillButton(id: "sheet.cancel", title: L("sheet.cancel"), primary: false), ok = PillButton(id: "sheet.ok", title: L("sheet.apply"), primary: true)
        cancel.onPress = { [weak self] in self?.close() }
        ok.onPress = { [weak self] in self?.onAccept?() }
        ok.frame = CGRect(x: 520 - 24 - 170, y: 314, width: 170, height: 38); cancel.frame = CGRect(x: ok.frame.minX - 118, y: 314, width: 110, height: 38)
        addSubview(cancel); addSubview(ok)
        refresh()
    }

    private static let arrow = Theme.symbol("arrow.right", 14, .bold), check = Theme.symbol("checkmark", 11, .heavy)
    private func refresh() { for (m, t) in tiles { t.isOn = m == mode }; lock.isOn = keep }
}

/// A short list of things worth knowing.
enum TipsWindow {
    private static var window: NSWindow?

    static func close() { window?.close(); window = nil }

    static func show() {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let v = TipsView(frame: CGRect(x: 0, y: 0, width: 520, height: 456))
        let w = NSWindow(contentRect: v.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("tips.title"); w.contentView = v; w.isReleasedWhenClosed = false; w.backgroundColor = Theme.panel; w.titlebarAppearsTransparent = true
        w.center(); w.makeKeyAndOrderFront(nil)
        window = w
    }

    private final class TipsView: Panel {
        private let stickers = ["star", "rainbow", "apple", "ball", "rocket", "flower", "heart"]
        override func draw(_ dirty: NSRect) {
            super.draw(dirty)
            for (i, s) in stickers.enumerated() {
                let y = 14 + CGFloat(i) * 61
                NSGraphicsContext.current?.cgContext.drawUpright(Sticker.named(s).image(size: 88), in: CGRect(x: 24, y: y + 6, width: 44, height: 44))
                let text = NSAttributedString(string: L("tips.\(i + 1)"), attributes: [.font: Theme.font(13.5, .medium), .foregroundColor: Theme.ink])
                let width = bounds.width - 112
                let height = ceil(text.boundingRect(with: CGSize(width: width, height: 60), options: .usesLineFragmentOrigin).height)
                text.draw(with: CGRect(x: 86, y: y + 28 - height / 2, width: width, height: height), options: .usesLineFragmentOrigin)
            }
        }
    }
}

extension NSAlert {
    /// Escape presses the first button as well. The system only connects it to a button called Cancel, in its own language,
    /// and leaves whoever presses it stuck in front of a lone OK.
    func letEscapeClose() {
        let b = NSButton(title: "", target: buttons[0], action: #selector(NSButton.performClick(_:)))
        b.keyEquivalent = "\u{1b}"
        b.isBordered = false
        b.frame = .zero
        b.setAccessibilityElement(false)
        window.contentView?.addSubview(b)
    }
}
