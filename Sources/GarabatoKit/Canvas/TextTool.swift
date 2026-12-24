import AppKit

/// The text being typed. Plain text in one style, laid out in page pixels.
final class PageTextView: NSTextView {
    var onChange: (() -> Void)?
    var onEscape: (() -> Void)?
    weak var toolbox: Toolbox?

    override func didChangeText() { super.didChangeText(); onChange?() }

    /// The system adds Backspaces to the typing before them as one step, and once every letter is gone, nothing of that step is left to undo.
    private var isErasing = false
    override func shouldChangeText(inRanges r: [NSValue], replacementStrings s: [String]?) -> Bool {
        let erases = s?.allSatisfy(\.isEmpty) == true
        if erases != isErasing { isErasing = erases; breakUndoCoalescing() }
        return super.shouldChangeText(inRanges: r, replacementStrings: s)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func menu(for e: NSEvent) -> NSMenu? { MainMenu.text() }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, let t = toolbox {
            switch e.charactersIgnoringModifiers {
            case "b": t.bold.toggle(); return true
            case "i": t.italic.toggle(); return true
            case "u": t.underline.toggle(); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: e)
    }
}

final class TextTool: CanvasTool, NSTextViewDelegate {
    private var text: PageTextView?
    private var holder: NSView?
    private var corner = CGPoint.zero            // top left, in page pixels
    private var fixedWidth: CGFloat?             // set once the box has been given a width by hand
    private var start: CGPoint?
    private var draft: CGRect?
    private var grab: (handle: FloatingItem.Handle, p: CGPoint, corner: CGPoint, width: CGFloat)?
    private let undo = UndoManager()
    private static let pad: CGFloat = 4

    /// How this text looks. It keeps its own copy, because the toolbox may be used in another window meanwhile.
    private struct Style {
        var font: String, size: CGFloat, bold: Bool, italic: Bool, underline: Bool
        var color: PixelColor, paper: PixelColor?

        init(_ b: Toolbox) {
            font = b.fontName; size = b.size; bold = b.bold; italic = b.italic; underline = b.underline
            color = b.color1; paper = b.textBackground ? b.color2 : nil
        }

        /// Takes over what was chosen just now, and nothing else.
        mutating func follow(_ b: Toolbox, _ c: Toolbox.Change) {
            switch c {
            case .size: size = b.size
            case .color1: color = b.color1
            case .color2: if paper != nil { paper = b.color2 }
            case .bothColors: color = b.color1; if paper != nil { paper = b.color2 }
            case .font: font = b.fontName
            case .bold: bold = b.bold
            case .italic: italic = b.italic
            case .underline: underline = b.underline
            case .textBackground: paper = b.textBackground ? b.color2 : nil
            default: break
            }
        }
    }
    private lazy var style = Style(box)

    override var isUnfinished: Bool { text?.string.isEmpty == false }
    override var isBusy: Bool { text != nil }
    override var writing: NSView? { text }
    /// An emptied box still leaves the deleted text behind as something to undo.
    override var leavesSteps: Bool { isUnfinished || (text != nil && undo.canUndo) }
    var typedText: String { text?.string ?? "" }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    override func undoInside() -> Bool {
        guard text != nil else { return false }
        if undo.canUndo { undo.undo(); putCursorBehind(); return true }
        // Everything typed was taken back already. It returns before the box goes, so Redo can still bring the text back.
        retype()
        return false
    }

    override func redoInside() -> Bool { guard text != nil, undo.canRedo else { return false }; undo.redo(); putCursorBehind(); return true }
    override var canRedoInside: Bool { text != nil && undo.canRedo }
    /// The system selects text that it brings back. The next letter would replace all of it.
    private func putCursorBehind() { if let t = text { t.setSelectedRange(NSRange(location: NSMaxRange(t.selectedRange()), length: 0)) } }
    private func retype() { while undo.canRedo { undo.redo() } }

    // MARK: Pointer

    override func down(_ q: Pointer) {
        if text != nil {
            if let h = handle(at: q.p) { grab = (h, q.p, corner, boxSize.width); return }
            finish()                                // a click outside means "done"
            return
        }
        guard canvas.bounds.cgRect.contains(q.p) else { return }
        start = q.p; draft = nil
    }

    override func drag(_ q: Pointer) {
        if let g = grab {
            let dx = q.p.x - g.p.x, dy = q.p.y - g.p.y
            switch g.handle {
            case .resize(let x, _):
                let w = max(style.size, g.width + CGFloat(x) * dx)
                fixedWidth = w
                if x < 0 { corner.x = (g.corner.x + g.width - w).rounded() }
            default: corner = CGPoint(x: (g.corner.x + dx).rounded(), y: (g.corner.y + dy).rounded())
            }
            arrange()
        } else if let s = start {
            let r = CGRect(x: min(s.x, q.p.x), y: min(s.y, q.p.y), width: abs(q.p.x - s.x), height: abs(q.p.y - s.y))
            draft = r.width * view.zoom > 12 ? r : nil
            view.overlay.needsDisplay = true
        }
    }

    override func up(_ q: Pointer) {
        grab = nil
        guard let s = start else { return }
        start = nil
        if let d = draft { open(at: CGPoint(x: d.minX, y: d.minY), width: d.width) }
        else { open(at: CGPoint(x: s.x, y: s.y - box.size * 0.6), width: nil) }     // the line of text appears where the click was
        draft = nil
    }

    // MARK: Writing

    func open(at p: CGPoint, width: CGFloat?, text initial: String = "") {
        corner = CGPoint(x: min(max(p.x.rounded(), 0), CGFloat(canvas.width - 10)), y: min(max(p.y.rounded(), 0), CGFloat(canvas.height - 10)))
        fixedWidth = width
        style = Style(box)
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        storage.addLayoutManager(layout); layout.addTextContainer(container)
        let t = PageTextView(frame: .zero, textContainer: container)
        t.delegate = self
        t.toolbox = box
        t.isRichText = false; t.importsGraphics = false; t.usesFontPanel = false; t.allowsUndo = true
        t.drawsBackground = false
        t.textContainerInset = .zero
        t.isVerticallyResizable = false; t.isHorizontallyResizable = false
        t.isContinuousSpellCheckingEnabled = false; t.isGrammarCheckingEnabled = false
        t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false; t.isAutomaticTextReplacementEnabled = false
        t.setAccessibilityIdentifier("textbox")
        t.onChange = { [weak self] in
            guard let self else { return }
            self.arrange()
            self.view.stateChanged()
            self.view.workChanged()
        }
        t.onEscape = { [weak self] in self?.finish() }
        // The holder is measured in page pixels and scaled to the zoom, so wrapping never depends on the zoom.
        let h = FlippedView()
        h.addSubview(t)
        view.addSubview(h, positioned: .above, relativeTo: view.overlay)
        text = t; holder = h
        undo.removeAllActions()
        t.string = initial
        restyle()
        view.window?.makeFirstResponder(t)
        t.setSelectedRange(NSRange(location: (initial as NSString).length, length: 0))
        view.stateChanged()
    }

    private var attributes: [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: TextFonts.font(style.font, size: style.size, bold: style.bold, italic: style.italic),
                                               .foregroundColor: style.color.nsColor]
        if style.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }

    private func restyle() {
        guard let t = text, let s = t.textStorage else { return }
        s.setAttributes(attributes, range: NSRange(location: 0, length: s.length))
        t.typingAttributes = attributes
        // A white cursor on white paper would be hard to find.
        t.insertionPointColor = style.paper == nil && style.color.luminance > 0.85 ? .systemBlue : style.color.nsColor
        arrange()
    }

    private(set) var boxSize = CGSize.zero

    /// Fits the box around the text and puts it in the right place for the current zoom.
    private func arrange() {
        guard let t = text, let h = holder, let c = t.textContainer, let l = t.layoutManager else { return }
        let room = max(style.size, CGFloat(canvas.width) - corner.x - Self.pad)
        c.size = CGSize(width: fixedWidth ?? room, height: .greatestFiniteMagnitude)
        l.ensureLayout(for: c)
        let used = l.usedRect(for: c)
        let font = t.typingAttributes[.font] as? NSFont ?? .systemFont(ofSize: style.size)
        let line = l.defaultLineHeight(for: font)
        let w = fixedWidth ?? min(room, max(used.maxX + style.size * 0.25, style.size * 1.2))
        let tall = max(used.maxY, line) + (l.extraLineFragmentTextContainer != nil && used.maxY < l.extraLineFragmentRect.maxY ? line : 0)
        boxSize = CGSize(width: ceil(w), height: ceil(tall))
        let o = view.toView(corner)
        h.frame = CGRect(x: o.x, y: o.y, width: boxSize.width * view.zoom, height: boxSize.height * view.zoom)
        h.setBoundsSize(boxSize)
        t.frame = CGRect(origin: .zero, size: boxSize)
        t.needsDisplay = true
        view.overlay.needsDisplay = true
    }

    override func viewMoved() { arrange() }

    override func toolboxChanged(_ c: Toolbox.Change) {
        guard text != nil else { return }
        style.follow(box, c)
        restyle()
        view.window?.makeFirstResponder(text)
        view.workChanged()
    }

    private var isBlank: Bool { typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Letters may sweep far out of their own box. The most daring font, Zapfino, goes 1.6 times its size to the left.
    private var reach: CGRect { CGRect(origin: corner, size: boxSize).insetBy(dx: -style.size * 2, dy: -style.size * 2) }

    private func paint(on p: Raster) {
        guard let l = text?.layoutManager, let c = text?.textContainer else { return }
        let g = p.context
        g.saveGState()
        if let paper = style.paper {
            g.setFillColor(paper.cgColor)
            g.fill(CGRect(origin: corner, size: boxSize).insetBy(dx: -style.size * 0.15, dy: 0))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        g.clip(to: reach)
        // Only the letters: drawing the background too would leave the selection in the picture.
        l.drawGlyphs(forGlyphRange: l.glyphRange(for: c), at: corner)
        NSGraphicsContext.restoreGraphicsState()
        g.restoreGState()
        p.makeSolid(in: IRect(covering: reach))
    }

    override func finish() {
        start = nil; draft = nil
        guard let t = text else { return }
        t.unmarkText()
        // Text that has gone before the box closes is not lost: what was taken back can be redone, and what was deleted undone.
        let steps = canvas.stepsMade, wasTakenBack = isBlank && undo.canRedo
        var isGone = isBlank && !wasTakenBack
        if wasTakenBack { retype() }
        while isBlank, undo.canUndo { undo.undo() }
        if !isBlank {
            canvas.beginEdit(L("edit.text"))
            putDown()
            if !canvas.hasChange {
                // Pushed off the page, where nothing of it would remain. It is put down where it can be seen, and taken away again.
                corner = CGPoint(x: min(max(corner.x, 0), max(0, CGFloat(canvas.width) - boxSize.width)), y: min(max(corner.y, 0), max(0, CGFloat(canvas.height) - boxSize.height)))
                putDown()
                isGone = true
            }
            if isGone { canvas.commitRemoval(L("edit.delete")) } else { canvas.commitEdit() }
        }
        close()
        if wasTakenBack { for _ in steps..<canvas.stepsMade { canvas.undo() } }
    }

    private func putDown() {
        let area = IRect(covering: reach)
        canvas.touch(area)
        paint(on: canvas.raster)
        canvas.changed(area)
    }

    override func addPending(to copy: Raster) { if text != nil, !isBlank { paint(on: copy) } }

    private func close() {
        let hadFocus = view.window?.firstResponder === text
        holder?.removeFromSuperview()
        text = nil; holder = nil; fixedWidth = nil; grab = nil
        undo.removeAllActions()
        if hadFocus { view.window?.makeFirstResponder(view) }
        view.stateChanged()
        view.workChanged()
    }

    // MARK: Box

    private var outline: CGRect {
        let o = view.toView(corner)
        return CGRect(x: o.x, y: o.y, width: boxSize.width * view.zoom, height: boxSize.height * view.zoom).insetBy(dx: -7, dy: -5)
    }

    private var movePoint: CGPoint { CGPoint(x: outline.midX, y: outline.minY - 16) }

    override func handle(at p: CGPoint) -> FloatingItem.Handle? {
        guard text != nil else { return nil }
        let v = view.toView(p), r = outline
        if CGPoint(x: r.maxX, y: r.midY).distance(to: v) < 12 { return .resize(x: 1, y: 0) }
        if CGPoint(x: r.minX, y: r.midY).distance(to: v) < 12 { return .resize(x: -1, y: 0) }
        if movePoint.distance(to: v) < 14 { return .inside }
        return r.insetBy(dx: -7, dy: -7).contains(v) ? .inside : nil
    }

    override func cursor(at p: CGPoint) -> NSCursor {
        guard text != nil else { return .iBeam }
        switch handle(at: p) {
        case .resize?: return .resizeLeftRight
        case .some: return Cursors.move
        case nil: return .arrow
        }
    }

    override func drawOverlay(_ c: CGContext, phase: CGFloat) {
        if let d = draft {
            let o = view.toView(d.origin)
            Ants.draw(CGPath(rect: CGRect(x: o.x, y: o.y, width: d.width * view.zoom, height: d.height * view.zoom), transform: nil), phase: 0)
        }
        guard text != nil else { return }
        let r = outline
        if let paper = style.paper {
            c.setFillColor(paper.cgColor)
            let o = view.toView(corner)
            c.fill(CGRect(x: o.x, y: o.y, width: boxSize.width * view.zoom, height: boxSize.height * view.zoom).insetBy(dx: -style.size * 0.15 * view.zoom, dy: 0))
        }
        drawLettersOutside(c)
        Ants.draw(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil), phase: 0)
        HandleArt.dot(CGPoint(x: r.minX, y: r.midY)); HandleArt.dot(CGPoint(x: r.maxX, y: r.midY))
        let m = movePoint, b = NSBezierPath(ovalIn: CGRect(x: m.x - 11, y: m.y - 11, width: 22, height: 22))
        Theme.handle.setFill(); b.fill(); NSColor.white.setStroke(); b.lineWidth = 1.5; b.stroke()
        Theme.draw(symbol: Self.moveSymbol, color: .white, in: CGRect(x: m.x - 11, y: m.y - 11, width: 22, height: 22))
    }

    /// The text view shows nothing beyond its own edges. What reaches further is drawn here, so typing looks the same as the result.
    private func drawLettersOutside(_ c: CGContext) {
        guard let l = text?.layoutManager, let t = text?.textContainer else { return }
        let o = view.toView(corner), z = view.zoom, inside = CGRect(x: o.x, y: o.y, width: boxSize.width * z, height: boxSize.height * z)
        c.saveGState()
        c.addRect(inside.insetBy(dx: -style.size * 2 * z, dy: -style.size * 2 * z)); c.addRect(inside)
        c.clip(using: .evenOdd)
        c.translateBy(x: o.x, y: o.y); c.scaleBy(x: z, y: z)
        l.drawGlyphs(forGlyphRange: l.glyphRange(for: t), at: .zero)
        c.restoreGState()
    }

    private static let moveSymbol = Theme.symbol("arrow.up.and.down.and.arrow.left.and.right", 10, .bold)

    override var hint: String { text == nil ? kind.hint : L("hint.text.edit") }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }
