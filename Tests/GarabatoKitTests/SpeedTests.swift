import XCTest
@testable import GarabatoKit

/// Measures how long the app needs per mouse movement and per command. Prints a table; only useful in a release build:
/// GARABATO_SPEED=1 uses a page the size of a screen, GARABATO_SPEED=2 one the size of a 12 megapixel photo.
///   GARABATO_SPEED=1 swift test -c release -Xswiftc -enable-testing --filter SpeedTests
final class SpeedTests: XCTestCase {
    private var clock: Double { ProcessInfo.processInfo.systemUptime * 1000 }

    private func makeView(_ w: Int, _ h: Int) -> (DrawingDocument, CanvasView) {
        let d = DrawingDocument(), r = Raster(width: w, height: h)
        // Something like a finished drawing, not an empty page.
        var rng = SeededRandom(seed: 5)
        for _ in 0..<400 {
            r.context.setFillColor(PixelColor(hex: UInt32(truncatingIfNeeded: rng.next()) & 0xFFFFFF).cgColor)
            r.context.fillEllipse(in: CGRect(x: rng.unit() * CGFloat(w), y: rng.unit() * CGFloat(h), width: 30 + rng.unit() * 300, height: 30 + rng.unit() * 300))
        }
        d.start(with: r, dpi: 96)
        d.makeWindowControllers()
        let c = d.windowControllers[0] as! DrawingWindowController
        c.window!.setContentSize(CGSize(width: 1440, height: 860)); c.window!.layoutIfNeeded()
        return (d, c.canvasView)
    }

    /// A scribble across the page, as fast as a hand can move. Returns average and worst time per movement.
    private func scribble(_ v: CanvasView, events: Int = 240) -> (Double, Double, Double) {
        let w = CGFloat(v.canvas.width), h = CGFloat(v.canvas.height)
        func at(_ i: Int) -> CGPoint { let t = CGFloat(i) / CGFloat(events); return CGPoint(x: w * (0.5 + 0.42 * sin(t * 23)), y: h * (0.5 + 0.42 * sin(t * 17 + 1))) }
        var times: [Double] = []
        v.tool.down(Pointer(p: at(0)))
        for i in 1...events {
            // As far apart as the reports of an ordinary mouse.
            let next = clock + 4
            let t = clock; v.tool.drag(Pointer(p: at(i))); times.append(clock - t)
            while clock < next {}
        }
        let t = clock
        v.tool.up(Pointer(p: at(events)))
        return (times.reduce(0, +) / Double(events), times.max()!, clock - t)
    }

    private func time(_ body: () -> Void) -> Double { let t = clock; body(); return clock - t }

    func testSpeed() throws {
        guard let which = ProcessInfo.processInfo.environment["GARABATO_SPEED"] else { throw XCTSkip("set GARABATO_SPEED=1 to measure") }
        let b = Toolbox.shared
        for (w, h) in [which == "2" ? (4032, 3024) : (1920, 1080)] {
            print("\n\(w) × \(h), milliseconds           average   worst   release")
            let (d, v) = makeView(w, h)
            for k in BrushKind.brushes + [.pencil, .pixel, .eraser] {
                b.select(k == .eraser ? .eraser : BrushKind.pencils.contains(k) ? .pencil : .brush)
                if k != .eraser { if BrushKind.pencils.contains(k) { b.pencil = k } else { b.brush = k } }
                for (name, size, mirror) in [("normal", k.defaultSize, MirrorMode.off), ("biggest", b.maxSize, .off), ("biggest, star", b.maxSize, .kaleidoscope)] {
                    b.size = size; b.mirror = mirror
                    let (a, m, u) = scribble(v)
                    print(String(format: "%@ %@ %7.2f %7.2f %7.2f", k.rawValue.padding(toLength: 12, withPad: " ", startingAt: 0), "\(name) (\(Int(size)))".padding(toLength: 22, withPad: " ", startingAt: 0), a, m, u))
                }
                b.mirror = .off
            }
            let c = v.canvas
            print(String(format: "undo %.1f, redo %.1f", time { c.undo() }, time { c.redo() }))
            for g in [false, true] {
                b.stopAtGaps = g
                b.select(.fill)
                let page = Raster(width: w, height: h)
                c.replace(with: page, name: "blank")
                print(String(format: "fill the whole page%@ %.1f", g ? ", watching for gaps" : "", time { v.tool.down(Pointer(p: CGPoint(x: 5, y: 5))); v.tool.up(Pointer(p: CGPoint(x: 5, y: 5))) }))
            }
            c.undo(); c.undo(); c.undo()
            print(String(format: "rotate %.1f, undo rotate %.1f", time { c.replace(with: PageMaker.turn(c.raster, .left), name: "") }, time { c.undo() }))
            v.place(c.raster.makeImage(), name: "paste")
            var m: [Double] = []
            let mid = CGPoint(x: w / 2, y: h / 2)
            v.tool.down(Pointer(p: mid))
            for i in 1...30 { m.append(time { v.tool.drag(Pointer(p: CGPoint(x: mid.x + CGFloat(i * 3), y: mid.y))) }) }
            v.tool.up(Pointer(p: mid))
            print(String(format: "move a full-page picture: average %.1f, worst %.1f", m.reduce(0, +) / 30, m.max()!))
            v.settle()
            for f in [PictureFormat.png, .jpeg, .bmp] {
                var data = Data()
                let s = time { data = try! PictureFile.encode(c.raster, as: f) }
                print(String(format: "%@: save %.0f, open %.0f, %.1f MB", f.rawValue, s, time { _ = try! PictureFile.load(data) }, Double(data.count) / 1e6))
            }
            d.updateChangeCount(.changeCleared)
            d.close()
        }
    }

    /// A big photo must follow the hand while it is moved, stretched and turned.
    /// Cutting nearly everything out of a 12-megapixel photo and dragging it around.
    func testBigCutOutsFollowTheHand() throws {
        guard ProcessInfo.processInfo.environment["GARABATO_SPEED"] != nil else { throw XCTSkip("set GARABATO_SPEED") }
        let d = DrawingDocument(), page = Raster(width: 4032, height: 3024), box = Toolbox.shared
        var rng = SeededRandom(seed: 3)
        for _ in 0..<700 { page.fill(PixelColor(hex: UInt32(truncatingIfNeeded: rng.next()) & 0xFFFFFF), in: IRect(x: Int(rng.next() % 4032), y: Int(rng.next() % 3024), width: 330, height: 250)) }
        d.start(with: page, dpi: 96)
        d.makeWindowControllers()
        let w = d.windowControllers[0] as! DrawingWindowController, v = w.canvasView
        w.window!.setContentSize(CGSize(width: 1500, height: 900)); w.window!.layoutIfNeeded()
        func time(_ body: () -> Void) -> Double { let t = ProcessInfo.processInfo.systemUptime; body(); return (ProcessInfo.processInfo.systemUptime - t) * 1000 }
        for (shape, seeThrough) in [(SelectShape.box, false), (.lasso, false), (.box, true)] {
            box.select(.select); box.selectShape = shape; box.seeThrough = seeThrough
            v.tool.down(Pointer(p: CGPoint(x: 200, y: 200)))
            for i in 1...200 {
                let a = CGFloat(i) / 200 * 2 * .pi
                v.tool.drag(Pointer(p: shape == .box ? CGPoint(x: 200 + i * 18, y: 200 + i * 13) : CGPoint(x: 2016 - cos(a) * 1816, y: 1512 - sin(a) * 1312)))
            }
            v.tool.up(Pointer(p: shape == .box ? CGPoint(x: 3800, y: 2800) : CGPoint(x: 200, y: 1512)))
            let c = CGPoint(x: 2000, y: 1500)
            let lift = time { v.tool.down(Pointer(p: c)) }
            var all = (1...40).map { i in time { v.tool.drag(Pointer(p: CGPoint(x: c.x + CGFloat(i) * 5, y: c.y + CGFloat(i) * 3))) } }
            let up = time { v.tool.up(Pointer(p: CGPoint(x: c.x + 200, y: c.y + 120))); v.settle() }
            all.sort()
            print(String(format: "%@: cutting out %.1f ms, moving median %.1f ms, worst %.1f ms, letting go %.1f ms", "\(shape)\(seeThrough ? ", see-through" : "")", lift, all[20], all[39], up))
        }
        box.seeThrough = false
        d.close()
    }

    func testBigPhotoFollowsTheHand() throws {
        guard ProcessInfo.processInfo.environment["GARABATO_SPEED"] != nil else { throw XCTSkip("set GARABATO_SPEED") }
        let d = DrawingDocument()
        d.start(with: Raster(width: 1920, height: 1080), dpi: 96)
        d.makeWindowControllers()
        let w = d.windowControllers[0] as! DrawingWindowController, v = w.canvasView
        w.window!.setContentSize(CGSize(width: 1500, height: 900)); w.window!.layoutIfNeeded()
        for (name, width, height) in [("12 MP", 4032, 3024), ("48 MP", 8064, 6048)] {
            let photo = Raster(width: width, height: height)
            var rng = SeededRandom(seed: 3)
            for _ in 0..<700 { photo.fill(PixelColor(hex: UInt32(truncatingIfNeeded: rng.next()) & 0xFFFFFF), in: IRect(x: Int(rng.next() % UInt64(width)), y: Int(rng.next() % UInt64(height)), width: width / 12, height: height / 12)) }
            v.place(photo.makeImage(), name: "photo")
            let f = v.tool.selectionSize!
            func pull(_ what: String, from a: CGPoint, by step: (Int) -> CGPoint) {
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))         // nobody grabs a corner sooner
                v.tool.down(Pointer(p: a))
                var all: [Double] = []
                for i in 1...40 {
                    let t = ProcessInfo.processInfo.systemUptime
                    v.tool.drag(Pointer(p: step(i)))
                    all.append((ProcessInfo.processInfo.systemUptime - t) * 1000)
                }
                let t = ProcessInfo.processInfo.systemUptime
                v.tool.up(Pointer(p: step(40)))
                let last = (ProcessInfo.processInfo.systemUptime - t) * 1000
                all.sort()
                print(String(format: "%@ photo, %@: median %.1f ms, worst %.1f ms, letting go %.1f ms", name, what, all[20], all[39], last))
            }
            let c = CGPoint(x: 960, y: 540)
            pull("moved", from: c) { CGPoint(x: c.x + CGFloat($0) * 3, y: c.y + CGFloat($0)) }
            v.tool.finish()
            v.place(photo.makeImage(), name: "photo")
            let k = CGPoint(x: c.x + f.width / 2, y: c.y + f.height / 2)
            pull("stretched", from: k) { CGPoint(x: k.x - CGFloat($0) * 9, y: k.y - CGFloat($0) * 7) }
            v.tool.finish()
            v.place(photo.makeImage(), name: "photo")
            let top = CGPoint(x: c.x, y: c.y - f.height / 2 - FloatingItem.turnReach / v.zoom)
            pull("turned", from: top) { let a = CGFloat($0) * 0.02 - .pi / 2 + 0.1; return CGPoint(x: c.x + cos(a) * 500, y: c.y + sin(a) * 500) }
            v.tool.finish()
        }
        d.close()
    }
}
