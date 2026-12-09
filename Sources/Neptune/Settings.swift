import AppKit
import SwiftUI

final class RecorderButton: NSButton {
    private let hotkeyAction: HotkeyAction
    private var recording = false

    init(hotkeyAction: HotkeyAction) {
        self.hotkeyAction = hotkeyAction
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(toggle)
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override var acceptsFirstResponder: Bool { true }

    private func refresh() {
        title = recording ? "Type shortcut…" : (hotkeyAction.hotkey?.display ?? "Record Shortcut")
    }

    @objc private func toggle() {
        if recording {
            finish()
        } else {
            recording = true
            HotkeyManager.shared.suspend()
            window?.makeFirstResponder(self)
            refresh()
        }
    }

    private func finish() {
        guard recording else { return }
        recording = false
        HotkeyManager.shared.reload()
        refresh()
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let code = UInt32(event.keyCode)
        let modifiers = Hotkey.carbonModifiers(flags)
        if modifiers == 0, code == 53 {
            finish()
            return
        }
        if modifiers == 0, code == 51 || code == 117 {
            hotkeyAction.setHotkey(nil)
            finish()
            return
        }
        let strong = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)
        guard strong || KeyNames.isFunctionKey(code) else {
            NSSound.beep()
            return
        }
        hotkeyAction.setHotkey(Hotkey(keyCode: code, modifiers: modifiers))
        finish()
    }

    override func keyDown(with event: NSEvent) {
        if recording {
            handle(event)
        } else {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        handle(event)
        return true
    }

    override func resignFirstResponder() -> Bool {
        finish()
        return super.resignFirstResponder()
    }
}

struct HotkeyRecorder: NSViewRepresentable {
    let action: HotkeyAction

    func makeNSView(context: Context) -> RecorderButton {
        RecorderButton(hotkeyAction: action)
    }

    func updateNSView(_ nsView: RecorderButton, context: Context) {}
}

struct BackgroundTile: View {
    let mode: WindowBackground
    let selected: Bool
    let solid: Color

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                backdrop
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(white: 0.24))
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 3) {
                            Circle().fill(.red).frame(width: 5, height: 5)
                            Circle().fill(.yellow).frame(width: 5, height: 5)
                            Circle().fill(.green).frame(width: 5, height: 5)
                        }
                        .padding(6)
                    }
                    .shadow(color: .black.opacity(mode == .trim ? 0 : 0.5), radius: 5, y: 3)
                    .padding(mode == .trim ? 0 : 12)
            }
            .frame(width: 104, height: 70)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : Color.gray.opacity(0.4), lineWidth: selected ? 2.5 : 1))
            Text(mode.title).font(.callout)
        }
    }

    @ViewBuilder private var backdrop: some View {
        switch mode {
        case .wallpaper:
            LinearGradient(colors: [Color(red: 0.2, green: 0.45, blue: 0.85), Color(red: 0.75, green: 0.88, blue: 1)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .transparent:
            Canvas { context, size in
                let cell: CGFloat = 7
                for row in 0..<Int(size.height / cell + 1) {
                    for column in 0..<Int(size.width / cell + 1) where (row + column) % 2 == 0 {
                        context.fill(Path(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)), with: .color(.gray.opacity(0.35)))
                    }
                }
            }
        case .solid:
            solid
        case .trim:
            Color.clear
        }
    }
}

struct GeneralSettings: View {
    @AppStorage(Keys.windowBackground) private var background = WindowBackground.transparent.rawValue
    @AppStorage(Keys.solidColor) private var solidHex = "#3A4254"
    @AppStorage(Keys.scrollMaxHeight) private var maxHeight = 20000
    @AppStorage(Keys.scrollSpeed) private var speed = 0.66
    @AppStorage(Keys.areaSelector) private var selector = AreaSelectorMode.advanced.rawValue
    @AppStorage(Keys.showLens) private var showLens = false
    @AppStorage(Keys.afterShow) private var afterShow = true
    @AppStorage(Keys.afterCopy) private var afterCopy = false
    @AppStorage(Keys.afterSave) private var afterSave = false
    @AppStorage(Keys.afterAreaCrop) private var afterArea = AfterAreaCrop.editor.rawValue
    @AppStorage(Keys.thumbnailHide) private var thumbnailHide = "manual"
    @State private var launchAtStartup = LoginItem.enabled

    private var solidColor: Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: solidHex) ?? .darkGray) },
            set: { solidHex = NSColor($0).hexString }
        )
    }

    var body: some View {
        Form {
            Section("Window Screenshot Background") {
                HStack(spacing: 14) {
                    ForEach(WindowBackground.allCases) { mode in
                        BackgroundTile(mode: mode, selected: background == mode.rawValue, solid: solidColor.wrappedValue)
                            .contentShape(Rectangle())
                            .onTapGesture { background = mode.rawValue }
                    }
                }
                .frame(maxWidth: .infinity)
                if background == WindowBackground.solid.rawValue {
                    ColorPicker("Solid color", selection: solidColor, supportsOpacity: false)
                }
            }
            Section {
                LabeledContent("Scrolling screenshot max height") {
                    HStack(spacing: 6) {
                        TextField("", value: $maxHeight, format: .number.grouping(.never))
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                        Text("px").foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Scrolling screenshot speed") {
                    Slider(value: $speed, in: 0...1).frame(width: 220)
                }
            }
            Section {
                Picker("Area selector", selection: $selector) {
                    Text("Advanced").tag(AreaSelectorMode.advanced.rawValue)
                    Text("Legacy").tag(AreaSelectorMode.legacy.rawValue)
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                Text("Advanced selector freezes the screen, enables the floating lens, and allows arrow keys for precise selection.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle("Floating magnifier: show lens", isOn: $showLens)
                    .disabled(selector != AreaSelectorMode.advanced.rawValue)
            }
            Section {
                Toggle("Launch at startup", isOn: $launchAtStartup)
                    .onChange(of: launchAtStartup) { _, value in
                        if !LoginItem.set(value) { launchAtStartup = LoginItem.enabled }
                    }
                LabeledContent("After screenshot") {
                    HStack(spacing: 14) {
                        Toggle("Show", isOn: $afterShow)
                        Toggle("Copy", isOn: $afterCopy)
                        Toggle("Save", isOn: $afterSave)
                    }
                    .toggleStyle(.checkbox)
                }
                Picker("After Area Crop, show", selection: $afterArea) {
                    Text("Thumbnail").tag(AfterAreaCrop.thumbnail.rawValue)
                    Text("Editor").tag(AfterAreaCrop.editor.rawValue)
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                Picker("Hide preview thumbnail", selection: $thumbnailHide) {
                    Text("Manually (close button)").tag("manual")
                    Text("After 5 seconds").tag("5")
                    Text("After 15 seconds").tag("15")
                }
                .disabled(afterArea != AfterAreaCrop.thumbnail.rawValue)
            }
        }
        .formStyle(.grouped)
    }
}

struct HotkeySettings: View {
    var body: some View {
        Form {
            Section {
                ForEach(HotkeyAction.allCases, id: \.rawValue) { action in
                    LabeledContent(action.title) {
                        HotkeyRecorder(action: action).frame(width: 170)
                    }
                }
            } footer: {
                Text("Click a shortcut, then press the new keys. ⌫ clears it, ⎋ cancels.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct SaveSettings: View {
    @AppStorage(Keys.saveFolder) private var folder = Prefs.defaultSaveFolder
    @AppStorage(Keys.saveFormat) private var format = ImageFormat.png.rawValue
    @AppStorage(Keys.filePrefix) private var prefix = "NEP"
    @AppStorage(Keys.downscaleRetina) private var downscale = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Save folder") {
                    HStack {
                        Text((folder as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { chooseFolder() }
                    }
                }
                Picker("Format", selection: $format) {
                    Text("PNG").tag(ImageFormat.png.rawValue)
                    Text("JPEG").tag(ImageFormat.jpeg.rawValue)
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                LabeledContent("File name") {
                    HStack(spacing: 4) {
                        TextField("", text: $prefix)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        Text("-yyyyMMdd-HHmmss").foregroundStyle(.secondary)
                    }
                }
                Toggle("Downscale Retina screenshots to 1x", isOn: $downscale)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: folder)
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}

struct AdvancedSettings: View {
    @AppStorage(Keys.ocrKeepLineBreaks) private var keepLineBreaks = true
    @AppStorage(Keys.showToasts) private var showToasts = true
    @State private var screenAccess = CGPreflightScreenCaptureAccess()
    @State private var postAccess = CGPreflightPostEventAccess()

    private func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    var body: some View {
        Form {
            Section("Text recognition") {
                Toggle("Keep line breaks in recognized text", isOn: $keepLineBreaks)
            }
            Section("Notifications") {
                Toggle("Show confirmation toasts", isOn: $showToasts)
            }
            Section("Permissions") {
                LabeledContent("Screen Recording") {
                    HStack {
                        Text(screenAccess ? "Granted" : "Not granted").foregroundStyle(screenAccess ? .green : .orange)
                        Button("Open Settings") { open("Privacy_ScreenCapture") }
                    }
                }
                LabeledContent("Accessibility (scrolling capture)") {
                    HStack {
                        Text(postAccess ? "Granted" : "Not granted").foregroundStyle(postAccess ? .green : .orange)
                        Button("Open Settings") { open("Privacy_Accessibility") }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            screenAccess = CGPreflightScreenCaptureAccess()
            postAccess = CGPreflightPostEventAccess()
        }
    }
}

final class SettingsTabController: NSTabViewController {
    private func resizeWindow(for item: NSTabViewItem?) {
        guard let window = view.window, let size = item?.viewController?.preferredContentSize, size.height > 0 else { return }
        let target = window.frameRect(forContentRect: CGRect(origin: .zero, size: size))
        let frame = CGRect(x: window.frame.minX, y: window.frame.maxY - target.height, width: target.width, height: target.height)
        window.setFrame(frame, display: true, animate: window.isVisible)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        resizeWindow(for: tabViewItem)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        resizeWindow(for: tabView.selectedTabViewItem)
    }
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let tabs = SettingsTabController()
        tabs.tabStyle = .toolbar
        let pages: [(String, String, NSViewController, CGFloat)] = [
            ("General", "gearshape", NSHostingController(rootView: GeneralSettings()), 570),
            ("Hotkeys", "keyboard", NSHostingController(rootView: HotkeySettings()), 520),
            ("Save", "square.and.arrow.down", NSHostingController(rootView: SaveSettings()), 250),
            ("Advanced", "wrench.and.screwdriver", NSHostingController(rootView: AdvancedSettings()), 330)
        ]
        for (title, symbol, controller, height) in pages {
            controller.preferredContentSize = CGSize(width: 560, height: height)
            controller.title = title
            let item = NSTabViewItem(viewController: controller)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.setContentSize(CGSize(width: 560, height: 570))
        super.init(window: window)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    func show() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        if !window.isVisible { window.center() }
        window.makeKeyAndOrderFront(nil)
    }
}
