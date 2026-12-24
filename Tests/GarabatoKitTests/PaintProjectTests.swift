import Compression
import XCTest
@testable import GarabatoKit

/// The layered ".paint" projects of Windows 11. The files are built here from the published standards, byte for byte
/// in the arrangement Windows Paint uses.
final class PaintProjectTests: XCTestCase {
    struct Layer { var w: Int, h: Int, dx: Int, dy: Int; var hidden = false; var color: (Int, Int) -> (r: Int, g: Int, b: Int, a: Int) }

    struct Project {
        var width = 60, height = 40, paper = [0x6B, 0x70, 0x75, 0xFF]
        var layers: [Layer] = []
        /// Which colour comes first, second, … within a pixel: 4 red, 5 green, 6 blue, 7 alpha.
        var order = [6, 5, 4, 7]
        var packing: String? = "defl", wide = false, pieces = 1, overlayFlags = 0

        private static func n(_ v: Int, _ bytes: Int) -> Data { Data((0..<bytes).reversed().map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) }) }
        private static func box(_ kind: String, _ body: Data) -> Data { n(body.count + 8, 4) + Data(kind.utf8) + body }
        private static func full(_ kind: String, _ v: Int = 0, _ flags: Int = 0, _ body: Data) -> Data { box(kind, n(v, 1) + n(flags, 3) + body) }

        static func deflate(_ d: Data) -> Data {
            var out = [UInt8](repeating: 0, count: d.count + 1000)
            let size = d.withUnsafeBytes { compression_encode_buffer(&out, out.count, $0.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB) }
            return Data(out[0..<size])
        }

        func file() -> Data {
            let n = Self.n, box = Self.box, full = Self.full, overlay = layers.count + 1
            let packed: [Data] = layers.map { l in
                var raw = Data()
                for y in 0..<l.h { for x in 0..<l.w {
                    let c = l.color(x, y), v = [4: c.r, 5: c.g, 6: c.b, 7: c.a]
                    for o in order { raw.append(UInt8(v[o]!)) }
                } }
                return packing == "defl" ? Self.deflate(raw) : raw
            }
            var plan = n(0, 1) + n(wide ? 1 | overlayFlags : overlayFlags, 1)
            for p in paper { plan += n(p << 8 | p, 2) }
            plan += n(width, wide ? 4 : 2) + n(height, wide ? 4 : 2)
            for l in layers { plan += n(l.dx, wide ? 4 : 2) + n(l.dy, wide ? 4 : 2) }

            func meta(_ start: Int) -> Data {
                var items = Data(), places = Data(), links = Data(), at = start
                for (i, l) in layers.enumerated() {
                    items += full("infe", 2, l.hidden ? 1 : 0, n(i + 1, 2) + n(0, 2) + Data("unci".utf8) + n(0, 1))
                    places += n(i + 1, 2) + n(0, 2) + n(0, 2) + n(pieces, 2)
                    for k in 0..<pieces {
                        let from = packed[i].count * k / pieces, to = packed[i].count * (k + 1) / pieces
                        places += n(at + from, 4) + n(to - from, 4)
                    }
                    at += packed[i].count
                    links += n(i + 1, 2) + n(6, 1)
                    for p in [0x81, 2 + (i + 5), 3, 0x84, 0x85, 6] { links += n(p == 2 + (i + 5) ? 7 + i : p, 1) }
                }
                items += full("infe", 2, 0, n(overlay, 2) + n(0, 2) + Data("iovl".utf8) + n(0, 1))
                places += n(overlay, 2) + n(1, 2) + n(0, 2) + n(1, 2) + n(0, 4) + n(plan.count, 4)
                links += n(overlay, 2) + n(2, 1) + n(2, 1) + n(6, 1)
                var layout = n(order.count, 4)
                // Names are listed as red, green, blue, alpha; the layout points into that list.
                for o in order { layout += n(o - 4, 2) + n(7, 1) + n(0, 1) + n(0, 1) }
                layout += n(0, 1) + n(1, 1) + n(0, 1) + n(0, 1) + n(0, 20)
                var props = packing.map { full("cmpC", 0, 0, Data($0.utf8) + n(0, 1)) } ?? box("free", Data())
                props += full("ispe", 0, 0, n(width, 4) + n(height, 4))
                props += box("colr", Data("nclx".utf8) + n(1, 2) + n(13, 2) + n(0, 2) + n(0x80, 1))
                props += box("cmpd", n(4, 4) + n(4, 2) + n(5, 2) + n(6, 2) + n(7, 2))
                props += full("uncC", 0, 0, Data("gene".utf8) + layout)
                props += full("pixi", 0, 0, n(4, 1) + Data([8, 8, 8, 8]))
                for l in layers { props += full("ispe", 0, 0, n(l.w, 4) + n(l.h, 4)) }
                var refs = n(overlay, 2) + n(layers.count, 2)
                for i in layers.indices { refs += n(i + 1, 2) }
                let handler = full("hdlr", 0, 0, n(0, 4) + Data("pict".utf8) + n(0, 13))
                return full("meta", 0, 0, handler + full("pitm", 0, 0, n(overlay, 2)) + full("iinf", 0, 0, n(overlay, 2) + items)
                    + full("iloc", 1, 0, Data([0x44, 0]) + n(overlay, 2) + places)
                    + box("iprp", box("ipco", props) + full("ipma", 0, 0, n(overlay, 4) + links)) + full("iref", 0, 0, box("dimg", refs)) + box("idat", plan))
            }
            let head = box("ftyp", Data("mif1".utf8) + n(0, 4) + Data("mif1gcmiisoamiaf".utf8))
            let before = head.count + meta(0).count + 8 + 8 + 8
            return head + meta(before) + box("free", n(0, 8)) + box("mdat", packed.reduce(Data(), +))
        }

        /// What the merged picture must look like, worked out the slow way.
        func expected(_ x: Int, _ y: Int) -> [Double] {
            var c = paper[0..<3].map { Double($0) * Double(paper[3]) / 255 + 255 - Double(paper[3]) }
            for l in layers where !l.hidden || layers.allSatisfy(\.hidden) {
                let u = x - l.dx, v = y - l.dy
                guard u >= 0, v >= 0, u < l.w, v < l.h else { continue }
                let p = l.color(u, v), a = order.contains(7) ? Double(p.a) / 255 : 1
                c = zip(c, [p.r, p.g, p.b]).map { $0 + (Double($1) - $0) * a }
            }
            return c
        }
    }

    private func sample() -> Project {
        Project(layers: [
            Layer(w: 60, h: 40, dx: 0, dy: 0) { x, y in (200, x * 4, y * 6, x < 30 ? 255 : 0) },
            Layer(w: 25, h: 18, dx: -7, dy: 28) { x, y in (x * 10, 30, 90, (x * 13 + y * 7) % 256) },
            Layer(w: 33, h: 50, dx: 41, dy: -9) { x, y in (0, y * 5, 255, x % 3 == 0 ? 0 : 128) },
        ])
    }

    private func check(_ p: Project, _ name: String, line: UInt = #line) {
        do {
            let got = try PictureFile.load(p.file())
            XCTAssertNil(got.format, "the first save must not touch the project", line: line)
            XCTAssertEqual([got.raster.width, got.raster.height], [p.width, p.height], name, line: line)
            var worst = 0.0
            for y in 0..<p.height { for x in 0..<p.width {
                let c = got.raster.color(at: x, y), e = p.expected(x, y)
                worst = max(worst, abs(Double(c.r) - e[0]), abs(Double(c.g) - e[1]), abs(Double(c.b) - e[2]))
            } }
            XCTAssertLessThanOrEqual(worst, 1.5, name, line: line)
        } catch { XCTFail("\(name): \(error)", line: line) }
    }

    func testLayersAreMerged() {
        check(sample(), "as Windows writes it")
        var p = sample(); p.wide = true; check(p, "wide numbers")
        p = sample(); p.order = [4, 5, 6, 7]; check(p, "red first")
        p = sample(); p.order = [4, 5, 6]; check(p, "no transparency")
        p = sample(); p.packing = nil; check(p, "not compressed")
        p = sample(); p.pieces = 3; check(p, "in several pieces")
        p = sample(); p.paper = [10, 200, 30, 0]; check(p, "see-through paper")
        p = sample(); p.layers[1].hidden = true; check(p, "one layer hidden")
        p = sample(); for i in 0..<3 { p.layers[i].hidden = true }; check(p, "every layer marked")
        p = sample(); p.layers[0].dx = 32000; p.layers[1].dy = -32000; check(p, "layers off the page")
        p = Project(width: 1, height: 1, layers: [Layer(w: 1, h: 1, dx: 0, dy: 0) { _, _ in (1, 2, 3, 255) }]); check(p, "one pixel")
    }

    /// Anything unknown must lead to the advice to save a PNG, never to a wrong picture.
    func testUnknownProjectsGiveAdvice() throws {
        var p = sample(); p.packing = "brot"
        XCTAssertThrowsError(try PictureFile.load(p.file())) { XCTAssertEqual($0 as? PictureError, .paintProject) }
        p = sample(); p.overlayFlags = 2
        XCTAssertThrowsError(try PictureFile.load(p.file())) { XCTAssertEqual($0 as? PictureError, .paintProject) }

        let u = FileManager.default.temporaryDirectory.appendingPathComponent("garabato-\(UUID()).paint")
        defer { try? FileManager.default.removeItem(at: u) }
        try Data("something else".utf8).write(to: u)
        XCTAssertThrowsError(try PictureFile.load(u)) { XCTAssertEqual($0 as? PictureError, .paintProject) }
        try sample().file().write(to: u)
        XCTAssertEqual(try PictureFile.load(u).raster.width, 60)
    }

    func testDamagedProjectsNeverCrash() {
        let good = sample().file()
        var rng = SeededRandom(seed: 77), opened = 0
        for i in 0..<3000 {
            var d = good
            if i % 5 == 0 { d = d.prefix(Int(rng.next() % UInt64(d.count))) }
            // Damage the description more often than the pixels: that is where the numbers are.
            for _ in 0..<(1 + rng.next() % 4) where !d.isEmpty {
                let at = Int(rng.next() % UInt64(i % 3 == 0 ? d.count : min(d.count, 760)))
                d[d.startIndex + at] = [0, 0xFF, 0x7F, 0x80, UInt8(truncatingIfNeeded: rng.next())][Int(rng.next() % 5)]
            }
            if (try? PictureFile.load(d)) != nil { opened += 1 }
        }
        XCTAssertGreaterThan(opened, 0)
    }
}
