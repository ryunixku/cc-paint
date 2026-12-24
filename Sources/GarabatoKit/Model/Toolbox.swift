import AppKit

public enum ToolKind: String, CaseIterable, Codable {
    case brush, pencil, eraser, fill, shapes, text, stickers, select, picker, zoom

    /// Single-key shortcut, shown in the tooltip.
    public var key: String {
        switch self {
        case .brush: return "b"
        case .pencil: return "p"
        case .eraser: return "e"
        case .fill: return "f"
        case .shapes: return "s"
        case .text: return "t"
        case .stickers: return "k"
        case .select: return "v"
        case .picker: return "i"
        case .zoom: return "z"
        }
    }

    public var title: String { L("tool.\(rawValue)") }
    public var hint: String { L("hint.\(rawValue)") }
}

public enum SelectShape: String, Codable { case box, lasso }

/// Everything the user has picked: tool, colours, sizes and options. Shared by all windows and
/// remembered between launches.
public final class Toolbox {
    /// What was chosen just now. It is this precise because several windows share the toolbox:
    /// something unfinished takes over only that, not everything else that was chosen in another window.
    public enum Change {
        case tool, size
        case color1, color2, bothColors
        /// What the palette shows: which of the two colours it changes, and the ones used lately.
        case palette
        case shape, shapePaint, sticker, seeThrough
        case font, bold, italic, underline, textBackground
        case otherOption

        var isColor: Bool { [.color1, .color2, .bothColors, .palette].contains(self) }
        var isOption: Bool { !isColor && self != .tool && self != .size }
    }

    public static let shared = Toolbox(defaults: isTesting ? nil : .standard)

    /// Where the choices are remembered until next time.
    private let defaults: UserDefaults?
    private var observers: [(owner: () -> AnyObject?, call: (Change) -> Void)] = []

    public private(set) var tool: ToolKind = .brush
    /// The tool to return to after picking a colour.
    public private(set) var previousTool: ToolKind = .brush

    public var brush: BrushKind { didSet { store("brush", brush.rawValue); send(.otherOption) } }
    public var pencil: BrushKind { didSet { store("pencil", pencil.rawValue); send(.otherOption) } }
    public var mirror: MirrorMode = .off { didSet { send(.otherOption) } }
    public var steady: Bool { didSet { store("steady", steady); send(.otherOption) } }

    public var fillStyle: FillStyle { didSet { store("fillStyle", fillStyle.rawValue); send(.otherOption) } }
    public var stopAtGaps: Bool { didSet { store("stopAtGaps", stopAtGaps); send(.otherOption) } }

    public var shape: ShapeKind { didSet { store("shape", shape.rawValue); send(.shape) } }
    public var shapePaint: ShapePaint { didSet { store("shapePaint", shapePaint.rawValue); send(.shapePaint) } }

    public var selectShape: SelectShape { didSet { store("selectShape", selectShape.rawValue); send(.otherOption) } }
    public var seeThrough: Bool { didSet { store("seeThrough", seeThrough); send(.seeThrough) } }

    public var sticker: String { didSet { store("sticker", sticker); send(.sticker) } }

    public var fontName: String { didSet { store("fontName", fontName); send(.font) } }
    public var bold: Bool { didSet { store("bold", bold); send(.bold) } }
    public var italic: Bool { didSet { store("italic", italic); send(.italic) } }
    public var underline: Bool { didSet { store("underline", underline); send(.underline) } }
    public var textBackground: Bool { didSet { store("textBackground", textBackground); send(.textBackground) } }

    public private(set) var color1: PixelColor
    public private(set) var color2: PixelColor
    /// Which of the two colours the palette changes.
    public var editsSecond = false { didSet { if oldValue != editsSecond { send(.palette) } } }
    public private(set) var recent: [PixelColor]

    private var sizes: [String: Double]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults?.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
        }
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults?.object(forKey: key) as? Bool ?? fallback }
        let b: BrushKind = value("brush", .paint), p: BrushKind = value("pencil", .pencil)
        brush = BrushKind.brushes.contains(b) ? b : .paint
        pencil = BrushKind.pencils.contains(p) ? p : .pencil
        steady = flag("steady", false)
        fillStyle = value("fillStyle", .solid)
        stopAtGaps = flag("stopAtGaps", true)
        shape = value("shape", .rectangle)
        shapePaint = value("shapePaint", .outline)
        selectShape = value("selectShape", .box)
        seeThrough = flag("seeThrough", false)
        sticker = defaults?.string(forKey: "sticker") ?? Sticker.all[0].id
        fontName = defaults?.string(forKey: "fontName") ?? TextFonts.friendly[0]
        bold = flag("bold", false); italic = flag("italic", false)
        underline = flag("underline", false); textBackground = flag("textBackground", false)
        color1 = defaults?.string(forKey: "color1").flatMap(PixelColor.init(hexString:)) ?? .black
        color2 = defaults?.string(forKey: "color2").flatMap(PixelColor.init(hexString:)) ?? PixelColor(hex: 0xFFD400)
        recent = (defaults?.stringArray(forKey: "recentColors") ?? []).compactMap(PixelColor.init(hexString:))
        sizes = defaults?.dictionary(forKey: "sizes") as? [String: Double] ?? [:]
    }

    private func store(_ key: String, _ value: Any) { defaults?.set(value, forKey: key) }

    // MARK: Watching for changes

    /// Calls back until `owner` goes away.
    public func observe(_ owner: AnyObject, _ call: @escaping (Change) -> Void) {
        observers.append(({ [weak owner] in owner }, call))
    }

    private func send(_ c: Change) {
        observers.removeAll { $0.owner() == nil }
        for o in observers { o.call(c) }
    }

    // MARK: Tool

    public func select(_ t: ToolKind) {
        guard t != tool else { return }
        if tool != .picker && tool != .zoom { previousTool = tool }
        tool = t
        send(.tool)
    }

    /// The brush behind the current tool, if it draws strokes.
    public var strokeBrush: BrushKind? {
        switch tool {
        case .brush: return brush
        case .pencil: return pencil
        case .eraser: return .eraser
        default: return nil
        }
    }

    // MARK: Size

    private struct SizeRange { let key: String, normal: CGFloat, min: CGFloat, max: CGFloat }

    private var range: SizeRange? {
        if let b = strokeBrush { return SizeRange(key: b.rawValue, normal: b.defaultSize, min: 1, max: b.maxSize) }
        switch tool {
        case .shapes: return SizeRange(key: "shapes", normal: 8, min: 1, max: 80)
        case .text: return SizeRange(key: "text", normal: 64, min: 10, max: 400)
        case .stickers: return SizeRange(key: "stickers", normal: 180, min: 24, max: 800)
        default: return nil
        }
    }

    public var hasSize: Bool { range != nil }
    public var minSize: CGFloat { range?.min ?? 1 }
    public var maxSize: CGFloat { range?.max ?? 1 }

    public var size: CGFloat {
        get {
            guard let r = range else { return 1 }
            return min(max(CGFloat(sizes[r.key] ?? Double(r.normal)), r.min), r.max)
        }
        set {
            guard let r = range, newValue.isFinite else { return }
            let v = min(max(newValue.rounded(), r.min), r.max)
            guard v != size else { return }
            sizes[r.key] = Double(v)
            store("sizes", sizes)
            send(.size)
        }
    }

    /// Bigger steps for bigger sizes, so [ and ] feel even across the whole range.
    public func stepSize(_ direction: Int) {
        let s = size, step = max(1, (s * 0.15).rounded())
        size = s + CGFloat(direction) * step
    }

    // MARK: Colour

    /// The colour the palette is currently changing.
    public var activeColor: PixelColor { editsSecond ? color2 : color1 }

    public func pick(_ c: PixelColor, second: Bool? = nil) {
        if second ?? editsSecond { color2 = c; store("color2", c.hexString); send(.color2) } else { color1 = c; store("color1", c.hexString); send(.color1) }
    }

    public func swapColors() {
        Swift.swap(&color1, &color2)
        store("color1", color1.hexString); store("color2", color2.hexString)
        send(.bothColors)
    }

    /// Keeps colours that are not in the palette within reach.
    public func remember(_ c: PixelColor) {
        guard !Palette.contains(c) else { return }
        recent.removeAll { $0 == c }
        recent.insert(c, at: 0)
        recent = Array(recent.prefix(6))
        store("recentColors", recent.map(\.hexString))
        send(.palette)
    }
}

/// The built-in colours. Each row is one colour as light, normal and dark, so shading is always one step sideways.
public enum Palette {
    public static let rows: [(name: String, colors: [PixelColor])] = [
        ("gray", [0xFFFFFF, 0xD3D8E0, 0x98A0AE]),
        ("black", [0x687082, 0x383E4C, 0x000000]),
        ("red", [0xFF8F8A, 0xE8202A, 0x960F1E]),
        ("orange", [0xFFBC80, 0xFF7A00, 0xB04600]),
        ("yellow", [0xFFF08A, 0xFFD000, 0xC48F00]),
        ("lime", [0xC8EE88, 0x7CC824, 0x47820E]),
        ("green", [0x8CE2A6, 0x14A44A, 0x0A592C]),
        ("teal", [0x9CEBE2, 0x12B5A5, 0x0A6660]),
        ("sky", [0xA6D9FF, 0x1C98EE, 0x0A5796]),
        ("blue", [0xA4B6FF, 0x2A4CE4, 0x15247A]),
        ("purple", [0xD8B6FF, 0x8A34DE, 0x4A1482]),
        ("pink", [0xFFB3DA, 0xEE3598, 0x960E5A]),
        ("skin", [0xFFE1C9, 0xF3BE96, 0xD6935C]),
        ("brown", [0xB26F3A, 0x7B4823, 0x46270F]),
    ].map { ($0.0, $0.1.map(PixelColor.init(hex:))) }

    private static let all = Set(rows.flatMap(\.colors))
    static func contains(_ c: PixelColor) -> Bool { all.contains(c) }
}

/// Typefaces that come with every Mac and look good in drawings and school work.
public enum TextFonts {
    public static let rounded = "Rounded"
    public static let friendly: [String] = {
        let wanted = ["Chalkboard SE", "Marker Felt", "Noteworthy", "Bradley Hand", "Comic Sans MS", "Arial", "Times New Roman",
                      "Georgia", "American Typewriter", "Futura", "Impact", "Chalkduster", "Courier New", "Snell Roundhand"]
        let have = Set(NSFontManager.shared.availableFontFamilies)
        return [rounded] + wanted.filter(have.contains)
    }()

    public static func font(_ name: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let m = NSFontManager.shared
        var f: NSFont
        if name == rounded {
            f = .systemFont(ofSize: size, weight: bold ? .heavy : .semibold)
            if let d = f.fontDescriptor.withDesign(.rounded), let r = NSFont(descriptor: d, size: size) { f = r }
        } else {
            f = m.font(withFamily: name, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: size)
                ?? NSFont(name: name, size: size) ?? .systemFont(ofSize: size)
        }
        if italic { f = m.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }
}
