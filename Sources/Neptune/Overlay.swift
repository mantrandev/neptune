import AppKit

final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
}

class OverlayView: NSView {
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    func drawLabel(_ text: String, at point: CGPoint) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        var rect = CGRect(x: point.x, y: point.y, width: size.width + 10, height: size.height + 4)
        rect.origin.x = min(max(4, rect.minX), bounds.maxX - rect.width - 4)
        rect.origin.y = min(max(4, rect.minY), bounds.maxY - rect.height - 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: CGPoint(x: rect.minX + 5, y: rect.minY + 2), withAttributes: attributes)
    }
}

final class SelectorView: OverlayView {
    var frozen: CGImage?
    var scale: CGFloat = 2
    var showLens = false
    var onFinish: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var origin: CGPoint?
    private var selection: CGRect?
    private var mouse: CGPoint?

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if let selection {
            let outline = selection.insetBy(dx: -0.5, dy: -0.5)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.55))
            ctx.setLineWidth(3)
            ctx.stroke(outline)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(1)
            ctx.stroke(outline)
            let label = "\(Int(selection.width * scale)) × \(Int(selection.height * scale))"
            drawLabel(label, at: CGPoint(x: selection.minX, y: selection.minY - 24))
        }
        if showLens, let mouse, let frozen { drawLens(ctx, at: mouse, image: frozen) }
    }

    private func drawLens(_ ctx: CGContext, at point: CGPoint, image: CGImage) {
        let span: CGFloat = 15
        let side: CGFloat = 150
        let source = CGRect(
            x: (point.x - span / 2) * scale,
            y: (bounds.height - point.y - span / 2) * scale,
            width: span * scale,
            height: span * scale
        ).integral
        guard let crop = image.cropping(to: source) else { return }
        var rect = CGRect(x: point.x + 24, y: point.y - side - 24, width: side, height: side)
        if rect.maxX > bounds.maxX - 8 { rect.origin.x = point.x - side - 24 }
        if rect.minY < bounds.minY + 30 { rect.origin.y = point.y + 24 }
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.clip()
        ctx.interpolationQuality = .none
        ctx.draw(crop, in: rect)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.8))
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: rect.midX, y: rect.minY))
        ctx.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        ctx.move(to: CGPoint(x: rect.minX, y: rect.midY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        ctx.strokePath()
        ctx.restoreGState()
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
        ctx.setLineWidth(1.5)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil))
        ctx.strokePath()
        let label = "\(Int(point.x * scale)), \(Int((bounds.height - point.y) * scale))"
        drawLabel(label, at: CGPoint(x: rect.minX, y: rect.minY - 24))
    }

    private func update(to point: CGPoint) {
        mouse = point
        if let origin {
            var target = point
            if NSEvent.modifierFlags.contains(.shift) {
                let side = max(abs(point.x - origin.x), abs(point.y - origin.y))
                target = CGPoint(
                    x: origin.x + (point.x >= origin.x ? side : -side),
                    y: origin.y + (point.y >= origin.y ? side : -side)
                )
            }
            selection = CGRect(from: origin, to: target).intersection(bounds)
        }
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        window?.makeKey()
        update(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        mouse = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        origin = point
        selection = nil
        update(to: point)
    }

    override func mouseDragged(with event: NSEvent) {
        update(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let result = selection?.integral
        origin = nil
        if let result, result.width >= 4, result.height >= 4 {
            onFinish?(result)
        } else {
            selection = nil
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        switch event.keyCode {
        case 53: onCancel?(); return
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = step
        case 126: dy = -step
        default: return
        }
        guard let location = CGEvent(source: nil)?.location else { return }
        let target = CGPoint(x: location.x + dx, y: location.y + dy)
        CGWarpMouseCursorPosition(target)
        CGAssociateMouseAndMouseCursorPosition(1)
        guard let window else { return }
        let screenPoint = CGPoint(x: target.x, y: NSScreen.primaryHeight - target.y)
        update(to: convert(window.convertPoint(fromScreen: screenPoint), from: nil))
    }
}

@MainActor
final class AreaSelector {
    struct Selection {
        let rect: CGRect
        let screen: NSScreen
    }

    private static var current: AreaSelector?
    private var panels: [OverlayPanel] = []
    private var continuation: CheckedContinuation<Selection?, Never>?
    private var escapeToken: Int?

    static func select(frozen: [CGDirectDisplayID: Shot], showLens: Bool) async -> Selection? {
        await withCheckedContinuation { continuation in
            let selector = AreaSelector()
            current = selector
            selector.continuation = continuation
            selector.begin(frozen: frozen, showLens: showLens)
        }
    }

    private func begin(frozen: [CGDirectDisplayID: Shot], showLens: Bool) {
        escapeToken = HotkeyManager.shared.registerTemporary(keyCode: 53) { [weak self] in self?.finish(nil) }
        let mouseScreen = NSScreen.underMouse
        for screen in NSScreen.screens {
            let panel = OverlayPanel(screen: screen)
            let container = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
            container.wantsLayer = true
            let view = SelectorView(frame: container.bounds)
            view.autoresizingMask = [.width, .height]
            view.scale = screen.backingScaleFactor
            if let id = screen.displayID, let shot = frozen[id] {
                container.layer?.contents = shot.image
                container.layer?.contentsGravity = .resize
                view.frozen = shot.image
                view.scale = shot.scale
                view.showLens = showLens
            }
            view.onFinish = { [weak self, weak panel] rect in
                guard let panel else { return }
                let global = rect.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
                self?.finish(Selection(rect: global, screen: screen))
            }
            view.onCancel = { [weak self] in self?.finish(nil) }
            container.addSubview(view)
            panel.contentView = container
            panel.orderFrontRegardless()
            if screen == mouseScreen {
                panel.makeKey()
                panel.makeFirstResponder(view)
            } else {
                panel.makeFirstResponder(view)
            }
            panels.append(panel)
        }
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.set()
    }

    private func finish(_ selection: Selection?) {
        guard let continuation else { return }
        self.continuation = nil
        if let escapeToken { HotkeyManager.shared.unregisterTemporary(escapeToken) }
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        AreaSelector.current = nil
        continuation.resume(returning: selection)
    }
}

final class PickerView: OverlayView {
    var candidates: [WindowPicker.Candidate] = []
    var onPick: ((WindowPicker.Candidate) -> Void)?
    var onCancel: (() -> Void)?

    private var hovered: WindowPicker.Candidate?

    private func candidate(at event: NSEvent) -> WindowPicker.Candidate? {
        let point = NSEvent.mouseLocation
        return candidates.first { $0.frame.contains(point) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(CGColor(gray: 0, alpha: 0.12))
        ctx.fill(bounds)
        guard let hovered, let window else { return }
        let local = hovered.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor)
        ctx.fill(local)
        ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
        ctx.setLineWidth(2)
        ctx.stroke(local.insetBy(dx: 1, dy: 1))
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        window?.makeKey()
        hovered = candidate(at: event)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if let hit = candidate(at: event) {
            onPick?(hit)
        } else {
            onCancel?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() }
    }
}

@MainActor
final class WindowPicker {
    struct Candidate {
        let id: CGWindowID
        let frame: CGRect
        let pid: pid_t
    }

    private static var current: WindowPicker?
    private var panels: [OverlayPanel] = []
    private var continuation: CheckedContinuation<Candidate?, Never>?
    private var escapeToken: Int?

    static func candidates() -> [Candidate] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let primaryHeight = NSScreen.primaryHeight
        let me = getpid()
        var result: [Candidate] = []
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let pid = info[kCGWindowOwnerPID as String] as? Int,
                  pid_t(pid) != me,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 40, bounds.height >= 40 else { continue }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            let frame = CGRect(x: bounds.minX, y: primaryHeight - bounds.maxY, width: bounds.width, height: bounds.height)
            result.append(Candidate(id: CGWindowID(number), frame: frame, pid: pid_t(pid)))
        }
        return result
    }

    static func activeWindow() -> Candidate? {
        let all = candidates()
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let match = all.first(where: { $0.pid == pid }) {
            return match
        }
        return all.first
    }

    static func pick() async -> Candidate? {
        await withCheckedContinuation { continuation in
            let picker = WindowPicker()
            current = picker
            picker.continuation = continuation
            picker.begin()
        }
    }

    private func begin() {
        escapeToken = HotkeyManager.shared.registerTemporary(keyCode: 53) { [weak self] in self?.finish(nil) }
        let list = WindowPicker.candidates()
        let mouseScreen = NSScreen.underMouse
        for screen in NSScreen.screens {
            let panel = OverlayPanel(screen: screen)
            let view = PickerView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.candidates = list
            view.onPick = { [weak self] candidate in self?.finish(candidate) }
            view.onCancel = { [weak self] in self?.finish(nil) }
            panel.contentView = view
            panel.orderFrontRegardless()
            if screen == mouseScreen { panel.makeKey() }
            panel.makeFirstResponder(view)
            panels.append(panel)
        }
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.crosshair.set()
    }

    private func finish(_ candidate: Candidate?) {
        guard let continuation else { return }
        self.continuation = nil
        if let escapeToken { HotkeyManager.shared.unregisterTemporary(escapeToken) }
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        NSCursor.arrow.set()
        WindowPicker.current = nil
        continuation.resume(returning: candidate)
    }
}
