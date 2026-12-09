import AppKit

final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        if rect.width > documentView.frame.width {
            rect.origin.x = (documentView.frame.width - rect.width) / 2
        }
        if rect.height > documentView.frame.height {
            rect.origin.y = (documentView.frame.height - rect.height) / 2
        }
        return rect
    }
}

final class ToolButton: NSButton {
    var isActive = false {
        didSet {
            layer?.backgroundColor = isActive ? NSColor.labelColor.withAlphaComponent(0.16).cgColor : NSColor.clear.cgColor
        }
    }

    init(symbol: String, tooltip: String, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        image = symbolImage(symbol, size: 15)
        imagePosition = .imageOnly
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        toolTip = tooltip
        self.target = target
        self.action = action
        contentTintColor = .labelColor
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 30).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError()
    }
}

final class SwatchButton: NSButton {
    let color: NSColor

    var isActive = false {
        didSet {
            layer?.borderWidth = isActive ? 2.5 : 1
            layer?.borderColor = (isActive ? NSColor.white : NSColor.white.withAlphaComponent(0.25)).cgColor
        }
    }

    init(color: NSColor, target: AnyObject?, action: Selector) {
        self.color = color
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.backgroundColor = color.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 18).isActive = true
        heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError()
    }
}

final class BackdropSwatch: NSButton {
    var isActive = false {
        didSet {
            layer?.borderWidth = isActive ? 2.5 : 1
            layer?.borderColor = (isActive ? NSColor.white : NSColor.white.withAlphaComponent(0.25)).cgColor
        }
    }

    init(preset: Int, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        tag = preset
        let gradient = CAGradientLayer()
        gradient.colors = Backdrop(preset: preset).colors
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
        gradient.cornerRadius = 5
        gradient.borderWidth = 1
        gradient.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        layer = gradient
        wantsLayer = true
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError()
    }
}

final class EditorWindowController: NSWindowController, NSToolbarDelegate {
    static let shared = EditorWindowController()

    private let canvas = CanvasView(frame: .zero)
    private let scrollView = NSScrollView()
    private let toolStack = NSStackView()
    private let infoStack = NSStackView()
    private let optionsPanel = NSVisualEffectView()
    private let optionsStack = NSStackView()
    private let widthSlider = NSSlider(value: 3, minValue: 1, maxValue: 10, target: nil, action: nil)
    private let styleControl = NSSegmentedControl()
    private let pixelSwatch = NSView()
    private let hexLabel = NSTextField(labelWithString: "#------")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "100%")
    private var toolButtons: [Tool: ToolButton] = [:]
    private var swatches: [SwatchButton] = []
    private var backdropSwatches: [BackdropSwatch] = []
    private let paddingSlider = NSSlider(value: 48, minValue: 16, maxValue: 140, target: nil, action: nil)
    private let removeBackdropButton = NSButton(title: "Remove", target: nil, action: nil)
    private var styleKind: AnnotationKind?

    private let toolsItem = NSToolbarItem.Identifier("neptune.tools")
    private let infoItem = NSToolbarItem.Identifier("neptune.info")

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "Neptune"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 1110, height: 380)
        super.init(window: window)
        buildToolStack()
        buildInfoStack()
        buildContent()
        let toolbar = NSToolbar(identifier: "neptune.editor")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        canvas.onChange = { [weak self] in self?.refresh() }
        canvas.onToolKey = { [weak self] tool in self?.select(tool) }
        canvas.onAddCapture = { [weak self] in self?.addCapture(nil) }
        canvas.onPixel = { [weak self] color, hex in
            self?.pixelSwatch.layer?.backgroundColor = color.cgColor
            self?.hexLabel.stringValue = hex
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(magnificationChanged),
            name: NSScrollView.didEndLiveMagnifyNotification, object: scrollView
        )
        select(.select)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [toolsItem, .flexibleSpace, infoItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [toolsItem, .flexibleSpace, infoItem]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.view = itemIdentifier == toolsItem ? toolStack : infoStack
        return item
    }

    private func separator() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 1).isActive = true
        view.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return view
    }

    private func buildToolStack() {
        toolStack.orientation = .horizontal
        toolStack.alignment = .centerY
        toolStack.spacing = 2
        let actions: [(String, String, Selector)] = [
            ("doc.on.doc", "Copy (⌘C)", #selector(copyImage(_:))),
            ("square.and.arrow.down", "Save (⌘S)", #selector(saveImage(_:))),
            ("pin", "Pin on top (⌘P)", #selector(pinImage(_:))),
            ("text.viewfinder", "Recognize Text (⌘T)", #selector(recognizeText(_:)))
        ]
        for (symbol, tip, action) in actions {
            toolStack.addArrangedSubview(ToolButton(symbol: symbol, tooltip: tip, target: self, action: action))
        }
        let divider = separator()
        toolStack.addArrangedSubview(divider)
        toolStack.setCustomSpacing(10, after: divider)
        if let last = toolStack.arrangedSubviews.dropLast().last { toolStack.setCustomSpacing(10, after: last) }
        for tool in Tool.allCases {
            let button = ToolButton(
                symbol: tool.symbol, tooltip: "\(tool.title) (\(tool.keyHint))",
                target: self, action: #selector(toolPressed(_:))
            )
            button.tag = tool.rawValue
            toolButtons[tool] = button
            toolStack.addArrangedSubview(button)
            if tool == .magnifier {
                toolStack.addArrangedSubview(ToolButton(
                    symbol: "plus.viewfinder", tooltip: "Add Capture (⌘A)",
                    target: self, action: #selector(addCapture(_:))
                ))
            }
        }
        toolStack.addArrangedSubview(ToolButton(
            symbol: "photo", tooltip: "Paste Image (⌘V)",
            target: self, action: #selector(pasteImage(_:))
        ))
    }

    private func caption(_ value: NSTextField, _ text: String) -> NSStackView {
        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        value.textColor = .labelColor
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [value, label])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        return stack
    }

    private func buildInfoStack() {
        infoStack.orientation = .horizontal
        infoStack.alignment = .centerY
        infoStack.spacing = 10
        pixelSwatch.wantsLayer = true
        pixelSwatch.layer?.cornerRadius = 9
        pixelSwatch.layer?.borderWidth = 1
        pixelSwatch.layer?.borderColor = NSColor.separatorColor.cgColor
        pixelSwatch.layer?.backgroundColor = NSColor.white.cgColor
        pixelSwatch.translatesAutoresizingMaskIntoConstraints = false
        pixelSwatch.widthAnchor.constraint(equalToConstant: 18).isActive = true
        pixelSwatch.heightAnchor.constraint(equalToConstant: 18).isActive = true
        hexLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 62).isActive = true
        sizeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 86).isActive = true
        zoomLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        infoStack.addArrangedSubview(pixelSwatch)
        infoStack.addArrangedSubview(caption(hexLabel, "Tab to copy"))
        infoStack.addArrangedSubview(separator())
        infoStack.addArrangedSubview(caption(sizeLabel, "Image size"))
        infoStack.addArrangedSubview(separator())
        infoStack.addArrangedSubview(caption(zoomLabel, "Zoom"))
    }

    private func checkerColor() -> NSColor {
        let tile: CGFloat = 10
        let image = NSImage(size: NSSize(width: tile * 2, height: tile * 2), flipped: false) { rect in
            NSColor(white: 0.17, alpha: 1).setFill()
            rect.fill()
            NSColor(white: 0.21, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: tile, height: tile).fill()
            NSRect(x: tile, y: tile, width: tile, height: tile).fill()
            return true
        }
        return NSColor(patternImage: image)
    }

    private func buildContent() {
        guard let content = window?.contentView else { return }

        let clip = CenteringClipView()
        clip.drawsBackground = true
        clip.backgroundColor = checkerColor()
        scrollView.contentView = clip
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.05
        scrollView.maxMagnification = 40
        scrollView.drawsBackground = true
        scrollView.backgroundColor = checkerColor()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrollView)

        optionsPanel.material = .hudWindow
        optionsPanel.blendingMode = .withinWindow
        optionsPanel.state = .active
        optionsPanel.wantsLayer = true
        optionsPanel.layer?.cornerRadius = 9
        optionsPanel.layer?.masksToBounds = true
        optionsPanel.translatesAutoresizingMaskIntoConstraints = false

        optionsStack.orientation = .horizontal
        optionsStack.alignment = .centerY
        optionsStack.spacing = 6
        optionsStack.translatesAutoresizingMaskIntoConstraints = false

        let palette = ["#FF3B30", "#FF9500", "#FFE14D", "#34C759", "#007AFF", "#AF52DE", "#000000", "#FFFFFF"]
        for hex in palette {
            guard let color = NSColor(hex: hex) else { continue }
            let swatch = SwatchButton(color: color, target: self, action: #selector(swatchPressed(_:)))
            swatches.append(swatch)
            optionsStack.addArrangedSubview(swatch)
        }

        widthSlider.target = self
        widthSlider.action = #selector(widthChanged(_:))
        widthSlider.isContinuous = false
        widthSlider.controlSize = .small
        widthSlider.toolTip = "Size"
        widthSlider.translatesAutoresizingMaskIntoConstraints = false
        widthSlider.widthAnchor.constraint(equalToConstant: 84).isActive = true
        optionsStack.addArrangedSubview(widthSlider)
        if let lastSwatch = swatches.last { optionsStack.setCustomSpacing(12, after: lastSwatch) }
        optionsStack.setCustomSpacing(12, after: widthSlider)

        styleControl.trackingMode = .selectOne
        styleControl.controlSize = .small
        styleControl.target = self
        styleControl.action = #selector(styleChanged(_:))
        optionsStack.addArrangedSubview(styleControl)

        for preset in Backdrop.presets.indices {
            let swatch = BackdropSwatch(preset: preset, target: self, action: #selector(backdropPresetPressed(_:)))
            backdropSwatches.append(swatch)
            optionsStack.addArrangedSubview(swatch)
        }
        paddingSlider.target = self
        paddingSlider.action = #selector(backdropPaddingChanged(_:))
        paddingSlider.isContinuous = false
        paddingSlider.controlSize = .small
        paddingSlider.toolTip = "Padding"
        paddingSlider.translatesAutoresizingMaskIntoConstraints = false
        paddingSlider.widthAnchor.constraint(equalToConstant: 84).isActive = true
        optionsStack.addArrangedSubview(paddingSlider)
        if let lastPreset = backdropSwatches.last { optionsStack.setCustomSpacing(12, after: lastPreset) }
        optionsStack.setCustomSpacing(12, after: paddingSlider)
        removeBackdropButton.target = self
        removeBackdropButton.action = #selector(removeBackdrop(_:))
        removeBackdropButton.bezelStyle = .rounded
        removeBackdropButton.controlSize = .small
        optionsStack.addArrangedSubview(removeBackdropButton)

        optionsPanel.addSubview(optionsStack)
        content.addSubview(optionsPanel)

        let guide = content.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: guide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            optionsPanel.topAnchor.constraint(equalTo: guide.topAnchor, constant: 10),
            optionsPanel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            optionsPanel.heightAnchor.constraint(equalToConstant: 36),
            optionsStack.leadingAnchor.constraint(equalTo: optionsPanel.leadingAnchor, constant: 12),
            optionsStack.trailingAnchor.constraint(equalTo: optionsPanel.trailingAnchor, constant: -12),
            optionsStack.centerYAnchor.constraint(equalTo: optionsPanel.centerYAnchor)
        ])
    }

    func show(_ document: EditorDocument) {
        guard let window else { return }
        History.shared.select(document)
        canvas.load(document)
        let visible = (NSScreen.underMouse ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let canvasSize = document.canvasRect.size
        let width = min(max(canvasSize.width + 80, 1130), visible.width * 0.9)
        let height = min(max(canvasSize.height + 130, 480), visible.height * 0.9)
        window.setContentSize(NSSize(width: width, height: height))
        let frame = window.frame
        window.setFrameOrigin(CGPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        zoomToFit(nil)
        window.makeFirstResponder(canvas)
        refresh()
    }

    func reopen() {
        guard let window else { return }
        if canvas.document != nil {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else if let document = History.shared.current {
            show(document)
        } else {
            Toast.show("No screenshot yet", force: true)
        }
    }

    private func refresh() {
        guard let document = canvas.document else { return }
        sizeLabel.stringValue = "\(Int(document.size.width))×\(Int(document.size.height))pt"
        sizeLabel.toolTip = document.pixelDescription
        zoomLabel.stringValue = "\(Int((scrollView.magnification * 100).rounded()))%"
        window?.title = "Neptune — \(document.pixelDescription)"
        refreshOptions()
    }

    var currentDocument: EditorDocument? {
        canvas.document
    }

    private func refreshOptions() {
        let backdropMode = canvas.tool == .backdrop && canvas.optionKind == nil && canvas.backdrop != nil
        for swatch in backdropSwatches {
            swatch.isHidden = !backdropMode
            swatch.isActive = swatch.tag == canvas.backdrop?.preset
        }
        paddingSlider.isHidden = !backdropMode
        removeBackdropButton.isHidden = !backdropMode
        if backdropMode {
            optionsPanel.isHidden = false
            swatches.forEach { $0.isHidden = true }
            widthSlider.isHidden = true
            styleControl.isHidden = true
            paddingSlider.doubleValue = Double(canvas.backdrop?.padding ?? 48)
            return
        }
        guard let kind = canvas.optionKind else {
            optionsPanel.isHidden = true
            return
        }
        optionsPanel.isHidden = false
        let hasColor = kind != .pixelate && kind != .spotlight && kind != .image
        let hasSize = kind != .pixelate && kind != .spotlight && kind != .image
        let current = canvas.color.hexString
        for swatch in swatches {
            swatch.isHidden = !hasColor
            swatch.isActive = swatch.color.hexString == current
        }
        widthSlider.isHidden = !hasSize
        widthSlider.doubleValue = Double(canvas.lineWidth)
        let names = Annotation.styleNames(for: kind)
        styleControl.isHidden = names.isEmpty
        if styleKind != kind {
            styleKind = kind
            styleControl.segmentCount = names.count
            for (index, name) in names.enumerated() {
                styleControl.setLabel(name, forSegment: index)
                styleControl.setWidth(0, forSegment: index)
            }
        }
        if !names.isEmpty { styleControl.selectedSegment = min(canvas.style, names.count - 1) }
    }

    private func select(_ tool: Tool) {
        canvas.tool = tool
        for (key, button) in toolButtons { button.isActive = key == tool }
        if tool == .backdrop, canvas.document != nil, canvas.backdrop == nil {
            canvas.setBackdrop(Backdrop())
            zoomToFit(nil)
        }
        refreshOptions()
    }

    @objc private func backdropPresetPressed(_ sender: NSButton) {
        var value = canvas.backdrop ?? Backdrop()
        value.preset = sender.tag
        canvas.setBackdrop(value)
        window?.makeFirstResponder(canvas)
    }

    @objc private func backdropPaddingChanged(_ sender: NSSlider) {
        var value = canvas.backdrop ?? Backdrop()
        value.padding = CGFloat(sender.doubleValue.rounded())
        canvas.setBackdrop(value)
        window?.makeFirstResponder(canvas)
    }

    @objc private func removeBackdrop(_ sender: Any?) {
        canvas.setBackdrop(nil)
        select(.select)
        window?.makeFirstResponder(canvas)
    }

    @objc func addCapture(_ sender: Any?) {
        CaptureCoordinator.shared.addCapture()
    }

    @objc func pasteImage(_ sender: Any?) {
        canvas.paste(sender)
        window?.makeFirstResponder(canvas)
    }

    @objc private func magnificationChanged() {
        canvas.needsDisplay = true
        refresh()
    }

    @objc private func toolPressed(_ sender: NSButton) {
        guard let tool = Tool(rawValue: sender.tag) else { return }
        select(tool)
        window?.makeFirstResponder(canvas)
    }

    @objc private func swatchPressed(_ sender: SwatchButton) {
        canvas.setColor(sender.color)
        window?.makeFirstResponder(canvas)
    }

    @objc private func widthChanged(_ sender: NSSlider) {
        canvas.setLineWidth(CGFloat(sender.doubleValue.rounded()))
        window?.makeFirstResponder(canvas)
    }

    @objc private func styleChanged(_ sender: NSSegmentedControl) {
        canvas.setStyle(sender.selectedSegment)
        window?.makeFirstResponder(canvas)
    }

    @objc func copyImage(_ sender: Any?) {
        canvas.copy(sender)
    }

    @objc func saveImage(_ sender: Any?) {
        guard let document = canvas.document, let image = document.render() else { return }
        if let url = ImageExport.saveToFolder(image, scale: document.scale) {
            Toast.show("Saved \(url.lastPathComponent)")
        } else {
            Toast.show("Could not save to \(Prefs.saveFolder.path)", force: true)
        }
    }

    @objc func saveImageAs(_ sender: Any?) {
        guard let window, let document = canvas.document, let image = document.render() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = ImageExport.filename(format: Prefs.saveFormat)
        panel.directoryURL = Prefs.saveFolder
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            let ext = url.pathExtension.lowercased()
            let format: ImageFormat = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
            if !ImageExport.write(image, scale: document.scale, to: url, format: format) {
                Toast.show("Could not save file", force: true)
            }
        }
    }

    @objc func pinImage(_ sender: Any?) {
        guard let document = canvas.document, let image = document.render(rect: canvas.cropRect) else { return }
        PinPanel.show(image: image, scale: document.scale)
    }

    @objc func recognizeText(_ sender: Any?) {
        guard let document = canvas.document, let image = document.render(rect: canvas.cropRect) else { return }
        Task { @MainActor in
            let text = await TextRecognizer.recognize(image, keepLineBreaks: Prefs.ocrKeepLineBreaks)
            if text.isEmpty {
                Toast.show("No text found", force: true)
            } else {
                Clipboard.copy(text: text)
                Toast.show("Copied \(text.count) characters", duration: 3)
            }
        }
    }

    @objc func zoomIn(_ sender: Any?) {
        scrollView.magnification = min(scrollView.maxMagnification, scrollView.magnification * 1.25)
        magnificationChanged()
    }

    @objc func zoomOut(_ sender: Any?) {
        scrollView.magnification = max(scrollView.minMagnification, scrollView.magnification / 1.25)
        magnificationChanged()
    }

    @objc func zoomActual(_ sender: Any?) {
        scrollView.magnification = 1
        magnificationChanged()
    }

    @objc func zoomToFit(_ sender: Any?) {
        guard let document = canvas.document else { return }
        let available = scrollView.frame.size
        let size = document.canvasRect.size
        guard size.width > 0, size.height > 0 else { return }
        let ratio = min((available.width - 40) / size.width, (available.height - 40) / size.height)
        scrollView.magnification = max(scrollView.minMagnification, min(1, ratio))
        magnificationChanged()
    }
}
