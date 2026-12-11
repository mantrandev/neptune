import AppKit
import UniformTypeIdentifiers

@MainActor
final class CaptureCoordinator {
    static let shared = CaptureCoordinator()

    private var busy = false

    private func alert(_ title: String, _ message: String, settingsPane: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Relaunch Neptune")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(settingsPane)") {
                NSWorkspace.shared.open(url)
            }
        case .alertSecondButtonReturn:
            relaunch()
        default:
            break
        }
    }

    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    private func firstRequest(_ key: String) -> Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: key) { return false }
        defaults.set(true, forKey: key)
        return true
    }

    private func ensureScreenPermission() async -> Bool {
        if await ScreenCapturer.canCapture() { return true }
        if firstRequest("requestedScreenAccess") {
            CGRequestScreenCaptureAccess()
            return false
        }
        alert(
            "Neptune needs Screen Recording permission",
            "Turn on Neptune under Privacy & Security → Screen & System Audio Recording. If it is already on, relaunch Neptune.",
            settingsPane: "Privacy_ScreenCapture"
        )
        return false
    }

    private func ensurePostEventPermission() -> Bool {
        if CGPreflightPostEventAccess() { return true }
        if firstRequest("requestedPostEventAccess") {
            CGRequestPostEventAccess()
            return false
        }
        alert(
            "Neptune needs Accessibility permission",
            "Scrolling capture scrolls the page for you. Turn on Neptune under Privacy & Security → Accessibility. If it is already on, relaunch Neptune.",
            settingsPane: "Privacy_Accessibility"
        )
        return false
    }

    private func start(fromMenu: Bool, _ body: @escaping @MainActor () async -> Void) {
        guard !busy else { return }
        busy = true
        ThumbnailPanel.dismiss()
        let previous = NSWorkspace.shared.frontmostApplication
        Task { @MainActor in
            defer { self.busy = false }
            guard await self.ensureScreenPermission() else { return }
            if fromMenu { try? await Task.sleep(nanoseconds: 320_000_000) }
            await body()
            if NSApp.isActive, NSApp.keyWindow == nil, let previous, previous != NSRunningApplication.current {
                previous.activate()
            }
        }
    }

    private func pickArea() async -> (rect: CGRect, screen: NSScreen, shot: Shot)? {
        let advanced = Prefs.areaSelector == .advanced
        let frozen = advanced ? await ScreenCapturer.captureAllScreens() : [:]
        guard let selection = await AreaSelector.select(frozen: frozen, showLens: advanced && Prefs.showLens) else { return nil }
        if let id = selection.screen.displayID, let shot = frozen[id],
           let cropped = ScreenCapturer.crop(shot, rect: selection.rect, on: selection.screen) {
            return (selection.rect, selection.screen, cropped)
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard let cropped = await ScreenCapturer.captureRect(selection.rect, on: selection.screen) else { return nil }
        return (selection.rect, selection.screen, cropped)
    }

    private func deliver(_ shot: Shot?, area: Bool) {
        guard let shot else {
            Toast.show("Capture failed", force: true)
            return
        }
        let document = EditorDocument(shot: shot)
        History.shared.push(document)
        var notes: [String] = []
        if Prefs.afterCopy {
            Clipboard.copy(image: shot.image, scale: shot.scale)
            notes.append("Copied")
        }
        if Prefs.afterSave {
            if let url = ImageExport.saveToFolder(shot.image, scale: shot.scale) {
                notes.append("Saved \(url.lastPathComponent)")
            } else {
                Toast.show("Could not save to \(Prefs.saveFolder.path)", force: true)
            }
        }
        if Prefs.afterShow {
            if area, Prefs.afterAreaCrop == .thumbnail {
                ThumbnailPanel.show(document)
            } else {
                EditorWindowController.shared.show(document)
            }
        }
        if !notes.isEmpty { Toast.show(notes.joined(separator: " · ")) }
    }

    func captureScreen(fromMenu: Bool) {
        start(fromMenu: fromMenu) {
            guard let screen = NSScreen.underMouse else { return }
            self.deliver(await ScreenCapturer.captureScreen(screen), area: false)
        }
    }

    func captureArea(fromMenu: Bool) {
        start(fromMenu: fromMenu) {
            guard let picked = await self.pickArea() else { return }
            Prefs.lastArea = picked.rect
            self.deliver(picked.shot, area: true)
        }
    }

    func repeatArea(fromMenu: Bool) {
        guard let rect = Prefs.lastArea, let screen = NSScreen.containing(rect) else {
            Toast.show("No previous area yet", force: true)
            return
        }
        start(fromMenu: fromMenu) {
            self.deliver(await ScreenCapturer.captureRect(rect, on: screen), area: true)
        }
    }

    private func captureWindow(_ candidate: WindowPicker.Candidate) async {
        guard let shot = await ScreenCapturer.captureWindow(id: candidate.id) else {
            deliver(nil, area: false)
            return
        }
        deliver(ScreenCapturer.decorateWindow(shot, screen: NSScreen.containing(candidate.frame)), area: false)
    }

    func captureActiveWindow(fromMenu: Bool) {
        start(fromMenu: fromMenu) {
            guard let candidate = WindowPicker.activeWindow() else {
                Toast.show("No window found", force: true)
                return
            }
            await self.captureWindow(candidate)
        }
    }

    func captureAnyWindow(fromMenu: Bool) {
        start(fromMenu: fromMenu) {
            guard let candidate = await WindowPicker.pick() else { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            await self.captureWindow(candidate)
        }
    }

    func delayedScreenshot() {
        start(fromMenu: false) {
            for remaining in stride(from: 3, to: 0, by: -1) {
                Toast.show("Capturing in \(remaining)…", force: true, duration: 0.8)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let screen = NSScreen.underMouse else { return }
            self.deliver(await ScreenCapturer.captureScreen(screen, excludingSelf: true), area: false)
        }
    }

    func scrollingCapture(upward: Bool, fromMenu: Bool) {
        guard ensurePostEventPermission() else { return }
        start(fromMenu: fromMenu) {
            guard let picked = await self.pickArea() else { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
            let shot = await ScrollingCapture.run(rect: picked.rect, screen: picked.screen, upward: upward)
            self.deliver(shot, area: false)
        }
    }

    func recognizeText(fromMenu: Bool) {
        start(fromMenu: fromMenu) {
            guard let picked = await self.pickArea() else { return }
            let text = await TextRecognizer.recognize(picked.shot.image, keepLineBreaks: Prefs.ocrKeepLineBreaks)
            if text.isEmpty {
                Toast.show("No text or QR code found", force: true)
            } else {
                Clipboard.copy(text: text)
                let preview = text.replacingOccurrences(of: "\n", with: " ")
                Toast.show("Copied: \(preview.prefix(60))", duration: 4)
            }
        }
    }

    func addCapture() {
        let editor = EditorWindowController.shared
        guard let document = editor.currentDocument else { return }
        start(fromMenu: false) {
            editor.window?.orderOut(nil)
            try? await Task.sleep(nanoseconds: 300_000_000)
            if let picked = await self.pickArea(), !document.append(picked.shot) {
                Toast.show("Could not add capture", force: true)
            }
            editor.show(document)
        }
    }

    func openFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let shot = ImageExport.load(url: url) else {
            Toast.show("Could not open image", force: true)
            return
        }
        EditorWindowController.shared.show(EditorDocument(shot: shot))
    }

    func loadFromClipboard() {
        guard let shot = Clipboard.image() else {
            Toast.show("No image on the clipboard", force: true)
            return
        }
        EditorWindowController.shared.show(EditorDocument(shot: shot))
    }

    func showPrevious() {
        if let document = History.shared.previous() { EditorWindowController.shared.show(document) }
    }

    func showNext() {
        if let document = History.shared.next() { EditorWindowController.shared.show(document) }
    }
}
