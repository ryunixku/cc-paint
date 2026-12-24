import Foundation
import PixelCore

/// Reads and writes Windows bitmaps (.bmp) without help from the system, so the bytes are exactly
/// what Windows Paint writes and expects.
public enum WindowsBitmap {
    public enum Failure: Error { case notABitmap, damaged, unsupported, tooLarge }

    // MARK: Writing

    /// A 24-bit bitmap: 14-byte file header, 40-byte info header, rows bottom to top, padded to 4 bytes.
    /// This is the layout Windows Paint itself uses for "24-bit Bitmap".
    public static func encode(_ r: Raster, dpi: Double = 96) -> Data {
        let rowBytes = (r.width * 3 + 3) & ~3
        let imageBytes = rowBytes * r.height
        var d = Data(count: 54 + imageBytes)
        d.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            func put16(_ v: UInt16, _ at: Int) { raw.storeBytes(of: v.littleEndian, toByteOffset: at, as: UInt16.self) }
            func put32(_ v: UInt32, _ at: Int) {
                put16(UInt16(v & 0xFFFF), at); put16(UInt16(v >> 16), at + 2)
            }
            raw[0] = 0x42; raw[1] = 0x4D                        // "BM"
            put32(UInt32(54 + imageBytes), 2)
            put32(54, 10)                                       // where the pixels start
            put32(40, 14)                                       // BITMAPINFOHEADER
            put32(UInt32(r.width), 18)
            put32(UInt32(r.height), 22)                         // positive height = bottom row first
            put16(1, 26); put16(24, 28)
            put32(0, 30)                                        // BI_RGB, no compression
            put32(UInt32(imageBytes), 34)
            let perMeter = UInt32(min(max(dpi, 1), 10_000) / 0.0254)
            put32(perMeter, 38); put32(perMeter, 42)
            let out = raw.baseAddress!.assumingMemoryBound(to: UInt8.self) + 54
            for y in 0..<r.height {
                pc_pack_bgr24(r.row(r.height - 1 - y), out + y * rowBytes, Int32(r.width))
            }
        }
        return d
    }

    // MARK: Reading

    public struct Picture {
        public let raster: Raster
        public let dpi: Double?
        public let hasTransparency: Bool
        public let bitsPerPixel: Int
    }

    private struct Reader {
        let b: UnsafeRawBufferPointer
        func u8(_ i: Int) throws -> Int { guard i >= 0, i < b.count else { throw Failure.damaged }; return Int(b[i]) }
        func u16(_ i: Int) throws -> Int { try u8(i) | (try u8(i + 1)) << 8 }
        func u32(_ i: Int) throws -> Int { try u16(i) | (try u16(i + 2)) << 16 }
        func i32(_ i: Int) throws -> Int { Int(Int32(truncatingIfNeeded: try u32(i))) }
    }

    /// Understands every kind of bitmap Windows Paint has ever written (1, 4, 8 and 24 bits), and the
    /// other common ones too: 16 and 32 bits, run-length compressed, OS/2 headers, top-down rows.
    public static func decode(_ data: Data) throws -> Picture {
        try data.withUnsafeBytes { raw in try decode(Reader(b: raw)) }
    }

    private static func decode(_ f: Reader) throws -> Picture {
        guard f.b.count >= 26, f.b[0] == 0x42, f.b[1] == 0x4D else { throw Failure.notABitmap }
        var pixelStart = try f.u32(10)
        let header = try f.u32(14)
        let w: Int, rawHeight: Int, bits: Int
        var compression = 0, colorsUsed = 0
        var dpi: Double?
        let paletteEntry: Int
        if header == 12 {
            w = try f.u16(18); rawHeight = Int(Int16(truncatingIfNeeded: try f.u16(20))); bits = try f.u16(24)
            paletteEntry = 3
        } else if header >= 16 && header <= 1024 {
            w = try f.i32(18); rawHeight = try f.i32(22); bits = try f.u16(28)
            compression = header >= 20 ? try f.u32(30) : 0
            if header >= 32 {
                let ppm = try f.i32(38)
                if ppm > 0 { dpi = Double(ppm) * 0.0254 }
            }
            colorsUsed = header >= 36 ? try f.u32(46) : 0
            paletteEntry = 4
        } else {
            throw Failure.damaged
        }
        let topDown = rawHeight < 0, h = abs(rawHeight)
        guard w > 0, h > 0 else { throw Failure.damaged }
        guard w <= Raster.maxSide, h <= Raster.maxSide, w * h <= Raster.maxPixels else { throw Failure.tooLarge }
        guard [1, 2, 4, 8, 16, 24, 32].contains(bits) else { throw Failure.unsupported }

        // Channel layout for 16 and 32 bits.
        var masks: [UInt32] = bits == 16 ? [0x7C00, 0x03E0, 0x001F, 0] : [0xFF0000, 0x00FF00, 0x0000FF, 0]
        var masksAfterHeader = 0
        if (compression == 3 || compression == 6) && (bits == 16 || bits == 32) {
            let withAlpha = compression == 6 || header >= 56
            for i in 0..<(withAlpha ? 4 : 3) { masks[i] = UInt32(truncatingIfNeeded: try f.u32(54 + i * 4)) }
            if header == 40 { masksAfterHeader = withAlpha ? 16 : 12 }
        } else if ![0, 1, 2].contains(compression) {
            throw Failure.unsupported                             // embedded JPEG or PNG: let the system try
        }

        // Palette.
        var palette: [UInt32] = []
        if bits <= 8 {
            let start = 14 + header + masksAfterHeader
            var n = 1 << bits
            if colorsUsed > 0 { n = min(n, colorsUsed) }
            if pixelStart > start { n = min(n, (pixelStart - start) / paletteEntry) }
            palette = Array(repeating: 0xFF00_0000, count: 1 << bits)
            for i in 0..<max(0, n) {
                let o = start + i * paletteEntry
                guard o + 2 < f.b.count else { break }
                palette[i] = 0xFF00_0000 | UInt32(f.b[o + 2]) << 16 | UInt32(f.b[o + 1]) << 8 | UInt32(f.b[o])
            }
        }
        if pixelStart < 14 + header || pixelStart >= f.b.count { pixelStart = 14 + header + masksAfterHeader + palette.count * paletteEntry }

        let r = Raster(width: w, height: h, fill: .white)
        func line(_ y: Int) -> UnsafeMutablePointer<UInt32> { r.row(topDown ? y : h - 1 - y) }

        if compression == 1 || compression == 2 {
            guard bits == (compression == 1 ? 8 : 4) else { throw Failure.damaged }
            // Pixels a compressed file skips over take the first palette colour, as Windows does.
            r.fill(PixelColor(bgra: palette[0]))
            unpackRuns(f.b, from: pixelStart, bits: bits, w: w, h: h, palette: palette, line: line)
            return Picture(raster: r, dpi: dpi, hasTransparency: false, bitsPerPixel: bits)
        }

        let rowBytes = (w * bits + 31) / 32 * 4
        var transparent = false
        func channel(_ m: UInt32) -> (shift: UInt32, max: UInt32) {
            m == 0 ? (0, 0) : (UInt32(m.trailingZeroBitCount), m >> UInt32(m.trailingZeroBitCount))
        }
        let ch = masks.map(channel)
        let plain32 = bits == 32 && masks[0] == 0xFF0000 && masks[1] == 0xFF00 && masks[2] == 0xFF && masks[3] == 0
        // A row or two missing at the end is common in the wild: keep what is there.
        for y in 0..<h {
            let o = pixelStart + y * rowBytes
            guard o + rowBytes <= f.b.count || (y > 0 && o < f.b.count) else {
                if y == 0 { throw Failure.damaged }
                break
            }
            let out = line(y), have = f.b.count - o
            switch bits {
            case 1, 2, 4, 8:
                let mask = (1 << bits) - 1
                for x in 0..<w {
                    let bit = x * bits, i = bit >> 3
                    if i >= have { break }
                    out[x] = palette[Int(f.b[o + i]) >> (8 - bits - (bit & 7)) & mask]
                }
            case 24:
                for x in 0..<w {
                    let i = o + x * 3
                    if x * 3 + 2 >= have { break }
                    out[x] = 0xFF00_0000 | UInt32(f.b[i + 2]) << 16 | UInt32(f.b[i + 1]) << 8 | UInt32(f.b[i])
                }
            default:
                let n = bits / 8
                for x in 0..<w {
                    let i = o + x * n
                    if x * n + n > have { break }
                    var v = UInt32(f.b[i]) | UInt32(f.b[i + 1]) << 8
                    if n == 4 { v |= UInt32(f.b[i + 2]) << 16 | UInt32(f.b[i + 3]) << 24 }
                    if plain32 { out[x] = v | 0xFF00_0000; continue }       // the fourth byte means nothing here
                    func scaled(_ k: Int) -> UInt32 {
                        // 64-bit maths: a damaged file may claim absurdly wide channels.
                        UInt32((UInt64((v & masks[k]) >> ch[k].shift) * 255 + UInt64(ch[k].max / 2)) / UInt64(ch[k].max))
                    }
                    let a: UInt32 = ch[3].max > 0 ? scaled(3) : 255
                    if a != 255 { transparent = true }
                    var px = a << 24
                    for k in 0..<3 where ch[k].max > 0 {
                        px |= ((scaled(k) * a + 127) / 255) << UInt32(16 - k * 8)
                    }
                    out[x] = px
                }
            }
        }
        if transparent {
            // Some programs write an alpha channel that is zero everywhere. That is not a see-through picture.
            var any: UInt32 = 0
            for y in 0..<h { let p = r.row(y); for x in 0..<w { any |= p[x] } }
            if any >> 24 == 0 {
                masks[3] = 0
                return try decodeIgnoringAlpha(f, r, pixelStart, rowBytes, bits, masks, line, dpi)
            }
        }
        return Picture(raster: r, dpi: dpi, hasTransparency: transparent, bitsPerPixel: bits)
    }

    private static func decodeIgnoringAlpha(_ f: Reader, _ r: Raster, _ start: Int, _ rowBytes: Int, _ bits: Int, _ masks: [UInt32],
                                            _ line: (Int) -> UnsafeMutablePointer<UInt32>, _ dpi: Double?) throws -> Picture {
        let n = bits / 8
        for y in 0..<r.height {
            let o = start + y * rowBytes, out = line(y)
            guard o + rowBytes <= f.b.count else { break }
            for x in 0..<r.width {
                var v: UInt32 = 0
                for k in 0..<n { v |= UInt32(f.b[o + x * n + k]) << UInt32(k * 8) }
                var c: UInt32 = 0xFF00_0000
                for k in 0..<3 where masks[k] != 0 {
                    let s = UInt32(masks[k].trailingZeroBitCount), m = masks[k] >> s
                    let scaled = UInt32((UInt64((v & masks[k]) >> s) * 255 + UInt64(m / 2)) / UInt64(m))
                    c |= scaled << UInt32(16 - k * 8)
                }
                out[x] = c
            }
        }
        return Picture(raster: r, dpi: dpi, hasTransparency: false, bitsPerPixel: bits)
    }

    /// Run-length encoding, 8 or 4 bits per pixel.
    private static func unpackRuns(_ b: UnsafeRawBufferPointer, from start: Int, bits: Int, w: Int, h: Int, palette: [UInt32],
                                   line: (Int) -> UnsafeMutablePointer<UInt32>) {
        var i = start, x = 0, y = 0
        func put(_ index: Int) {
            if x < w && y < h { line(y)[x] = palette[min(index, palette.count - 1)] }
            x += 1
        }
        while i + 1 < b.count && y < h {
            let n = Int(b[i]), v = Int(b[i + 1])
            i += 2
            if n > 0 {
                for k in 0..<n { put(bits == 8 ? v : (k % 2 == 0 ? v >> 4 : v & 15)) }
            } else if v == 0 {
                x = 0; y += 1
            } else if v == 1 {
                return
            } else if v == 2 {
                guard i + 1 < b.count else { return }
                x += Int(b[i]); y += Int(b[i + 1]); i += 2
            } else {
                let bytes = bits == 8 ? v : (v + 1) / 2
                guard i + bytes <= b.count else { return }
                for k in 0..<v { put(bits == 8 ? Int(b[i + k]) : (k % 2 == 0 ? Int(b[i + k / 2]) >> 4 : Int(b[i + k / 2]) & 15)) }
                i += (bytes + 1) & ~1
            }
        }
    }
}
