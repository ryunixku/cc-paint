import AppKit

/// The menu bar. Everything in it can also be reached with a button, except the rarely needed extras.
enum MainMenu {
    private typealias W = DrawingWindowController

    private static func item(_ key: String, _ action: Selector?, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: L(key), action: action, keyEquivalent: k)
        i.keyEquivalentModifierMask = mods
        i.target = target
        return i
    }

    private static func menu(_ key: String, _ items: [NSMenuItem?]) -> NSMenu {
        let m = NSMenu(title: L(key))
        items.forEach { m.addItem($0 ?? .separator()) }
        return m
    }

    private static let editMenuKeeper = EditMenuKeeper()

    static func picture() -> NSMenu {
        menu("menu.picture", [
            item("menu.resize", #selector(W.resizePicture), "r"), item("menu.crop", #selector(W.cropPicture), "k"), nil,
            item("menu.rotateLeft", #selector(W.rotateLeft), "l"), item("menu.rotateRight", #selector(W.rotateRight), "l", [.command, .shift]), item("menu.rotateHalf", #selector(W.rotateHalf)), nil,
            item("menu.flipSideways", #selector(W.flipSideways)), item("menu.flipDown", #selector(W.flipDown)), nil,
            item("menu.gray", #selector(W.makeGray)), item("menu.invert", #selector(W.invertColors)), nil,
            item("menu.clear", #selector(W.clearPicture)),
        ])
    }

    /// What a right click into a text box offers. The system's own list has a dozen entries, down to the layout orientation.
    static func text() -> NSMenu {
        let m = menu("tool.text", [
            item("menu.cut", #selector(NSText.cut(_:))), item("menu.copy", #selector(NSText.copy(_:))), item("menu.paste", #selector(NSText.paste(_:))), nil,
            item("menu.selectAll", #selector(NSText.selectAll(_:))), nil, item("menu.emoji", #selector(NSApplication.orderFrontCharacterPalette(_:))),
        ])
        m.allowsContextMenuPlugIns = false
        return m
    }

    /// Every language under its own name, so it can be found by someone who cannot read the current one.
    static func languages() -> NSMenu {
        let m = NSMenu(title: L("menu.language"))
        for l in Language.allCases.map(Optional.some) + [nil] {
            if l == nil { m.addItem(.separator()) }
            let i = NSMenuItem(title: l?.name ?? L("menu.language.auto"), action: #selector(AppDelegate.chooseLanguage), keyEquivalent: "")
            i.representedObject = l?.rawValue
            i.state = Language.chosen == l ? .on : .off
            m.addItem(i)
        }
        return m
    }

    static func build(delegate: AppDelegate) -> NSMenu {
        let main = NSMenu()
        func add(_ m: NSMenu) { let i = NSMenuItem(title: m.title, action: nil, keyEquivalent: ""); i.submenu = m; main.addItem(i) }

        let app = NSMenu(title: "Garabato"), language = item("menu.language", nil)
        language.submenu = languages()
        [item("menu.about", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), nil, language, nil,
         item("menu.hide", #selector(NSApplication.hide(_:)), "h"), item("menu.hideOthers", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
         item("menu.showAll", #selector(NSApplication.unhideAllApplications(_:))), nil, item("menu.quit", #selector(NSApplication.terminate(_:)), "q")]
            .forEach { app.addItem($0 ?? .separator()) }
        add(app)

        let recent = item("menu.openRecent", nil)
        recent.submenu = NSMenu(title: L("menu.openRecent"))
        recent.submenu!.delegate = delegate.recentMenu
        let lost = item("menu.lost", nil)
        lost.submenu = NSMenu(title: L("menu.lost"))
        lost.submenu!.delegate = delegate.lostMenu
        let device = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        device.identifier = NSMenuItem.importFromDeviceIdentifier
        add(menu("menu.file", [
            item("menu.new", #selector(NSDocumentController.newDocument(_:)), "n"), item("menu.open", #selector(NSDocumentController.openDocument(_:)), "o"), recent, lost, nil,
            item("menu.close", #selector(NSWindow.performClose(_:)), "w"), item("menu.save", #selector(NSDocument.save(_:)), "s"), item("menu.saveAs", #selector(NSDocument.saveAs(_:)), "s", [.command, .shift]), nil,
            item("menu.insert", #selector(W.insertPictureFile)), device, item("menu.wallpaper", #selector(W.useAsWallpaper)), nil,
            item("menu.print", #selector(NSDocument.printDocument(_:)), "p"),
        ]))

        let edit = menu("menu.edit", [
            item("menu.undo", #selector(W.undoEdit), "z"), item("menu.redo", #selector(W.redoEdit), "z", [.command, .shift]), nil,
            item("menu.cut", #selector(W.cut(_:)), "x"), item("menu.copy", #selector(W.copy(_:)), "c"), item("menu.paste", #selector(W.paste(_:)), "v"),
            item("menu.duplicate", #selector(W.duplicateItem), "d"), item("menu.delete", #selector(W.delete(_:))), nil,
            item("menu.selectAll", #selector(W.selectAll(_:)), "a"), item("menu.deselect", #selector(W.deselect), "a", [.command, .shift]),
        ])
        edit.delegate = editMenuKeeper
        add(edit)
        add(picture())
        // Plus sits on the same key as =, and nobody holds Shift for it.
        let closer = item("menu.zoomIn", #selector(W.zoomInPage), "=")
        closer.isHidden = true
        closer.allowsKeyEquivalentWhenHidden = true
        closer.allowsAutomaticKeyEquivalentLocalization = false
        add(menu("menu.view", [
            item("menu.zoomIn", #selector(W.zoomInPage), "+"), closer, item("menu.zoomOut", #selector(W.zoomOutPage), "-"),
            item("menu.actual", #selector(W.actualSize), "1"), item("menu.fit", #selector(W.fitPageInWindow), "0"), nil,
            item("menu.grid", #selector(W.toggleGrid), "g"), item("menu.rulers", #selector(W.toggleRulers), "r", [.command, .option]), nil,
            item("menu.fullScreen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ]))
        let tools: [NSMenuItem] = ToolKind.allCases.enumerated().map { n, t in
            // The shortcut is a plain letter, handled by the page. Showing it here would steal letters while typing.
            let i = NSMenuItem(title: "\(t.title)   (\(t.key.uppercased()))", action: #selector(W.chooseTool), keyEquivalent: "")
            i.representedObject = t.rawValue
            return i
        }
        add(menu("menu.tools", tools + [nil, item("menu.bigger", #selector(W.biggerSize), "]"), item("menu.smaller", #selector(W.smallerSize), "["), item("menu.swap", #selector(W.swapColors))]))

        let window = menu("menu.window", [item("menu.minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("menu.zoomWindow", #selector(NSWindow.performZoom(_:)))])
        add(window); NSApp.windowsMenu = window
        let help = menu("menu.help", [item("menu.tips", #selector(AppDelegate.showTips), "?", .command, target: delegate)])
        add(help); NSApp.helpMenu = help
        return main
    }
}

/// The system adds entries of its own to the Edit menu. Emoji are fun in a drawing. Dictation, saved passwords and
/// credit cards only ask a child questions it cannot answer.
final class EditMenuKeeper: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ m: NSMenu) {
        for i in m.items {
            if i.submenu != nil || i.action == Selector(("startDictation:")) { i.isHidden = true }
            // Its own title stays in the language the app was started in.
            if i.action == #selector(NSApplication.orderFrontCharacterPalette(_:)) { i.title = L("menu.emoji") }
        }
    }
}

/// Fills a menu each time it is opened.
final class LiveMenu: NSObject, NSMenuDelegate {
    private let fill: (NSMenu) -> Void
    init(_ fill: @escaping (NSMenu) -> Void) { self.fill = fill }
    func menuNeedsUpdate(_ m: NSMenu) { m.removeAllItems(); fill(m) }
    /// Without this answer the system may fill the menu at every shortcut, just to look for a match, and that means reading files.
    func menuHasKeyEquivalent(_ m: NSMenu, for e: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>, action: UnsafeMutablePointer<Selector?>) -> Bool { false }
}
