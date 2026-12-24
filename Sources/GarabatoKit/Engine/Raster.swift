import AppKit
import PixelCore

// MARK: - Integer rectangles

public typealias IRect = PCRect

extension PCRect: @retroactive Equatable {
    public static let empty = PCRect(x0: 0, y0: 0, x1: 0, y1: 0)

    public static func == (a: PCRect, b: PCRect) -> Bool {
        a.x0 == b.x0 && a.y0 == b.y0 && a.x1 == b.x1 && a.y1 == b.y1
    }

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.init(x0: Int32(clamping: x), y0: Int32(clamping: y),
                  x1: Int32(clamping: x + max(0, width)), y1: Int32(clamping: y + max(0, height)))
    }

    /// The smallest whole-pixel rectangle that contains `r`. Safe for infinite or invalid input.
    public init(covering r: CGRect) {
        guard !r.isNull, r.minX.isFinite, r.minY.isFinite, r.maxX.isFinite, r.maxY.isFinite else { self = .empty; return }
        let limit: CGFloat = 1_000_000
        func c(_ v: CGFloat) -> Int32 { Int32(min(max(v, -limit), limit)) }
        self.init(x0: c(r.minX.rounded(.down)), y0: c(r.minY.rounded(.down)),
                  x1: c(r.maxX.rounded(.up)), y1: c(r.maxY.rounded(.up)))
    }

    public var isEmpty: Bool { x1 <= x0 || y1 <= y0 }
    public var width: Int { max(0, Int(x1) - Int(x0)) }
    public var height: Int { max(0, Int(y1) - Int(y0)) }
    public var cgRect: CGRect { CGRect(x: Int(x0), y: Int(y0), width: width, height: height) }

    public func union(_ o: PCRect) -> PCRect {
        if isEmpty { return o }
        if o.isEmpty { return self }
        return PCRect(x0: min(x0, o.x0), y0: min(y0, o.y0), x1: max(x1, o.x1), y1: max(y1, o.y1))
    }

    public func intersection(_ o: PCRect) -> PCRect {
        let r = PCRect(x0: max(x0, o.x0), y0: max(y0, o.y0), x1: min(x1, o.x1), y1: min(y1, o.y1))
        return r.isEmpty ? .empty : r
    }

    public func insetBy(_ d: Int) -> PCRect {
        PCRect(x0: x0 + Int32(d), y0: y0 + Int32(d), x1: x1 - Int32(d), y1: y1 - Int32(d))
    }
}

// MARK: - Colour

/// A solid sRGB colour, stored the way the pixel buffers store it.
public struct PixelColor: Hashable, Codable {
    public var r, g, b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) { self.r = r; self.g = g; self.b = b }
    public init(hex: UInt32) { self.init(r: UInt8(hex >> 16 & 0xFF), g: UInt8(hex >> 8 & 0xFF), b: UInt8(hex & 0xFF)) }
    public init(bgra v: UInt32) { self.init(hex: v & 0xFF_FFFF) }

    public init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }

    public init(_ color: NSColor) {
        let c = color.usingColorSpace(.sRGB) ?? .black
        func u(_ v: CGFloat) -> UInt8 { UInt8(min(max(v * 255, 0), 255).rounded()) }
        self.init(r: u(c.redComponent), g: u(c.greenComponent), b: u(c.blueComponent))
    }

    public init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        // Plain HSB to sRGB, independent of any system colour conversion.
        let h = (hue - hue.rounded(.down)) * 6, i = Int(h) % 6, f = h - CGFloat(Int(h))
        let p = brightness * (1 - saturation), q = brightness * (1 - saturation * f), t = brightness * (1 - saturation * (1 - f))
        let (r, g, b): (CGFloat, CGFloat, CGFloat)
        switch i {
        case 0: (r, g, b) = (brightness, t, p)
        case 1: (r, g, b) = (q, brightness, p)
        case 2: (r, g, b) = (p, brightness, t)
        case 3: (r, g, b) = (p, q, brightness)
        case 4: (r, g, b) = (t, p, brightness)
        default: (r, g, b) = (brightness, p, q)
        }
        func u(_ v: CGFloat) -> UInt8 { UInt8(min(max(v * 255, 0), 255).rounded()) }
        self.init(r: u(r), g: u(g), b: u(b))
    }

    public static let white = PixelColor(hex: 0xFFFFFF)
    public static let black = PixelColor(hex: 0x000000)

    public var bgra: UInt32 { 0xFF00_0000 | UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b) }
    public var hexString: String { String(format: "#%02X%02X%02X", r, g, b) }
    public var nsColor: NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
    public var cgColor: CGColor { CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }

    /// How bright the colour looks, 0...1.
    public var luminance: CGFloat { (0.299 * CGFloat(r) + 0.587 * CGFloat(g) + 0.114 * CGFloat(b)) / 255 }

    public var hsb: (h: CGFloat, s: CGFloat, b: CGFloat) {
        let rf = CGFloat(r) / 255, gf = CGFloat(g) / 255, bf = CGFloat(b) / 255
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf), d = mx - mn
        var h: CGFloat = 0
        if d > 0 {
            if mx == rf { h = ((gf - bf) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == gf { h = (bf - rf) / d + 2 }
            else { h = (rf - gf) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, mx > 0 ? d / mx : 0, mx)
    }

    public func mixed(with o: PixelColor, _ t: CGFloat) -> PixelColor {
        func m(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8(min(max(CGFloat(a) + (CGFloat(b) - CGFloat(a)) * t, 0), 255).rounded()) }
        return PixelColor(r: m(r, o.r), g: m(g, o.g), b: m(b, o.b))
    }
}

// MARK: - Pixel buffer

/// A block of BGRA pixels with the origin at the top left.
public final class Raster {
    public static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// Limits that keep every picture inside what graphics hardware and Windows Paint can handle.
    public static let maxSide = 16_384
    public static let maxPixels = 120_000_000

    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let base: UnsafeMutableRawPointer
    public var byteCount: Int { bytesPerRow * height }
    public var bounds: IRect { IRect(x: 0, y: 0, width: width, height: height) }

    public init(width: Int, height: Int, fill: PixelColor? = .white) {
        self.width = min(max(1, width), Raster.maxSide)
        self.height = min(max(1, height), Raster.maxSide)
        bytesPerRow = (self.width * 4 + 63) & ~63
        base = UnsafeMutableRawPointer(UnsafeMutablePointer<UInt8>.cleared(bytesPerRow * self.height))
        if let fill { self.fill(fill) }
    }

    deinit { free(base) }

    public var pixels: UnsafeMutablePointer<UInt32> { base.assumingMemoryBound(to: UInt32.self) }

    public func row(_ y: Int) -> UnsafeMutablePointer<UInt32> {
        base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt32.self)
    }

    public subscript(x: Int, y: Int) -> UInt32 {
        get { x >= 0 && y >= 0 && x < width && y < height ? row(y)[x] : 0 }
        set { if x >= 0 && y >= 0 && x < width && y < height { row(y)[x] = newValue } }
    }

    public func color(at x: Int, _ y: Int) -> PixelColor { PixelColor(bgra: self[x, y]) }

    public func fill(_ color: PixelColor, in rect: IRect? = nil) {
        let r = (rect ?? bounds).intersection(bounds)
        guard !r.isEmpty else { return }
        var v = color.bgra
        for y in Int(r.y0)..<Int(r.y1) { memset_pattern4(row(y) + Int(r.x0), &v, r.width * 4) }
    }

    /// The page is always solid paper. The system's drawing routines sometimes round 255 down to 254, so say it again.
    func makeSolid(in rect: IRect? = nil) {
        let r = (rect ?? bounds).intersection(bounds)
        if !r.isEmpty { pc_make_solid(pixels, Int32(bytesPerRow), r) }
    }

    public func copy() -> Raster {
        let c = Raster(width: width, height: height, fill: nil)
        memcpy(c.base, base, byteCount)
        return c
    }

    /// Copies pixels between two buffers of the same size.
    func copyPixels(from o: Raster, in rect: IRect) {
        precondition(o.width == width && o.height == height)
        let r = rect.intersection(bounds)
        guard !r.isEmpty else { return }
        for y in Int(r.y0)..<Int(r.y1) { memcpy(row(y) + Int(r.x0), o.row(y) + Int(r.x0), r.width * 4) }
    }

    /// A drawing context on these pixels, with the origin at the top left and y growing downwards.
    public private(set) lazy var context: CGContext = {
        let c = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                          space: Raster.colorSpace, bitmapInfo: Raster.bitmapInfo)!
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.setShouldSmoothFonts(false)
        c.interpolationQuality = .high
        return c
    }()

    /// An independent image of the pixels, or of a part of them.
    public func makeImage(_ rect: IRect? = nil) -> CGImage {
        let r = (rect ?? bounds).intersection(bounds)
        let w = max(1, r.width), h = max(1, r.height)
        let data = NSMutableData(length: w * h * 4)!
        if !r.isEmpty {
            for y in 0..<h { memcpy(data.mutableBytes + y * w * 4, row(Int(r.y0) + y) + Int(r.x0), w * 4) }
        }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: Raster.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: Raster.bitmapInfo),
                       provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    /// Like `makeImage`, but marked as having no transparency, so saved files do not carry an alpha channel.
    public func makeOpaqueImage() -> CGImage {
        let data = Data(bytes: base, count: byteCount) as CFData
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                       space: Raster.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: CGDataProvider(data: data)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }

    public convenience init(image: CGImage, width: Int? = nil, height: Int? = nil) {
        self.init(width: width ?? image.width, height: height ?? image.height, fill: nil)
        context.drawUpright(image, in: CGRect(x: 0, y: 0, width: self.width, height: self.height))
    }
}

extension CGContext {
    /// Draws an image the right way up in a context whose y axis points down.
    public func drawUpright(_ image: CGImage, in r: CGRect) {
        saveGState()
        translateBy(x: r.minX, y: r.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        restoreGState()
    }
}

extension UnsafeMutablePointer {
    /// Zeroed memory that only starts to cost anything where it is really used. Release it with `free`.
    static func cleared(_ count: Int) -> UnsafeMutablePointer {
        guard let p = calloc(max(1, count), MemoryLayout<Pointee>.stride) else { fatalError("out of memory") }
        return p.bindMemory(to: Pointee.self, capacity: max(1, count))
    }
}
