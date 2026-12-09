import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var hotkeyItems: [(HotkeyAction, NSMenuItem)] = []
    private var previousItem: NSMenuItem?
    private var nextItem: NSMenuItem?
    private var launchItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.register()
        buildMainMenu()
        buildStatusItem()
        HotkeyManager.shared.onAction = { [weak self] action in self?.perform(action, fromMenu: false) }
        HotkeyManager.shared.reload()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        EditorWindowController.shared.reopen()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let routes: [String: HotkeyAction] = [
            "grab/fullscreen": .captureScreen,
            "grab/area": .captureArea,
            "grab/repeat": .repeatArea,
            "grab/window": .activeWindow,
            "grab/anywindow": .anyWindow,
            "grab/delayed": .delayed,
            "grab/scrolling": .scrollingCapture,
            "grab/scrollingup": .scrollingUp,
            "ocr": .recognizeText,
            "load/clipboard": .loadClipboard,
            "show": .reopen
        ]
        for url in urls where url.scheme == "neptune" {
            let route = ((url.host ?? "") + url.path).lowercased()
            if route == "settings" {
                openSettings()
            } else if let action = routes[route] {
                perform(action, fromMenu: false)
            } else if route.isEmpty {
                EditorWindowController.shared.reopen()
            }
        }
    }

    private func statusImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: 4.5, y: 4.5, width: 9, height: 9))
            ctx.translateBy(x: 9, y: 9)
            ctx.rotate(by: 0.38)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: CGRect(x: -8.2, y: -2.6, width: 16.4, height: 5.2))
            return true
        }
        image.isTemplate = true
        return image
    }

    private func item(_ action: HotkeyAction) -> NSMenuItem {
        let item = NSMenuItem(title: action.title, action: #selector(menuAction(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action.rawValue
        item.image = symbolImage(action.symbol, size: 13)
        hotkeyItems.append((action, item))
        return item
    }

    private func item(_ title: String, symbol: String?, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if let symbol { item.image = symbolImage(symbol, size: 13) }
        return item
    }

    private func buildStatusItem() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = statusImage()
        status.button?.toolTip = "Neptune"

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(item(.reopen))
        menu.addItem(.separator())
        menu.addItem(item(.captureScreen))
        menu.addItem(item(.captureArea))
        menu.addItem(item(.scrollingCapture))
        menu.addItem(item(.recognizeText))

        let more = NSMenuItem(title: "more", action: nil, keyEquivalent: "")
        more.image = symbolImage("ellipsis", size: 13)
        let moreMenu = NSMenu()
        moreMenu.addItem(item(.repeatArea))
        moreMenu.addItem(item(.activeWindow))
        moreMenu.addItem(item(.anyWindow))
        moreMenu.addItem(item(.delayed))
        moreMenu.addItem(item(.scrollingUp))
        moreMenu.addItem(.separator())
        moreMenu.addItem(item("Open File", symbol: "doc", action: #selector(openFile)))
        moreMenu.addItem(item(.loadClipboard))
        more.submenu = moreMenu
        menu.addItem(more)

        menu.addItem(.separator())
        let previous = item("Restore Previous Pic", symbol: nil, action: #selector(showPrevious))
        let next = item("Go to Next Pic", symbol: nil, action: #selector(showNext))
        menu.addItem(previous)
        menu.addItem(next)
        previousItem = previous
        nextItem = next

        menu.addItem(.separator())
        let launch = item("Launch at Startup", symbol: nil, action: #selector(toggleLaunch))
        menu.addItem(launch)
        launchItem = launch
        menu.addItem(item("Settings", symbol: "gearshape", action: #selector(openSettings), key: ","))
        menu.addItem(item("Quit", symbol: nil, action: #selector(quit)))

        menu.autoenablesItems = false
        status.menu = menu
        statusItem = status
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for (action, item) in hotkeyItems {
            if let hotkey = action.hotkey, let key = hotkey.menuEquivalent {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = hotkey.cocoaModifiers
            } else {
                item.keyEquivalent = ""
                item.keyEquivalentModifierMask = []
            }
        }
        previousItem?.isEnabled = History.shared.hasPrevious
        nextItem?.isEnabled = History.shared.hasNext
        launchItem?.state = LoginItem.enabled ? .on : .off
    }

    private func perform(_ action: HotkeyAction, fromMenu: Bool) {
        let coordinator = CaptureCoordinator.shared
        switch action {
        case .captureScreen: coordinator.captureScreen(fromMenu: fromMenu)
        case .captureArea: coordinator.captureArea(fromMenu: fromMenu)
        case .scrollingCapture: coordinator.scrollingCapture(upward: false, fromMenu: fromMenu)
        case .recognizeText: coordinator.recognizeText(fromMenu: fromMenu)
        case .repeatArea: coordinator.repeatArea(fromMenu: fromMenu)
        case .activeWindow: coordinator.captureActiveWindow(fromMenu: fromMenu)
        case .anyWindow: coordinator.captureAnyWindow(fromMenu: fromMenu)
        case .delayed: coordinator.delayedScreenshot()
        case .scrollingUp: coordinator.scrollingCapture(upward: true, fromMenu: fromMenu)
        case .loadClipboard: coordinator.loadFromClipboard()
        case .reopen: EditorWindowController.shared.reopen()
        }
    }

    @objc private func menuAction(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = HotkeyAction(rawValue: raw) else { return }
        perform(action, fromMenu: true)
    }

    @objc private func openFile() {
        CaptureCoordinator.shared.openFile()
    }

    @objc private func loadClipboard() {
        CaptureCoordinator.shared.loadFromClipboard()
    }

    @objc private func showPrevious() {
        CaptureCoordinator.shared.showPrevious()
    }

    @objc private func showNext() {
        CaptureCoordinator.shared.showNext()
    }

    @objc private func toggleLaunch() {
        if !LoginItem.set(!LoginItem.enabled) {
            Toast.show("Could not change Launch at Startup. Move Neptune to /Applications first.", force: true, duration: 4)
        }
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func buildMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(item("Settings…", symbol: nil, action: #selector(openSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(item("Quit Neptune", symbol: nil, action: #selector(quit)))
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        main.addItem(appItem)

        func add(_ menu: NSMenu, _ title: String, _ selector: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            let entry = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            entry.keyEquivalentModifierMask = modifiers
            menu.addItem(entry)
        }

        let file = NSMenu(title: "File")
        let open = item("Open…", symbol: nil, action: #selector(openFile), key: "o")
        open.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(open)
        let paste = item("Load From Clipboard", symbol: nil, action: #selector(loadClipboard), key: "v")
        paste.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(paste)
        file.addItem(.separator())
        add(file, "Save", #selector(EditorWindowController.saveImage(_:)), "s")
        add(file, "Save As…", #selector(EditorWindowController.saveImageAs(_:)), "s", [.command, .shift])
        add(file, "Add Capture", #selector(EditorWindowController.addCapture(_:)), "")
        add(file, "Pin on Top", #selector(EditorWindowController.pinImage(_:)), "p")
        add(file, "Recognize Text", #selector(EditorWindowController.recognizeText(_:)), "t")
        file.addItem(.separator())
        add(file, "Close", #selector(NSWindow.performClose(_:)), "w")
        let fileItem = NSMenuItem()
        fileItem.submenu = file
        main.addItem(fileItem)

        let edit = NSMenu(title: "Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        main.addItem(editItem)

        let view = NSMenu(title: "View")
        add(view, "Zoom In", #selector(EditorWindowController.zoomIn(_:)), "=")
        add(view, "Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-")
        add(view, "Actual Size", #selector(EditorWindowController.zoomActual(_:)), "0")
        add(view, "Zoom to Fit", #selector(EditorWindowController.zoomToFit(_:)), "1")
        let viewItem = NSMenuItem()
        viewItem.submenu = view
        main.addItem(viewItem)

        NSApp.mainMenu = main
    }
}
