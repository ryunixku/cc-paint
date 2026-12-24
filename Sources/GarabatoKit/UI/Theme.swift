import AppKit

/// Colours, type and measurements used across the interface.
enum Theme {
    static func dynamic(_ light: UInt32, _ dark: UInt32, _ la: CGFloat = 1, _ da: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? PixelColor(hex: dark).nsColor.withAlphaComponent(da)
                : PixelColor(hex: light).nsColor.withAlphaComponent(la)
        }
    }

    /// Panels around the page.
    static let panel = dynamic(0xF4F6FB, 0x262938)
    static let panelRaised = dynamic(0xFFFFFF, 0x323649)
    /// The desk the paper lies on. Neutral, so it does not change how colours look.
    static let desk = dynamic(0xCDD5E3, 0x15171F)
    static let ink = dynamic(0x2B2F4A, 0xE9ECF6)
    static let softInk = dynamic(0x59617D, 0xA9B1CB)
    static let line = dynamic(0x2B2F4A, 0xFFFFFF, 0.11, 0.10)
    static let hover = dynamic(0x2B2F4A, 0xFFFFFF, 0.07, 0.08)
    static let press = dynamic(0x2B2F4A, 0xFFFFFF, 0.14, 0.15)
    /// Sunny highlight for whatever is currently in use.
    static let chosen = dynamic(0xFFDB80, 0x6B5626)
    static let chosenEdge = dynamic(0xF2AE1B, 0xF2B93A)
    static let handle = PixelColor(hex: 0x3E7BF0).nsColor

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
        let f = NSFont.systemFont(ofSize: size, weight: weight)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
    }

    static func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }

    static func draw(_ text: String, font full: NSFont, color: NSColor, in r: CGRect, align: NSTextAlignment = .center) {
        // Slightly smaller letters are better than a word that is cut off.
        let k = r.width / max(1, width(text, full)), font = k < 1 && k > 0 ? NSFont(descriptor: full.fontDescriptor, size: full.pointSize * max(k * 0.985, 0.76)) ?? full : full
        let p = NSMutableParagraphStyle()
        p.alignment = align
        p.lineBreakMode = .byTruncatingTail
        let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
        let h = ceil(font.ascender - font.descender)
        s.draw(with: CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h + 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    static func width(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }

    /// Draws a symbol in one colour, centred in `r`.
    static func draw(symbol image: NSImage?, color: NSColor, in r: CGRect) {
        guard let image else { return }
        let s = image.size, box = CGRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height)
        let tinted = NSImage(size: s, flipped: false) { b in
            image.draw(in: b)
            color.set()
            b.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

extension NSView {
    var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension NSBezierPath {
    static func rounded(_ r: CGRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }
}
