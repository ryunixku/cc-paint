import XCTest
@testable import GarabatoKit

/// Uses the app like a small child with a mouse and a keyboard: any tool, any option, any command, at any
/// moment, also in the middle of a stroke. Nothing may crash, and these must always hold:
///  · the screen shows exactly what is in the picture
///  · shapes, stickers and photos are never cut off and leave nothing behind when they are moved
///  · the picture never gets see-through holes
///  · undoing everything gives back the first picture, and redoing everything the last one
///  · however far you undo, redoing everything gives back what you had, also text and pictures still being placed
///  · whatever was done just now can be taken back exactly, and done again exactly
///  · while a text box is open, the keyboard types into it, and there is never more than one
///
/// MONKEY_SEED and MONKEY_STEPS choose another run. The seed is printed when something fails.
final class MonkeyTests: XCTestCase {
    private func setting(_ k: String) -> Int? { ProcessInfo.processInfo.environment[k].flatMap { Int($0) } }

    func testRandomUse() {
        let first = setting("MONKEY_SEED") ?? 1, count = setting("MONKEY_RUNS") ?? 6, steps = setting("MONKEY_STEPS") ?? 250
        for seed in first..<(first + count) { autoreleasepool { Monkey(seed: UInt64(seed)).run(steps: steps) } }
    }
}

private final class Monkey {
    private var rng: SeededRandom
    private let seed: UInt64
    private let document = DrawingDocument(), window: DrawingWindowController, view: CanvasView, box = Toolbox.shared
    /// What the screen shows, built only from the changes the canvas reports.
    private var screen: Raster
    private var log: [String] = []
    private var number = 0

    init(seed: UInt64) {
        self.seed = seed
        rng = SeededRandom(seed: seed &* 0x9E3779B97F4A7C15)
        let page = Raster(width: 90 + Int(rng.next() % 520), height: 70 + Int(rng.next() % 380))
        for _ in 0..<12 {
            page.fill(PixelColor(hex: UInt32(truncatingIfNeeded: rng.next()) & 0xFFFFFF), in: IRect(x: Int(rng.next() % UInt64(page.width)), y: Int(rng.next() % UInt64(page.height)), width: 40, height: 30))
        }
        document.start(with: page, dpi: 96)
        document.makeWindowControllers()
        window = document.windowControllers[0] as! DrawingWindowController
        view = window.canvasView
        // Every session starts with the same choices, so its number is enough to repeat it.
        box.select(.brush); box.brush = .paint; box.pencil = .pencil; box.mirror = .off; box.steady = false; box.fillStyle = .solid; box.stopAtGaps = true
        box.shape = .rectangle; box.shapePaint = .outline; box.selectShape = .box; box.seeThrough = false; box.sticker = Sticker.all[0].id
        box.fontName = TextFonts.rounded; box.bold = false; box.italic = false; box.underline = false; box.textBackground = false; box.editsSecond = false
        box.pick(.black, second: false); box.pick(PixelColor(hex: 0xFFD400), second: true)
        for (t, size) in [(ToolKind.pencil, 5), (.eraser, 48), (.shapes, 6), (.text, 48), (.stickers, 160), (.brush, 14)] as [(ToolKind, CGFloat)] { box.select(t); box.size = size }
        window.window!.setContentSize(CGSize(width: 1000, height: 640))
        window.window!.layoutIfNeeded()
        screen = page.copy()
        let show = view.canvas.onPixels, resize = view.canvas.onResize
        view.canvas.onPixels = { [unowned self] r in screen.copyPixels(from: view.canvas.raster, in: r); show?(r) }
        view.canvas.onResize = { [unowned self] in screen = view.canvas.raster.copy(); resize?() }
    }

    private func n(_ k: Int) -> Int { Int(rng.next() % UInt64(k)) }
    private func chance(_ percent: Int) -> Bool { n(100) < percent }
    private func pick<T>(_ a: [T]) -> T { a[n(a.count)] }
    private func fail(_ s: String) { XCTFail("seed \(seed): \(s)\nlast steps: \(log.suffix(14).joined(separator: " · "))") }

    // MARK: Events

    private func somewhere() -> CGPoint {
        let w = CGFloat(view.canvas.width), h = CGFloat(view.canvas.height)
        let m: CGFloat = chance(15) ? 60 : 0          // sometimes beside the page
        return CGPoint(x: -m + rng.unit() * (w + 2 * m), y: -m + rng.unit() * (h + 2 * m))
    }

    private func mouse(_ t: NSEvent.EventType, _ p: CGPoint, _ f: NSEvent.ModifierFlags, clicks: Int = 1) -> NSEvent {
        number += 1
        return NSEvent.mouseEvent(with: t, location: view.convert(view.toView(p), to: nil), modifierFlags: f, timestamp: 0, windowNumber: window.window!.windowNumber, context: nil, eventNumber: number, clickCount: clicks, pressure: 1)!
    }

    private func key(_ code: UInt16, _ s: String, _ f: NSEvent.ModifierFlags = []) {
        guard (window.window?.firstResponder as? NSTextView) == nil else { return }
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
    }

    /// Press, wander about, let go. Now and then something else happens before the button is released.
    private func stroke(interrupted: Bool) {
        let right = chance(12), f: NSEvent.ModifierFlags = chance(15) ? .shift : chance(8) ? .option : []
        // Prefer grabbing something that is already there.
        var p = somewhere()
        if view.tool.hasSelection, chance(60) {
            let r = view.tool.outlineArea
            if r.width > 0 { p = view.toPage(pick([CGPoint(x: r.midX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.midX, y: r.minY - 30)])) }
        } else if let r = view.tool.writing?.superview?.frame, chance(60) {
            p = view.toPage(pick([CGPoint(x: r.midX, y: r.minY - 4), CGPoint(x: r.minX - 6, y: r.midY), CGPoint(x: r.maxX + 6, y: r.midY)]))
        }
        if chance(6) {
            // One of the tabs that make the paper bigger or smaller.
            let r = view.pageRect
            p = view.toPage(pick([CGPoint(x: r.maxX + 8, y: r.midY), CGPoint(x: r.midX, y: r.maxY + 8), CGPoint(x: r.maxX + 8, y: r.maxY + 8)]))
        }
        log.append("\(right ? "right " : "")stroke\(interrupted ? " interrupted" : "") with \(box.tool)")
        let down = mouse(right ? .rightMouseDown : .leftMouseDown, p, f, clicks: chance(10) ? 2 : 1)
        if right { view.rightMouseDown(with: down) } else { view.mouseDown(with: down) }
        let count = chance(20) ? 0 : 1 + n(14)
        // A finger on the other button now and then
        let slip = chance(6) ? n(max(1, count)) : -1
        for i in 0..<count {
            if i == slip {
                let d = mouse(right ? .leftMouseDown : .rightMouseDown, p, []), u = mouse(right ? .leftMouseUp : .rightMouseUp, p, [])
                if right { view.mouseDown(with: d); view.mouseUp(with: u) } else { view.rightMouseDown(with: d); view.rightMouseUp(with: u) }
            }
            p = chance(8) ? somewhere() : CGPoint(x: p.x + (rng.unit() - 0.5) * 90, y: p.y + (rng.unit() - 0.5) * 90)
            let e = mouse(right ? .rightMouseDragged : .leftMouseDragged, p, f)
            if right { view.rightMouseDragged(with: e) } else { view.mouseDragged(with: e) }
            if chance(30) { view.tool.tick() }
            if interrupted && i == count / 2 { command() }
            if interrupted && chance(15) { option() }
        }
        let up = mouse(right ? .rightMouseUp : .leftMouseUp, p, f)
        if right { view.rightMouseUp(with: up) } else { view.mouseUp(with: up) }
    }

    // MARK: Things to press

    private func option() {
        let b = box
        switch n(20) {
        case 0...5: b.select(pick(ToolKind.allCases))
        case 6: b.brush = pick(BrushKind.brushes)
        case 7: b.pencil = pick(BrushKind.pencils)
        case 8: b.mirror = pick(MirrorMode.allCases)
        case 9: b.steady.toggle()
        case 10: b.fillStyle = pick(FillStyle.allCases); b.stopAtGaps.toggle()
        case 11, 12: b.shape = pick(ShapeKind.allCases)
        case 13: b.shapePaint = pick(ShapePaint.allCases)
        case 14: b.selectShape = chance(50) ? .box : .lasso; b.seeThrough = chance(40)
        case 15: b.sticker = pick(Sticker.all).id
        case 16: b.fontName = pick(TextFonts.friendly); b.bold.toggle(); b.italic = chance(30); b.underline = chance(30); b.textBackground = chance(30)
        case 17: b.size = CGFloat(1 + n(chance(20) ? 400 : 50))
        case 18: b.swapColors()
        default: b.pick(PixelColor(hex: UInt32(truncatingIfNeeded: rng.next()) & 0xFFFFFF), second: chance(40))
        }
        log.append("option → \(b.tool), \(b.strokeBrush?.rawValue ?? "-"), \(b.shape), size \(Int(b.size))")
    }

    private func command() {
        let w = window, c = view.canvas
        let all: [(String, () -> Void)] = [
            ("undo", w.undoDrawing), ("undo", w.undoDrawing), ("undo", w.undoDrawing), ("redo", w.redoDrawing), ("redo", w.redoDrawing),
            ("undo and redo", thereAndBack), ("undo and redo", thereAndBack),
            ("rotate left", { w.rotateLeft(nil) }), ("rotate right", { w.rotateRight(nil) }), ("half turn", { w.rotateHalf(nil) }), ("flip sideways", { w.flipSideways(nil) }), ("flip down", { w.flipDown(nil) }),
            ("gray", { w.makeGray(nil) }), ("invert", { w.invertColors(nil) }), ("clear", { w.clearPage() }),
            ("select all", w.selectEverything), ("deselect", { w.deselect(nil) }), ("duplicate", w.duplicateSelection), ("delete", w.deleteSelection),
            ("copy", { [view] in _ = view.tool.copyImage() }),
            ("crop", { [view] in if view.tool.hasSelection { w.cropSelection() } }),
            ("resize", { [self] in
                view.settle()
                let a = 40 + n(600), b = 40 + n(500)
                c.replace(with: chance(50) ? PageMaker.stretch(c.raster, width: a, height: b) : PageMaker.repaper(c.raster, width: a, height: b), name: "resize")
            }),
            ("paste", { [self] in
                let r = Raster(width: 1 + n(700), height: 1 + n(300), fill: nil)
                r.fill(.black, in: IRect(x: 0, y: 0, width: r.width / 2, height: r.height))
                view.place(r.makeImage(), name: "paste", at: chance(50) ? somewhere() : nil)
            }),
            ("paste text", { [self] in w.pasteText(pick(["Texto pegado", "ñ", "uno\ndos\ntres"])) }),
            ("closer", { w.zoom(1) }), ("farther", { w.zoom(-1) }), ("fit", w.fitPage), ("grid", { w.toggleGrid(nil) }), ("rulers", { w.toggleRulers(nil); w.window?.layoutIfNeeded() }),
            ("language", w.rebuildPanels),
            ("save", { [document] in document.rescueNow() }),
            ("esc", { [self] in key(53, "\u{1b}") }), ("return", { [self] in key(36, "\r") }), ("delete key", { [self] in key(51, "\u{7f}") }),
            ("arrow", { [self] in key(UInt16(123 + n(4)), "", chance(50) ? .shift : []) }),
            ("letter", { [self] in key(0, pick(["b", "p", "e", "f", "s", "t", "k", "v", "i", "z", "x", "[", "]", "ñ", "1"])) }),
            ("erase", { if let t = w.window?.firstResponder as? NSTextView { t.selectAll(nil); t.deleteBackward(nil) } }),
            // The accent key was pressed, the letter that belongs to it is still to come.
            ("accent", { if let t = w.window?.firstResponder as? NSTextView { t.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) } }),
            ("accented letter", { if let t = w.window?.firstResponder as? NSTextView { t.insertText("á", replacementRange: NSRange(location: NSNotFound, length: 0)) } }),
            ("leave the text", { if let t = w.window?.firstResponder as? NSTextView { t.cancelOperation(nil) } }),
            ("type", { [self] in if let t = w.window?.firstResponder as? NSTextView { t.insertText(pick(["Hola", " mundo ", "\n", "ñandú", "🙂", "Río de Janeiro es una ciudad muy grande y muy bonita"]), replacementRange: NSRange(location: NSNotFound, length: 0)) } }),
        ]
        let (name, body) = pick(all)
        log.append(name)
        let exact = ["rotate left", "rotate right", "half turn", "flip sideways", "flip down", "gray", "invert", "clear", "deselect", "duplicate", "delete", "crop", "resize", "paste", "paste text", "language", "esc", "return", "delete key"]
        if exact.contains(name), chance(60) { takingBack(body) } else { body() }
    }

    /// Does something and checks that Undo leads back to exactly what was there before, and Redo to what came of it.
    private func takingBack(_ body: () -> Void) {
        // Letters, corners of an open polygon and colours of a text box are steps of their own kind.
        guard !view.isBeingDrawnOn, view.tool.hasSelection || !view.tool.isBusy else { return body() }
        let before = view.pictureWithPendingWork()
        body()
        guard !view.isBeingDrawnOn, view.tool.hasSelection || !view.tool.isBusy else { return }
        let after = view.pictureWithPendingWork()
        var presses = 0
        while !same(view.pictureWithPendingWork(), before), presses < 6, window.canUndo { window.undoDrawing(); presses += 1 }
        if !same(view.pictureWithPendingWork(), before) { fail("this cannot be taken back with \(presses) × undo, \(view.canvas.undoCount) steps left, busy \(view.tool.isBusy): \(difference(view.pictureWithPendingWork(), before))") }
        for _ in 0..<presses where window.canRedo { window.redoDrawing() }
        if !same(view.pictureWithPendingWork(), after) { fail("this cannot be done again after \(presses) × undo: \(difference(view.pictureWithPendingWork(), after))") }
    }

    /// Only checked when there was nothing to redo before, because redo could do more then.
    private func thereAndBack() {
        // The page can still have redo steps of its own while something new is being placed.
        guard !view.isBeingDrawnOn, !view.canvas.canRedo, !view.tool.canRedoInside else { return }
        let before = view.pictureWithPendingWork(), what = "\(view.tool!)".components(separatedBy: ".").last ?? "", presses = 1 + n(8)
        for _ in 0..<presses where window.canUndo { window.undoDrawing() }
        var back = 0
        while window.canRedo, back < 1000 { window.redoDrawing(); back += 1 }
        let after = view.pictureWithPendingWork()
        if !same(after, before) { fail("\(presses) × undo and \(back) × redo do not return to the same picture (\(what)): \(difference(after, before))") }
    }

    private func difference(_ a: Raster, _ b: Raster) -> String {
        guard a.width == b.width, a.height == b.height else { return "\(a.width)×\(a.height) instead of \(b.width)×\(b.height)" }
        var count = 0, worst = 0, area = IRect.empty
        for y in 0..<a.height { for x in 0..<a.width where a[x, y] != b[x, y] {
            count += 1
            area = area.union(IRect(x: x, y: y, width: 1, height: 1))
            for s in [0, 8, 16] as [UInt32] { worst = max(worst, abs(Int(a[x, y] >> s & 255) - Int(b[x, y] >> s & 255))) }
        } }
        return "\(count) pixels in \(area.cgRect), by \(worst) of 255"
    }

    // MARK: Checks

    private func check() {
        if let t = view.tool.writing, window.window?.firstResponder !== t { fail("the keyboard does not type into the open text box") }
        func boxes(_ v: NSView) -> Int { (v is NSTextView ? 1 : 0) + v.subviews.reduce(0) { $0 + boxes($1) } }
        if boxes(view) != (view.tool.writing == nil ? 0 : 1) { fail("\(boxes(view)) text boxes on the page") }
        let r = view.canvas.raster
        for y in 0..<r.height where memcmp(r.row(y), screen.row(y), r.width * 4) != 0 {
            let x = (0..<r.width).first { r.row(y)[$0] != screen.row(y)[$0] }!
            fail("the screen is out of date at \(x),\(y)")
            screen = r.copy()
            break
        }
        search: for y in 0..<r.height { for x in 0..<r.width where r.row(y)[x] >> 24 != 255 { fail("see-through pixel at \(x),\(y)"); break search } }
    }

    /// Only the area around an item is painted again when it moves. The result has to be the same as with the whole page.
    private func checkItem() {
        guard let i = (view.tool as? ItemTool)?.item, !view.isBeingDrawnOn else { return }
        let c = view.canvas, whole = Raster(width: c.width, height: c.height)
        c.touch(c.bounds)
        for y in 0..<c.height { memcpy(whole.row(y), c.originalPixels.advanced(by: y * c.raster.bytesPerRow / 4), c.width * 4) }
        i.hole?.fill(whole.context, c.paper)
        i.draw(in: whole.context)
        whole.makeSolid(in: whole.bounds)
        if !same(c.raster, whole) { fail("\(i.body) in \(i.frame), turned by \(i.angle), is not painted completely: \(difference(c.raster, whole))") }
    }

    private func same(_ a: Raster, _ b: Raster) -> Bool {
        a.width == b.width && a.height == b.height && (0..<a.height).allSatisfy { memcmp(a.row($0), b.row($0), a.width * 4) == 0 }
    }

    func run(steps: Int) {
        let canvas = view.canvas, start = canvas.raster.copy()
        canvas.historyLimit = .max
        for i in 0..<steps {
            autoreleasepool {
                switch n(100) {
                case ..<45: if chance(40) { takingBack { stroke(interrupted: false) } } else { stroke(interrupted: false) }
                case ..<60: stroke(interrupted: true)
                case ..<80: option()
                default: command()
                }
                checkItem()
                if i % 5 == 0 { check() }
                if i % 20 == 0 { view.overlay.display(); window.window?.layoutIfNeeded() }
            }
        }
        view.settle()
        check()
        let end = canvas.raster.copy(), count = canvas.undoCount
        while canvas.canUndo { canvas.undo() }
        if !same(canvas.raster, start) { fail("undoing \(count) steps does not give back the first picture") }
        // Not everything that can be redone: some of it may have been undone before the last picture was taken.
        for _ in 0..<count { canvas.redo() }
        if !same(canvas.raster, end) { fail("redoing \(count) steps does not give back the last picture") }
        check()
        document.close()
    }
}
