import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import GarabatoKit

/// Pictures must survive the trip to and from Windows Paint. ffmpeg plays the part of "somebody else's program".
final class FormatTests: XCTestCase {
    private static let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("garabato-tests-\(UUID().uuidString)", isDirectory: true)

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Flat areas, blends, thin lines and an odd width, so row padding matters.
    private func sample(_ w: Int = 157, _ h: Int = 93) -> Raster {
        let r = Raster(width: w, height: h)
        for y in 0..<h { for x in 0..<w {
            let c: PixelColor
            switch (x / 20 + y / 20) % 5 {
            case 0: c = PixelColor(r: UInt8(x * 255 / w), g: UInt8(y * 255 / h), b: 90)
            case 1: c = PixelColor(hex: 0xE8202A)
            case 2: c = PixelColor(hex: 0x1C98EE)
            case 3: c = x % 2 == 0 ? .black : .white
            default: c = PixelColor(r: UInt8(x * 7 & 255), g: UInt8(y * 11 & 255), b: UInt8((x + y) * 5 & 255))
            }
            r[x, y] = c.bgra
        } }
        return r
    }

    private func run(_ args: [String]) throws -> Data {
        guard let f = Self.ffmpeg else { throw XCTSkip("ffmpeg is not installed") }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: f)
        p.arguments = ["-v", "error", "-y"] + args
        p.standardOutput = out
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "ffmpeg \(args.joined(separator: " "))")
        return d
    }

    /// Largest difference in any channel between a raster and raw BGR pixels.
    private func worst(_ r: Raster, _ bgr: Data) -> Int {
        guard bgr.count == r.width * r.height * 3 else { return 999 }
        var m = 0, i = 0
        for y in 0..<r.height { for x in 0..<r.width {
            let c = r.color(at: x, y)
            m = max(m, abs(Int(c.b) - Int(bgr[i])), abs(Int(c.g) - Int(bgr[i + 1])), abs(Int(c.r) - Int(bgr[i + 2])))
            i += 3
        } }
        return m
    }

    private func raw(_ r: Raster) -> Data {
        var d = Data(capacity: r.width * r.height * 3)
        for y in 0..<r.height { for x in 0..<r.width { let c = r.color(at: x, y); d.append(contentsOf: [c.b, c.g, c.r]) } }
        return d
    }

    // MARK: Ours, read by others

    func testOtherProgramsSeeTheSamePixels() throws {
        let r = sample()
        for f in [PictureFormat.png, .bmp, .tiff] {
            let u = folder.appendingPathComponent("ours.\(f.fileExtension)")
            try PictureFile.encode(r, as: f).write(to: u)
            XCTAssertEqual(worst(r, try run(["-i", u.path, "-f", "rawvideo", "-pix_fmt", "bgr24", "-"])), 0, "\(f)")
        }
    }

    func testJPEGStaysClose() throws {
        // Smooth content: what a photo looks like to the encoder.
        let r = Raster(width: 160, height: 96)
        for y in 0..<96 { for x in 0..<160 { r[x, y] = PixelColor(r: UInt8(40 + x), g: UInt8(200 - y), b: UInt8(60 + x / 2 + y / 2)).bgra } }
        let u = folder.appendingPathComponent("ours.jpg")
        try PictureFile.encode(r, as: .jpeg).write(to: u)
        XCTAssertLessThanOrEqual(worst(r, try run(["-i", u.path, "-f", "rawvideo", "-pix_fmt", "bgr24", "-"])), 10)
    }

    func testGIFKeepsFlatColors() throws {
        let r = Raster(width: 90, height: 60)
        for (i, c) in [0xE8202A, 0xFFD000, 0x14A44A, 0x1C98EE, 0x000000].enumerated() { r.fill(PixelColor(hex: UInt32(c)), in: IRect(x: i * 18, y: 0, width: 18, height: 40)) }
        let u = folder.appendingPathComponent("ours.gif")
        try PictureFile.encode(r, as: .gif).write(to: u)
        XCTAssertLessThanOrEqual(worst(r, try run(["-i", u.path, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "bgr24", "-"])), 1)
        XCTAssertLessThanOrEqual(worst(r, raw(try PictureFile.load(u).raster)), 1)
    }

    /// The exact layout Windows Paint writes: 14 + 40 bytes of header, 24 bits, bottom row first.
    func testBitmapHeader() throws {
        let r = sample(5, 3), d = try PictureFile.encode(r, as: .bmp)
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        XCTAssertEqual([UInt8](d.prefix(2)), Array("BM".utf8))
        XCTAssertEqual(u32(2), d.count)
        XCTAssertEqual(d.count, 54 + 16 * 3)
        XCTAssertEqual([u32(10), u32(14), u32(18), u32(22), u16(26), u16(28), u32(30)], [54, 40, 5, 3, 1, 24, 0])
        let c = r.color(at: 0, 2)
        XCTAssertEqual([d[54], d[55], d[56]], [c.b, c.g, c.r])
    }

    // MARK: Others', read by us

    func testBitmapsOfEveryDepth() throws {
        let r = sample(), source = folder.appendingPathComponent("in.png")
        try PictureFile.encode(r, as: .png).write(to: source)
        // (pixel format, bits per pixel it is stored with)
        for (pix, bits) in [("bgr24", 24), ("bgra", 32), ("rgb565le", 16), ("rgb555le", 16), ("pal8", 8), ("gray", 8), ("rgb8", 8), ("rgb4_byte", 8), ("monob", 1)] {
            let u = folder.appendingPathComponent("\(pix).bmp")
            let filter = pix == "pal8" ? ["-vf", "palettegen=reserve_transparent=0[p];[0:v][p]paletteuse"] : []
            _ = try run(["-i", source.path] + (filter.isEmpty ? [] : ["-filter_complex", "[0:v]split[a][b];[a]palettegen=reserve_transparent=0[p];[b][p]paletteuse"]) + ["-c:v", "bmp", "-pix_fmt", pix, u.path])
            let file = try Data(contentsOf: u)
            XCTAssertEqual(Int(file[28]) | Int(file[29]) << 8, bits, pix)
            let ours = try PictureFile.load(u)
            let theirs = try run(["-i", u.path, "-f", "rawvideo", "-pix_fmt", "bgr24", "-"])
            // 5 and 6 bit channels may be widened by rounding or by repeating bits.
            XCTAssertLessThanOrEqual(worst(ours.raster, theirs), bits == 16 ? 4 : 0, pix)
            XCTAssertEqual(ours.format, .bmp, pix)
        }
    }

    /// Paint's "16 Color Bitmap" and the packed variants old programs write.
    func testFourBitAndPackedBitmaps() throws {
        func header(bits: Int, compression: Int, w: Int, h: Int, palette: [UInt32], pixels: [UInt8]) -> Data {
            var d = Data("BM".utf8)
            func p32(_ v: Int) { for i in 0..<4 { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
            func p16(_ v: Int) { for i in 0..<2 { d.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
            let offset = 54 + palette.count * 4
            p32(offset + pixels.count); p32(0); p32(offset)
            p32(40); p32(w); p32(h); p16(1); p16(bits); p32(compression); p32(pixels.count); p32(3780); p32(3780); p32(palette.count); p32(0)
            for c in palette { d.append(contentsOf: [UInt8(c & 255), UInt8(c >> 8 & 255), UInt8(c >> 16 & 255), 0]) }
            d.append(contentsOf: pixels)
            return d
        }
        let colors: [UInt32] = [0xFFFFFF, 0xE8202A, 0x14A44A, 0x1C98EE]
        // Two rows of five pixels, stored bottom row first: 0 1 2 3 0 / 3 3 2 1 1
        let want = [[0, 1, 2, 3, 0], [3, 3, 2, 1, 1]]
        let four = header(bits: 4, compression: 0, w: 5, h: 2, palette: colors, pixels: [0x33, 0x21, 0x10, 0, 0x01, 0x23, 0x00, 0])
        // Runs, a literal stretch, end of line, and end of picture
        let rle8 = header(bits: 8, compression: 1, w: 5, h: 2, palette: colors, pixels: [2, 3, 1, 2, 2, 1, 0, 0, 0, 5, 0, 1, 2, 3, 0, 0, 0, 1])
        let rle4 = header(bits: 4, compression: 2, w: 5, h: 2, palette: colors, pixels: [2, 0x33, 1, 0x20, 2, 0x11, 0, 0, 0, 5, 0x01, 0x23, 0x00, 0, 0, 1])
        for (name, d) in [("4 bit", four), ("RLE8", rle8), ("RLE4", rle4)] {
            let r = try PictureFile.load(d).raster
            XCTAssertEqual([r.width, r.height], [5, 2], name)
            for y in 0..<2 { for x in 0..<5 { XCTAssertEqual(r.color(at: x, y).hexString, PixelColor(hex: colors[want[y][x]]).hexString, "\(name) \(x),\(y)") } }
        }
    }

    func testFilesFromOtherProgramsKeepTheirColors() throws {
        let r = sample(), source = folder.appendingPathComponent("in.bmp")
        try PictureFile.encode(r, as: .bmp).write(to: source)
        for (name, args, kind, limit) in [("a.png", [String](), PictureFormat.png, 0), ("b.tif", ["-compression_algo", "lzw"], .tiff, 0), ("c.tif", ["-compression_algo", "raw"], .tiff, 0)] {
            let u = folder.appendingPathComponent(name)
            _ = try run(["-i", source.path, "-pix_fmt", "rgb24"] + args + [u.path])
            let p = try PictureFile.load(u)
            XCTAssertLessThanOrEqual(worst(r, raw(p.raster)), limit, name)
            XCTAssertEqual(p.format, kind, name)
        }
        // JPEG and GIF lose a little by nature, so compare with what ffmpeg itself reads back.
        for (name, args, limit) in [("d.jpg", ["-q:v", "2", "-pix_fmt", "yuvj444p"], 6), ("e.gif", [String](), 1)] {
            let u = folder.appendingPathComponent(name)
            _ = try run(["-i", source.path] + args + [u.path])
            XCTAssertLessThanOrEqual(worst(try PictureFile.load(u).raster, try run(["-i", u.path, "-frames:v", "1", "-f", "rawvideo", "-pix_fmt", "bgr24", "-"])), limit, name)
        }
    }

    /// Windows Paint adds gAMA and pHYs notes to its PNG files. They must not shift any color.
    func testPNGWithWindowsNotes() throws {
        let r = sample(40, 30), png = try PictureFile.encode(r, as: .png)
        func crc(_ d: [UInt8]) -> UInt32 { ~d.reduce(~0) { c, b in (0..<8).reduce(c ^ UInt32(b)) { k, _ in k & 1 == 1 ? 0xEDB88320 ^ (k >> 1) : k >> 1 } } }
        func chunk(_ name: String, _ body: [UInt8]) -> [UInt8] {
            func be(_ v: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) } }
            let k = Array(name.utf8) + body
            return be(UInt32(body.count)) + k + be(crc(k))
        }
        // Keep only the picture itself from our file, then add the notes the way Paint does.
        var bare = [UInt8](png.prefix(8)), i = 8
        let bytes = [UInt8](png)
        for notes in [[chunk("sRGB", [0]), chunk("gAMA", [0, 0, 0xB1, 0x8F]), chunk("pHYs", [0, 0, 0x0E, 0xC3, 0, 0, 0x0E, 0xC3, 1])], [chunk("gAMA", [0, 0, 0xB1, 0x8F])], []] {
            bare = [UInt8](png.prefix(8)); i = 8
            while i < bytes.count {
                let n = Int(bytes[i]) << 24 | Int(bytes[i + 1]) << 16 | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3]), name = String(bytes: bytes[(i + 4)..<(i + 8)], encoding: .ascii)!
                if ["IHDR", "IDAT", "IEND"].contains(name) { bare += bytes[i..<(i + 12 + n)] }
                if name == "IHDR" { notes.forEach { bare += $0 } }
                i += 12 + n
            }
            let p = try PictureFile.load(Data(bare))
            XCTAssertEqual(worst(r, raw(p.raster)), 0, "\(notes.count) notes")
            XCTAssertEqual(p.format, .png)
            if notes.count == 3 { XCTAssertEqual(p.dpi, 96, accuracy: 0.2) }
        }
    }

    // MARK: Files that must not be overwritten

    func testSeeThroughAndForeignFilesOpenAsCopies() throws {
        let r = Raster(width: 20, height: 20, fill: nil)
        r.context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); r.context.fill(CGRect(x: 0, y: 0, width: 10, height: 20))
        let clear = r.makeImage()
        for (type, ext) in [(UTType.png, "png"), (.heic, "heic"), (.ico, "ico")] {
            let u = folder.appendingPathComponent("x.\(ext)")
            guard let d = CGImageDestinationCreateWithURL(u as CFURL, type.identifier as CFString, 1, nil) else { XCTFail(ext); continue }
            let image = type == .ico ? { let k = Raster(width: 32, height: 32); return k.makeImage() }() : clear
            CGImageDestinationAddImage(d, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(d), ext)
            let p = try PictureFile.load(u)
            XCTAssertNil(p.format, "\(ext) would lose something when saved over")
            if type == .png { XCTAssertEqual(p.raster.color(at: 15, 10).hexString, "#FFFFFF", "see-through parts become white paper") }
        }
        // PDF
        let pdf = folder.appendingPathComponent("x.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 100)
        let c = CGContext(pdf as CFURL, mediaBox: &box, nil)!
        c.beginPDFPage(nil); c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 100, height: 100)); c.endPDFPage(); c.closePDF()
        let p = try PictureFile.load(pdf)
        XCTAssertNil(p.format)
        XCTAssertGreaterThan(p.raster.width, 300)
        XCTAssertGreaterThan(p.raster.color(at: 10, 10).b, 200)
        XCTAssertEqual(p.raster.color(at: p.raster.width - 10, 10).hexString, "#FFFFFF")
    }

    func testAnimatedGIFIsNotOverwritten() throws {
        let u = folder.appendingPathComponent("anim.gif"), d = CGImageDestinationCreateWithURL(u as CFURL, UTType.gif.identifier as CFString, 2, nil)!
        for k in [PixelColor.black, .white] { let r = Raster(width: 10, height: 10); r.fill(k); CGImageDestinationAddImage(d, r.makeImage(), nil) }
        XCTAssertTrue(CGImageDestinationFinalize(d))
        XCTAssertNil(try PictureFile.load(u).format)
    }

    /// Broken files must give an error, never a crash. Damages real files in many random places.
    func testBrokenFilesNeverCrash() throws {
        var rng = SeededRandom(seed: 99)
        for f in PictureFormat.allCases {
            let good = try PictureFile.encode(sample(61, 37), as: f)
            for round in 0..<300 {
                var d = good
                if round % 3 == 0 { d = d.prefix(Int(rng.next() % UInt64(d.count))) }
                for _ in 0..<(1 + round % 12) where !d.isEmpty {
                    // Mostly the header, where the dangerous numbers live.
                    let i = Int(rng.next() % UInt64(round % 2 == 0 ? min(70, d.count) : d.count))
                    d[d.startIndex + i] = UInt8(truncatingIfNeeded: rng.next())
                }
                if let p = try? PictureFile.load(Data(d)) { XCTAssertLessThanOrEqual(p.raster.width * p.raster.height, Raster.maxPixels) }
            }
        }
        XCTAssertThrowsError(try PictureFile.load(Data()))
        XCTAssertThrowsError(try PictureFile.load(Data("hello".utf8)))
    }
}

/// Every text exists in both languages, and every text the code asks for exists.
final class LanguageTests: XCTestCase {
    func testBothLanguagesAreComplete() {
        for (key, (en, es)) in allStrings {
            XCTAssertFalse(en.isEmpty, key); XCTAssertFalse(es.isEmpty, key)
            func holes(_ s: String) -> [String] { s.components(separatedBy: "%").dropFirst().map { String($0.prefix(1)) } }
            XCTAssertEqual(holes(en), holes(es), key)
        }
        // Long texts must really be translated, not copied.
        for (key, (en, es)) in allStrings where en.count > 14 { XCTAssertNotEqual(en, es, key) }
    }

    func testEveryTextInTheCodeExists() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/GarabatoKit")
        let find = try NSRegularExpression(pattern: #"\b(?:L|item|menu|b)\((?:"[a-z]+", "[a-z.0-9]+", )?"([a-z]+(?:\.[A-Za-z0-9]+)+)""#)
        var used = Set<String>()
        for case let u as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where u.pathExtension == "swift" {
            let s = try String(contentsOf: u, encoding: .utf8)
            for m in find.matches(in: s, range: NSRange(s.startIndex..., in: s)) { used.insert(String(s[Range(m.range(at: 1), in: s)!])) }
        }
        XCTAssertGreaterThan(used.count, 100)
        XCTAssertEqual(used.filter { allStrings[$0] == nil }.sorted(), [])
        // Keys that are put together while running
        let built = ToolKind.allCases.flatMap { ["tool.\($0.rawValue)", "hint.\($0.rawValue)"] } + BrushKind.brushes.map { "brush.\($0.rawValue)" } + BrushKind.pencils.map { "brush.\($0.rawValue)" }
            + MirrorMode.allCases.map { "mirror.\($0.rawValue)" } + FillStyle.allCases.map { "fill.\($0.rawValue)" } + ShapePaint.allCases.map { "paint.\($0.rawValue)" }
            + PictureFormat.allCases.map { "save.\($0.rawValue)" } + (1...7).map { "tips.\($0)" } + Paper.choices.map { "sheet.new.\($0.key)" } + ["sheet.new.custom"]
        XCTAssertEqual(built.filter { allStrings[$0] == nil }, [])
    }

    func testShapesAndStickersHaveNames() {
        for k in ShapeKind.allCases { XCTAssertNotEqual(ShapeNames.name(k), k.rawValue) }
        XCTAssertEqual(Set(Sticker.all.map(\.id)).count, Sticker.all.count)
    }
}
