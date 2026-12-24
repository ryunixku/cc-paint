//  Development tool, never shipped. Runs the real app and uses it like a person would: it looks up
//  buttons on screen, clicks them, and drags the mouse over the page. Nothing here calls the drawing
//  engine directly; every action is a mouse or key event that passes through the window.
//
//  ROBOT_SCRIPT=script.jsonl GARABATO_HOME=/tmp/somewhere GarabatoRobot     one command per line

import AppKit
@testable import GarabatoKit

typealias Command = [String: Any]

final class Robot {
    private var commands: [Command]
    private var line = 0
    private var failures = 0
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var events = 0, eventTime = 0.0, slow: [(ms: Double, at: String)] = []
    private var clicks = 0, strokes = 0
    private lazy var began = clock

    init(_ c: [Command]) {
        commands = c
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [unowned self] _ in
            restoreClipboard()
            if !mayQuit { fail("the app has quit by itself"); print("robot: \(failures) FAILED"); exit(1) }
        }
    }

    private var document: DrawingDocument { front ?? NSDocumentController.shared.documents.compactMap { $0 as? DrawingDocument }.last! }
    private var window: NSWindow { document.windowControllers[0].window! }
    private var canvas: CanvasView { document.canvasView! }

    var position: Int { line }

    /// Whatever the person at this Mac had copied, so it can be put back afterwards.
    private let clipboard: [[NSPasteboard.PasteboardType: Data]] = (NSPasteboard.general.pasteboardItems ?? []).map { i in Dictionary(uniqueKeysWithValues: i.types.compactMap { t in i.data(forType: t).map { (t, $0) } }) }
    private let clipboardCount = NSPasteboard.general.changeCount

    func restoreClipboard() {
        guard NSPasteboard.general.changeCount != clipboardCount else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(clipboard.map { d in let i = NSPasteboardItem(); d.forEach { i.setData($1, forType: $0) }; return i })
    }

    func start() { _ = began; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.next() } }

    private func next() {
        // Many short commands per turn of the run loop, but always give the screen a chance to update.
        let until = clock + 0.02
        while line < commands.count {
            let c = commands[line]
            line += 1
            let pause = perform(c)
            if pause > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + pause) { self.next() }; return }
            if clock > until { DispatchQueue.main.async { self.next() }; return }
        }
        print(String(format: "robot: %d clicks, %d strokes, %d mouse events, %.2f ms average", clicks, strokes, events, events > 0 ? eventTime / Double(events) * 1000 : 0))
        if !slow.isEmpty { print("robot: \(slow.count) events took longer than one screen refresh: " + slow.sorted { $0.ms > $1.ms }.prefix(8).map { String(format: "%.0f ms at %@", $0.ms, $0.at) }.joined(separator: ", ")) }
        print(failures == 0 ? "robot: all checks passed" : "robot: \(failures) FAILED")
        fflush(stdout)
        restoreClipboard()
        exit(failures == 0 ? 0 : 1)
    }

    /// Quitting is only right where the script expects it.
    private var mayQuit = false
    private func sayGoodbye() { mayQuit = true; print(failures == 0 ? "robot: all checks passed, quitting" : "robot: \(failures) FAILED, quitting"); fflush(stdout) }

    private func fail(_ s: String) { failures += 1; print("line \(line): FAILED \(s)\(history)"); fflush(stdout) }

    // MARK: Events

    private func mouse(_ t: NSEvent.EventType, _ p: CGPoint, in w: NSWindow, flags: NSEvent.ModifierFlags = [], clicks n: Int = 1) {
        guard let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: flags, timestamp: clock, windowNumber: w.windowNumber, context: nil, eventNumber: events, clickCount: n, pressure: 1) else { return }
        let t0 = clock
        NSApp.sendEvent(e)
        let d = clock - t0
        events += 1; eventTime += d
        if d > 0.016 { slow.append((d * 1000, done.last.map { "\($0) (step \(left), event \(t.rawValue))" } ?? "line \(line)")) }
    }

    private func press(_ v: NSView, at q: CGPoint? = nil, right: Bool = false) {
        let p = v.convert(q ?? CGPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil), w = v.window!
        // The click must really land on this button, not on something covering it.
        if let hit = w.contentView?.superview?.hitTest(p), !(hit === v || hit.isDescendant(of: v)) { fail("\(v.identifier?.rawValue ?? "?") is covered by \(hit)"); return }
        let before = clock
        mouse(right ? .rightMouseDown : .leftMouseDown, p, in: w)
        if !right, let t = v as? Tile, t.pressedAt < before {
            fail("press on \(v.identifier?.rawValue ?? "?") was lost: active \(NSApp.isActive), key \(w.isKeyWindow), visible \(w.isVisible), documents \(NSDocumentController.shared.documents.count), hit \(String(describing: w.contentView?.superview?.hitTest(p)))")
        }
        mouse(right ? .rightMouseUp : .leftMouseUp, p, in: w)
        clicks += 1
    }

    /// Where the characters sit on an American keyboard. Menus look at the key as well as at the letter.
    private static let keys: [Character: UInt16] = {
        var k: [Character: UInt16] = ["]": 30, "[": 33, "-": 27, "=": 24, "+": 24, "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25]
        for (c, n) in zip("asdfhgzxcv", (0 as UInt16)...) { k[c] = n }
        for (c, n) in ["b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46] as [Character: UInt16] { k[c] = n }
        return k
    }()

    private func key(_ s: String, code: UInt16? = nil, flags: NSEvent.ModifierFlags = [], in w: NSWindow? = nil) {
        let w = w ?? NSApp.keyWindow ?? window, code = code ?? s.lowercased().first.flatMap { Self.keys[$0] } ?? 0
        // Menus only answer to a shortcut the way the system reports it. One put together by hand can even be taken for another.
        if flags.contains(.command), let c = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) {
            c.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
            if let e = NSEvent(cgEvent: c) { return NSApp.sendEvent(e) }
        }
        for t in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: flags, timestamp: clock, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { NSApp.sendEvent(e) }
        }
    }

    private func find(_ id: String) -> NSView? {
        // The panels lay themselves out before the next screen refresh. Nobody clicks sooner than that.
        window.contentView?.layoutSubtreeIfNeeded()
        func look(_ v: NSView) -> NSView? {
            if v.identifier?.rawValue == id, !v.isHiddenOrHasHiddenAncestor { return v }
            for s in v.subviews { if let f = look(s) { return f } }
            return nil
        }
        for w in [window.attachedSheet, window].compactMap({ $0 }) + NSApp.windows.filter({ $0 !== window && $0.isVisible }) { if let c = w.contentView, let f = look(c) { return f } }
        return nil
    }

    private func onScreen(_ p: [Double]) -> CGPoint { canvas.convert(canvas.toView(CGPoint(x: p[0], y: p[1])), to: nil) }

    private func flags(_ c: Command) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        for m in c["mods"] as? [String] ?? [] { f.insert(m == "cmd" ? .command : m == "shift" ? .shift : m == "alt" ? .option : .control) }
        return f
    }

    // MARK: Commands

    /// Carries out one command and returns how long to wait before the next.
    private func perform(_ c: Command) -> TimeInterval {
        if let code = c["typecolor"] as? String { typeColor(code, second: c["second"] as? Bool ?? false); return 0.05 }
        if let id = c["press"] as? String {
            guard let v = find(id) else { fail("no button called \(id)"); return 0 }
            if let t = v as? Tile, !t.isEnabled { fail("\(id) is switched off") }
            press(v, right: c["right"] as? Bool ?? false)
            return c["wait"] as? Double ?? 0
        }
        if let s = c["size"] as? Double {
            guard let v = find("size") as? SizeSlider else { fail("no size slider"); return 0 }
            press(v, at: v.knobPoint(for: s))
            // Fine adjustment with the bracket keys is not needed: the slider is precise to about 3 percent.
            return 0
        }
        if let hex = c["color"] as? String { return color(hex, right: c["right"] as? Bool ?? false) }
        if let pts = c["stroke"] as? [[Double]], let a = pts.first, let z = pts.last {
            let r = c["right"] as? Bool ?? false, f = flags(c), w = window
            strokes += 1
            mouse(r ? .rightMouseDown : .leftMouseDown, onScreen(a), in: w, flags: f)
            for p in pts.dropFirst() { mouse(r ? .rightMouseDragged : .leftMouseDragged, onScreen(p), in: w, flags: f) }
            mouse(r ? .rightMouseUp : .leftMouseUp, onScreen(z), in: w, flags: f)
            return c["wait"] as? Double ?? 0
        }
        if let p = c["click"] as? [Double] {
            let r = c["right"] as? Bool ?? false, n = c["count"] as? Int ?? 1
            for i in 1...n { mouse(r ? .rightMouseDown : .leftMouseDown, onScreen(p), in: window, flags: flags(c), clicks: i); mouse(r ? .rightMouseUp : .leftMouseUp, onScreen(p), in: window, flags: flags(c), clicks: i) }
            clicks += 1
            return c["wait"] as? Double ?? 0
        }
        if let p = c["hover"] as? [Double] { mouse(.mouseMoved, onScreen(p), in: window); return 0.05 }
        if let k = c["key"] as? String {
            let codes: [String: (String, UInt16)] = ["esc": ("\u{1b}", 53), "return": ("\r", 36), "delete": ("\u{7f}", 51), "left": ("\u{F702}", 123), "right": ("\u{F703}", 124), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126)]
            if let (s, n) = codes[k] { key(s, code: n, flags: flags(c)) } else { key(k, flags: flags(c)) }
            return c["wait"] as? Double ?? 0
        }
        if let t = c["type"] as? String { for ch in t { if ch == "\n" { key("\r", code: 36) } else { key(String(ch)) } }; return 0.05 }
        if let n = c["shot"] as? String { shoot(n, everything: c["everything"] as? Bool ?? false); return 0.05 }
        if let p = c["save"] as? String { return save(p) }
        if let p = c["open"] as? String {
            NSApp.delegate?.application?(NSApp, open: [URL(fileURLWithPath: p)])
            return 0.6
        }
        if let p = c["print"] as? String {
            // The same print job as the Print button makes, sent to a PDF file instead of a printer.
            do {
                let op = try document.printOperation(withSettings: [.jobDisposition: NSPrintInfo.JobDisposition.save, .jobSavingURL: URL(fileURLWithPath: p)])
                op.showsPrintPanel = false; op.showsProgressPanel = false
                if !op.run() { fail("print failed") }
            } catch { fail("print: \(error)") }
            return 0.2
        }
        if let v = c["clipboard"] as? String {
            // Puts something on the clipboard as another app would: a picture file's content, or plain text.
            let pb = NSPasteboard.general
            pb.clearContents()
            if let d = FileManager.default.contents(atPath: v) { pb.setData(d, forType: v.hasSuffix("tiff") ? .tiff : .png) } else { pb.setString(v, forType: .string) }
            return 0.05
        }
        if let p = c["drop"] as? String { canvas.delegate?.canvasView(canvas, dropped: [URL(fileURLWithPath: p)], at: (c["at"] as? [Double]).map { CGPoint(x: $0[0], y: $0[1]) }); return 0.1 }
        if let m = c["menu"] as? String {
            // Runs a menu command through the same route a click on the menu takes.
            if !NSApp.sendAction(NSSelectorFromString(m), to: nil, from: nil) { fail("nothing answers \(m)") }
            return c["wait"] as? Double ?? 0.05
        }
        if c["textmenu"] != nil {
            guard let t = canvas.tool.writing as? NSTextView, let e = NSEvent.mouseEvent(with: .rightMouseDown, location: t.convert(CGPoint(x: 5, y: 5), to: nil), modifierFlags: [], timestamp: clock, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { fail("no text box"); return 0 }
            print("text menu: " + (t.menu(for: e)?.items.filter { !$0.isHidden }.map { $0.isSeparatorItem ? "-" : $0.title }.joined(separator: " | ") ?? "none")); fflush(stdout)
            return 0
        }
        if c["menus"] != nil {
            func list(_ m: NSMenu, _ depth: Int) { for i in m.items { print(String(repeating: "    ", count: depth) + (i.isSeparatorItem ? "-" : i.title) + (i.action.map { "  [\(NSStringFromSelector($0))]" } ?? "") + (i.isHidden ? " hidden" : "")); i.submenu.map { list($0, depth + 1) } } }
            NSApp.mainMenu!.update(); list(NSApp.mainMenu!, 0); fflush(stdout)
            return 0
        }
        if let name = c["choose"] as? String, let n = c["item"] as? Int {
            // Picks an entry from one of the menus that fill themselves in when they open.
            guard let m = submenu(L(name)) else { fail("no menu \(name)"); return 0 }
            m.delegate?.menuNeedsUpdate?(m)
            guard n < m.numberOfItems else { fail("\(name) has only \(m.numberOfItems) entries"); return 0 }
            // From a timer, because the entry may ask a question and wait for the answer.
            RunLoop.main.perform { m.performActionForItem(at: n) }
            return c["wait"] as? Double ?? 0.5
        }
        if let name = c["popup"] as? String, let shot = c["picture"] as? String {
            // Opens a menu for real, takes a picture of the screen and closes it again.
            guard let m = submenu(L(name)) else { fail("no menu \(name)"); return 0 }
            let t = Timer(timeInterval: 0.6, repeats: false) { _ in self.capture(shot, everything: true); m.cancelTracking() }
            RunLoop.main.add(t, forMode: .common)
            m.popUp(positioning: nil, at: CGPoint(x: 80, y: 500), in: window.contentView)
            return 0.3
        }
        if let n = c["answer"] as? Int {
            // Presses the nth button of the question on screen, in the order the app added them.
            func buttons(_ v: NSView) -> [NSButton] { (v as? NSButton).map { [$0] } ?? v.subviews.flatMap(buttons) }
            guard let s = window.attachedSheet ?? NSApp.modalWindow, let root = s.contentView else { fail("no question to answer"); return 0 }
            guard let b = buttons(root).first(where: { $0.tag == 1000 + n }) else { fail("no button \(n) among \(buttons(root).map { "\($0.title)=\($0.tag)" })"); return 0 }
            if c["quits"] != nil { sayGoodbye() }       // the app ends with its last window
            b.performClick(nil)
            return c["wait"] as? Double ?? 0.5
        }
        if c["quit"] != nil {
            sayGoodbye()
            // From a timer, as a real event would be: work queued on the main queue cannot run inside other queued work.
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
            return 0.8
        }
        if let e = c["expect"] as? [String: Any] { check(e); return 0 }
        if let s = c["say"] as? String { print(String(format: "%6.2f s  ", clock - began) + s + (c["state"] != nil ? "  edited \(document.isDocumentEdited), undo \(document.canvas.undoCount)" : "")); fflush(stdout); return 0 }
        if let s = c["window"] as? [Double] { window.setContentSize(CGSize(width: s[0], height: s[1])); window.center(); return 0.3 }
        if let l = c["language"] as? String {
            // Chooses the entry in the real menu.
            let m = NSApp.mainMenu!.items[0].submenu!.items.compactMap(\.submenu)[0], i = m.items.firstIndex { $0.representedObject as? String == (l == "auto" ? nil : l) && !$0.isSeparatorItem }!
            m.performActionForItem(at: i)
            return 0.2
        }
        if let a = c["appearance"] as? String { NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua); return 0.3 }
        if let f = c["font"] as? String { Toolbox.shared.fontName = f; return 0.1 }
        if let n = c["random"] as? Int { return improvise(n, seed: c["seed"] as? Int ?? 1) }
        if let w = c["wait"] as? Double { return w }
        if c["comment"] != nil { return 0 }
        fail("unknown command \(c)")
        return 0
    }

    // MARK: Random use

    private var dice = SeededRandom(seed: 1), left = -1, done: [String] = [], menuWatcher: Any?
    /// The drawing whose window is in front while the robot does as it likes.
    private var front: DrawingDocument?
    private var windowless = 0
    private let talks = ProcessInfo.processInfo.environment["ROBOT_TRACE"] != nil
    var history: String { done.isEmpty ? "" : "\n    after: " + done.suffix(12).joined(separator: " · ") }

    private func n(_ k: Int) -> Int { Int(dice.next() % UInt64(max(1, k))) }
    private func pick<T>(_ a: [T]) -> T { a[n(a.count)] }
    private func note(_ s: String) { done.append(s); if talks { print("   \(left): \(s)"); fflush(stdout) } }

    /// A curious child for `count` steps: any button, any menu command, any key, scribbles all over the page.
    /// Left out is only what leads out of the app: printing, sharing, the file panels and the screen colour picker.
    private func improvise(_ count: Int, seed: Int) -> TimeInterval {
        if left < 0 {
            left = count; done = []
            dice = SeededRandom(seed: UInt64(seed) &* 0x9E3779B97F4A7C15)
            // Nobody is there to close a menu, so it closes by itself, and now and then something in it is chosen.
            menuWatcher = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [unowned self] e in
                guard let m = e.object as? NSMenu else { return }
                RunLoop.main.add(Timer(timeInterval: 0.05, repeats: false) { [unowned self] _ in
                    m.cancelTracking()
                    let i = n(m.numberOfItems)
                    if n(3) > 0, let a = m.item(at: i), a.isEnabled, a.action != nil, a.submenu == nil, own.contains(NSStringFromSelector(a.action!)) { note("chooses \(a.title)"); RunLoop.main.perform { m.performActionForItem(at: i) } }
                }, forMode: .common)
            }
        }
        let drawings = NSDocumentController.shared.documents.compactMap { $0 as? DrawingDocument }
        front = (NSApp.mainWindow?.windowController?.document as? DrawingDocument) ?? drawings.last { !$0.windowControllers.isEmpty }
        // While one opens or closes, a drawing can be without a window, or a window without its drawing. Neither may last:
        // whatever is painted there would be lost.
        let leftBehind = NSApp.windows.contains { w in w.isVisible && w.windowController is DrawingWindowController && !drawings.contains { $0.windowControllers.contains { $0 === w.windowController } } }
        if leftBehind || drawings.contains(where: { $0.windowControllers.isEmpty }) {
            windowless += 1
            note(leftBehind ? "a window without its drawing" : "a drawing without a window")
            if windowless > 10 { fail(leftBehind ? "a window has stayed without its drawing" : "a drawing has stayed without a window"); windowless = 0 }
            line -= 1
            return 0.2
        }
        windowless = 0
        guard left > 0 else { left = -1; menuWatcher.map(NotificationCenter.default.removeObserver); return comeToRest() }
        left -= 1
        line -= 1                       // the same command again, until there are no steps left
        guard front != nil else { note("new window"); NSApp.sendAction(#selector(NSDocumentController.newDocument(_:)), to: nil, from: nil); return 0.3 }
        if window.attachedSheet == nil, window.isKeyWindow, let t = canvas.tool.writing, window.firstResponder !== t, (window.firstResponder as? NSView)?.window === window || !(window.firstResponder is NSView) { fail("the open text box has lost the keyboard to \(String(describing: window.firstResponder))"); window.makeFirstResponder(t) }
        switch n(100) {
        case ..<38: return pressAnything()
        case ..<64: scribble()
        case ..<76: anyKey()
        case ..<89: return anyMenuCommand()
        case ..<93:
            if window.attachedSheet == nil, let v = find("size") { note("size"); drag(over: v) }
        case ..<95:
            if window.attachedSheet == nil, let v = find("mixer") { note("mixer"); drag(over: v) }
        case ..<97: note("window size"); window.setContentSize(CGSize(width: 860 + n(1000), height: 560 + n(460)))
        case ..<98: note("appearance"); NSApp.appearance = NSAppearance(named: n(2) == 0 ? .darkAqua : .aqua)
        case ..<99:
            let all = NSDocumentController.shared.documents.compactMap { $0.windowControllers.first?.window }
            if window.attachedSheet == nil { note("another window"); pick(all).makeKeyAndOrderFront(nil) }
        default: note("waits"); return Double(n(5)) / 10
        }
        return n(12) == 0 ? 0.02 : 0
    }

    private func pressAnything() -> TimeInterval {
        let outside = ["action.open", "action.save", "action.print", "action.share", "action.insert", "mixer.screen", "picker.screen"]
        var found: [Tile] = []
        func look(_ v: NSView) {
            if v.isHidden { return }
            if let t = v as? Tile, t.isEnabled, !outside.contains(t.identifier?.rawValue ?? "") { found.append(t) }
            v.subviews.forEach(look)
        }
        window.contentView?.layoutSubtreeIfNeeded()
        if let s = window.attachedSheet {
            // A question of the system's own kind has real buttons. The first of three would open the panel for saving.
            func buttons(_ v: NSView) -> [NSButton] { (v as? NSButton).map { $0.tag >= 1000 ? [$0] : [] } ?? v.subviews.flatMap(buttons) }
            let b = s.contentView.map(buttons) ?? []
            if !b.isEmpty { let a = pick(b.count > 2 ? b.filter { $0.tag > 1000 } : b); note("answers \(a.title)"); a.performClick(nil); return 0.3 }
            s.contentView.map(look)
        } else {
            window.contentView.map(look)
            for w in NSApp.windows where w.isVisible && w.className.contains("Popover") { w.contentView.map(look) }
        }
        // Too many windows only make it slow.
        if NSDocumentController.shared.documents.count > 3 { found.removeAll { $0.identifier?.rawValue == "action.new" } }
        guard !found.isEmpty else { return 0 }
        let t = pick(found)
        note("presses \(t.identifier?.rawValue ?? t.title)")
        press(t, right: n(10) == 0)
        // A new drawing takes the place of an empty one, so the window just pressed in may be gone.
        return document.windowControllers.isEmpty || window.attachedSheet != nil || n(8) == 0 ? 0.05 : 0
    }

    private func scribble() {
        guard window.attachedSheet == nil else { return }
        let r = canvas.visibleRect.insetBy(dx: 2, dy: 2)
        func place() -> CGPoint { canvas.convert(CGPoint(x: r.minX + dice.unit() * r.width, y: r.minY + dice.unit() * r.height), to: nil) }
        var p = place()
        // More often than not on something that can be taken hold of.
        if canvas.tool.hasSelection, n(3) > 0 {
            let o = canvas.tool.outlineArea, q = canvas.convert(pick([CGPoint(x: o.midX, y: o.midY), CGPoint(x: o.maxX, y: o.maxY), CGPoint(x: o.minX, y: o.midY), CGPoint(x: o.midX, y: o.minY - 30)]), to: nil)
            if canvas.convert(canvas.visibleRect, to: nil).contains(q) { p = q }
        }
        let right = n(9) == 0, f: NSEvent.ModifierFlags = pick([[], [], [], [], .shift, .option]), w = window, count = n(5) == 0 ? 0 : 1 + n(25), stop = n(7) == 0 ? n(max(1, count)) : -1
        note("\(right ? "right " : "")scribbles with \(Toolbox.shared.tool.rawValue)")
        strokes += 1
        mouse(right ? .rightMouseDown : .leftMouseDown, p, in: w, flags: f, clicks: n(8) == 0 ? 2 : 1)
        for i in 0..<count {
            p = n(12) == 0 ? place() : CGPoint(x: p.x + (dice.unit() - 0.5) * 120, y: p.y + (dice.unit() - 0.5) * 120)
            mouse(right ? .rightMouseDragged : .leftMouseDragged, p, in: w, flags: f)
            if i == stop { anyKey() }
        }
        mouse(right ? .rightMouseUp : .leftMouseUp, p, in: w, flags: f)
    }

    private func drag(over v: NSView) {
        guard let w = v.window else { return }
        func place() -> CGPoint { v.convert(CGPoint(x: v.bounds.minX + dice.unit() * v.bounds.width, y: v.bounds.minY + dice.unit() * v.bounds.height), to: nil) }
        mouse(.leftMouseDown, place(), in: w)
        for _ in 0..<n(6) { mouse(.leftMouseDragged, place(), in: w) }
        mouse(.leftMouseUp, place(), in: w)
    }

    private func anyKey() {
        let special: [(String, UInt16)] = [("\u{1b}", 53), ("\r", 36), ("\u{7f}", 51), ("\u{F702}", 123), ("\u{F703}", 124), ("\u{F701}", 125), ("\u{F700}", 126), ("\t", 48), (" ", 49)]
        switch n(3) {
        case 0: let (s, c) = pick(special); note("key \(c)"); key(s, code: c, flags: n(4) == 0 ? .shift : [])
        case 1: let s = pick(["b", "p", "e", "f", "s", "t", "k", "v", "i", "z", "x", "[", "]", "1", "7", "0", "a", "ñ", "🙂", "\n"]); note("types \(s)"); key(s)
        default:
            let s = pick(["z", "z", "z", "Z", "Z", "c", "x", "v", "v", "d", "a", "A", "+", "-", "0", "1", "g", "l", "L", "r", "k", "b", "i", "u", "]", "["])
            note("⌘\(s)")
            key(s, flags: s != s.lowercased() ? [.command, .shift] : .command)
        }
    }

    /// Only commands of this app that stay inside it. The system adds entries of its own to the menus, for dictation
    /// or saved passwords, and those ask real questions on the screen of whoever sits at this Mac.
    private let own: Set<String> = [
        "undoEdit:", "redoEdit:", "cut:", "copy:", "paste:", "duplicateItem:", "delete:", "selectAll:", "deselect:", "resizePicture:", "cropPicture:", "rotateLeft:", "rotateRight:", "rotateHalf:",
        "flipSideways:", "flipDown:", "makeGray:", "invertColors:", "clearPicture:", "zoomInPage:", "zoomOutPage:", "actualSize:", "fitPageInWindow:", "toggleGrid:", "toggleRulers:",
        "chooseTool:", "biggerSize:", "smallerSize:", "swapColors:", "showTips:", "chooseLanguage:", "newDocument:", "performClose:", "pick:"]

    private func anyMenuCommand() -> TimeInterval {
        var found: [NSMenuItem] = []
        func look(_ m: NSMenu) {
            for i in m.items { if let s = i.submenu { if s.delegate == nil { look(s) } } else if let a = i.action, own.contains(NSStringFromSelector(a)) { found.append(i) } }
        }
        for i in NSApp.mainMenu!.items { if let m = i.submenu, m !== NSApp.windowsMenu, m !== NSApp.servicesMenu { look(m) } }
        let documents = NSDocumentController.shared.documents.count
        if documents > 3 { found.removeAll { $0.action == #selector(NSDocumentController.newDocument(_:)) } }
        // The app ends with its last window.
        if documents < 2 { found.removeAll { $0.action == #selector(NSWindow.performClose(_:)) } }
        let i = documents > 3 && n(4) == 0 ? found.first { $0.action == #selector(NSWindow.performClose(_:)) }! : pick(found)
        i.menu!.update()
        guard i.isEnabled else { return 0 }
        note("menu \(i.title)")
        i.menu!.performActionForItem(at: i.menu!.index(of: i))
        return i.action == #selector(NSWindow.performClose(_:)) || i.action == #selector(NSDocumentController.newDocument(_:)) || window.attachedSheet != nil ? 0.3 : 0
    }

    /// After all that, whatever is open can be closed, everything can be undone and done again, and drawing works.
    private func comeToRest() -> TimeInterval {
        let esc = { [self] in key("\u{1b}", code: 53) }
        for _ in 0..<6 where window.attachedSheet != nil { esc(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)) }
        if window.attachedSheet != nil { fail("a sheet does not close") }
        let w = document.windowControllers[0] as! DrawingWindowController, page = document.canvas, box = Toolbox.shared
        canvas.settle()
        let last = page.raster.copy(), steps = page.undoCount
        var presses = 0
        while w.canUndo, presses < 100_000 { w.undoDrawing(); presses += 1 }
        for _ in 0..<presses { w.redoDrawing() }
        if page.undoCount != steps || page.raster.width != last.width || page.raster.height != last.height || (0..<last.height).contains(where: { memcmp(page.raster.row($0), last.row($0), last.width * 4) != 0 }) { fail("undoing \(presses) steps and doing them again gives another picture") }
        box.select(.brush); box.brush = .paint; box.mirror = .off; box.steady = false; box.size = 20; box.pick(PixelColor(hex: 0x14A44A), second: false)
        w.fitPage()
        window.contentView?.layoutSubtreeIfNeeded()
        // Back and forth across the middle, like somebody trying out whether it works.
        let x = Double(page.width) / 2, y = Double(page.height) / 2, far = max(12, Double(page.width) / 20)
        mouse(.leftMouseDown, onScreen([x - far, y]), in: window)
        for i in 1...24 { mouse(.leftMouseDragged, onScreen([x - far + far * 2 * Double(i % 12) / 11, y]), in: window) }
        mouse(.leftMouseUp, onScreen([x, y]), in: window)
        let got = page.raster.color(at: page.width / 2, page.height / 2), want = box.color1
        if max(abs(Int(got.r) - Int(want.r)), abs(Int(got.g) - Int(want.g)), abs(Int(got.b) - Int(want.b))) > 4 { fail("the brush no longer paints: \(got.hexString) at the middle of \(page.width)×\(page.height), tool \(type(of: canvas.tool!)), key \(window.isKeyWindow), sheet \(window.attachedSheet != nil)") }
        print("robot: \(done.count) random steps, \(presses) undone and done again, \(NSDocumentController.shared.documents.count) windows open")
        done = []; front = nil
        return 0.1
    }

    /// Palette colours are one click. Anything else is typed into the colour mixer.
    private func color(_ hex: String, right: Bool) -> TimeInterval {
        let code = (hex.hasPrefix("#") ? "" : "#") + hex.uppercased()
        if let v = find("color.\(code)") ?? find("recent.\(code)") { press(v, right: right); return 0 }
        guard let more = find("color.more") else { fail("no More colors button"); return 0 }
        if right { find("color.second").map { press($0) } }
        press(more)
        // The mixer opens in its own little window, so carry on once it is there.
        commands.insert(["typecolor": code, "second": right], at: line)
        return 0.12
    }

    private func typeColor(_ code: String, second: Bool) {
        guard let m = find("mixer") as? ColorMixer, let f = m.subviews.compactMap({ $0 as? NSTextField }).first, let w = m.window else { fail("colour mixer did not open"); return }
        w.makeFirstResponder(f)
        f.selectText(nil)
        f.currentEditor()?.selectAll(nil)
        f.currentEditor()?.insertText(code)
        key("\r", code: 36, in: w)
        if let more = find("color.more") { press(more) }          // closes it again
        if second, let first = find("color.first") { press(first) }
        let got = second ? Toolbox.shared.color2 : Toolbox.shared.color1
        if got.hexString != code { fail("wanted \(code), got \(got.hexString)") }
        clicks += 1
    }

    private func submenu(_ title: String, in m: NSMenu? = NSApp.mainMenu) -> NSMenu? {
        for i in m?.items ?? [] { if let s = i.submenu { if s.title == title { return s }; if let f = submenu(title, in: s) { return f } } }
        return nil
    }

    private func shoot(_ n: String, everything: Bool = false) {
        CATransaction.flush()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        capture(n, everything: everything)
    }

    private func capture(_ n: String, everything: Bool) {
        let folder = ProcessInfo.processInfo.environment["ROBOT_SHOTS"] ?? NSTemporaryDirectory()
        if ProcessInfo.processInfo.environment["GARABATO_NO_METAL"] != nil, !everything, let v = window.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            // Without Metal the window can draw itself into a file, and nobody needs to allow a recording of the screen.
            v.cacheDisplay(in: v.bounds, to: r)
            try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(n).png"))
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", "\(folder)/\(n).png"]
        if everything, let f = window.screen?.frame {
            // The part of the screen around the window, with dialogs and menus on top.
            let r = window.frame.insetBy(dx: -20, dy: -20)
            p.arguments = ["-x", "-R", "\(Int(r.minX)),\(Int(f.maxY - r.maxY)),\(Int(r.width)),\(Int(r.height))", "\(folder)/\(n).png"]
        }
        try? p.run(); p.waitUntilExit()
    }

    private func save(_ path: String) -> TimeInterval {
        let u = URL(fileURLWithPath: path), d = document
        guard let f = PictureFormat.allCases.first(where: { $0.fileExtension == u.pathExtension.lowercased() }) else { fail("cannot save \(path)"); return 0 }
        d.save(to: u, ofType: f.type.identifier, for: .saveAsOperation) { e in if let e { self.fail("save \(path): \(e)") } }
        return 0.2
    }

    private func check(_ e: [String: Any]) {
        let b = Toolbox.shared, p = document.canvas
        func same(_ what: String, _ got: String, _ want: String) { if got != want { fail("\(what) is \(got), expected \(want)") } }
        if let v = e["tool"] as? String { same("tool", b.tool.rawValue, v) }
        if let v = e["brush"] as? String { same("brush", b.brush.rawValue, v) }
        if let v = e["shape"] as? String { same("shape", b.shape.rawValue, v) }
        if let v = e["paint"] as? String { same("paint", b.shapePaint.rawValue, v) }
        if let v = e["color1"] as? String { same("colour 1", b.color1.hexString, v) }
        if let v = e["color2"] as? String { same("colour 2", b.color2.hexString, v) }
        if let v = e["page"] as? [Int] { same("page", "\(p.width)x\(p.height)", "\(v[0])x\(v[1])") }
        if let v = e["undo"] as? Int { same("undo steps", "\(p.undoCount)", "\(v)") }
        if let v = e["selection"] as? Bool { same("selection", "\(canvas.tool.hasSelection)", "\(v)") }
        if let v = e["typed"] as? String { same("text being typed", (canvas.tool as? TextTool).flatMap { $0.isBusy ? $0.typedText : nil } ?? "none", v) }
        if let v = e["edited"] as? Bool { same("edited", "\(document.isDocumentEdited)", "\(v)") }
        if let v = e["title"] as? String { same("title", document.displayName, v) }
        if let v = e["format"] as? String { same("format", document.format?.rawValue ?? "none", v) }
        if let v = e["file"] as? String { same("file", document.fileURL?.lastPathComponent ?? "none", v) }
        if let v = e["dialog"] as? Bool { same("dialog", "\(window.attachedSheet != nil || NSApp.modalWindow != nil)", "\(v)") }
        if let v = e["clipboard"] as? [Int] {
            let i = NSPasteboard.general.data(forType: .png).flatMap(NSBitmapImageRep.init(data:))
            same("clipboard", "\(i?.pixelsWide ?? 0)x\(i?.pixelsHigh ?? 0)", "\(v[0])x\(v[1])")
        }
        if let v = e["lost"] as? Int { same("lost drawings", "\(RescueStore.shared.lostDrawings().count)", "\(v)") }
        if let v = e["documents"] as? Int { same("documents", "\(NSDocumentController.shared.documents.count)", "\(v)") }
        if let v = e["pixels"] as? [[Any]] {
            for t in v {
                let x = t[0] as! Int, y = t[1] as! Int, want = PixelColor(hexString: t[2] as! String)!, got = p.raster.color(at: x, y), k = (t.count > 3 ? t[3] as? Int : nil) ?? 3
                if abs(Int(want.r) - Int(got.r)) > k || abs(Int(want.g) - Int(got.g)) > k || abs(Int(want.b) - Int(got.b)) > k { fail("pixel \(x),\(y) is \(got.hexString), expected \(want.hexString)") }
            }
        }
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let environment = ProcessInfo.processInfo.environment
// The script comes from the environment, because AppKit opens every file named on the command line.
guard let path = environment["ROBOT_SCRIPT"], let text = try? String(contentsOfFile: path, encoding: .utf8) else { print("set ROBOT_SCRIPT to a script with one JSON command per line"); exit(2) }
let script: [Command] = text.split(separator: "\n").filter { !$0.hasPrefix("//") }.enumerated().map { i, l in
    guard let o = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? Command else { print("bad line \(i + 1): \(l)"); exit(2) }
    return o
}
if environment["GARABATO_HOME"] == nil { print("set GARABATO_HOME so the robot stays away from real drawings"); exit(2) }
// Start from a clean slate every time.
UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
for k in ["brush", "pencil", "steady", "fillStyle", "stopAtGaps", "shape", "shapePaint", "selectShape", "seeThrough", "sticker", "fontName", "bold", "italic", "underline", "textBackground", "color1", "color2", "recentColors", "sizes"] { UserDefaults.standard.removeObject(forKey: k) }
let app = GarabatoApp.prepare()
let robot = Robot(script)
robot.start()
// Never hang around: a dialog nobody answers would otherwise block for ever.
let limit = Double(environment["ROBOT_LIMIT"] ?? "") ?? 60
DispatchQueue.global().asyncAfter(deadline: .now() + limit) { robot.restoreClipboard(); print("robot: gave up after \(Int(limit)) seconds at line \(robot.position)\(robot.history)"); exit(3) }
app.run()
