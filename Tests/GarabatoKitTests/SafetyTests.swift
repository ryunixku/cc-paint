import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GarabatoKit

/// Nothing a child has made may get lost: not by a stray key, not by a crash, not by another window.
final class SafetyTests: XCTestCase {
    private var folder: URL!
    private var number = 0

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("garabato-safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let b = Toolbox.shared
        // The toolbox remembers everything between launches, also those of the tests.
        for (t, size) in [(ToolKind.shapes, 8.0), (.text, 64), (.stickers, 180), (.pencil, 3), (.eraser, 40)] { b.select(t); b.size = size }
        b.select(.brush); b.brush = .paint; b.size = 12; b.mirror = .off; b.steady = false; b.shape = .rectangle; b.shapePaint = .both; b.selectShape = .box; b.seeThrough = false
        b.pick(PixelColor(hex: 0xE8202A), second: false); b.pick(PixelColor(hex: 0x1C98EE), second: true)
        b.editsSecond = false; b.textBackground = false; b.underline = false; b.italic = false; b.bold = false; b.fontName = TextFonts.rounded; b.sticker = Sticker.all[0].id
        CanvasView.current = nil
    }

    override func tearDown() {
        for d in documents { d.updateChangeCount(.changeCleared); d.canvasView?.tool.finish(); d.updateChangeCount(.changeCleared); d.close() }
        documents = []
        CanvasView.current = nil
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("Lost").path)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Helpers

    private var documents: [DrawingDocument] = []

    private func window(_ w: Int = 600, _ h: Int = 400) -> DrawingWindowController {
        let d = DrawingDocument()
        d.start(with: Raster(width: w, height: h), dpi: 96)
        d.makeWindowControllers()
        documents.append(d)
        let c = d.windowControllers[0] as! DrawingWindowController
        c.window!.setContentSize(CGSize(width: 1000, height: 700)); c.window!.layoutIfNeeded()
        return c
    }

    private func mouse(_ t: NSEvent.EventType, _ v: CanvasView, _ x: CGFloat, _ y: CGFloat, _ f: NSEvent.ModifierFlags = []) {
        number += 1
        let e = NSEvent.mouseEvent(with: t, location: v.convert(v.toView(CGPoint(x: x, y: y)), to: nil), modifierFlags: f, timestamp: 0, windowNumber: v.window!.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: 1)!
        switch t {
        case .leftMouseDown: v.mouseDown(with: e)
        case .leftMouseDragged: v.mouseDragged(with: e)
        case .leftMouseUp: v.mouseUp(with: e)
        case .rightMouseDown: v.rightMouseDown(with: e)
        case .rightMouseDragged: v.rightMouseDragged(with: e)
        case .rightMouseUp: v.rightMouseUp(with: e)
        case .otherMouseDown: v.otherMouseDown(with: e)
        case .otherMouseDragged: v.otherMouseDragged(with: e)
        case .otherMouseUp: v.otherMouseUp(with: e)
        default: XCTFail("\(t)")
        }
    }

    private func pull(_ v: CanvasView, _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ f: NSEvent.ModifierFlags = []) {
        mouse(.leftMouseDown, v, a.0, a.1, f)
        for i in 1...6 { let t = CGFloat(i) / 6; mouse(.leftMouseDragged, v, a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, f) }
        mouse(.leftMouseUp, v, b.0, b.1, f)
    }

    private func click(_ v: CanvasView, _ x: CGFloat, _ y: CGFloat) { mouse(.leftMouseDown, v, x, y); mouse(.leftMouseUp, v, x, y) }

    private func key(_ v: CanvasView, _ code: UInt16, _ s: String = "", up: Bool = false, _ f: NSEvent.ModifierFlags = []) {
        let e = NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
        if up { v.keyUp(with: e) } else { v.keyDown(with: e) }
    }

    private func flags(_ v: CanvasView, _ f: NSEvent.ModifierFlags) {
        v.flagsChanged(with: NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!)
    }

    private func same(_ a: Raster, _ b: Raster) -> Bool {
        a.width == b.width && a.height == b.height && (0..<a.height).allSatisfy { memcmp(a.row($0), b.row($0), a.width * 4) == 0 }
    }

    private func photo(_ w: Int = 160, _ h: Int = 120) -> CGImage {
        let r = Raster(width: w, height: h)
        for y in 0..<h { for x in 0..<w { r[x, y] = PixelColor(r: UInt8(x * 255 / w), g: UInt8(y * 255 / h), b: UInt8((x * y) & 255)).bgra } }
        return r.makeImage()
    }

    private func type(_ w: DrawingWindowController, _ s: String) {
        guard let t = w.window?.firstResponder as? NSTextView else { return XCTFail("no text box is open") }
        t.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0))
        // Each call is a separate event in real life, and so a separate step.
        t.undoManager?.endUndoGrouping(); t.undoManager?.beginUndoGrouping()
    }

    // MARK: Undo never destroys

    func testUndoingTextCanAlwaysBeRedone() {
        let w = window(), v = w.canvasView, blank = v.canvas.raster.copy()
        Toolbox.shared.select(.text)
        click(v, 60, 90)
        (w.window?.firstResponder as? NSTextView)?.insertText("Río", replacementRange: NSRange(location: NSNotFound, length: 0))
        let written = v.pictureWithPendingWork()
        XCTAssertFalse(same(written, blank), "text being typed belongs to the safety copy")
        XCTAssertTrue(same(v.canvas.raster, blank))
        for _ in 0..<5 { w.undoDrawing() }
        XCTAssertTrue(same(v.canvas.raster, blank))
        XCTAssertFalse(v.tool.isBusy, "enough presses close the box")
        w.redoDrawing()
        XCTAssertTrue(same(v.canvas.raster, written), "the text comes back")
    }

    /// Undone or deleted, text comes back even after its box has closed.
    func testTextThatIsGoneBeforeTheBoxCloses() throws {
        for (name, close) in endings {
            let w = window(), v = w.canvasView, b = Toolbox.shared, blank = v.canvas.raster.copy()
            b.select(.brush); b.select(.text); b.size = 60
            click(v, 100, 150); type(w, "Hola")
            let written = v.pictureWithPendingWork()
            while (v.tool as? TextTool)?.typedText.isEmpty == false { w.undoDrawing() }
            close(self, w)
            XCTAssertFalse(v.tool.isBusy, name)
            XCTAssertTrue(same(v.canvas.raster, blank), name)
            XCTAssertTrue(w.canRedo, "\(name): what was taken back can be redone")
            w.redoDrawing()
            XCTAssertTrue(same(v.canvas.raster, written), name)
            w.undoDrawing()
            // Deleted with the keyboard instead, by accident perhaps.
            b.select(.brush); b.select(.text)
            click(v, 100, 150); type(w, "Hola")
            let t = try XCTUnwrap(w.window!.firstResponder as? NSTextView)
            t.selectAll(nil); t.deleteBackward(nil)
            close(self, w)
            XCTAssertTrue(same(v.canvas.raster, blank), name)
            w.undoDrawing()
            XCTAssertTrue(same(v.canvas.raster, written), "\(name): what was deleted can be undone")
            for _ in 0..<2 { w.undoDrawing() }
            XCTAssertTrue(same(v.canvas.raster, blank), name)
        }
    }

    /// Real key presses, because the system joins those into steps of its own.
    private func press(_ t: NSTextView, _ s: String, times: Int = 1) {
        for _ in 0..<times { for c in s {
            guard t.window != nil else { return XCTFail("the text box has closed") }
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: t.window!.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: c == "\u{7f}" ? 51 : 0)!
            t.keyDown(with: e)
            // Undo puts everything that happens within one turn of the event loop into one step.
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
        } }
    }

    func testBackspacedTextComesBack() throws {
        let w = window(), v = w.canvasView, b = Toolbox.shared, blank = v.canvas.raster.copy()
        b.select(.text); b.size = 60
        click(v, 100, 150)
        let t = try XCTUnwrap(w.window!.firstResponder as? NSTextView), tool = v.tool as! TextTool
        press(t, "Hola")
        XCTAssertEqual(tool.typedText, "Hola")
        press(t, "\u{7f}", times: 4)
        XCTAssertEqual(tool.typedText, "")
        w.undoDrawing()
        XCTAssertEqual(tool.typedText, "Hola", "everything erased in one go comes back in one go")
        press(t, "s"); press(t, "\u{7f}", times: 2)
        XCTAssertEqual(tool.typedText, "Hol")
        w.undoDrawing(); XCTAssertEqual(tool.typedText, "Holas")
        w.undoDrawing(); XCTAssertEqual(tool.typedText, "Hola")
        let written = v.pictureWithPendingWork()
        press(t, "\u{7f}", times: 4)
        click(v, 590, 390)
        XCTAssertFalse(v.tool.isBusy)
        XCTAssertTrue(same(v.canvas.raster, blank))
        w.undoDrawing()
        XCTAssertTrue(same(v.canvas.raster, written), "also after the box has closed")
    }

    /// Commands can arrive while the mouse button is still held down.
    func testPastingWithTheButtonHeld() throws {
        let w = window(), v = w.canvasView, b = Toolbox.shared
        func boxes(_ v: NSView) -> Int { (v is NSTextView ? 1 : 0) + v.subviews.reduce(0) { $0 + boxes($1) } }
        b.select(.text); b.size = 40
        mouse(.leftMouseDown, v, 100, 150)
        v.settle()
        (v.tool as! TextTool).open(at: CGPoint(x: 50, y: 50), width: 300, text: "Pegado")
        mouse(.leftMouseUp, v, 100, 150)
        XCTAssertEqual(boxes(v), 1, "one text box, not two")
        XCTAssertEqual((v.tool as! TextTool).typedText, "Pegado")
        b.select(.select)
        XCTAssertEqual(boxes(v), 0)

        // The same while the edge of the page is being pulled.
        let c = window(300, 200), z = c.canvasView, edge = z.toPage(CGPoint(x: z.pageRect.maxX + 8, y: z.pageRect.midY))
        mouse(.leftMouseDown, z, edge.x, edge.y)
        mouse(.leftMouseDragged, z, edge.x + 60, edge.y)
        z.place(photo(80, 60), name: "photo", at: CGPoint(x: 100, y: 100))
        mouse(.leftMouseUp, z, edge.x + 60, edge.y)
        XCTAssertGreaterThan(z.canvas.width, 300)
        let once = z.pictureWithPendingWork()
        func ink(_ r: Raster) -> Int { (0..<r.height).reduce(0) { n, y in n + (0..<r.width).filter { r.row(y)[$0] != 0xFFFF_FFFF }.count } }
        let amount = ink(once)
        XCTAssertGreaterThan(amount, 0)
        if z.tool.hasSelection { pull(z, (100, 100), (200, 100)) } else { b.select(.select); pull(z, (55, 65), (145, 135)); pull(z, (100, 100), (200, 100)) }
        z.settle()
        XCTAssertEqual(ink(z.canvas.raster), amount, "the photo is there once")
        while c.canUndo { c.undoDrawing() }
        XCTAssertEqual(ink(z.canvas.raster), 0); XCTAssertEqual(z.canvas.width, 300)
    }

    func testClosingAnUnchangedDrawingFilesNothing() throws {
        let w = window(), v = w.canvasView, d = documents.last!, b = Toolbox.shared
        pull(v, (50, 50), (300, 200))
        d.updateChangeCount(.changeCleared)
        let lost = RescueStore.shared.lostDrawings().count
        b.select(.text); click(v, 100, 150); type(w, "Hola")
        XCTAssertTrue(d.isDocumentEdited)
        let t = try XCTUnwrap(w.window!.firstResponder as? NSTextView)
        t.selectAll(nil); t.deleteBackward(nil)
        XCTAssertFalse(d.isDocumentEdited, "nothing has changed after all")
        d.close(); documents.removeLast()
        RescueStore.shared.flush()
        XCTAssertEqual(RescueStore.shared.lostDrawings().count, lost)
    }

    func testRedoWithAnEmptiedTextBox() throws {
        let w = window(), v = w.canvasView, b = Toolbox.shared
        pull(v, (50, 50), (300, 200))
        w.undoDrawing()
        XCTAssertTrue(w.canRedo)
        b.select(.text); click(v, 100, 150)
        XCTAssertTrue(w.canRedo, "an empty box is not in the way")
        type(w, "Hola")
        XCTAssertFalse(w.canRedo)
        let t = try XCTUnwrap(w.window!.firstResponder as? NSTextView)
        t.selectAll(nil); t.deleteBackward(nil)
        let could = w.canRedo
        w.redoDrawing()
        // Either the stroke returns, or Redo says from the start that there is nothing to return.
        XCTAssertEqual(could, !same(v.canvas.raster, Raster(width: 600, height: 400)))
        w.undoDrawing()
        XCTAssertEqual((v.tool as? TextTool)?.typedText, "Hola", "and the text can still be brought back")
    }

    func testTurningAPieceThereAndBackIsNoChange() {
        let w = window(), v = w.canvasView, b = Toolbox.shared, d = documents.last!
        pull(v, (50, 50), (300, 200)); pull(v, (60, 300), (300, 300))
        w.undoDrawing()
        d.updateChangeCount(.changeCleared)
        let steps = v.canvas.undoCount
        for shape in [SelectShape.box, .lasso] {
            b.select(.brush); b.select(.select); b.selectShape = shape
            if shape == .box { pull(v, (100, 60), (240, 200)) } else {
                mouse(.leftMouseDown, v, 100, 60)
                for p in [(240, 60), (240, 200), (100, 200)] as [(CGFloat, CGFloat)] { mouse(.leftMouseDragged, v, p.0, p.1) }
                mouse(.leftMouseUp, v, 100, 60)
            }
            w.rotateRight(nil); w.rotateLeft(nil)
            click(v, 590, 390)
            XCTAssertFalse(v.tool.hasSelection)
            XCTAssertEqual(v.canvas.undoCount, steps, "\(shape)")
            XCTAssertTrue(w.canRedo, "\(shape)")
            XCTAssertFalse(d.isDocumentEdited, "\(shape)")
        }
    }

    /// The ways to be done with something.
    private var endings: [(String, (SafetyTests, DrawingWindowController) -> Void)] {
        [("click", { $0.click($1.canvasView, 590, 390) }),
         ("Esc", { t, w in if let x = w.window!.firstResponder as? NSTextView { x.cancelOperation(nil) } else { t.key(w.canvasView, 53) } }),
         ("another tool", { _, _ in Toolbox.shared.select(.pencil) })]
    }

    func testTheKeyboardStaysWithTheText() throws {
        let w = window(), v = w.canvasView, b = Toolbox.shared
        b.select(.text); b.size = 60
        click(v, 100, 150); type(w, "Ho")
        let t = try XCTUnwrap(w.window!.firstResponder as? NSTextView), tool = v.tool as! TextTool
        func edge(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat) { let f = t.superview!.frame, p = v.toPage(CGPoint(x: f.minX + f.width * x, y: f.minY + f.height * y)); return (p.x, p.y) }
        let a = edge(0.5, 0), before = t.superview!.frame
        pull(v, a, (a.0 + 50, a.1 + 30))
        XCTAssertNotEqual(t.superview!.frame.origin, before.origin, "moved")
        XCTAssertTrue(w.window!.firstResponder === t); type(w, "l")
        let r = edge(1, 0.5)
        pull(v, r, (r.0 + 80, r.1))
        XCTAssertTrue(w.window!.firstResponder === t, "made wider"); type(w, "a")
        mouse(.otherMouseDown, v, 400, 300); mouse(.otherMouseDragged, v, 380, 300); mouse(.otherMouseUp, v, 380, 300)
        XCTAssertTrue(w.window!.firstResponder === t, "the page was moved"); type(w, "!")
        // A click on the page brings the window back to the front, and only that.
        let e = NSEvent.mouseEvent(with: .leftMouseDown, location: v.convert(v.toView(CGPoint(x: 500, y: 350)), to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.window!.windowNumber, context: nil, eventNumber: 9_999, clickCount: 1, pressure: 1)!
        XCTAssertTrue(v.acceptsFirstMouse(for: e))
        v.mouseDown(with: e); v.mouseUp(with: e)
        XCTAssertTrue(w.window!.firstResponder === t); type(w, "!")
        XCTAssertEqual(tool.typedText, "Hola!!")
        click(v, 590, 390)
        XCTAssertTrue(w.window!.firstResponder === v, "done")
    }

    func testAnEmptyTextBoxCostsNoStep() {
        let w = window(), v = w.canvasView
        pull(v, (50, 50), (300, 200))
        let drawn = v.canvas.raster.copy()
        Toolbox.shared.select(.text)
        click(v, 60, 90)
        XCTAssertTrue(v.tool.isBusy)
        w.undoDrawing()
        XCTAssertFalse(v.tool.isBusy)
        XCTAssertTrue(same(v.canvas.raster, drawn), "only the empty box goes")
        w.undoDrawing()
        XCTAssertFalse(same(v.canvas.raster, drawn))
    }

    func testMovesOfAPhotoAreUndoneOneByOne() {
        let w = window(), v = w.canvasView, blank = v.canvas.raster.copy()
        v.place(photo(), name: "photo", at: CGPoint(x: 200, y: 150))
        let first = v.canvas.raster.copy()
        pull(v, (200, 150), (320, 210))
        let second = v.canvas.raster.copy()
        w.rotateRight(nil)
        let third = v.canvas.raster.copy()
        XCTAssertFalse(same(second, third))
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, second), "turned back")
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, first), "moved back")
        XCTAssertTrue(v.tool.hasSelection, "it can still be moved")
        w.redoDrawing(); XCTAssertTrue(same(v.canvas.raster, second))
        w.redoDrawing(); XCTAssertTrue(same(v.canvas.raster, third))
        for _ in 0..<3 { w.undoDrawing() }
        XCTAssertTrue(same(v.canvas.raster, blank), "and in the end the photo itself")
        XCTAssertFalse(v.tool.hasSelection)
        w.redoDrawing(); XCTAssertTrue(same(v.canvas.raster, third), "which redo brings back the way it was in the end")
    }

    /// Pushed off the page, a photo or a text is out of sight, but never lost.
    func testThingsLeftBesideThePage() throws {
        let photo = photo()
        for kind in ["photo", "text"] {
            func put(_ w: DrawingWindowController) {
                let v = w.canvasView, b = Toolbox.shared
                if kind == "photo" { v.place(photo, name: "photo", at: CGPoint(x: 200, y: 150)) } else {
                    b.select(.text); b.size = 60
                    click(v, 120, 150); type(w, "Hola")
                }
            }
            func push(_ w: DrawingWindowController) {
                let v = w.canvasView
                var a = CGPoint(x: 200, y: 150)
                if let t = w.window!.firstResponder as? NSTextView { a = v.toPage(CGPoint(x: t.superview!.frame.midX, y: t.superview!.frame.minY)) }
                for _ in 0..<2 { pull(v, (a.x, a.y), (a.x + 700, a.y)); a.x += 700 }
                XCTAssertTrue(same(v.pictureWithPendingWork(), blank), "\(kind) is off the page")
            }
            let blank = Raster(width: 600, height: 400)
            for (name, close) in endings {
                let w = window(), v = w.canvasView
                put(w)
                let placed = v.pictureWithPendingWork()
                XCTAssertFalse(same(placed, blank))
                push(w)
                close(self, w)
                XCTAssertFalse(v.tool.isBusy, "\(kind), \(name)")
                XCTAssertTrue(same(v.canvas.raster, blank))
                XCTAssertTrue(w.canUndo, "\(kind), \(name)")
                w.undoDrawing()
                XCTAssertFalse(same(v.canvas.raster, blank), "\(kind), \(name): it comes back")
                if kind == "photo" { XCTAssertTrue(same(v.canvas.raster, placed), "where it was last seen") }
                w.undoDrawing()
                XCTAssertTrue(same(v.canvas.raster, blank)); XCTAssertFalse(w.canUndo)
                Toolbox.shared.select(.brush)
            }
            // All the way back and forward again.
            let w = window(), v = w.canvasView
            put(w); push(w)
            // First the two moves of the photo or everything typed, then one more press for the thing itself.
            if let t = v.tool as? TextTool { while !t.typedText.isEmpty { w.undoDrawing() } } else { for _ in 0..<2 { w.undoDrawing() } }
            XCTAssertTrue(v.tool.isBusy)
            w.undoDrawing()
            XCTAssertFalse(w.canUndo, kind)
            XCTAssertTrue(same(v.canvas.raster, blank)); XCTAssertFalse(v.tool.isBusy)
            XCTAssertTrue(w.canRedo, kind)
            w.redoDrawing()
            XCTAssertFalse(same(v.canvas.raster, blank), "\(kind) returns")
            while w.canRedo { w.redoDrawing() }
            XCTAssertTrue(same(v.canvas.raster, blank), "and goes off the page once more, as it did")
            Toolbox.shared.select(.brush)
        }
    }

    /// Going back past a polygon and forward again: first the stroke before it, then the polygon.
    func testUndoingAPolygonAndWhatCameBefore() {
        let w = window(), v = w.canvasView, b = Toolbox.shared, blank = v.canvas.raster.copy()
        pull(v, (50, 50), (300, 60))
        let line = v.canvas.raster.copy()
        b.select(.shapes); b.shape = .polygon
        for p in [(100, 100), (300, 120), (250, 300)] { click(v, CGFloat(p.0), CGFloat(p.1)) }
        let three = v.pictureWithPendingWork()
        for _ in 0..<3 { w.undoDrawing() }
        XCTAssertTrue(same(v.pictureWithPendingWork(), line)); XCTAssertFalse(v.tool.isBusy)
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, blank))
        w.redoDrawing(); XCTAssertTrue(same(v.canvas.raster, line))
        w.redoDrawing(); XCTAssertTrue(same(v.canvas.raster, three))
        XCTAssertFalse(w.canRedo)
        // A single corner is not worth a step.
        click(v, 400, 300)
        w.undoDrawing()
        XCTAssertFalse(v.tool.isBusy); XCTAssertTrue(same(v.canvas.raster, three))
    }

    func testDeleteEscapeAndClearCanBeUndone() {
        for (name, code) in [("delete", UInt16(51)), ("escape", 53)] {
            let w = window(), v = w.canvasView, blank = v.canvas.raster.copy()
            v.place(photo(), name: "photo", at: CGPoint(x: 200, y: 150))
            pull(v, (200, 150), (260, 190))
            let placed = v.canvas.raster.copy()
            key(v, code)
            XCTAssertTrue(same(v.canvas.raster, blank), name)
            w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, placed), "\(name): the photo comes back")
            w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, blank), name)
        }
        let w = window(), v = w.canvasView, blank = v.canvas.raster.copy()
        v.place(photo(), name: "photo", at: CGPoint(x: 200, y: 150))
        let placed = v.canvas.raster.copy()
        w.clearPage()
        XCTAssertTrue(same(v.canvas.raster, blank))
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, placed), "clearing the page and undoing it keeps the photo")
        Toolbox.shared.select(.text)
        click(v, 40, 300)
        type(w, "Hola")
        let written = v.pictureWithPendingWork()
        w.clearPage()
        XCTAssertTrue(same(v.canvas.raster, blank))
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, written), "and the text")
    }

    /// A piece cut out of the drawing leaves a gap when it is deleted, and undo closes it again.
    func testDeletingAMovedPiece() {
        let w = window(), v = w.canvasView
        v.place(photo(300, 300), name: "photo", at: CGPoint(x: 200, y: 200)); v.settle()
        let whole = v.canvas.raster.copy()
        Toolbox.shared.select(.select)
        pull(v, (100, 100), (200, 180))
        pull(v, (150, 140), (450, 260))
        let moved = v.canvas.raster.copy()
        XCTAssertEqual(moved.color(at: 150, 140).hexString, "#FFFFFF", "the gap")
        key(v, 51)
        XCTAssertEqual(v.canvas.raster.color(at: 150, 140).hexString, "#FFFFFF", "the gap stays")
        XCTAssertEqual(v.canvas.raster.color(at: 450, 260).hexString, "#FFFFFF", "the piece is gone")
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, moved))
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, whole))
        // Without moving it first
        pull(v, (100, 100), (200, 180)); key(v, 51)
        XCTAssertEqual(v.canvas.raster.color(at: 150, 140).hexString, "#FFFFFF")
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, whole))
    }

    /// A freehand piece takes along exactly the pixels it leaves blank: none stays behind at the edge, none is doubled.
    func testFreehandPiecesTakeEveryPixelAlong() {
        let b = Toolbox.shared
        for seed in 1...12 {
            let w = window(), v = w.canvasView
            var rng = SeededRandom(seed: UInt64(seed))
            v.canvas.edit("red") { $0.fill(PixelColor(hex: 0xE8202A), in: IRect(x: 0, y: 0, width: 300, height: 400)) }
            func red() -> Int { let r = v.canvas.raster; return (0..<r.height).reduce(0) { n, y in n + (0..<r.width).filter { r.row(y)[$0] == 0xFFE8202A }.count } }
            let whole = red()
            b.select(.select); b.selectShape = .lasso
            mouse(.leftMouseDown, v, 60, 60)
            for _ in 0..<14 { mouse(.leftMouseDragged, v, 40 + rng.unit() * 200, 60 + rng.unit() * 260) }
            mouse(.leftMouseUp, v, 60, 300)
            let middle = v.tool.outlineArea, p = v.toPage(CGPoint(x: middle.midX, y: middle.midY))
            pull(v, (p.x, p.y), (p.x + 290, p.y))
            pull(v, (p.x + 290, p.y), (p.x + 300, p.y + 7))
            v.settle()
            XCTAssertEqual(red(), whole, "seed \(seed)")
            b.select(.brush)
        }
    }

    func testPolygonCornersAndChangingYourMind() {
        let w = window(), v = w.canvasView, b = Toolbox.shared, blank = v.canvas.raster.copy()
        b.select(.shapes); b.shape = .polygon
        for p in [(100, 100), (300, 120), (250, 300)] { click(v, CGFloat(p.0), CGFloat(p.1)) }
        let three = v.pictureWithPendingWork()
        XCTAssertFalse(same(three, blank), "an unfinished polygon belongs to the safety copy")
        w.undoDrawing(); XCTAssertFalse(same(v.pictureWithPendingWork(), three))
        w.redoDrawing(); XCTAssertTrue(same(v.pictureWithPendingWork(), three), "corners can be redone")
        b.shape = .rectangle
        XCTAssertTrue(same(v.canvas.raster, three), "another shape finishes the polygon")
        XCTAssertFalse(v.tool.isBusy)
        pull(v, (400, 200), (560, 350))
        XCTAssertTrue(v.tool.hasSelection)
        XCTAssertEqual(v.canvas.raster.color(at: 480, 275).hexString, "#1C98EE", "and dragging draws a rectangle")
    }

    /// Dragging the size slider is one step, not one for every position in between.
    func testSlidersCountOnce() {
        let w = window(), v = w.canvasView, b = Toolbox.shared
        b.select(.shapes)
        pull(v, (100, 100), (300, 250))
        let before = v.canvas.raster.copy()
        for s in 9...40 { b.size = CGFloat(s) }
        XCTAssertFalse(same(v.canvas.raster, before))
        w.undoDrawing(); XCTAssertTrue(same(v.canvas.raster, before))
    }

    // MARK: Safety copies

    private func pages(_ n: Int, _ w: Int = 40, _ h: Int = 30) -> [Raster] {
        (0..<n).map { i in let r = Raster(width: w, height: h); r.fill(PixelColor(hex: UInt32(i * 7919 & 0xFFFFFF))); return r }
    }

    func testOnlyTheNewestCopyWaits() {
        let s = RescueStore(root: folder), id = UUID()
        var rng = SeededRandom(seed: 5)
        var all: [Raster] = pages(8, 2600, 2000)
        for r in all { for i in 0..<(r.byteCount / 4) where i % 3 == 0 { r.pixels[i] = UInt32(truncatingIfNeeded: rng.next()) | 0xFF000000 } }
        all[7][5, 5] = PixelColor(hex: 0x123456).bgra
        let middle = { [weak r = all[4]] in r }
        for r in all { s.keep(id, r, name: "x", dpi: 96) }
        all = []
        XCTAssertNil(middle(), "copies in between are not kept in memory")
        s.flush()
        let e = try? PictureFile.load(folder.appendingPathComponent("Rescue/\(id.uuidString).png"))
        XCTAssertEqual(e?.raster.color(at: 5, 5).hexString, "#123456", "the newest one is on disk")
    }

    func testForgettingAndKeepingInAnyOrder() {
        let s = RescueStore(root: folder), id = UUID(), file = folder.appendingPathComponent("Rescue/\(id.uuidString).png")
        let p = pages(40)
        for i in 0..<20 {
            s.keep(id, p[i], name: "a", dpi: 96); s.forget(id); s.keep(id, p[i + 20], name: "b", dpi: 96)
            s.flush()
            XCTAssertEqual((try? PictureFile.load(file))?.raster.color(at: 3, 3).hexString, p[i + 20].color(at: 3, 3).hexString, "round \(i)")
            s.forget(id); s.flush()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testLostDrawingsAreKeptForAMonthHoweverMany() throws {
        let s = RescueStore(root: folder)
        for (i, r) in pages(60).enumerated() { s.lose(UUID(), r, name: "Dibujo \(i)", dpi: 96) }
        s.flush()
        XCTAssertEqual(s.lostDrawings().count, 60)
        // One of them turns 32 days old, another one 30.
        for (e, days) in zip(s.lostDrawings(), [32.0, 30.0]) {
            let u = e.picture.deletingPathExtension().appendingPathExtension("json")
            var j = try JSONSerialization.jsonObject(with: Data(contentsOf: u)) as! [String: Any]
            j["date"] = (j["date"] as! Double) - days * 24 * 3600
            try JSONSerialization.data(withJSONObject: j).write(to: u)
        }
        s.lose(UUID(), pages(1)[0], name: "Otro", dpi: 96); s.flush()
        XCTAssertEqual(s.lostDrawings().count, 60)
        XCTAssertEqual(s.lostDrawings().filter { -$0.date.timeIntervalSinceNow > 29 * 24 * 3600 }.count, 1)
    }

    /// The newest are listed directly, older ones by day, and every one of them can be reached.
    func testAMonthOfLostDrawingsIsEasyToLookThrough() throws {
        let s = RescueStore.shared
        XCTAssertFalse(RescueStore.home.path.contains("Application Support"), "never the real drawings")
        s.removeLost(s.lostDrawings())
        for (i, r) in pages(20).enumerated() { s.lose(UUID(), r, name: "Dibujo \(i)", dpi: 96) }
        s.flush()
        // Five a day on four days, around noon.
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        for e in s.lostDrawings() {
            let i = Int(e.name.dropFirst(7))!, d = Calendar.current.date(byAdding: .day, value: -(i / 5), to: noon)!.addingTimeInterval(TimeInterval(-60 * i))
            let u = e.picture.deletingPathExtension().appendingPathExtension("json")
            var j = try JSONSerialization.jsonObject(with: Data(contentsOf: u)) as! [String: Any]
            j["date"] = d.timeIntervalSinceReferenceDate
            try JSONSerialization.data(withJSONObject: j).write(to: u)
        }
        let app = AppDelegate(), m = NSMenu()
        app.lostMenu.menuNeedsUpdate(m)
        let days = m.items.compactMap(\.submenu), direct = m.items.filter { $0.representedObject is URL }
        XCTAssertEqual(direct.count, 12)
        XCTAssertTrue(direct[0].title.hasPrefix("Dibujo 0, "))
        XCTAssertEqual(days.count, 2, "the third day is listed in part, the fourth not at all")
        for d in days { d.delegate?.menuNeedsUpdate?(d) }
        XCTAssertEqual(days.map(\.numberOfItems), [5, 5])
        let reached = Set((direct + days.flatMap(\.items)).compactMap { $0.representedObject as? URL })
        XCTAssertEqual(reached, Set(s.lostDrawings().map(\.picture)))
        XCTAssertNotNil(m.items.last?.action, "and there is a way to clear them")
        // The small pictures arrive a moment later.
        let end = Date().addingTimeInterval(5)
        while direct.contains(where: { $0.image?.representations.isEmpty != false }), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(direct.allSatisfy { $0.image?.size == CGSize(width: 64, height: 44) && $0.image?.representations.isEmpty == false })
        s.removeLost(s.lostDrawings())
    }

    func testACopyIsOnlyGivenUpForABetterOne() throws {
        let s = RescueStore(root: folder), id = UUID(), kept = folder.appendingPathComponent("Rescue/\(id.uuidString).png")
        s.keep(id, pages(1)[0], name: "Mi dibujo", dpi: 96); s.flush()
        // Nothing can be written to the other folder.
        let lost = folder.appendingPathComponent("Lost")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lost.path)
        s.lose(id, pages(2)[1], name: "Mi dibujo", dpi: 96); s.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path), "the safety copy stays when it could not be filed")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lost.path)
        s.lose(id, pages(2)[1], name: "Mi dibujo", dpi: 96); s.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertEqual(s.lostDrawings().map(\.name), ["Mi dibujo"])
    }

    func testTakingADrawingBackMovesIt() throws {
        let s = RescueStore(root: folder), id = UUID()
        s.lose(id, pages(3)[2], name: "Perdido", dpi: 96); s.flush()
        let e = try XCTUnwrap(s.lostDrawings().first)
        XCTAssertEqual(s.take(e), id)
        XCTAssertTrue(s.lostDrawings().isEmpty)
        XCTAssertTrue(s.leftovers().isEmpty, "it is open in this very session")
        // The app crashes now: the next session finds it, even if the note next to it never made it to the disk.
        let note = folder.appendingPathComponent("Rescue/\(id.uuidString).json")
        var j = try JSONSerialization.jsonObject(with: Data(contentsOf: note)) as! [String: Any]
        j["pid"] = 999_999
        try JSONSerialization.data(withJSONObject: j).write(to: note)
        XCTAssertEqual(s.leftovers().map(\.name), ["Perdido"])
        // Or the battery ran out, and after the restart the app happens to get the same process number again.
        j["pid"] = getpid(); j["launch"] = UUID().uuidString
        try JSONSerialization.data(withJSONObject: j).write(to: note)
        XCTAssertEqual(s.leftovers().map(\.name), ["Perdido"])
        j["launch"] = nil
        try JSONSerialization.data(withJSONObject: j).write(to: note)
        XCTAssertEqual(s.leftovers().map(\.name), ["Perdido"], "notes of older versions have no such mark")
        try FileManager.default.removeItem(at: note)
        XCTAssertEqual(s.leftovers().map(\.name), [L("doc.rescued")])
        XCTAssertEqual(s.leftovers().first.flatMap(s.take), id)
    }

    /// A piece was moved and moved back, so there is nothing to rescue any more.
    func testTheSafetyCopyGoesWithTheLastChange() throws {
        let folder = RescueStore.home.appendingPathComponent("Rescue")
        func copies() -> Set<String> { RescueStore.shared.flush(); return Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) }
        for (name, close) in endings {
            let w = window(), v = w.canvasView, d = documents.last!
            pull(v, (50, 50), (300, 60))
            d.updateChangeCount(.changeCleared); d.scheduleRescue()
            let before = copies()
            Toolbox.shared.select(.select)
            pull(v, (40, 40), (200, 80)); pull(v, (100, 60), (200, 160))
            d.rescueNow()
            XCTAssertGreaterThan(copies().count, before.count)
            w.undoDrawing()
            close(self, w)
            XCTAssertFalse(d.isDocumentEdited, name)
            XCTAssertEqual(copies(), before, name)
            Toolbox.shared.select(.brush)
        }
    }

    // MARK: Windows

    /// Only what was chosen just now changes, not everything that was chosen elsewhere in the meantime.
    func testOneChoiceChangesOneThing() throws {
        let a = window(), b = window(), box = Toolbox.shared
        func inA(_ body: () -> Void) { CanvasView.current = a.canvasView; body() }
        func inB(_ body: () -> Void) { CanvasView.current = b.canvasView; body() }
        func item() -> FloatingItem { (a.canvasView.tool as! ItemTool).item! }
        inA { box.select(.shapes); pull(a.canvasView, (100, 100), (300, 250)) }
        inB { box.shape = .heart; box.pick(PixelColor(hex: 0x14A44A), second: true); box.size = 30 }
        inA { box.shapePaint = .filled }
        XCTAssertEqual(item().body, .shape(.rectangle)); XCTAssertEqual(item().look.color2.hexString, "#1C98EE"); XCTAssertEqual(item().look.width, 8)
        XCTAssertEqual(item().look.paint, .filled)
        inA { box.pick(PixelColor(hex: 0x8A34DE), second: false) }
        XCTAssertEqual(item().look.color1.hexString, "#8A34DE"); XCTAssertEqual(item().look.color2.hexString, "#1C98EE")
        inA { box.swapColors() }
        XCTAssertEqual(item().look.color1.hexString, "#14A44A"); XCTAssertEqual(item().look.color2.hexString, "#8A34DE")
        // Corners of a polygon that is not closed yet.
        inA { a.canvasView.settle(); box.shape = .polygon; box.shapePaint = .filled; box.pick(PixelColor(hex: 0xE8202A), second: false)
            click(a.canvasView, 350, 50); click(a.canvasView, 550, 60); click(a.canvasView, 450, 300) }
        let red = a.canvasView.pictureWithPendingWork()
        inB { box.pick(PixelColor(hex: 0x000000), second: false); box.shape = .heart; box.shapePaint = .outline }
        XCTAssertTrue(same(a.canvasView.pictureWithPendingWork(), red))
        inA { key(a.canvasView, 36) }
        XCTAssertTrue(same(a.canvasView.canvas.raster, red), "closed as it was drawn")

        // Text.
        inA { box.select(.text); box.size = 60; box.pick(PixelColor(hex: 0xE8202A), second: false); click(a.canvasView, 60, 330); type(a, "Hola") }
        let text = a.canvasView.pictureWithPendingWork()
        inB { box.fontName = "Courier New"; box.italic = true; box.textBackground = true }
        inA { box.underline = true; box.underline = false }
        XCTAssertTrue(same(a.canvasView.pictureWithPendingWork(), text))

        // White made clear in a selected piece.
        inA { box.select(.select); pull(a.canvasView, (340, 40), (560, 310)); pull(a.canvasView, (450, 100), (300, 120)) }
        inB { box.seeThrough = true }
        inA { box.selectShape = .lasso }
        XCTAssertTrue((a.canvasView.tool as! ItemTool).item!.source === { if case .image(let i) = item().body { return i } else { return nil } }(), "still solid")
        inA { box.seeThrough = false; box.seeThrough = true }
        XCTAssertFalse((a.canvasView.tool as! ItemTool).item!.source === { if case .image(let i) = item().body { return i } else { return nil } }(), "now clear")
    }

    func testOtherWindowsKeepTheirUnfinishedItems() {
        let a = window(), b = window(), box = Toolbox.shared
        CanvasView.current = a.canvasView
        box.select(.shapes)
        pull(a.canvasView, (100, 100), (300, 250))
        let red = a.canvasView.canvas.raster.copy()
        CanvasView.current = b.canvasView
        box.pick(PixelColor(hex: 0x14A44A), second: false); box.size = 31; box.shape = .heart; box.shapePaint = .filled
        XCTAssertTrue(same(a.canvasView.canvas.raster, red))
        // Back in the first window only the choice made there counts.
        CanvasView.current = a.canvasView
        box.size = 12
        XCTAssertEqual(a.canvasView.canvas.raster.color(at: 200, 102).hexString, "#E8202A", "still a red outline")
        XCTAssertFalse(same(a.canvasView.canvas.raster, red))
    }

    func testOpenedCopiesAreNotBlankPages() throws {
        let u = folder.appendingPathComponent("foto.heic")
        let d = CGImageDestinationCreateWithURL(u as CFURL, UTType.heic.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, photo(), nil)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        let doc = DrawingDocument()
        XCTAssertTrue(doc.isPristine)
        try doc.read(from: u, ofType: UTType.heic.identifier)
        doc.detachFromFile(named: "foto copia")
        XCTAssertFalse(doc.isPristine)
    }

    // MARK: Mouse and keys

    func testASecondButtonDoesNotEndTheStroke() {
        let w = window(), v = w.canvasView, b = Toolbox.shared
        b.size = 20
        mouse(.leftMouseDown, v, 50, 200); mouse(.leftMouseDragged, v, 150, 200)
        mouse(.rightMouseDown, v, 200, 200); mouse(.rightMouseDragged, v, 220, 200); mouse(.rightMouseUp, v, 220, 200)
        mouse(.leftMouseDragged, v, 300, 200); mouse(.leftMouseDragged, v, 500, 200); mouse(.leftMouseUp, v, 500, 200)
        XCTAssertEqual(v.canvas.undoCount, 1)
        XCTAssertEqual(v.canvas.raster.color(at: 420, 200).hexString, "#E8202A")
        pull(v, (50, 300), (500, 300), .control)
        XCTAssertEqual(v.canvas.raster.color(at: 300, 300).hexString, "#1C98EE", "Control and a click paints with colour 2")
    }

    func testSpaceIsNotStuckAfterAShortcut() {
        let w = window(), v = w.canvasView
        Toolbox.shared.size = 20
        key(v, 49, " ")
        pull(v, (50, 200), (400, 200))
        XCTAssertEqual(v.canvas.undoCount, 0, "Space moves the page")
        flags(v, .command)          // the release of Space is never reported from here on
        flags(v, [])
        pull(v, (50, 200), (400, 200))
        XCTAssertEqual(v.canvas.undoCount, 1)
    }

    /// Held down, Space repeats. The last repeats arrive with Command already pressed.
    func testSpaceIsNotStuckAfterRepeating() {
        let w = window(), v = w.canvasView
        Toolbox.shared.size = 20
        for _ in 0..<3 { key(v, 49, " ") }
        flags(v, .command)
        for _ in 0..<3 { key(v, 49, " ", up: false, .command) }
        flags(v, [])
        pull(v, (50, 200), (400, 200))
        XCTAssertEqual(v.canvas.undoCount, 1)
    }

    /// The system adds entries to menus by itself, for dictation, passwords and even credit cards.
    func testMenusStaySimple() throws {
        let main = MainMenu.build(delegate: AppDelegate()), edit = try XCTUnwrap(main.items.compactMap(\.submenu).first { $0.title == L("menu.edit") }), own = edit.items.count
        let fill = NSMenuItem(title: "AutoFill", action: nil, keyEquivalent: ""), speak = NSMenuItem(title: "Start Dictation…", action: Selector(("startDictation:")), keyEquivalent: ""), emoji = NSMenuItem(title: "Emoji & Symbols", action: #selector(NSApplication.orderFrontCharacterPalette(_:)), keyEquivalent: "")
        fill.submenu = NSMenu()
        for i in [fill, speak, emoji] { edit.addItem(i) }
        edit.delegate?.menuNeedsUpdate?(edit)
        XCTAssertTrue(fill.isHidden); XCTAssertTrue(speak.isHidden); XCTAssertFalse(emoji.isHidden)
        XCTAssertFalse(edit.items.prefix(own).contains(where: \.isHidden), "everything of the app itself stays")
        let w = window()
        Toolbox.shared.select(.text); click(w.canvasView, 100, 150); type(w, "Hola")
        let t = try XCTUnwrap(w.window!.firstResponder as? NSTextView)
        let e = NSEvent.mouseEvent(with: .rightMouseDown, location: t.convert(CGPoint(x: 5, y: 5), to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.window!.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        XCTAssertEqual(t.menu(for: e)?.items.filter { !$0.isSeparatorItem }.map(\.title), [L("menu.cut"), L("menu.copy"), L("menu.paste"), L("menu.selectAll"), L("menu.emoji")])
    }

    /// Pressed the way the system reports real keys, on whatever keyboard this Mac has.
    func testEveryShortcutReachesItsCommand() throws {
        final class Hit: NSObject { var got: [NSMenuItem] = []; @objc func hit(_ i: NSMenuItem) { got.append(i) } }
        let main = MainMenu.build(delegate: AppDelegate()), h = Hit()
        var all: [NSMenuItem] = []
        func look(_ m: NSMenu) {
            m.autoenablesItems = false
            for i in m.items { if let s = i.submenu { look(s) } else if !i.keyEquivalent.isEmpty { i.target = h; i.action = #selector(Hit.hit(_:)); i.isEnabled = true; all.append(i) } }
        }
        look(main)
        func press(_ code: UInt16, _ f: NSEvent.ModifierFlags) -> NSEvent? {
            let c = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
            c?.flags = CGEventFlags(rawValue: UInt64(f.rawValue))
            return c.flatMap(NSEvent.init(cgEvent:)).flatMap { $0.type == .keyDown ? $0 : nil }
        }
        XCTAssertGreaterThan(all.count, 25)
        // Command and ? belongs to the system: it opens the Help menu, and the tips are in there.
        for i in all where i.title != L("menu.tips") {
            let f = i.keyEquivalentModifierMask, name = "\(i.title) (\(i.keyEquivalent))"
            let e = [f, f.union(.shift)].lazy.flatMap { f in (0..<UInt16(127)).lazy.compactMap { press($0, f) } }.first { $0.charactersIgnoringModifiers?.lowercased() == i.keyEquivalent }
            guard let e = e else { continue }           // this keyboard has no such key, and the system then shows another one
            h.got = []
            XCTAssertTrue(main.performKeyEquivalent(with: e), name)
            XCTAssertEqual(h.got.map(\.title), [i.title], name)
        }
    }

    /// Plus and minus are there on every keyboard. The brackets need Option on a Spanish one.
    func testSizeKeys() throws {
        let w = window(), b = Toolbox.shared
        func type(_ w: DrawingWindowController, _ s: String) {
            w.canvasView.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.window!.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: 0)!)
        }
        b.select(.brush)
        for (more, less) in [("+", "-"), ("=", "-"), ("]", "[")] {
            let before = b.size
            type(w, more); XCTAssertGreaterThan(b.size, before, more)
            type(w, less); XCTAssertEqual(b.size, before, accuracy: 0.01, less)
        }
        XCTAssertEqual(w.canvasView.canvas.undoCount, 0)
    }

    /// A square, then the triangle for its roof: picking the next one never touches the one before.
    func testAnotherShapeOrStickerIsAnAdditionalOne() throws {
        let w = window(), v = w.canvasView, b = Toolbox.shared
        b.select(.shapes); b.shape = .rectangle
        pull(v, (100, 200), (300, 350))
        let square = v.pictureWithPendingWork()
        b.shape = .triangle
        XCTAssertTrue(same(v.pictureWithPendingWork(), square), "the square stays a square")
        XCTAssertFalse(v.tool.isUnfinished); XCTAssertEqual(v.canvas.undoCount, 1)
        pull(v, (100, 60), (300, 190))
        b.shape = .line
        XCTAssertEqual(v.canvas.undoCount, 2)
        pull(v, (400, 100), (500, 300))
        b.shape = .heart
        XCTAssertEqual(v.canvas.undoCount, 3)
        w.undoEdit(nil); w.undoEdit(nil)
        XCTAssertTrue(same(v.pictureWithPendingWork(), square), "only the roof and the line are taken back")

        b.select(.stickers); b.sticker = Sticker.all[0].id; b.size = 90
        click(v, 450, 120)
        let first = v.pictureWithPendingWork()
        b.sticker = Sticker.all[5].id
        XCTAssertTrue(same(v.pictureWithPendingWork(), first), "the first sticker stays")
        XCTAssertFalse(v.tool.isUnfinished); XCTAssertEqual(v.canvas.undoCount, 2)
        click(v, 450, 300)
        w.undoEdit(nil)
        XCTAssertTrue(same(v.pictureWithPendingWork(), first))
        // Colour and size still belong to whatever is being placed.
        b.select(.shapes); b.shape = .ellipse
        pull(v, (330, 200), (400, 300))
        b.pick(PixelColor(hex: 0x14A44A), second: false); b.shapePaint = .filled
        XCTAssertEqual((v.tool as? ItemTool)?.item?.look.color1.hexString, "#14A44A")
    }

    /// Settings in the format of the real ones that never reach the disk. The system leaves a file behind for each real set.
    private final class PassingSettings: UserDefaults {
        private var values: [String: Any] = [:]
        override func object(forKey k: String) -> Any? { values[k] }
        override func string(forKey k: String) -> String? { values[k] as? String }
        override func stringArray(forKey k: String) -> [String]? { values[k] as? [String] }
        override func dictionary(forKey k: String) -> [String: Any]? { values[k] as? [String: Any] }
        override func set(_ v: Any?, forKey k: String) {
            values[k] = v.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        }
    }

    /// The next time the app is opened, every tool is the way it was left.
    func testChoicesAreRemembered() throws {
        let d = try XCTUnwrap(PassingSettings(suiteName: nil))
        let a = Toolbox(defaults: d)
        XCTAssertEqual(a.color1, .black); XCTAssertEqual(a.brush, .paint); XCTAssertFalse(a.seeThrough)
        a.brush = .crayon; a.size = 77
        a.select(.eraser); a.size = 123
        a.pencil = .pixel; a.steady = true; a.fillStyle = FillStyle.allCases.last!; a.stopAtGaps = false
        a.shape = .heart; a.shapePaint = .both; a.selectShape = .lasso; a.seeThrough = true; a.sticker = Sticker.all[3].id
        a.fontName = TextFonts.friendly[2]; a.bold = true; a.italic = true; a.underline = true; a.textBackground = true
        a.pick(PixelColor(hex: 0x123456), second: false); a.pick(PixelColor(hex: 0xABCDEF), second: true)
        let b = Toolbox(defaults: d)
        XCTAssertEqual(b.tool, .brush, "drawing can start right away")
        XCTAssertEqual(b.brush, .crayon); XCTAssertEqual(b.size, 77)
        b.select(.eraser); XCTAssertEqual(b.size, 123)
        XCTAssertEqual(b.pencil, .pixel); XCTAssertTrue(b.steady); XCTAssertEqual(b.fillStyle, FillStyle.allCases.last!); XCTAssertFalse(b.stopAtGaps)
        XCTAssertEqual(b.shape, .heart); XCTAssertEqual(b.shapePaint, .both); XCTAssertEqual(b.selectShape, .lasso); XCTAssertTrue(b.seeThrough); XCTAssertEqual(b.sticker, Sticker.all[3].id)
        XCTAssertEqual(b.fontName, TextFonts.friendly[2]); XCTAssertTrue(b.bold && b.italic && b.underline && b.textBackground)
        XCTAssertEqual(b.color1, PixelColor(hex: 0x123456)); XCTAssertEqual(b.color2, PixelColor(hex: 0xABCDEF)); XCTAssertEqual(b.recent, a.recent)
        // Damaged or outdated settings never stop the app from starting.
        for k in ["brush", "pencil", "fillStyle", "shape", "shapePaint", "selectShape", "sticker", "fontName", "color1", "color2"] { d.set("no such thing", forKey: k) }
        for k in ["steady", "seeThrough", "bold", "recentColors", "sizes"] { d.set(["what": "ever"], forKey: k) }
        let c = Toolbox(defaults: d)
        XCTAssertEqual(c.brush, .paint); XCTAssertEqual(c.color1, .black); XCTAssertFalse(c.seeThrough); XCTAssertTrue(c.recent.isEmpty); XCTAssertGreaterThan(c.size, 0)
    }

    /// The system looks through the menus at every shortcut. Those that read files must not be filled for that.
    func testShortcutsDoNotFillTheMenus() throws {
        var filled = 0
        let live = LiveMenu { _ in filled += 1 }, bar = NSMenu(), i = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        i.submenu = NSMenu(); i.submenu!.delegate = live; bar.addItem(i)
        let e = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
        XCTAssertFalse(bar.performKeyEquivalent(with: e))
        XCTAssertEqual(filled, 0)
    }

    // MARK: Pictures

    func testPlacedPicturesStaySeeThrough() throws {
        let r = Raster(width: 60, height: 60, fill: nil)
        r.fill(PixelColor(hex: 0x14A44A), in: IRect(x: 0, y: 0, width: 30, height: 60))
        let png = NSBitmapImageRep(cgImage: r.makeImage()).representation(using: .png, properties: [:])!, u = folder.appendingPathComponent("clear.png")
        try png.write(to: u)
        let w = window(), v = w.canvasView, pb = NSPasteboard(name: .init("garabato-test-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        pb.clearContents(); pb.setData(png, forType: .png)
        for (name, i) in [("file", try PictureFile.loadForPlacing(u)), ("clipboard", try XCTUnwrap(PictureFile.picture(on: pb)))] {
            v.canvas.edit("yellow") { $0.fill(PixelColor(hex: 0xFFD000)) }
            v.place(i, name: name, at: CGPoint(x: 100, y: 100)); v.settle()
            XCTAssertEqual(v.canvas.raster.color(at: 80, 100).hexString, "#14A44A", name)
            XCTAssertEqual(v.canvas.raster.color(at: 120, 100).hexString, "#FFD000", "\(name): the paper shows through")
        }
        XCTAssertEqual(try PictureFile.load(u).raster.color(at: 45, 30).hexString, "#FFFFFF", "opened files lie on white paper")
    }

    /// Big photos are stretched with a smaller stand-in. What stays on the page is the real one.
    func testBigPhotosAreKeptInFullQuality() throws {
        let big = photo(3000, 2000)
        func stretched(waiting: Bool) throws -> Raster {
            let w = window(900, 600), v = w.canvasView
            v.place(big, name: "photo", at: CGPoint(x: 450, y: 300))
            let i = try XCTUnwrap((v.tool as? ItemTool)?.item)
            if waiting {
                let end = Date().addingTimeInterval(5)
                while i.standIn == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
                XCTAssertNotNil(i.standIn)
            }
            mouse(.leftMouseDown, v, 900, 600); mouse(.leftMouseDragged, v, 700, 470)
            let during = v.canvas.raster.copy()
            mouse(.leftMouseUp, v, 700, 470)
            XCTAssertEqual(same(during, v.canvas.raster), !waiting, "drawn again properly at the end")
            v.settle()
            return v.canvas.raster.copy()
        }
        XCTAssertTrue(same(try stretched(waiting: true), try stretched(waiting: false)))
    }

    func testCopyingSomethingHuge() throws {
        let w = window(), v = w.canvasView
        v.place(photo(), name: "photo", at: CGPoint(x: 300, y: 200))
        let i = try XCTUnwrap((v.tool as? ItemTool)?.item)
        i.frame = CGRect(x: -9000, y: -9000, width: 19_000, height: 18_000)
        let c = try XCTUnwrap(v.tool.copyImage())
        XCTAssertLessThan(c.width * c.height, 17_000_000)
        XCTAssertEqual(Double(c.width) / Double(c.height), 19.0 / 18.0, accuracy: 0.01)
        i.frame = CGRect(x: 100, y: 100, width: 160, height: 120)
        XCTAssertEqual(try XCTUnwrap(v.tool.copyImage()).width, 164, "ordinary sizes are copied as they are")
    }

    func testStickersKeepTheSizeTheyAreStretchedTo() throws {
        let w = window(2400, 1800), v = w.canvasView, b = Toolbox.shared
        b.select(.stickers); b.size = 200
        click(v, 700, 700)
        pull(v, (800, 800), (1900, 1900))
        let i = try XCTUnwrap((v.tool as? ItemTool)?.item)
        XCTAssertGreaterThan(i.frame.width, 1200, "larger than the slider goes")
        guard case .image(let shown) = i.body else { return XCTFail() }
        XCTAssertGreaterThanOrEqual(CGFloat(shown.width), i.frame.width, "and still crisp")
        let big = i.frame
        b.size = 300
        XCTAssertEqual(i.frame.width, 300, accuracy: 0.01, "the slider sets it as well")
        w.undoDrawing()
        XCTAssertEqual(i.frame, big)
        XCTAssertEqual(b.size, 800, "as far as the slider goes")
        w.undoDrawing()
        XCTAssertEqual(i.frame.width, 200)
        XCTAssertEqual(b.size, 200)
        pull(v, (800, 800), (1000, 1000))
        let wide = i.frame.width
        XCTAssertGreaterThan(wide, 250)
        b.sticker = Sticker.all[3].id
        click(v, 1700, 1200)
        let next = try XCTUnwrap((v.tool as? ItemTool)?.item)
        XCTAssertEqual(next.sticker, Sticker.all[3].id)
        XCTAssertEqual(next.frame.width, wide, accuracy: 1, "the next one is as big as the one before")
    }

    func testSelectedTextIsNotPaintedAsSelected() {
        let b = Toolbox.shared
        var pictures: [Raster] = []
        for marked in [false, true] {
            let w = window(), v = w.canvasView
            b.select(.text); b.size = 60
            click(v, 60, 90)
            type(w, "Selección")
            if marked { (w.window?.firstResponder as? NSTextView)?.selectAll(nil) }
            v.settle()
            pictures.append(v.canvas.raster.copy())
        }
        XCTAssertTrue(same(pictures[0], pictures[1]))
        XCTAssertFalse(same(pictures[0], Raster(width: 600, height: 400)))
    }

    /// Some fonts sweep far out of the box around the text. All of it has to be in the picture.
    func testLettersAreNeverCutOff() throws {
        let w = window(1000, 500), v = w.canvasView, b = Toolbox.shared
        b.select(.text); b.size = 64; b.pick(.black, second: false)
        for f in TextFonts.friendly + ["Zapfino", "Trattatello", "Apple Chancery"] {
            b.fontName = f; b.bold = true; b.italic = true
            for s in ["fjQgyÑÁ", "jungle Qf"] {
                let t = v.tool as! TextTool, whole = Raster(width: 1000, height: 500)
                t.open(at: CGPoint(x: 300, y: 130), width: nil, text: s)
                let l = try XCTUnwrap((t.writing as? NSTextView)?.layoutManager)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: whole.context, flipped: true)
                l.drawGlyphs(forGlyphRange: NSRange(location: 0, length: l.numberOfGlyphs), at: CGPoint(x: 300, y: 130))
                NSGraphicsContext.restoreGraphicsState()
                w.deselect(nil)
                XCTAssertTrue(same(v.canvas.raster, whole), "\(f): \(s)")
                w.undoDrawing()
            }
        }
    }

    /// Switching from big letters to a thin pencil must not cut off the tails of the letters.
    func testFinishingTextWithAnotherTool() {
        let b = Toolbox.shared
        b.fontName = "Snell Roundhand"          // its f and j reach far out of their own box
        var pictures: [Raster] = []
        for other in [false, true] {
            let w = window(), v = w.canvasView
            b.select(.pencil); b.size = 2
            b.select(.text); b.size = 120
            click(v, 200, 150)
            type(w, "fjf")
            if other { b.select(.pencil) } else { v.settle() }
            pictures.append(v.canvas.raster.copy())
        }
        XCTAssertTrue(same(pictures[0], pictures[1]))
    }

    // MARK: Saving over an original

    func testPhotosKeepTheirDetailsWhenSavedInPlace() throws {
        let u = folder.appendingPathComponent("foto.jpg"), d = CGImageDestinationCreateWithURL(u as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, photo(200, 100), [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:07:14 16:20:00", kCGImagePropertyExifLensModel: "Lente 26 mm", kCGImagePropertyExifISOSpeedRatings: [125]] as [CFString: Any],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Marca", kCGImagePropertyTIFFModel: "Modelo 5"] as [CFString: Any],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 22.95, kCGImagePropertyGPSLatitudeRef: "S", kCGImagePropertyGPSLongitude: 43.21, kCGImagePropertyGPSLongitudeRef: "W"] as [CFString: Any],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        func details(_ u: URL) throws -> [CFString: Any] {
            let s = try XCTUnwrap(CGImageSourceCreateWithURL(u as CFURL, nil))
            return CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] ?? [:]
        }
        let doc = DrawingDocument()
        try doc.read(from: u, ofType: UTType.jpeg.identifier)
        XCTAssertEqual([doc.canvas.width, doc.canvas.height], [100, 200], "turned the right way up")
        let out = folder.appendingPathComponent("saved.jpg"), new = folder.appendingPathComponent("new.jpg")
        try doc.write(to: out, ofType: UTType.jpeg.identifier, for: .saveOperation, originalContentsURL: nil)
        try doc.write(to: new, ofType: UTType.jpeg.identifier, for: .saveAsOperation, originalContentsURL: nil)
        let p = try details(out), exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any], tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any], gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:07:14 16:20:00")
        XCTAssertEqual(exif?[kCGImagePropertyExifLensModel] as? String, "Lente 26 mm")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFMake] as? String, "Marca")
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFModel] as? String, "Modelo 5")
        XCTAssertEqual((gps?[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue ?? 0, 22.95, accuracy: 0.001)
        XCTAssertEqual(gps?[kCGImagePropertyGPSLatitudeRef] as? String, "S")
        XCTAssertEqual((p[kCGImagePropertyOrientation] as? Int) ?? 1, 1, "it is stored the right way up now, so it must not be turned again")
        XCTAssertEqual([p[kCGImagePropertyPixelWidth] as? Int, p[kCGImagePropertyPixelHeight] as? Int], [100, 200])
        XCTAssertEqual((p[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0, doc.dpi, accuracy: 0.5)
        XCTAssertEqual(try PictureFile.load(out).raster.width, 100)
        XCTAssertNil(try details(new)[kCGImagePropertyGPSDictionary], "a new file does not tell where the photo was taken")
    }

    func testFinerOriginalsOpenAsCopies() throws {
        func write(_ name: String, _ type: UTType, _ i: CGImage) throws -> URL {
            let u = folder.appendingPathComponent(name), d = CGImageDestinationCreateWithURL(u as CFURL, type.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(d, i, nil)
            XCTAssertTrue(CGImageDestinationFinalize(d), name)
            return u
        }
        let deep = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 16, bytesPerRow: 0, space: Raster.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        deep.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 1)); deep.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let inks = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceCMYK(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        inks.setFillColor(CGColor(genericCMYKCyan: 0.2, magenta: 0.7, yellow: 0.1, black: 0, alpha: 1)); inks.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let gray = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        gray.setFillColor(CGColor(gray: 0.5, alpha: 1)); gray.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        XCTAssertNil(try PictureFile.load(write("deep.png", .png, deep.makeImage()!)).format)
        XCTAssertNil(try PictureFile.load(write("deep.tif", .tiff, deep.makeImage()!)).format)
        XCTAssertNil(try PictureFile.load(write("inks.jpg", .jpeg, inks.makeImage()!)).format)
        XCTAssertEqual(try PictureFile.load(write("gray.png", .png, gray.makeImage()!)).format, .png, "gray fits in colour")
        XCTAssertEqual(try PictureFile.load(write("plain.jpg", .jpeg, photo())).format, .jpeg)
    }

    /// What a file really is decides how it is saved, whatever its name says.
    func testMislabelledFilesCanBeSaved() throws {
        let u = folder.appendingPathComponent("descarga.heic")
        try PictureFile.encode(pages(1)[0], as: .png).write(to: u)
        let doc = DrawingDocument()
        try doc.read(from: u, ofType: UTType.heic.identifier)
        doc.fileType = UTType.heic.identifier
        XCTAssertFalse(doc.writableTypes(for: .saveOperation).contains(doc.fileType!), "the name alone would make saving impossible")
        doc.settleFileType()
        XCTAssertEqual(doc.fileType, UTType.png.identifier)
    }
}
