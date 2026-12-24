import Compression
import Foundation
import PixelCore

/// Opens the ".paint" projects of Windows 11, which keep their layers apart. Here the layers are merged into one
/// picture, just as Windows Paint does when it saves a PNG. The project itself is never written to.
///
/// Microsoft has not published this format, but it follows public standards: the file is a HEIF container
/// (ISO/IEC 23008-12) with one uncompressed image (ISO/IEC 23001-17) per layer and an overlay that stacks them.
enum PaintProject {
    /// The file is a project, but uses something this reader does not know.
    struct Unsupported: Error {}

    /// Returns `nil` when the data is something else, such as a photo from a phone.
    static func decode(_ data: Data) throws -> Raster? {
        guard data.count > 16, data.dropFirst(4).starts(with: Array("ftyp".utf8)) else { return nil }
        guard let c = try? Container(data), c.kinds[c.primary] == "iovl" else { return nil }
        let layers = c.parts[c.primary] ?? []
        guard !layers.isEmpty, layers.allSatisfy({ c.kinds[$0] == "unci" }) else { return nil }
        return try stack(layers, in: c)
    }

    private static func stack(_ layers: [Int], in c: Container) throws -> Raster {
        var plan = Reader(try c.contents(of: c.primary))
        let version = try plan.uint(1), flags = try plan.uint(1)
        guard version == 0, flags < 2 else { throw Unsupported() }
        let n = flags == 1 ? 4 : 2
        let paper = try (0..<4).map { _ in try plan.uint(2) >> 8 }
        let width = try plan.uint(n), height = try plan.uint(n)
        try check(width, height)
        let offsets = try layers.map { _ in (x: try plan.int(n), y: try plan.int(n)) }

        let page = Raster(width: width, height: height)
        page.fill(PixelColor.white.mixed(with: PixelColor(r: UInt8(paper[0]), g: UInt8(paper[1]), b: UInt8(paper[2])), CGFloat(paper[3]) / 255), in: page.bounds)
        // The standard has a mark for pictures that should not be shown. It only means something when some layers lack it.
        let shown = layers.allSatisfy(c.hidden.contains) ? Set(layers) : Set(layers).subtracting(c.hidden)
        var work = 0
        for (id, at) in zip(layers, offsets) where shown.contains(id) {
            let l = try Layer(id, in: c)
            work += l.width * l.height
            guard work <= 8 * Raster.maxPixels else { throw PictureError.tooLarge }
            let pixels = try l.pixels()
            pixels.withUnsafeBytes {
                pc_lay_over(page.pixels, Int32(page.bytesPerRow), Int32(page.width), Int32(page.height),
                            $0.bindMemory(to: UInt32.self).baseAddress!, Int32(l.width), Int32(l.height), Int64(at.x), Int64(at.y))
            }
        }
        return page
    }

    private static func check(_ width: Int, _ height: Int) throws {
        guard width > 0, height > 0 else { throw Unsupported() }
        guard width <= Raster.maxSide, height <= Raster.maxSide, width * height <= Raster.maxPixels else { throw PictureError.tooLarge }
    }

    // MARK: One layer

    private struct Layer {
        let width: Int, height: Int
        private let data: Data
        private let packing: String?
        /// Where red, green, blue and alpha sit within one pixel.
        private var places: [Int?] = [nil, nil, nil, nil]
        private let pixelBytes: Int, rowBytes: Int

        init(_ id: Int, in c: Container) throws {
            data = try c.contents(of: id)
            let props = c.properties[id] ?? []
            /// `skipping` is the version and flags most kinds start with.
            func find(_ kind: String, skipping n: Int = 4) throws -> Reader? {
                guard var r = props.first(where: { $0.kind == kind })?.body else { return nil }
                try r.skip(n)
                return r
            }
            guard !props.contains(where: { ["irot", "imir", "clap"].contains($0.kind) }),
                  var size = try find("ispe"), var layout = try find("uncC"), var names = try find("cmpd", skipping: 0) else { throw Unsupported() }
            width = try size.uint(4); height = try size.uint(4)
            try PaintProject.check(width, height)

            if var p = try find("cmpC") {
                packing = try p.name()
                if p.left > 0, try p.uint(1) & 0x7F != 0 { throw Unsupported() }      // packed in separate pieces
            } else { packing = nil }

            let kinds = try (0..<(try names.count(4))).map { _ in try names.uint(2) }
            try layout.skip(4)
            let count = try layout.count(4)
            guard count == 3 || count == 4 else { throw Unsupported() }
            for i in 0..<count {
                let kind = try layout.uint(2), bits = try layout.uint(1) + 1, format = try layout.uint(1), align = try layout.uint(1)
                guard kinds.indices.contains(kind), bits == 8, format == 0, align == 0, (4...7).contains(kinds[kind]) else { throw Unsupported() }
                places[kinds[kind] - 4] = i
            }
            guard places[0] != nil, places[1] != nil, places[2] != nil else { throw Unsupported() }
            let sampling = try layout.uint(1), interleave = try layout.uint(1), block = try layout.uint(1)
            try layout.skip(1)
            let pixel = try layout.uint(4), row = try layout.uint(4)
            try layout.skip(4)
            let columns = try layout.uint(4), rows = try layout.uint(4)
            guard sampling == 0, interleave == 1, block == 0, columns == 0, rows == 0, pixel == 0 || (count...8).contains(pixel), row <= 65536 else { throw Unsupported() }
            pixelBytes = pixel == 0 ? count : pixel
            rowBytes = row == 0 ? width * pixelBytes : (width * pixelBytes + row - 1) / row * row
            guard rowBytes * height <= 4 * Raster.maxPixels + 1 << 24 else { throw PictureError.tooLarge }
        }

        /// The layer as BGRA pixels.
        func pixels() throws -> [UInt8] {
            var raw = [UInt8](repeating: 0, count: rowBytes * height)
            let packed: Data
            switch packing {
            case nil: packed = data
            case "defl": packed = data
            case "zlib": packed = data.dropFirst(2)
            default: throw Unsupported()
            }
            let got = raw.withUnsafeMutableBytes { out in
                packed.withUnsafeBytes { src -> Int in
                    guard let s = src.baseAddress, let d = out.baseAddress else { return 0 }
                    if packing == nil { let n = min(src.count, out.count); memcpy(d, s, n); return n }
                    return compression_decode_buffer(d.assumingMemoryBound(to: UInt8.self), out.count, s.assumingMemoryBound(to: UInt8.self), src.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard got == raw.count else { throw Unsupported() }
            if places == [2, 1, 0, 3] && pixelBytes == 4 && rowBytes == width * 4 { return raw }

            let (r, g, b, a) = (places[0]!, places[1]!, places[2]!, places[3])
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let i = y * rowBytes + x * pixelBytes, o = (y * width + x) * 4
                    out[o] = raw[i + b]; out[o + 1] = raw[i + g]; out[o + 2] = raw[i + r]
                    if let a { out[o + 3] = raw[i + a] }
                }
            }
            return out
        }
    }

    // MARK: The container

    private struct Container {
        private(set) var primary = 0
        /// Four-letter kind of each item.
        private(set) var kinds: [Int: String] = [:]
        private(set) var hidden: Set<Int> = []
        /// The items each item is made of, bottom layer first.
        private(set) var parts: [Int: [Int]] = [:]
        private(set) var properties: [Int: [(kind: String, body: Reader)]] = [:]
        private var places: [Int: (method: Int, pieces: [(from: Int, length: Int)])] = [:]
        private var inside = Data()
        private let file: Data

        init(_ data: Data) throws {
            file = data
            var top = Reader(data)
            guard var meta = try top.boxes().first(where: { $0.kind == "meta" })?.body else { throw Unsupported() }
            try meta.skip(4)
            for (kind, body) in try meta.boxes() {
                var b = body
                switch kind {
                case "pitm":
                    let v = try b.version()
                    primary = try b.uint(v == 0 ? 2 : 4)
                case "iinf":
                    let v = try b.version()
                    _ = try b.uint(v == 0 ? 2 : 4)
                    for (_, entry) in try b.boxes() {
                        var e = entry
                        let v = try e.uint(1), flags = try e.uint(3)
                        guard v >= 2 else { continue }
                        let id = try e.uint(v == 2 ? 2 : 4)
                        try e.skip(2)
                        kinds[id] = try e.name()
                        if flags & 1 == 1 { hidden.insert(id) }
                    }
                case "iloc": try readPlaces(&b)
                case "iprp": try readProperties(&b)
                case "iref":
                    let n = try b.version() == 0 ? 2 : 4
                    for (kind, body) in try b.boxes() where kind == "dimg" {
                        var r = body
                        let from = try r.uint(n)
                        parts[from] = try (0..<(try r.count(2))).map { _ in try r.uint(n) }
                    }
                case "idat": inside = b.rest
                default: break
                }
            }
        }

        private mutating func readPlaces(_ b: inout Reader) throws {
            let v = try b.version(), sizes = try b.uint(1), more = try b.uint(1)
            let (offsetSize, lengthSize, baseSize, indexSize) = (sizes >> 4, sizes & 15, more >> 4, v == 0 ? 0 : more & 15)
            for _ in 0..<(try b.count(v < 2 ? 2 : 4)) {
                let id = try b.uint(v < 2 ? 2 : 4), method = v == 0 ? 0 : try b.uint(2) & 15
                guard try b.uint(2) == 0 else { throw Unsupported() }                 // kept in another file
                let base = try b.uint(baseSize)
                places[id] = (method, try (0..<(try b.count(2))).map { _ in
                    try b.skip(indexSize)
                    let from = try b.uint(offsetSize)
                    guard case (let sum, false) = base.addingReportingOverflow(from) else { throw Unsupported() }
                    return (sum, try b.uint(lengthSize))
                })
            }
        }

        private mutating func readProperties(_ b: inout Reader) throws {
            var all: [(kind: String, body: Reader)] = []
            for (kind, body) in try b.boxes() {
                var r = body
                if kind == "ipco" { all = try r.boxes() }
                guard kind == "ipma" else { continue }
                let v = try r.uint(1), long = try r.uint(3) & 1 == 1
                for _ in 0..<(try r.count(4)) {
                    let id = try r.uint(v < 1 ? 2 : 4)
                    for _ in 0..<(try r.uint(1)) {
                        let i = try r.uint(long ? 2 : 1) & (long ? 0x7FFF : 0x7F)
                        if i > 0 { guard i <= all.count else { throw Unsupported() }; properties[id, default: []].append(all[i - 1]) }
                    }
                }
            }
        }

        func contents(of id: Int) throws -> Data {
            guard let p = places[id], p.method < 2 else { throw Unsupported() }
            let source = p.method == 0 ? file : inside
            var out = Data()
            for (from, length) in p.pieces {
                guard from >= 0, from <= source.count, length >= 0, length <= source.count - from else { throw Unsupported() }
                let start = source.startIndex + from
                let piece = source[start..<(length == 0 ? source.endIndex : start + length)]
                if p.pieces.count == 1 { return piece }
                guard out.count + piece.count <= file.count else { throw Unsupported() }
                out.append(piece)
            }
            return out
        }
    }

    // MARK: Bytes

    /// Walks through big-endian data and throws instead of running past the end.
    private struct Reader {
        private let data: Data
        private var at: Int

        init(_ d: Data) { data = d; at = d.startIndex }

        var left: Int { data.endIndex - at }
        var rest: Data { data[at...] }

        mutating func skip(_ n: Int) throws { guard n <= left else { throw Unsupported() }; at += n }

        mutating func uint(_ bytes: Int) throws -> Int {
            guard bytes <= 8, bytes <= left else { throw Unsupported() }
            var v: UInt64 = 0
            for i in 0..<bytes { v = v << 8 | UInt64(data[at + i]) }
            at += bytes
            guard let n = Int(exactly: v) else { throw Unsupported() }
            return n
        }

        mutating func int(_ bytes: Int) throws -> Int {
            let v = try uint(bytes)
            return bytes == 2 ? Int(Int16(truncatingIfNeeded: v)) : Int(Int32(truncatingIfNeeded: v))
        }

        /// The number of entries in a list. Every entry takes at least one byte, so a larger number is damage.
        mutating func count(_ bytes: Int) throws -> Int {
            let n = try uint(bytes)
            guard n <= left else { throw Unsupported() }
            return n
        }

        mutating func name() throws -> String { let d = data[at..<min(at + 4, data.endIndex)]; try skip(4); return String(decoding: d, as: UTF8.self) }

        /// Version of a box that starts with one, skipping the flags after it.
        mutating func version() throws -> Int { let v = try uint(1); try skip(3); return v }

        mutating func boxes() throws -> [(kind: String, body: Reader)] {
            var out: [(kind: String, body: Reader)] = []
            while left >= 8 {
                let start = at
                var size = try uint(4)
                let kind = try name()
                if size == 1 { size = try uint(8) }
                if size == 0 { size = data.endIndex - start }
                guard size >= at - start, size <= data.endIndex - start else { throw Unsupported() }
                out.append((kind, Reader(data[at..<start + size])))
                at = start + size
            }
            return out
        }
    }
}
