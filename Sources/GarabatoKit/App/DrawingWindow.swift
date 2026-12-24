import AppKit
import PixelCore
import UniformTypeIdentifiers

/// Arranges the panels around the page.
final class WorkspaceView: Panel {
    let bar: ActionBar, options: OptionsStrip, rack: ToolRack, colors: ColorPanel, status: StatusBar
    let canvas: CanvasView
    let rulers: (top: RulerView, left: RulerView)
    var showsRulers = false { didSet { needsLayout = true } }

    init(canvas: CanvasView, toolbox: Toolbox, actions: WorkspaceActions) {
        self.canvas = canvas
        bar = ActionBar(actions: actions); options = OptionsStrip(toolbox: toolbox, actions: actions)
        rack = ToolRack(toolbox: toolbox); colors = ColorPanel(toolbox: toolbox); status = StatusBar(actions: actions)
        rulers = (RulerView(canvas: canvas, vertical: false), RulerView(canvas: canvas, vertical: true))
        super.init(frame: CGRect(x: 0, y: 0, width: 1300, height: 820))
        for v in [canvas, rulers.top, rulers.left, bar, options, rack, colors, status] as [NSView] { addSubview(v) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        bar.frame = CGRect(x: 0, y: 0, width: w, height: ActionBar.height)
        options.frame = CGRect(x: 0, y: bar.frame.maxY, width: w, height: OptionsStrip.height)
        let top = options.frame.maxY, middle = max(0, h - top - StatusBar.height)
        rack.frame = CGRect(x: 0, y: top, width: ToolRack.width, height: middle)
        colors.frame = CGRect(x: w - ColorPanel.width, y: top, width: ColorPanel.width, height: middle)
        status.frame = CGRect(x: 0, y: h - StatusBar.height, width: w, height: StatusBar.height)
        let r: CGFloat = showsRulers ? RulerView.thickness : 0
        rulers.top.isHidden = !showsRulers; rulers.left.isHidden = !showsRulers
        let x = rack.frame.maxX, cw = max(0, colors.frame.minX - x)
        canvas.frame = CGRect(x: x + r, y: top + r, width: max(0, cw - r), height: max(0, middle - r))
        rulers.top.frame = CGRect(x: x, y: top, width: cw, height: r)
        rulers.left.frame = CGRect(x: x, y: top + r, width: r, height: max(0, middle - r))
    }
}

/// Pixel ruler along the top or left edge.
final class RulerView: NSView {
    static let thickness: CGFloat = 20
    private weak var canvas: CanvasView?
    private let isVertical: Bool
    var pointer: CGPoint? { didSet { needsDisplay = true } }

    init(canvas: CanvasView, vertical: Bool) { self.canvas = canvas; isVertical = vertical; super.init(frame: .zero); wantsLayer = true; layer?.masksToBounds = true }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirty: NSRect) {
        Theme.panel.setFill(); bounds.fill()
        guard let canvas else { return }
        let z = canvas.zoom, start = isVertical ? canvas.origin.y : canvas.origin.x + Self.thickness
        let length = isVertical ? bounds.height : bounds.width, total = CGFloat(isVertical ? canvas.canvas.height : canvas.canvas.width)
        let step = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000].map { CGFloat($0) }.first { $0 * z >= 50 } ?? 10_000
        Theme.softInk.setFill()
        var v = max(0, ((-start / z) / step).rounded(.down) * step)
        while v <= total {
            let p = start + v * z
            if p > length { break }
            (isVertical ? CGRect(x: 8, y: p, width: 12, height: 1) : CGRect(x: p, y: 8, width: 1, height: 12)).fill()
            for i in 1..<5 where v + step * CGFloat(i) / 5 <= total {
                let q = p + step * z * CGFloat(i) / 5
                (isVertical ? CGRect(x: 15, y: q, width: 5, height: 1) : CGRect(x: q, y: 15, width: 1, height: 5)).fill()
            }
            let label = "\(Int(v))", f = Theme.font(8.5, .medium)
            if isVertical, let c = NSGraphicsContext.current?.cgContext {
                c.saveGState(); c.translateBy(x: 1, y: p + 2 + Theme.width(label, f)); c.rotate(by: -.pi / 2)
                Theme.draw(label, font: f, color: Theme.softInk, in: CGRect(x: 0, y: 0, width: 50, height: 10), align: .left); c.restoreGState()
            } else { Theme.draw(label, font: f, color: Theme.softInk, in: CGRect(x: p + 3, y: 1, width: 50, height: 10), align: .left) }
            v += step
        }
        if let pointer {
            Theme.chosenEdge.setFill()
            let p = start + (isVertical ? pointer.y : pointer.x) * z
            (isVertical ? CGRect(x: 0, y: p, width: 20, height: 2) : CGRect(x: p, y: 0, width: 2, height: 20)).fill()
        }
        Theme.line.setFill()
        (isVertical ? CGRect(x: 19, y: 0, width: 1, height: bounds.height) : CGRect(x: 0, y: 19, width: bounds.width, height: 1)).fill()
    }
}

final class DrawingWindowController: NSWindowController, NSWindowDelegate, WorkspaceActions, CanvasViewDelegate, NSMenuItemValidation, NSServicesMenuRequestor {
    let canvasView: CanvasView
    private(set) var workspace: WorkspaceView!
    private let toolbox = Toolbox.shared
    /// Gone as soon as the drawing is closed, while the window may still be fading out.
    private weak var drawing: DrawingDocument?
    private var canvas: PaintCanvas { canvasView.canvas }

    init(document d: DrawingDocument) {
        drawing = d
        canvasView = CanvasView(canvas: d.canvas, toolbox: Toolbox.shared)
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 860)
        let size = CGSize(width: min(1520, screen.width * 0.94), height: min(980, screen.height * 0.94))
        let w = NSWindow(contentRect: CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.minSize = CGSize(width: 1000, height: 640)
        w.titlebarAppearsTransparent = true
        w.backgroundColor = Theme.panel
        w.collectionBehavior = [.fullScreenPrimary]
        w.tabbingMode = .disallowed
        w.isRestorable = false                   // the rescue store brings drawings back, not the system
        w.acceptsMouseMovedEvents = true
        w.identifier = NSUserInterfaceItemIdentifier("drawing")
        super.init(window: w)
        shouldCascadeWindows = true
        windowFrameAutosaveName = "Drawing"
        w.delegate = self
        workspace = WorkspaceView(canvas: canvasView, toolbox: toolbox, actions: self)
        w.contentView = workspace
        canvasView.delegate = self
        w.initialFirstResponder = canvasView
        w.makeFirstResponder(canvasView)
        canvasViewChangedState(canvasView)
        canvasViewChangedLayout(canvasView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // MARK: Keeping the panels up to date

    func historyChanged() { canvasViewChangedState(canvasView) }

    func canvasViewChangedState(_ v: CanvasView) {
        guard let workspace else { return }
        workspace.bar.update(canUndo: canUndo, canRedo: canRedo)
        setDocumentEdited(drawing?.isDocumentEdited == true)
        workspace.options.hasSelection = v.tool.hasSelection
        workspace.status.hint = v.tool.hint
        canvasViewChangedLayout(v)
    }

    func canvasViewChangedLayout(_ v: CanvasView) {
        guard let workspace else { return }
        workspace.status.update(width: canvas.width, height: canvas.height, zoom: v.zoom, fitted: v.isFitted)
        if workspace.showsRulers { workspace.rulers.top.needsDisplay = true; workspace.rulers.left.needsDisplay = true }
    }

    func canvasView(_ v: CanvasView, pointerAt p: CGPoint?) {
        workspace.status.place = p.map { "\(Int($0.x.rounded(.down))), \(Int($0.y.rounded(.down)))" } ?? ""
        if workspace.showsRulers { workspace.rulers.top.pointer = p; workspace.rulers.left.pointer = p }
    }

    func canvasViewChangedWork(_ v: CanvasView) { drawing?.scheduleRescue() }

    func canvasView(_ v: CanvasView, dropped pictures: [URL], at p: CGPoint?) { if let u = pictures.first { insert(u, at: p) } }

    func windowDidBecomeKey(_ n: Notification) { canvasView.refreshCursor() }
    func windowDidResignKey(_ n: Notification) { canvasView.letGoOfSpace() }
    func windowDidBecomeMain(_ n: Notification) { CanvasView.current = canvasView }

    /// From here on nothing that happens elsewhere in the app concerns this window.
    func detach() { canvasView.delegate = nil; canvas.onHistory = nil }

    // MARK: File

    func newDrawing() { NSDocumentController.shared.newDocument(nil) }
    func openDrawing() { NSDocumentController.shared.openDocument(nil) }
    func saveDrawing() { drawing?.save(nil) }
    func printDrawing() { drawing?.printDocument(nil) }

    func insertPicture() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image, .pdf]
        guard let w = window else { return }
        p.beginSheetModal(for: w) { [weak self] r in if r == .OK, let u = p.url { self?.insert(u) } }
    }

    func insert(_ u: URL, at p: CGPoint? = nil) {
        do { canvasView.place(try PictureFile.loadForPlacing(u), name: L("edit.paste"), at: p) }
        catch { presentError(error) }
    }

    /// A finished copy of the drawing under its own name, for other apps to read.
    private func exportCopy() throws -> URL {
        canvasView.settle()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Garabato-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = ((drawing?.displayName ?? "Garabato") as NSString).deletingPathExtension.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let u = folder.appendingPathComponent(name.isEmpty ? "Garabato" : name).appendingPathExtension("png")
        try PictureFile.encode(canvas.raster, as: .png, dpi: drawing?.dpi ?? PictureFile.screenDPI).write(to: u)
        return u
    }

    func share(from v: NSView) {
        do { NSSharingServicePicker(items: [try exportCopy()]).show(relativeTo: v.bounds, of: v, preferredEdge: .maxY) }
        catch { presentError(error) }
    }

    @objc func useAsWallpaper(_ s: Any?) {
        guard let screen = window?.screen ?? NSScreen.main else { return }
        do {
            canvasView.settle()
            let files = FileManager.default, folder = RescueStore.home.appendingPathComponent("Desktop", isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            // A fresh name each time, because the system ignores changes to a picture it already shows.
            // The time comes first, so the names sort from old to new.
            let u = folder.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).png")
            try PictureFile.encode(canvas.raster, as: .png).write(to: u)
            try NSWorkspace.shared.setDesktopImageURL(u, for: screen, options: [:])
            // Earlier ones may still be in use on other screens or desktops, so only very old ones go.
            let all = try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".png") }.sorted()
            for old in all.dropLast(12) { try? files.removeItem(at: folder.appendingPathComponent(old)) }
        } catch { presentError(error) }
    }

    // MARK: Edit

    var canUndo: Bool { canvas.canUndo || canvasView.tool.isBusy }
    var canRedo: Bool { canvasView.tool.canRedoInside || (canvas.canRedo && !canvasView.tool.leavesSteps) }

    func undoDrawing() {
        let t = canvasView.tool!
        if t.undoInside() { return }
        let wasBusy = t.isBusy, wasOutline = t.isOutlineOnly, steps = canvas.stepsMade
        // Whatever is still being typed or placed becomes a step of its own first, so Redo can bring it back.
        canvasView.settle()
        let made = canvas.stepsMade - steps
        // An empty text box just closes. A mere outline is not worth a press of its own.
        if wasBusy, made == 0, !wasOutline || !canvas.canUndo { return }
        for _ in 0..<max(1, made) { canvas.undo() }
    }

    func redoDrawing() {
        let t = canvasView.tool!
        if t.redoInside() { return }
        guard !t.leavesSteps else { return }
        canvasView.settle()
        canvas.redo()
    }

    @objc func undoEdit(_ s: Any?) { undoDrawing() }
    @objc func redoEdit(_ s: Any?) { redoDrawing() }

    func copySelection() {
        let image = canvasView.tool.copyImage() ?? { canvasView.settle(); return canvas.raster.makeImage() }()
        let item = NSPasteboardItem(), r = NSBitmapImageRep(cgImage: image)
        if let d = r.representation(using: .png, properties: [:]) { item.setData(d, forType: .png) }
        if let d = r.tiffRepresentation { item.setData(d, forType: .tiff) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    func cutSelection() { guard canvasView.tool.hasSelection else { return }; copySelection(); canvasView.tool.deleteSelection() }
    func duplicateSelection() { canvasView.tool.duplicate() }
    func deleteSelection() { canvasView.tool.deleteSelection() }

    func pasteClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let u = urls.first { insert(u); return }
        if let i = PictureFile.picture(on: pb) { canvasView.place(i, name: L("edit.paste")); return }
        if let s = pb.string(forType: .string), !s.isEmpty { pasteText(s); return }
        // Some programs offer nothing but a PDF. Those that copy text often add one too, so text comes first.
        if let i = PictureFile.anyPicture(on: pb) { canvasView.place(i, name: L("edit.paste")); return }
        NSSound.beep()
    }

    func pasteText(_ s: String) {
        toolbox.select(.text)
        canvasView.settle()
        let v = canvasView.visiblePage
        (canvasView.tool as? TextTool)?.open(at: CGPoint(x: v.minX + v.width * 0.1, y: v.minY + v.height * 0.1), width: v.width * 0.8, text: String(s.prefix(20_000)))
    }

    func selectEverything() {
        if toolbox.tool != .select { toolbox.select(.select) }
        (canvasView.tool as? SelectTool)?.selectAll()
        window?.makeFirstResponder(canvasView)
    }

    @objc func cut(_ s: Any?) { cutSelection() }
    @objc func copy(_ s: Any?) { copySelection() }
    @objc func paste(_ s: Any?) { pasteClipboard() }
    @objc func delete(_ s: Any?) { deleteSelection() }
    @objc override func selectAll(_ s: Any?) { selectEverything() }
    @objc func duplicateItem(_ s: Any?) { duplicateSelection() }
    @objc func deselect(_ s: Any?) { canvasView.settle() }
    @objc func insertPictureFile(_ s: Any?) { insertPicture() }

    // Photos and scans straight from an iPhone or iPad.
    override func validRequestor(forSendType send: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if let returnType, NSImage.imageTypes.contains(returnType.rawValue) { return self }
        return super.validRequestor(forSendType: send, returnType: returnType)
    }
    func readSelection(from pb: NSPasteboard) -> Bool {
        guard let i = PictureFile.anyPicture(on: pb) else { return false }
        canvasView.place(i, name: L("edit.paste"))
        return true
    }
    func writeSelection(to pb: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }

    // MARK: Picture

    func resizePage() {
        canvasView.settle()
        ResizeSheet.run(over: window, size: CGSize(width: canvas.width, height: canvas.height)) { [weak self] mode, w, h in
            guard let self, w != self.canvas.width || h != self.canvas.height else { return }
            self.canvasView.settle()
            let r = self.canvas.raster
            self.canvas.replace(with: mode == .stretch ? PageMaker.stretch(r, width: w, height: h) : PageMaker.repaper(r, width: w, height: h), name: L("edit.resize"))
            self.canvasView.fit()
        }
    }

    func cropSelection() {
        if let t = canvasView.tool as? SelectTool, t.hasSelection, t.crop() { return }
        // Show how, instead of just refusing.
        toolbox.select(.select)
        let a = NSAlert()
        a.messageText = L("crop.need.title"); a.informativeText = L("crop.need.text")
        a.addButton(withTitle: L("ok"))
        a.letEscapeClose()
        if let w = window { a.beginSheetModal(for: w) }
    }

    private func turn(_ t: PageMaker.Turn) {
        if canvasView.tool.turn(t) { return }
        canvasView.settle()
        canvas.replace(with: PageMaker.turn(canvas.raster, t), name: L(t == .flipX || t == .flipY ? "edit.flip" : "edit.rotate"))
    }

    private func wholePage(_ name: String, _ body: (Raster) -> Void) { canvasView.settle(); canvas.edit(L(name), body) }

    func clearPage() { wholePage("edit.clear") { $0.fill(self.canvas.paper) } }

    @objc func resizePicture(_ s: Any?) { resizePage() }
    @objc func cropPicture(_ s: Any?) { cropSelection() }
    @objc func rotateLeft(_ s: Any?) { turn(.left) }
    @objc func rotateRight(_ s: Any?) { turn(.right) }
    @objc func rotateHalf(_ s: Any?) { turn(.half) }
    @objc func flipSideways(_ s: Any?) { turn(.flipX) }
    @objc func flipDown(_ s: Any?) { turn(.flipY) }
    @objc func invertColors(_ s: Any?) { wholePage("edit.invert") { pc_invert($0.pixels, Int32($0.bytesPerRow), Int32($0.width), Int32($0.height)) } }
    @objc func makeGray(_ s: Any?) { wholePage("edit.gray") { pc_grayscale($0.pixels, Int32($0.bytesPerRow), Int32($0.width), Int32($0.height)) } }
    @objc func clearPicture(_ s: Any?) { clearPage() }

    func showLanguageMenu(from v: NSView) { MainMenu.languages().popUp(positioning: nil, at: CGPoint(x: v.bounds.maxX - 170, y: v.bounds.maxY + 6), in: v) }

    /// Builds the panels again after the language was changed. The drawing itself is not touched.
    func rebuildPanels() {
        canvasView.settle()
        let rulers = workspace.showsRulers
        canvasView.removeFromSuperview()
        workspace = WorkspaceView(canvas: canvasView, toolbox: toolbox, actions: self)
        workspace.showsRulers = rulers
        window?.contentView = workspace
        window?.makeFirstResponder(canvasView)
        synchronizeWindowTitleWithDocumentName()
        canvasViewChangedState(canvasView)
    }

    func showPictureMenu(from v: NSView) { MainMenu.picture().popUp(positioning: nil, at: CGPoint(x: 0, y: v.bounds.maxY + 6), in: v) }

    // MARK: View

    func fitPage() { canvasView.fit() }
    func zoom(_ d: Int) { canvasView.zoomStep(d) }
    func setZoom(_ z: CGFloat) { canvasView.setZoom(z) }
    @objc func zoomInPage(_ s: Any?) { zoom(1) }
    @objc func zoomOutPage(_ s: Any?) { zoom(-1) }
    @objc func actualSize(_ s: Any?) { setZoom(1) }
    @objc func fitPageInWindow(_ s: Any?) { fitPage() }
    @objc func toggleGrid(_ s: Any?) { canvasView.showsGrid.toggle() }
    @objc func toggleRulers(_ s: Any?) { workspace.showsRulers.toggle() }

    // MARK: Tools

    @objc func chooseTool(_ s: NSMenuItem) { if let r = s.representedObject as? String, let t = ToolKind(rawValue: r) { toolbox.select(t) } }
    @objc func biggerSize(_ s: Any?) { toolbox.stepSize(1) }
    @objc func smallerSize(_ s: Any?) { toolbox.stepSize(-1) }
    @objc func swapColors(_ s: Any?) { toolbox.swapColors() }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        let t = canvasView.tool!
        switch i.action {
        case #selector(undoEdit): i.title = (t.isUnfinished ? nil : canvas.undoName).map { L("menu.undoName", $0) } ?? L("menu.undo"); return canUndo
        case #selector(redoEdit): i.title = (t.isUnfinished || t.canRedoInside ? nil : canvas.redoName).map { L("menu.redoName", $0) } ?? L("menu.redo"); return canRedo
        case #selector(cut(_:)), #selector(delete(_:)), #selector(duplicateItem), #selector(deselect): return t.hasSelection
        case #selector(toggleGrid): i.state = canvasView.showsGrid ? .on : .off
        case #selector(toggleRulers): i.state = workspace.showsRulers ? .on : .off
        case #selector(chooseTool): i.state = i.representedObject as? String == toolbox.tool.rawValue ? .on : .off
        case #selector(biggerSize), #selector(smallerSize): return toolbox.hasSize
        default: break
        }
        return true
    }
}
