import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) lazy var recentMenu = LiveMenu { [weak self] m in self?.fillRecent(m) }
    private(set) lazy var lostMenu = LiveMenu { [weak self] m in self?.fillLost(m) }
    private let documents: DrawingController

    public override init() {
        // The first document controller created becomes the shared one.
        documents = DrawingController()
        super.init()
    }

    public func applicationWillFinishLaunching(_ n: Notification) {
        UserDefaults.standard.register(defaults: ["NSShowAppCentricOpenPanelInsteadOfUntitledFile": false, "ApplePersistenceIgnoreState": true])
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = MainMenu.build(delegate: self)
    }

    public func applicationDidFinishLaunching(_ n: Notification) {
        bringBackDrawings()
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [self] in if documents.documents.isEmpty { _ = try? documents.openUntitledDocumentAndDisplay(true) } }
    }

    /// Reopens whatever was being drawn when the app last stopped unexpectedly.
    private func bringBackDrawings() {
        var last: DrawingDocument?
        // More than a few windows at once would only confuse. The others come back next time.
        for e in RescueStore.shared.leftovers().prefix(8) { last = bringBack(e) ?? last }
        guard let w = last?.windowControllers.first?.window else { return }
        let a = NSAlert()
        a.messageText = L("rescued.title"); a.informativeText = L("rescued.text")
        a.addButton(withTitle: L("ok"))
        a.letEscapeClose()
        a.beginSheetModal(for: w)
    }

    private func bringBack(_ e: RescueStore.Entry) -> DrawingDocument? {
        guard let p = try? PictureFile.load(e.picture) else { return nil }
        return documents.startDrawing(p.raster, dpi: e.dpi, name: e.name, rescued: e)
    }

    public func applicationShouldOpenUntitledFile(_ s: NSApplication) -> Bool { documents.documents.isEmpty }
    public func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    public func applicationSupportsSecureRestorableState(_ s: NSApplication) -> Bool { true }
    public func applicationWillTerminate(_ n: Notification) {
        // Quitting does not always close each drawing, so make sure given up ones are kept as "lost", not "rescued".
        documents.documents.forEach { ($0 as? DrawingDocument)?.letGo() }
        RescueStore.shared.flush()
    }

    public func application(_ a: NSApplication, open urls: [URL]) {
        for u in urls { documents.openDocument(withContentsOf: u, display: true) { _, _, e in if let e { NSApp.presentError(e) } } }
    }

    @objc func showTips(_ s: Any?) { TipsWindow.show() }

    @objc func chooseLanguage(_ i: NSMenuItem) {
        let unnamed = L("doc.untitled")
        Language.choose((i.representedObject as? String).flatMap(Language.init))
        NSApp.mainMenu = MainMenu.build(delegate: self)
        TipsWindow.close()
        for d in documents.documents {
            // "My drawing 2" becomes "Mi dibujo 2". Names people chose themselves stay as they are.
            if d.fileURL == nil, let n = d.displayName, n.hasPrefix(unnamed) { d.displayName = L("doc.untitled") + n.dropFirst(unnamed.count) }
            d.windowControllers.forEach { ($0 as? DrawingWindowController)?.rebuildPanels() }
        }
    }

    // MARK: Menus that change

    private func fillRecent(_ m: NSMenu) {
        for u in documents.recentDocumentURLs {
            let i = NSMenuItem(title: u.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = u
            m.addItem(i)
        }
        if !m.items.isEmpty { m.addItem(.separator()) }
        m.addItem(NSMenuItem(title: L("menu.clearRecent"), action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: ""))
    }

    @objc private func openRecent(_ i: NSMenuItem) { if let u = i.representedObject as? URL { application(NSApp, open: [u]) } }

    /// The newest drawings are listed directly. Older ones are sorted by day, so a month of them stays easy to look through.
    private func fillLost(_ m: NSMenu) {
        let all = RescueStore.shared.lostDrawings(), direct = 12
        if all.isEmpty { m.addItem(NSMenuItem(title: L("menu.lost.empty"), action: nil, keyEquivalent: "")); return }
        for e in all.prefix(direct) { m.addItem(lostItem(e)) }
        m.addItem(.separator())
        func day(_ e: RescueStore.Entry) -> Date { Calendar.current.startOfDay(for: e.date) }
        let days = Set(all.dropFirst(direct).map(day)).sorted(by: >), f = dateFormat(.long, .none)
        lostDays = days.map { d in LiveMenu { [weak self] m in for e in all where day(e) == d { self.map { m.addItem($0.lostItem(e)) } } } }
        for (d, live) in zip(days, lostDays) {
            let i = NSMenuItem(title: f.string(from: d), action: nil, keyEquivalent: "")
            i.submenu = NSMenu()
            i.submenu!.delegate = live
            m.addItem(i)
        }
        if !days.isEmpty { m.addItem(.separator()) }
        let c = NSMenuItem(title: L("menu.lost.clear"), action: #selector(clearLost), keyEquivalent: "")
        c.target = self
        m.addItem(c)
    }

    private var lostDays: [LiveMenu] = []
    private let previews = NSCache<NSString, NSImage>()
    private let previewQueue = DispatchQueue(label: "garabato.previews", qos: .userInitiated)

    private func dateFormat(_ date: DateFormatter.Style, _ time: DateFormatter.Style) -> DateFormatter {
        let f = DateFormatter()
        f.dateStyle = date; f.timeStyle = time
        f.locale = Locale(identifier: Language.current == .es ? "es_MX" : "en_US")
        return f
    }

    private func lostItem(_ e: RescueStore.Entry) -> NSMenuItem {
        let i = NSMenuItem(title: "\(e.name), \(dateFormat(.medium, .short).string(from: e.date))", action: #selector(openLost(_:)), keyEquivalent: "")
        i.target = self; i.representedObject = e.picture
        // The small picture appears as soon as it has been read, so the menu itself opens without a pause.
        let key = "\(e.id) \(e.date.timeIntervalSince1970)" as NSString, box = CGSize(width: 64, height: 44)
        i.image = previews.object(forKey: key) ?? NSImage(size: box)
        guard i.image!.representations.isEmpty else { return i }
        previewQueue.async { [previews, weak i] in
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 128] as CFDictionary
            guard let s = CGImageSourceCreateWithURL(e.picture as CFURL, nil), let small = CGImageSourceCreateThumbnailAtIndex(s, 0, options) else { return }
            let k = min(box.width / CGFloat(small.width), box.height / CGFloat(small.height)), w = CGFloat(small.width) * k, h = CGFloat(small.height) * k
            let n = NSImage(size: box, flipped: false) { _ in
                let r = CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
                NSImage(cgImage: small, size: r.size).draw(in: r)
                Theme.softInk.setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke()
                return true
            }
            // Straight to the run loop, which also carries on while a menu is open.
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { previews.setObject(n, forKey: key); i?.image = n }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        return i
    }

    @objc private func openLost(_ i: NSMenuItem) {
        guard let u = i.representedObject as? URL, let e = RescueStore.shared.lostDrawings().first(where: { $0.picture == u }) else { return }
        if bringBack(e) == nil { NSApp.presentError(PictureError.unreadable) }
    }

    @objc private func clearLost() {
        let a = NSAlert()
        a.messageText = L("lost.clear.title"); a.informativeText = L("lost.clear.text")
        a.addButton(withTitle: L("sheet.cancel"))
        a.addButton(withTitle: L("menu.lost.clear")).hasDestructiveAction = true
        a.letEscapeClose()
        guard a.runModal() == .alertSecondButtonReturn else { return }
        RescueStore.shared.removeLost(RescueStore.shared.lostDrawings())
    }
}

public enum GarabatoApp {
    private static var delegate: AppDelegate?

    public static func prepare() -> NSApplication {
        let a = NSApplication.shared
        a.setActivationPolicy(.regular)
        delegate = AppDelegate()
        a.delegate = delegate
        return a
    }

    public static func run() { prepare().run() }
}
