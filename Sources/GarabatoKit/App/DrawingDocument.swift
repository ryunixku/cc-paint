import AppKit
import UniformTypeIdentifiers

/// One drawing. The system takes care of recent files, the "unsaved changes" question and the title bar.
@objc(DrawingDocument)
public final class DrawingDocument: NSDocument {
    public private(set) var canvas = PaintCanvas(width: 1920, height: 1080)
    var dpi = PictureFile.screenDPI
    /// `nil` when saving over the opened file would lose something: the first save then makes a new file.
    private(set) var format: PictureFormat?
    private var chosenFormat = PictureFormat.png
    /// What the opened file says about itself: when and where a photo was taken, and with which camera.
    private var notes: CGImageMetadata?
    private var cameFromFile = false
    private var rescueID = UUID()
    private var rescueTimer: Timer?
    private var rescueDue: Date?
    private var hasRescue = false

    public override init() {
        super.init()
        hasUndoManager = false       // the canvas keeps its own history, measured in megabytes instead of steps
        watch()
    }

    public override class var autosavesInPlace: Bool { false }
    public override class func canConcurrentlyReadDocuments(ofType: String) -> Bool { false }
    public override class var readableTypes: [String] { PictureFile.readableTypes.map(\.identifier) }
    public override class var writableTypes: [String] { PictureFormat.allCases.map(\.type.identifier) }
    public override class func isNativeType(_ type: String) -> Bool { PictureFormat(typeIdentifier: type) != nil }
    public override func writableTypes(for op: NSDocument.SaveOperationType) -> [String] { Self.writableTypes }
    public override func defaultDraftName() -> String { L("doc.untitled") }

    /// The blank page nobody has touched: safe to replace with whatever is opened next.
    public var isPristine: Bool { !cameFromFile && fileURL == nil && !isDocumentEdited && !canvas.canUndo && !canvas.canRedo && canvasView?.tool.isBusy != true }

    private var controller: DrawingWindowController? { windowControllers.first as? DrawingWindowController }
    var canvasView: CanvasView? { controller?.canvasView }

    public override func makeWindowControllers() { addWindowController(DrawingWindowController(document: self)) }

    // MARK: Content

    public func start(with r: Raster, dpi d: Double) {
        canvas = PaintCanvas(r)
        dpi = d
        watch()
    }

    private func watch() {
        canvas.onHistory = { [weak self] e in
            guard let self else { return }
            self.updateChangeCount(e == .did ? .changeDone : e == .undid ? .changeUndone : .changeRedone)
            self.controller?.historyChanged()
            self.scheduleRescue()
        }
    }

    public override func read(from url: URL, ofType type: String) throws {
        let p = try PictureFile.load(url)
        format = p.format
        notes = p.notes
        cameFromFile = true
        start(with: p.raster, dpi: p.dpi)
    }

    /// Saving goes by what the file really is. Plenty of downloads carry the wrong ending.
    func settleFileType() { if let format { fileType = format.type.identifier } }

    /// Lets go of the original file, so it can never be overwritten by accident.
    func detachFromFile(named name: String) {
        fileURL = nil
        fileType = PictureFormat.png.type.identifier
        displayName = name
        windowControllers.forEach { $0.synchronizeWindowTitleWithDocumentName() }
    }

    public override func data(ofType type: String) throws -> Data {
        guard let f = PictureFormat(typeIdentifier: type) else { throw PictureError.couldNotWrite }
        return try PictureFile.encode(canvas.raster, as: f, dpi: dpi)
    }

    public override func write(to url: URL, ofType type: String, for op: NSDocument.SaveOperationType, originalContentsURL: URL?) throws {
        guard let f = PictureFormat(typeIdentifier: type) else { throw PictureError.couldNotWrite }
        // A photo saved in its own place keeps its date and camera. A new file starts without them,
        // because they can also give away where somebody lives.
        try PictureFile.encode(canvas.raster, as: f, dpi: dpi, notes: op == .saveOperation && f == format ? notes : nil).write(to: url)
    }

    // MARK: Saving

    public override func fileNameExtension(forType type: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        // Saving in place never renames a file, even one with the wrong ending: the new name might belong to another picture.
        if saveOperation == .saveOperation, let u = fileURL { return u.pathExtension.isEmpty ? nil : u.pathExtension }
        return PictureFormat(typeIdentifier: type)?.fileExtension
    }

    public override var shouldRunSavePanelWithAccessoryView: Bool { false }
    public override var fileTypeFromLastRunSavePanel: String? { chosenFormat.type.identifier }

    public override func prepareSavePanel(_ panel: NSSavePanel) -> Bool {
        chosenFormat = format ?? .png
        panel.allowedContentTypes = [chosenFormat.type]
        panel.isExtensionHidden = false
        panel.canSelectHiddenExtension = false
        panel.accessoryView = FormatPicker(selected: chosenFormat) { [weak self, weak panel] f in
            self?.chosenFormat = f
            panel?.allowedContentTypes = [f.type]
        }
        if UserDefaults.standard.object(forKey: "hasSaved") == nil {
            panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        }
        return true
    }

    public override func save(to url: URL, ofType type: String, for op: NSDocument.SaveOperationType, completionHandler: @escaping (Error?) -> Void) {
        canvasView?.settle()
        super.save(to: url, ofType: type, for: op) { [weak self] error in
            if error == nil, let self {
                self.format = PictureFormat(typeIdentifier: type)
                UserDefaults.standard.set(true, forKey: "hasSaved")
                if op != .saveOperation { self.notes = nil }
                self.forgetRescue()
            }
            completionHandler(error)
        }
    }

    // MARK: Safety copies

    /// Called after every change, also to text and pictures that are still being placed.
    func scheduleRescue() {
        guard isDocumentEdited else { if hasRescue || rescueTimer != nil { forgetRescue() }; return }
        let now = Date()
        // Wait for a quiet moment, but never longer than ten seconds.
        let due = rescueDue ?? now.addingTimeInterval(10)
        rescueDue = due
        startRescueTimer(max(0.05, min(2, due.timeIntervalSince(now))))
    }

    private func startRescueTimer(_ t: TimeInterval) {
        rescueTimer?.invalidate()
        rescueTimer = .scheduledTimer(withTimeInterval: t, repeats: false) { [weak self] _ in
            guard let self else { return }
            // Copying a very big page takes a moment, so let a stroke be finished first, unless it goes on and on.
            if self.canvasView?.isBeingDrawnOn == true, let d = self.rescueDue, d.timeIntervalSinceNow > -10 { self.startRescueTimer(0.25) } else { self.rescueNow() }
        }
    }

    func rescueNow() {
        stopRescue()
        guard isDocumentEdited else { return }
        hasRescue = true
        RescueStore.shared.keep(rescueID, canvasView?.pictureWithPendingWork() ?? canvas.raster.copy(), name: displayName, dpi: dpi)
    }

    private func stopRescue() { rescueTimer?.invalidate(); rescueTimer = nil; rescueDue = nil }

    private func forgetRescue() {
        stopRescue()
        hasRescue = false
        RescueStore.shared.forget(rescueID)
    }

    /// Continues a drawing that was stored earlier. Its files go on serving as the safety copy.
    func adopt(_ e: RescueStore.Entry) {
        updateChangeCount(.changeDone)
        if let id = RescueStore.shared.take(e) { rescueID = id; hasRescue = true } else { rescueNow() }
    }

    /// Files unsaved work under "Lost Drawings" when it is given up on purpose.
    func letGo() {
        // Asked first, because finishing an emptied text box leaves steps behind although nothing has changed.
        guard isDocumentEdited else { forgetRescue(); return }
        canvasView?.settle()
        stopRescue()
        guard isDocumentEdited else { forgetRescue(); return }
        RescueStore.shared.lose(rescueID, canvas.raster.copy(), name: displayName, dpi: dpi)
        hasRescue = false
        updateChangeCount(.changeCleared)
    }

    public override func close() {
        letGo()
        controller?.detach()
        super.close()
    }

    /// The system's own question mixes in a file name, tags and a folder, and warns that nothing can be
    /// brought back. Here it can, so ask one simple thing instead.
    public override func canClose(withDelegate delegate: Any, shouldClose reply: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        func answer(_ ok: Bool) {
            guard let d = delegate as? NSObject, let reply, let f = d.method(for: reply) else { return }
            typealias Reply = @convention(c) (NSObject, Selector, NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
            unsafeBitCast(f, to: Reply.self)(d, reply, self, ok, contextInfo)
        }
        // A save that is still being written comes first.
        performActivity(withSynchronousWaiting: true) { [self] done in done(); askToSave(answer) }
    }

    private func askToSave(_ answer: @escaping (Bool) -> Void) {
        guard isDocumentEdited else { return answer(true) }
        let a = NSAlert()
        a.messageText = L("close.title", displayName); a.informativeText = L("close.text")
        a.addButton(withTitle: L("bar.save"))
        a.addButton(withTitle: L("sheet.cancel")).keyEquivalent = "\u{1b}"
        let no = a.addButton(withTitle: L("close.dontSave"))
        no.keyEquivalent = "d"; no.keyEquivalentModifierMask = .command
        func act(_ r: NSApplication.ModalResponse) {
            switch r {
            case .alertFirstButtonReturn:
                afterSave = answer
                save(withDelegate: self, didSave: #selector(document(_:didSave:contextInfo:)), contextInfo: nil)
            case .alertThirdButtonReturn: answer(true)
            default: answer(false)
            }
        }
        if let w = controller?.window, w.attachedSheet == nil {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
            a.beginSheetModal(for: w, completionHandler: act)
        } else { act(a.runModal()) }
    }

    private var afterSave: ((Bool) -> Void)?

    @objc private func document(_ d: NSDocument, didSave saved: Bool, contextInfo: UnsafeMutableRawPointer?) {
        let next = afterSave
        afterSave = nil
        next?(saved)
    }

    /// Something that is still being placed or typed counts too, so closing always asks first.
    public override var isDocumentEdited: Bool { super.isDocumentEdited || canvasView?.tool.isUnfinished == true }

    // MARK: Printing

    public override func printOperation(withSettings settings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        canvasView?.settle()
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: settings)
        // Turn the sheet to suit the drawing, and never cut anything off.
        info.orientation = canvas.width > canvas.height ? .landscape : .portrait
        info.horizontalPagination = .fit; info.verticalPagination = .fit
        info.isHorizontallyCentered = true; info.isVerticallyCentered = true
        for k in [\NSPrintInfo.leftMargin, \.rightMargin, \.topMargin, \.bottomMargin] { info[keyPath: k] = 24 }
        let area = CGSize(width: info.paperSize.width - 48, height: info.paperSize.height - 48)
        let natural = CGSize(width: CGFloat(canvas.width) * 72 / dpi, height: CGFloat(canvas.height) * 72 / dpi)
        let k = min(1, area.width / natural.width, area.height / natural.height)
        // Small drawings are enlarged too: a school poster should fill its sheet.
        let fill = min(area.width / natural.width, area.height / natural.height)
        let s = dpi <= 100 ? fill : k
        let v = NSImageView(frame: CGRect(x: 0, y: 0, width: (natural.width * s).rounded(.down), height: (natural.height * s).rounded(.down)))
        v.imageScaling = .scaleAxesIndependently
        v.image = NSImage(cgImage: canvas.raster.makeOpaqueImage(), size: v.frame.size)
        let op = NSPrintOperation(view: v, printInfo: info)
        op.jobTitle = displayName
        return op
    }
}

/// The list of file kinds in the save dialog, in plain words.
final class FormatPicker: NSView {
    private let popup = NSPopUpButton()
    private let change: (PictureFormat) -> Void

    init(selected: PictureFormat, change: @escaping (PictureFormat) -> Void) {
        self.change = change
        super.init(frame: CGRect(x: 0, y: 0, width: 440, height: 72))
        let label = NSTextField(labelWithString: L("save.format")), note = NSTextField(labelWithString: L("save.note"))
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        for f in PictureFormat.allCases { popup.addItem(withTitle: L("save.\(f.rawValue)")); popup.lastItem?.representedObject = f.rawValue }
        popup.selectItem(at: PictureFormat.allCases.firstIndex(of: selected) ?? 0)
        popup.target = self; popup.action = #selector(picked)
        popup.setAccessibilityLabel(L("save.format"))
        for v in [label, popup, note] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            popup.topAnchor.constraint(equalTo: topAnchor, constant: 12), popup.centerXAnchor.constraint(equalTo: centerXAnchor, constant: 40),
            popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
            label.trailingAnchor.constraint(equalTo: popup.leadingAnchor, constant: -8), label.firstBaselineAnchor.constraint(equalTo: popup.firstBaselineAnchor),
            note.topAnchor.constraint(equalTo: popup.bottomAnchor, constant: 6), note.leadingAnchor.constraint(equalTo: popup.leadingAnchor, constant: 2),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    @objc private func picked() {
        if let r = popup.selectedItem?.representedObject as? String, let f = PictureFormat(rawValue: r) { change(f) }
    }
}

/// Opens drawings and decides what happens to the blank page that was there before.
public final class DrawingController: NSDocumentController {
    public override var defaultType: String? { PictureFormat.png.type.identifier }
    public override var documentClassNames: [String] { ["DrawingDocument"] }
    public override func documentClass(forType type: String) -> AnyClass? { DrawingDocument.self }
    public override func displayName(forType type: String) -> String? { UTType(type)?.localizedDescription }

    public override func typeForContents(of url: URL) throws -> String {
        let known = PictureFile.readableTypes
        if let t = UTType(filenameExtension: url.pathExtension), let k = known.first(where: { t.conforms(to: $0) }) { return k.identifier }
        // Unknown ending (.jfif, .dib, none at all): the content decides when the file is read.
        return PictureFormat.png.type.identifier
    }

    public override func beginOpenPanel(_ panel: NSOpenPanel, forTypes types: [String]?, completionHandler: @escaping (Int) -> Void) {
        panel.allowedContentTypes = [.image, .pdf]
        panel.begin { completionHandler($0.rawValue) }
    }

    public override func openDocument(withContentsOf url: URL, display: Bool, completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        let blank = documents.compactMap { $0 as? DrawingDocument }.filter(\.isPristine)
        super.openDocument(withContentsOf: url, display: display) { doc, wasOpen, error in
            if let d = doc as? DrawingDocument, !wasOpen {
                if d.format == nil { d.detachFromFile(named: L("doc.copy", url.deletingPathExtension().lastPathComponent)) } else { d.settleFileType() }
                // Opening may take a while, and somebody may have started to draw in the meantime.
                for b in blank where b !== d && b.isPristine { b.close() }
            }
            completionHandler(doc, wasOpen, error)
        }
    }

    /// Opens a new window with the given paper.
    @discardableResult
    public func startDrawing(_ r: Raster, dpi: Double, name: String? = nil, rescued: RescueStore.Entry? = nil) -> DrawingDocument {
        let blank = documents.compactMap { $0 as? DrawingDocument }.filter(\.isPristine)
        let d = DrawingDocument()
        d.fileType = defaultType
        d.start(with: r, dpi: dpi)
        d.displayName = name ?? freeName(ignoring: blank)
        addDocument(d)
        d.makeWindowControllers()
        d.showWindows()
        rescued.map(d.adopt)
        for b in blank { b.close() }
        return d
    }

    /// "My drawing", or "My drawing 2" when there really is another one.
    private func freeName(ignoring gone: [NSDocument]) -> String {
        let base = L("doc.untitled"), taken = Set(documents.filter { d in !gone.contains { $0 === d } }.compactMap(\.displayName))
        return (1...).lazy.map { $0 == 1 ? base : "\(base) \($0)" }.first { !taken.contains($0) } ?? base
    }

    public override func openUntitledDocumentAndDisplay(_ display: Bool) throws -> NSDocument {
        startDrawing(Raster(width: Paper.wide.width, height: Paper.wide.height), dpi: Paper.wide.dpi)
    }

    /// File, New asks for the paper first.
    public override func newDocument(_ sender: Any?) {
        NewDrawingSheet.run(over: NSApp.mainWindow) { [weak self] p in
            self?.startDrawing(Raster(width: p.width, height: p.height), dpi: p.dpi)
            if p.isPixelArt { let t = Toolbox.shared; t.select(.pencil); t.pencil = .pixel; t.size = 1 }
        }
    }
}
