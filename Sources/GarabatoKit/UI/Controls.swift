import AppKit

/// A big friendly button. Everything that can be clicked in the panels is one of these.
class Tile: NSView {
    var title: String { didSet { setAccessibilityLabel(title) } }
    var onPress: (() -> Void)?
    var onSecondaryPress: (() -> Void)?
    /// Draws the inside of the button. Receives the button's bounds.
    var content: ((CGRect, Tile) -> Void)?
    var cornerRadius: CGFloat = 10
    var showsBackground = true

    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true; setAccessibilityValue(isOn) } } }
    var isEnabled = true { didSet { if isEnabled != oldValue { needsDisplay = true; if !isEnabled { isHovered = false; isPressed = false } } } }
    private(set) var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private(set) var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    /// When the mouse button went down on this button.
    private(set) var pressedAt: TimeInterval = 0

    init(id: String, title: String, help: String? = nil, role: NSAccessibility.Role = .button) {
        self.title = title
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier(id)
        toolTip = help ?? title
        setAccessibilityElement(true)
        setAccessibilityRole(role)
        setAccessibilityLabel(title)
        setAccessibilityIdentifier(id)
        if let help { setAccessibilityHelp(help) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with e: NSEvent) { if isEnabled { isHovered = true } }
    override func mouseExited(with e: NSEvent) { isHovered = false }
    override func mouseDown(with e: NSEvent) {
        pressedAt = e.timestamp
        // Control and a click is the Mac's other way to say "right click".
        if e.modifierFlags.contains(.control), onSecondaryPress != nil { rightMouseDown(with: e); return }
        if isEnabled { isPressed = true }
    }
    override func mouseDragged(with e: NSEvent) { if isEnabled { isPressed = bounds.contains(convert(e.locationInWindow, from: nil)) } }
    override func mouseUp(with e: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        onPress?()
    }

    override func rightMouseDown(with e: NSEvent) {
        if isEnabled, let f = onSecondaryPress { f() } else { super.rightMouseDown(with: e) }
    }

    // Works from the keyboard too, when keyboard navigation is switched on.
    override var acceptsFirstResponder: Bool { isEnabled && NSApp.isFullKeyboardAccessEnabled }
    override func keyDown(with e: NSEvent) {
        if e.charactersIgnoringModifiers == " " || e.keyCode == 36 { onPress?() } else { super.keyDown(with: e) }
    }
    override func drawFocusRingMask() { NSBezierPath.rounded(bounds.insetBy(dx: 1, dy: 1), cornerRadius).fill() }
    override var focusRingMaskBounds: NSRect { bounds }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onPress?()
        return true
    }

    override func draw(_ dirty: NSRect) {
        if showsBackground {
            let p = NSBezierPath.rounded(bounds.insetBy(dx: 1, dy: 1), cornerRadius)
            if isOn {
                Theme.chosen.setFill(); p.fill()
                Theme.chosenEdge.setStroke(); p.lineWidth = 1.5; p.stroke()
            } else if isPressed { Theme.press.setFill(); p.fill() }
            else if isHovered { Theme.hover.setFill(); p.fill() }
        }
        NSGraphicsContext.saveGraphicsState()
        if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.35) }
        content?(bounds, self)
        NSGraphicsContext.restoreGraphicsState()
    }
}

extension Tile {
    /// Picture on top, name underneath.
    static func stacked(id: String, title: String, help: String? = nil, role: NSAccessibility.Role = .button, fontSize: CGFloat = 11,
                        _ picture: @escaping (CGRect, Tile) -> Void) -> Tile {
        let t = Tile(id: id, title: title, help: help, role: role)
        t.content = { r, t in
            let label = fontSize + 7
            picture(CGRect(x: r.minX, y: r.minY + 5, width: r.width, height: r.height - label - 7), t)
            Theme.draw(t.title, font: Theme.font(fontSize, t.isOn ? .bold : .semibold), color: Theme.ink,
                       in: CGRect(x: r.minX + 2, y: r.maxY - label - 2, width: r.width - 4, height: label))
        }
        return t
    }

    /// Symbol and name side by side.
    static func bar(id: String, symbol: String, title: String, help: String? = nil) -> Tile {
        let t = Tile(id: id, title: title, help: help)
        let image = Theme.symbol(symbol, 15)
        t.content = { r, t in
            if r.width < t.barWidth - 1 { Theme.draw(symbol: image, color: Theme.ink, in: r); return }
            Theme.draw(symbol: image, color: Theme.ink, in: CGRect(x: r.minX + 8, y: r.minY, width: 22, height: r.height))
            Theme.draw(t.title, font: Theme.font(13), color: Theme.ink, in: CGRect(x: r.minX + 34, y: r.minY, width: r.width - 40, height: r.height), align: .left)
        }
        return t
    }

    var barWidth: CGFloat { Theme.width(title, Theme.font(13)) + 46 }

    static func symbol(id: String, symbol: String, title: String, size: CGFloat = 13, help: String? = nil) -> Tile {
        let t = Tile(id: id, title: title, help: help)
        let image = Theme.symbol(symbol, size, .bold)
        t.content = { r, _ in Theme.draw(symbol: image, color: Theme.ink, in: r) }
        return t
    }
}

/// A slider shaped like a wedge, thin on the left and thick on the right, so its meaning is visible.
final class SizeSlider: NSView {
    var onChange: ((CGFloat) -> Void)?
    var minValue: CGFloat = 1
    var maxValue: CGFloat = 100
    var value: CGFloat = 10 { didSet { if value != oldValue { needsDisplay = true; setAccessibilityValue(NSNumber(value: Double(value))) } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = NSUserInterfaceItemIdentifier("size")
        toolTip = "\(L("option.size"))  [  ]"
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(L("option.size"))
        setAccessibilityIdentifier("size")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private var track: CGRect { CGRect(x: 14, y: 27, width: bounds.width - 28, height: 20) }
    // Equal steps multiply the size, so small sizes are as easy to hit as large ones.
    private var position: CGFloat { maxValue > minValue ? log(max(value, minValue) / minValue) / log(maxValue / minValue) : 0 }

    /// Where the knob sits for a given size, in this view's coordinates.
    func knobPoint(for v: CGFloat) -> CGPoint {
        CGPoint(x: track.minX + track.width * log(max(v, minValue) / minValue) / log(maxValue / minValue), y: track.midY)
    }

    private func follow(_ e: NSEvent) {
        let x = convert(e.locationInWindow, from: nil).x
        let t = min(max((x - track.minX) / track.width, 0), 1)
        let v = (minValue * pow(maxValue / minValue, t)).rounded()
        value = v
        onChange?(v)
    }

    override func mouseDown(with e: NSEvent) { follow(e) }
    override func mouseDragged(with e: NSEvent) { follow(e) }
    override func scrollWheel(with e: NSEvent) {
        let step = e.scrollingDeltaY == 0 ? -e.scrollingDeltaX : e.scrollingDeltaY
        guard step != 0 else { return }
        nudge(step > 0 ? 1 : -1)
    }

    private func nudge(_ d: CGFloat) {
        value = min(max(value + d * max(1, (value * 0.06).rounded()), minValue), maxValue)
        onChange?(value)
    }

    override func accessibilityPerformIncrement() -> Bool { nudge(1); return true }
    override func accessibilityPerformDecrement() -> Bool { nudge(-1); return true }

    override func draw(_ dirty: NSRect) {
        let t = track, knobX = t.minX + t.width * position
        Theme.draw(L("option.size"), font: Theme.font(11), color: Theme.softInk, in: CGRect(x: 14, y: 6, width: bounds.width - 70, height: 14), align: .left)
        Theme.draw("\(Int(value))", font: Theme.font(12, .bold), color: Theme.ink, in: CGRect(x: bounds.width - 64, y: 6, width: 50, height: 14), align: .right)

        let wedge = NSBezierPath()
        wedge.move(to: CGPoint(x: t.minX, y: t.midY - 1.5))
        wedge.line(to: CGPoint(x: t.maxX - 7, y: t.midY - 7))
        wedge.appendArc(withCenter: CGPoint(x: t.maxX - 7, y: t.midY), radius: 7, startAngle: -90, endAngle: 90)
        wedge.line(to: CGPoint(x: t.minX, y: t.midY + 1.5))
        wedge.appendArc(withCenter: CGPoint(x: t.minX, y: t.midY), radius: 1.5, startAngle: 90, endAngle: 270)
        wedge.close()
        Theme.press.setFill(); wedge.fill()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: CGRect(x: t.minX - 4, y: t.minY, width: knobX - t.minX + 4, height: t.height)).addClip()
        Theme.chosenEdge.setFill(); wedge.fill()
        NSGraphicsContext.restoreGraphicsState()

        let knob = NSBezierPath(ovalIn: CGRect(x: knobX - 10, y: t.midY - 10, width: 20, height: 20))
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowBlurRadius = 3; sh.shadowOffset = CGSize(width: 0, height: -1); sh.shadowColor = .black.withAlphaComponent(0.28); sh.set()
        NSColor.white.setFill(); knob.fill()
        NSGraphicsContext.restoreGraphicsState()
        Theme.chosenEdge.setStroke(); knob.lineWidth = 2.5; knob.stroke()
    }
}
