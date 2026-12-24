import AppKit
import PixelCore
import XCTest
@testable import GarabatoKit

final class EngineTests: XCTestCase {
    /// Repaints may be skipped while the pointer races, but the paint must reach it as soon as it rests.
    func testRestingPointerShowsTheWholeStroke() {
        for k in BrushKind.allCases where !k.flowsWhenStill { for straight in [false, true] {
            let c = PaintCanvas(Raster(width: 700, height: 500))
            let t = StrokeSession(canvas: c, buffer: StrokeBuffer(width: 700, height: 500), settings: .init(brush: k, color: PixelColor(hex: 0x3366CC), size: 24), name: "", seed: 4)
            t.begin(at: CGPoint(x: 60, y: 60))
            for i in 1...40 {
                let p = CGPoint(x: 60 + CGFloat(i) * 13, y: 60 + CGFloat(i) * 9)
                if straight { t.straight(from: CGPoint(x: 60, y: 60), to: p) } else { t.move(to: p) }
            }
            t.tick()
            if !straight { t.tick() }
            let shown = c.raster.copy()
            t.end()
            XCTAssertTrue(same(shown, c.raster), "\(k) straight: \(straight)")
        } }
    }

    /// See-through ink must stay useful: white shows on dark areas, colours show there faintly, and highlighted
    /// black text stays easy to read.
    func testSeeThroughInkOnDarkPaper() {
        func paint(_ b: BrushKind, _ ink: UInt32, over paper: UInt32) -> PixelColor {
            let r = Raster(width: 120, height: 60)
            r.fill(PixelColor(hex: paper), in: r.bounds)
            let c = PaintCanvas(r)
            draw(c, b, [CGPoint(x: 10, y: 30), CGPoint(x: 60, y: 30), CGPoint(x: 110, y: 30)], color: PixelColor(hex: ink), size: 40)
            return c.raster.color(at: 60, 30)
        }
        for b in [BrushKind.marker, .watercolor] {
            XCTAssertGreaterThan(paint(b, 0xFFFFFF, over: 0x101840).luminance, 0.3, "white \(b) on dark blue")
            XCTAssertGreaterThan(Int(paint(b, 0xE02020, over: 0x101840).r), 0x10 + 30, "red \(b) on dark blue")
            XCTAssertLessThan(paint(b, 0xE02020, over: 0xFFFFFF).g, 215, "red \(b) on white")
        }
        XCTAssertLessThan(paint(.marker, 0xFFE93B, over: 0x000000).luminance, 0.25, "text under a highlighter")
        XCTAssertGreaterThan(paint(.marker, 0xFFE93B, over: 0xFFFFFF).luminance, 0.85)
    }

    /// The graphics card must receive every changed pixel, and each only once.
    func testStaleTilesCoverEverythingOnce() {
        var rng = SeededRandom(seed: 8)
        for _ in 0..<200 {
            let w = 1 + Int(rng.next() % 1500), h = 1 + Int(rng.next() % 1100)
            var s = StaleTiles(width: w, height: h), want: [IRect] = []
            for _ in 0..<Int(rng.next() % 6) {
                let r = IRect(x: Int(rng.next() % 1600) - 50, y: Int(rng.next() % 1200) - 50, width: Int(rng.next() % 500), height: Int(rng.next() % 500))
                s.add(r); want.append(r.intersection(IRect(x: 0, y: 0, width: w, height: h)))
            }
            let got = s.take()
            XCTAssertTrue(s.take().isEmpty)
            for (n, a) in got.enumerated() {
                XCTAssertTrue(a.x0 >= 0 && a.y0 >= 0 && a.x1 <= w && a.y1 <= h && !a.isEmpty)
                for b in got.dropFirst(n + 1) { XCTAssertTrue(a.intersection(b).isEmpty) }
            }
            for r in want where !r.isEmpty {
                let covered = got.reduce(0) { let i = $1.intersection(r); return $0 + i.width * i.height }
                XCTAssertEqual(covered, r.width * r.height)
            }
        }
    }

    private func same(_ a: Raster, _ b: Raster) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        for y in 0..<a.height where memcmp(a.row(y), b.row(y), a.width * 4) != 0 { return false }
        return true
    }

    private func draw(_ c: PaintCanvas, _ b: BrushKind, _ pts: [CGPoint], color: PixelColor = PixelColor(hex: 0x2050E0), size: CGFloat = 20,
                      mirror: MirrorMode = .off) {
        var s = StrokeSession.Settings(brush: b, color: color, size: size)
        s.mirror = mirror
        s.mirrorCenter = CGPoint(x: CGFloat(c.width) / 2, y: CGFloat(c.height) / 2)
        let st = StrokeSession(canvas: c, buffer: StrokeBuffer(width: c.width, height: c.height), settings: s, name: "t", seed: 5)
        st.begin(at: pts[0])
        for p in pts.dropFirst() { st.move(to: p) }
        st.end()
    }

    // MARK: History

    func testUndoRedoRestoresEveryPixelForEveryBrush() {
        for b in BrushKind.allCases {
            let c = PaintCanvas(width: 400, height: 300)
            let blank = c.raster.copy()
            draw(c, b, [CGPoint(x: 40, y: 40), CGPoint(x: 200, y: 260), CGPoint(x: 390, y: 60)], color: b == .eraser ? .white : PixelColor(hex: 0xC02020))
            let drawn = c.raster.copy()
            if b != .eraser { XCTAssertFalse(same(blank, drawn), "\(b) drew nothing"); XCTAssertEqual(c.undoCount, 1) }
            c.undo(); XCTAssertTrue(same(c.raster, blank), "\(b) undo")
            c.redo(); XCTAssertTrue(same(c.raster, drawn), "\(b) redo")
        }
    }

    func testCanvasStaysOpaque() {
        let c = PaintCanvas(width: 300, height: 300)
        for b in BrushKind.allCases { draw(c, b, [CGPoint(x: 10, y: 10), CGPoint(x: 290, y: 280)], size: 40) }
        XCTAssertFalse(pc_has_alpha(c.raster.pixels, Int32(c.raster.bytesPerRow), 300, 300))
    }

    func testCancelLeavesNoTrace() {
        let c = PaintCanvas(width: 500, height: 200)
        draw(c, .paint, [CGPoint(x: 0, y: 0), CGPoint(x: 500, y: 200)])
        let before = c.raster.copy()
        c.beginEdit("x"); c.touch(c.bounds); c.raster.fill(.black); c.cancelEdit()
        XCTAssertTrue(same(before, c.raster))
        XCTAssertEqual(c.undoCount, 1)
    }

    func testResizeIsUndoable() {
        let c = PaintCanvas(width: 333, height: 217)
        draw(c, .oil, [CGPoint(x: 20, y: 20), CGPoint(x: 300, y: 200)])
        let before = c.raster.copy()
        c.replace(with: Raster(width: 50, height: 900), name: "resize")
        XCTAssertEqual(c.width, 50)
        c.undo(); XCTAssertTrue(same(before, c.raster))
        c.redo(); XCTAssertEqual(c.height, 900)
        draw(c, .paint, [CGPoint(x: 5, y: 5), CGPoint(x: 45, y: 800)])
        c.undo(); c.undo(); XCTAssertTrue(same(before, c.raster))
    }

    func testHistoryIsBounded() {
        let c = PaintCanvas(width: 256, height: 256)
        c.historyLimit = 200_000
        var rng = SeededRandom(seed: 3)
        for _ in 0..<40 { c.edit("noise") { r in for y in 0..<256 { for x in 0..<256 { r[x, y] = 0xFF00_0000 | UInt32(truncatingIfNeeded: rng.next()) & 0xFFFFFF } } } }
        XCTAssertLessThan(c.undoCount, 5)
        XCTAssertGreaterThan(c.undoCount, 0)
    }

    // MARK: Strokes

    func testStrokesOutsideThePageAreHarmless() {
        let c = PaintCanvas(width: 64, height: 64)
        for b in BrushKind.allCases {
            draw(c, b, [CGPoint(x: -500, y: -500), CGPoint(x: 9e8, y: 9e8), CGPoint(x: -9e8, y: 40), CGPoint(x: CGFloat.nan, y: CGFloat.infinity)], size: 300, mirror: .kaleidoscope)
        }
    }

    func testMirrorIsSymmetric() {
        let c = PaintCanvas(width: 200, height: 200)
        draw(c, .paint, [CGPoint(x: 20, y: 30), CGPoint(x: 80, y: 150)], mirror: .sideways)
        for y in stride(from: 0, to: 200, by: 7) { for x in 0..<100 {
            XCTAssertLessThanOrEqual(abs(Int(c.raster.color(at: x, y).r) - Int(c.raster.color(at: 199 - x, y).r)), 2)
        } }
    }

    func testPixelPencilIsCrisp() {
        let c = PaintCanvas(width: 60, height: 60)
        draw(c, .pixel, [CGPoint(x: 5.5, y: 5.5), CGPoint(x: 50.5, y: 31.5)], color: .black, size: 1)
        var black = 0
        for y in 0..<60 { for x in 0..<60 {
            let v = c.raster.color(at: x, y)
            XCTAssertTrue(v == .black || v == .white)
            if v == .black { black += 1 }
        } }
        XCTAssertEqual(black, 46)
    }

    // MARK: Fill

    func testFillStopsAtLinesAndLeavesNoHalo() {
        let c = PaintCanvas(width: 300, height: 300)
        c.edit("ring") { r in
            r.context.setStrokeColor(.black); r.context.setLineWidth(8)
            r.context.strokeEllipse(in: CGRect(x: 60, y: 60, width: 180, height: 180))
        }
        let f = FillSession(canvas: c, at: CGPoint(x: 150, y: 150), stopAtGaps: true, name: "fill")
        f.paint(style: .solid, color: PixelColor(hex: 0xE02020), second: .white, end: CGPoint(x: 150, y: 150)); f.finish()
        XCTAssertEqual(c.raster.color(at: 150, 150), PixelColor(hex: 0xE02020))
        XCTAssertEqual(c.raster.color(at: 5, 5), .white)
        // Walk from the red centre to the black ring: no pixel may be paler than the red.
        for x in 64...150 { XCTAssertLessThan(c.raster.color(at: x, 150).g, 0x40, "pale pixel at \(x)") }
        c.undo(); XCTAssertEqual(c.raster.color(at: 150, 150), .white)
    }

    func testFillDoesNotLeakThroughSmallGaps() {
        func leaky(_ gap: CGFloat, stop: Bool) -> PixelColor {
            let c = PaintCanvas(width: 400, height: 400)
            c.edit("box") { r in
                r.context.setStrokeColor(.black); r.context.setLineWidth(6)
                r.context.stroke(CGRect(x: 100, y: 100, width: 200, height: 200))
                r.fill(.white, in: IRect(x: 200, y: 90, width: Int(gap), height: 20))
            }
            let f = FillSession(canvas: c, at: CGPoint(x: 200, y: 200), stopAtGaps: stop, name: "fill")
            f.paint(style: .solid, color: PixelColor(hex: 0x20A040), second: .white, end: .zero); f.finish()
            // Corners inside the box must be reached.
            XCTAssertEqual(c.raster.color(at: 104, 104), PixelColor(hex: 0x20A040))
            XCTAssertEqual(c.raster.color(at: 295, 295), PixelColor(hex: 0x20A040))
            return c.raster.color(at: 10, 10)
        }
        XCTAssertEqual(leaky(5, stop: true), .white)
        XCTAssertNotEqual(leaky(5, stop: false), .white)
        XCTAssertNotEqual(leaky(40, stop: true), .white, "a wide opening is not a gap")
    }

    func testFillReachesSharpCornersWithGapStop() {
        let c = PaintCanvas(width: 300, height: 300)
        c.edit("tri") { r in
            r.context.setStrokeColor(.black); r.context.setLineWidth(3); r.context.setLineJoin(.miter)
            r.context.addPath(ShapeKind.triangle.path(in: CGRect(x: 120, y: 20, width: 50, height: 260))); r.context.strokePath()
        }
        let f = FillSession(canvas: c, at: CGPoint(x: 145, y: 240), stopAtGaps: true, name: "fill")
        f.paint(style: .solid, color: PixelColor(hex: 0x20A040), second: .white, end: .zero); f.finish()
        XCTAssertGreaterThan(Int(c.raster.color(at: 145, 60).g), Int(c.raster.color(at: 145, 60).r) + 40, "narrow tip left unfilled")
        XCTAssertEqual(c.raster.color(at: 10, 10), .white)
    }

    // MARK: Files

    private func sample(_ w: Int, _ h: Int) -> Raster {
        let r = Raster(width: w, height: h)
        for y in 0..<h { for x in 0..<w { r[x, y] = PixelColor(r: UInt8(x * 255 / max(1, w - 1)), g: UInt8(y * 255 / max(1, h - 1)), b: UInt8((x * 7 + y * 13) & 255)).bgra } }
        return r
    }

    func testLosslessFormatsKeepEveryPixel() throws {
        for (w, h) in [(1, 1), (2, 3), (3, 2), (5, 5), (127, 64), (640, 401)] {
            let r = sample(w, h)
            for f in [PictureFormat.png, .bmp, .tiff] {
                let back = try PictureFile.load(PictureFile.encode(r, as: f, dpi: 96))
                XCTAssertTrue(same(r, back.raster), "\(f) \(w)x\(h)")
                XCTAssertEqual(back.format, f)
                XCTAssertEqual(back.dpi, 96, accuracy: 0.6, "\(f)")
            }
        }
    }

    func testBitmapHeaderIsWhatWindowsPaintWrites() {
        let d = [UInt8](WindowsBitmap.encode(sample(5, 3)))
        func u32(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 | Int(d[i + 3]) << 24 }
        XCTAssertEqual(d[0], 0x42); XCTAssertEqual(d[1], 0x4D)
        XCTAssertEqual(u32(2), d.count); XCTAssertEqual(d.count, 54 + 16 * 3)
        XCTAssertEqual(u32(10), 54); XCTAssertEqual(u32(14), 40)
        XCTAssertEqual(u32(18), 5); XCTAssertEqual(u32(22), 3)
        XCTAssertEqual(d[26], 1); XCTAssertEqual(d[28], 24); XCTAssertEqual(u32(30), 0)
        XCTAssertEqual(u32(38), 3779)
    }

    /// The dots for resizing sit on the frame, so that is where the shape has to end, at any size and proportion.
    func testShapesFillTheirFrame() {
        for k in ShapeKind.allCases where !k.isOpen {
            for f in [CGRect(x: 20, y: 30, width: 400, height: 400), CGRect(x: -50, y: 7, width: 900, height: 120), CGRect(x: 3, y: 3, width: 60, height: 700), CGRect(x: 0, y: 0, width: 5, height: 4)] {
                let b = k.path(in: f).boundingBoxOfPath
                XCTAssertTrue(f.insetBy(dx: -0.01, dy: -0.01).contains(b), "\(k) reaches out of its frame: \(b) in \(f)")
                XCTAssertGreaterThan(b.width, f.width * 0.8, "\(k)"); XCTAssertGreaterThan(b.height, f.height * 0.8, "\(k)")
            }
            XCTAssertFalse(k.path(in: CGRect(x: 9, y: 9, width: 0, height: 30)).boundingBoxOfPath.isInfinite, "\(k)")
        }
    }

    /// The see-through option against the plainest way of writing down its rule.
    func testPaperBecomesClear() {
        var rng = SeededRandom(seed: 11)
        func n(_ k: Int) -> Int { Int(rng.next() % UInt64(k)) }
        let paper = PixelColor.white.bgra, tolerance = 10
        func far(_ c: UInt32) -> Int { [0, 8, 16].map { abs(Int(c >> $0 & 255) - Int(paper >> $0 & 255)) }.max()! }
        for round in 0..<60 {
            let r = Raster(width: 1 + n(40), height: 1 + n(30)), w = r.width, h = r.height
            for _ in 0..<n(9) { r.fill(PixelColor(hex: UInt32(truncatingIfNeeded: rng.next()) & 0xFFFFFF), in: IRect(x: n(w), y: n(h), width: 1 + n(12), height: 1 + n(9))) }
            for _ in 0..<n(w * h) { let v = UInt32(n(256)); r.row(n(h))[n(w)] = 0xFF00_0000 | v << 16 | v << 8 | v }
            for _ in 0..<n(20) { r.row(n(h))[n(w)] = 0x8000_0000 | UInt32(n(128)) }
            let old = r.copy()
            pc_paper_to_clear(r.pixels, Int32(r.bytesPerRow), Int32(w), Int32(h), paper, Int32(tolerance))
            for y in 0..<h { for x in 0..<w {
                func around(_ d: Int) -> [UInt32] {
                    (max(0, y - d)...min(h - 1, y + d)).flatMap { yy in (max(0, x - d)...min(w - 1, x + d)).map { old[$0, yy] } }.filter { $0 >> 24 == 255 }
                }
                let own = old[x, y]
                var want = own
                if own >> 24 == 255 {
                    if far(own) <= tolerance { want = 0 } else if around(1).contains(where: { far($0) <= tolerance }) {
                        let most = around(2).map(far).max()!, ink = around(2).first { far($0) == most }!, a = UInt32(min(255, far(own) * 255 / most))
                        if a < 250 { want = ([0, 8, 16] as [UInt32]).reduce(a << 24) { $0 | ((((ink >> $1) & 255) * a + 127) / 255) << $1 } }
                    }
                }
                guard r[x, y] == want else { return XCTFail("round \(round), \(x),\(y) of \(w)×\(h): \(String(r[x, y], radix: 16)) instead of \(String(want, radix: 16))") }
            } }
        }
    }
}
