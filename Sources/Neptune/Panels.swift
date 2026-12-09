import AppKit

final class PinView: NSView {
    var onCopy: (() -> Void)?
    var onEdit: (() -> Void)?
    var onClose: (() -> Void)?

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(copyPressed), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open in Editor", action: #selector(editPressed), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Close", action: #selector(closePressed), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func copyPressed() { onCopy?() }
    @objc private func editPressed() { onEdit?() }
    @objc private func closePressed() { onClose?() }
}

final class PinPanel: NSPanel {
    private static var pins: [PinPanel] = []
    private var aspect: CGFloat = 1

    static func show(image: CGImage, scale: CGFloat) {
        let visible = (NSScreen.underMouse ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        var size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let fit = min(1, min(visible.width * 0.6 / size.width, visible.height * 0.6 / size.height))
        size = CGSize(width: size.width * fit, height: size.height * fit)
        let rect = CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)

        let panel = PinPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.aspect = size.width / max(1, size.height)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = PinView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resize
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = NSColor.separatorColor.cgColor
        view.toolTip = "Drag to move · scroll to resize · right-click for menu"
        view.onCopy = {
            Clipboard.copy(image: image, scale: scale)
            Toast.show("Copied image")
        }
        view.onEdit = { [weak panel] in
            EditorWindowController.shared.show(EditorDocument(image: image, scale: scale))
            panel?.dismiss()
        }
        view.onClose = { [weak panel] in panel?.dismiss() }
        panel.contentView = view
        panel.orderFrontRegardless()
        pins.append(panel)
    }

    private func dismiss() {
        orderOut(nil)
        PinPanel.pins.removeAll { $0 === self }
    }

    override func scrollWheel(with event: NSEvent) {
        let factor = 1 + max(-0.2, min(0.2, event.scrollingDeltaY * 0.01))
        let width = max(80, frame.width * factor)
        let height = width / aspect
        setFrame(CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height), display: true)
    }
}

final class ThumbnailView: NSView, NSDraggingSource {
    var document: EditorDocument?
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?

    private var downPoint: CGPoint?
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragged, let downPoint, let document else { return }
        let point = event.locationInWindow
        guard hypot(point.x - downPoint.x, point.y - downPoint.y) > 5 else { return }
        dragged = true
        guard let image = document.render() else { return }
        let format = Prefs.saveFormat
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Neptune", isDirectory: true)
        let url = folder.appendingPathComponent(ImageExport.filename(format: format))
        guard ImageExport.write(image, scale: document.scale, to: url, format: format) else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds, contents: NSImage(cgImage: image, size: bounds.size))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !dragged { onOpen?() }
        downPoint = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation != [] { onClose?() }
    }
}

enum ThumbnailPanel {
    private static var panel: NSPanel?
    private static var dismissal: DispatchWorkItem?

    static func show(_ document: EditorDocument) {
        dismiss()
        guard let image = document.render() else { return }
        let visible = (NSScreen.underMouse ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let source = document.canvasRect.size
        let fit = min(240 / source.width, 170 / source.height, 1)
        let size = CGSize(width: max(60, source.width * fit), height: max(44, source.height * fit))
        let rect = CGRect(x: visible.minX + 20, y: visible.minY + 20, width: size.width, height: size.height)

        let thumb = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        thumb.level = .floating
        thumb.isOpaque = false
        thumb.backgroundColor = .clear
        thumb.hasShadow = true
        thumb.hidesOnDeactivate = false
        thumb.isReleasedWhenClosed = false
        thumb.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ThumbnailView(frame: CGRect(origin: .zero, size: size))
        view.document = document
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resizeAspect
        view.layer?.backgroundColor = NSColor(white: 0.1, alpha: 1).cgColor
        view.layer?.cornerRadius = 8
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 1
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        view.toolTip = "Click to edit · drag to drop as a file"
        view.onOpen = {
            dismiss()
            EditorWindowController.shared.show(document)
        }
        view.onClose = { dismiss() }

        let close = NSButton(image: symbolImage("xmark.circle.fill", size: 14) ?? NSImage(), target: nil, action: nil)
        close.isBordered = false
        close.contentTintColor = .white
        close.frame = CGRect(x: 4, y: size.height - 22, width: 18, height: 18)
        close.autoresizingMask = [.maxXMargin, .minYMargin]
        let handler = CloseHandler { dismiss() }
        close.target = handler
        close.action = #selector(CloseHandler.fire)
        objc_setAssociatedObject(close, &CloseHandler.key, handler, .OBJC_ASSOCIATION_RETAIN)
        view.addSubview(close)

        thumb.contentView = view
        thumb.orderFrontRegardless()
        panel = thumb

        if let delay = Prefs.thumbnailHideDelay {
            let work = DispatchWorkItem { dismiss() }
            dismissal = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    static func dismiss() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

final class CloseHandler: NSObject {
    static var key = 0
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func fire() {
        handler()
    }
}
