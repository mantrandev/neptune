import AppKit

enum Tool: Int, CaseIterable {
    case select, arrow, text, measure, rect, backdrop, pen, magnifier, pixelate, highlighter, spotlight, counter, oval, line

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .text: return "textformat"
        case .measure: return "ruler"
        case .rect: return "rectangle"
        case .backdrop: return "rectangle.inset.filled"
        case .pen: return "pencil"
        case .magnifier: return "plus.magnifyingglass"
        case .pixelate: return "drop"
        case .highlighter: return "highlighter"
        case .spotlight: return "rectangle.dashed"
        case .counter: return "1.circle"
        case .oval: return "circle"
        case .line: return "line.diagonal"
        }
    }

    var title: String {
        switch self {
        case .select: return "Select / Crop"
        case .arrow: return "Arrow"
        case .text: return "Text"
        case .measure: return "Ruler"
        case .rect: return "Rectangle"
        case .backdrop: return "Backdrop"
        case .pen: return "Freehand Drawing"
        case .magnifier: return "Magnifier"
        case .pixelate: return "Blur/Erase"
        case .highlighter: return "Highlighter"
        case .spotlight: return "Spotlight"
        case .counter: return "Counter"
        case .oval: return "Oval"
        case .line: return "Line"
        }
    }

    var keys: [String] {
        switch self {
        case .select: return ["v"]
        case .arrow: return ["a"]
        case .text: return ["t"]
        case .measure: return ["1", "2"]
        case .rect: return ["r"]
        case .backdrop: return ["k"]
        case .pen: return ["d"]
        case .magnifier: return ["m"]
        case .pixelate: return ["b"]
        case .highlighter: return ["h"]
        case .spotlight: return ["s"]
        case .counter: return ["c"]
        case .oval: return ["o"]
        case .line: return ["l"]
        }
    }

    var keyHint: String {
        keys.map { $0.uppercased() }.joined(separator: " or ")
    }

    var kind: AnnotationKind? {
        switch self {
        case .select, .backdrop: return nil
        case .arrow: return .arrow
        case .text: return .text
        case .measure: return .measure
        case .rect: return .rect
        case .pen: return .pen
        case .magnifier: return .magnifier
        case .pixelate: return .pixelate
        case .highlighter: return .highlighter
        case .spotlight: return .spotlight
        case .counter: return .counter
        case .oval: return .oval
        case .line: return .line
        }
    }

    static func matching(_ kind: AnnotationKind) -> Tool? {
        allCases.first { $0.kind == kind }
    }
}

final class CanvasView: NSView, NSTextFieldDelegate {
    private enum Drag {
        case none
        case drawing(Annotation)
        case moving(CGPoint, Bool)
        case handle(Int, Bool)
        case cropping(CGPoint)
    }

    private(set) var document: EditorDocument?
    private(set) var cropRect: CGRect?
    private(set) var pixelHex: String?

    var onChange: (() -> Void)?
    var onToolKey: ((Tool) -> Void)?
    var onPixel: ((NSColor, String) -> Void)?
    var onAddCapture: (() -> Void)?

    var tool: Tool = .select {
        didSet {
            commitText()
            if !isPointer { selected = nil }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    private var selected: Annotation?
    private var drag: Drag = .none
    private var textField: NSTextField?
    private var toolColors: [Tool: NSColor] = [:]
    private var toolWidths: [Tool: CGFloat] = [:]
    private var toolStyles: [Tool: Int] = [:]

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var isPointer: Bool {
        tool == .select || tool == .backdrop
    }

    private var imageRect: CGRect {
        document?.imageRect ?? .zero
    }

    private func layoutCanvas() {
        guard let document else { return }
        let canvas = document.canvasRect
        if frame.size != canvas.size { setFrameSize(canvas.size) }
        if bounds.size != canvas.size { setBoundsSize(canvas.size) }
        if bounds.origin != canvas.origin { setBoundsOrigin(canvas.origin) }
    }

    var backdrop: Backdrop? {
        document?.backdrop
    }

    func setBackdrop(_ value: Backdrop?) {
        document?.setBackdrop(value)
        refresh()
    }

    private var magnification: CGFloat {
        max(0.05, enclosingScrollView?.magnification ?? 1)
    }

    private var styleTool: Tool? {
        if let selected { return Tool.matching(selected.kind) }
        return tool
    }

    var optionKind: AnnotationKind? {
        selected?.kind ?? tool.kind
    }

    var color: NSColor {
        if let selected { return selected.color }
        if let stored = toolColors[tool] { return stored }
        return NSColor(hex: tool == .highlighter ? "#FFE14D" : "#FF3B30") ?? .red
    }

    var lineWidth: CGFloat {
        selected?.width ?? toolWidths[tool] ?? 3
    }

    var style: Int {
        selected?.style ?? toolStyles[tool] ?? 0
    }

    func load(_ document: EditorDocument) {
        commitText()
        self.document = document
        selected = nil
        cropRect = nil
        drag = .none
        layoutCanvas()
        needsDisplay = true
    }

    func setColor(_ value: NSColor) {
        if let key = styleTool { toolColors[key] = value }
        if let selected, let document, selected.kind != .image {
            document.checkpoint()
            selected.color = value
        }
        if let textField {
            textField.backgroundColor = value
            textField.textColor = value.contrasting
        }
        refresh()
    }

    func setLineWidth(_ value: CGFloat) {
        if let key = styleTool { toolWidths[key] = value }
        if let selected, let document {
            document.checkpoint()
            selected.width = value
        }
        refresh()
    }

    func setStyle(_ value: Int) {
        if let key = styleTool { toolStyles[key] = value }
        if let selected, let document {
            document.checkpoint()
            selected.style = value
        }
        refresh()
    }

    private func refresh() {
        layoutCanvas()
        needsDisplay = true
        onChange?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isPointer ? .arrow : .crosshair)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let document, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let zoom = magnification
        document.drawContent(in: ctx, interpolation: zoom >= 3 ? .none : .high)

        if let cropRect {
            ctx.saveGState()
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.45))
            ctx.addRect(bounds)
            ctx.addRect(cropRect)
            ctx.fillPath(using: .evenOdd)
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(1 / zoom)
            ctx.setLineDash(phase: 0, lengths: [5 / zoom, 4 / zoom])
            ctx.stroke(cropRect)
            ctx.restoreGState()
            let label = "\(Int(cropRect.width * document.scale)) × \(Int(cropRect.height * document.scale))  ↩ crop · B blur" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11 / zoom, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = label.size(withAttributes: attributes)
            var origin = CGPoint(x: cropRect.minX, y: cropRect.maxY + 6 / zoom)
            if origin.y + size.height > bounds.maxY { origin.y = cropRect.maxY - size.height - 6 / zoom }
            let background = CGRect(x: origin.x, y: origin.y, width: size.width + 10 / zoom, height: size.height + 4 / zoom)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.75))
            ctx.fill(background)
            label.draw(at: CGPoint(x: origin.x + 5 / zoom, y: origin.y + 2 / zoom), withAttributes: attributes)
        }

        if let selected {
            ctx.saveGState()
            ctx.setStrokeColor(CGColor(gray: 0.35, alpha: 1))
            ctx.setLineWidth(1 / zoom)
            let handles = selected.handles
            if handles.isEmpty {
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineDash(phase: 0, lengths: [4 / zoom, 3 / zoom])
                ctx.stroke(selected.frame.insetBy(dx: -3 / zoom, dy: -3 / zoom))
            } else {
                if selected.kind == .spotlight || selected.kind == .pixelate {
                    ctx.saveGState()
                    ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                    ctx.stroke(selected.box)
                    ctx.restoreGState()
                }
                let half = 4.5 / zoom
                for handle in handles {
                    let rect = CGRect(x: handle.x - half, y: handle.y - half, width: half * 2, height: half * 2)
                    let path = CGPath(roundedRect: rect, cornerWidth: half * 0.45, cornerHeight: half * 0.45, transform: nil)
                    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                    ctx.addPath(path)
                    ctx.fillPath()
                    ctx.addPath(path)
                    ctx.strokePath()
                }
            }
            ctx.restoreGState()
        }
    }

    private func handleIndex(at point: CGPoint, of annotation: Annotation) -> Int? {
        let reach = 7 / magnification
        return annotation.handles.firstIndex { hypot($0.x - point.x, $0.y - point.y) <= reach }
    }

    private func constrained(_ point: CGPoint, from origin: CGPoint, annotation: Annotation) -> CGPoint {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        if annotation.isBox {
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: origin.x + (dx >= 0 ? side : -side), y: origin.y + (dy >= 0 ? side : -side))
        }
        let step = CGFloat.pi / 4
        let angle = (atan2(dy, dx) / step).rounded() * step
        let length = hypot(dx, dy)
        return CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
    }

    private func make(_ kind: AnnotationKind, at point: CGPoint) -> Annotation {
        let annotation = Annotation(kind: kind, at: point, color: color, width: lineWidth)
        annotation.style = style
        return annotation
    }

    override func mouseDown(with event: NSEvent) {
        guard let document else { return }
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)

        if let current = selected {
            current.normalize()
            if let index = handleIndex(at: point, of: current) {
                drag = .handle(index, false)
                return
            }
            if !isPointer, current.hitTest(point) {
                drag = .moving(point, false)
                return
            }
        }

        switch tool {
        case .select, .backdrop:
            if let hit = document.annotations.reversed().first(where: { $0.hitTest(point) }) {
                if event.clickCount == 2, hit.kind == .text {
                    editText(hit)
                    return
                }
                selected = hit
                cropRect = nil
                drag = .moving(point, false)
            } else {
                selected = nil
                cropRect = nil
                drag = tool == .select ? .cropping(point) : .none
            }
        case .text:
            selected = nil
            beginText(at: CGPoint(x: point.x, y: point.y - (10 + lineWidth * 3) * 0.7), text: "")
        case .counter:
            selected = nil
            document.checkpoint()
            let annotation = make(.counter, at: point)
            annotation.number = (document.annotations.filter { $0.kind == .counter }.map(\.number).max() ?? 0) + 1
            document.annotations.append(annotation)
            selected = annotation
            drag = .moving(point, true)
        default:
            guard let kind = tool.kind else { return }
            selected = nil
            document.checkpoint()
            let annotation = make(kind, at: point)
            if annotation.isStroke { annotation.points = [point] }
            document.annotations.append(annotation)
            drag = .drawing(annotation)
        }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let document else { return }
        let point = convert(event.locationInWindow, from: nil)
        let shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .none:
            return
        case .drawing(let annotation):
            if annotation.isStroke {
                if shift, annotation.kind == .highlighter {
                    annotation.points = [annotation.start, CGPoint(x: point.x, y: annotation.start.y)]
                } else {
                    annotation.points.append(point)
                }
                annotation.end = point
            } else {
                annotation.end = shift ? constrained(point, from: annotation.start, annotation: annotation) : point
            }
        case .moving(let last, let recorded):
            guard let selected else { return }
            if !recorded { document.checkpoint() }
            selected.translate(point.x - last.x, point.y - last.y)
            drag = .moving(point, true)
        case .handle(let index, let recorded):
            guard let selected else { return }
            if !recorded { document.checkpoint() }
            selected.moveHandle(index, to: point)
            drag = .handle(index, true)
        case .cropping(let origin):
            let rect = CGRect(from: origin, to: point).intersection(imageRect)
            cropRect = rect.isNull ? nil : rect.integral.intersection(imageRect)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let document else { return }
        if case .drawing(let annotation) = drag, !annotation.isStroke {
            if hypot(annotation.end.x - annotation.start.x, annotation.end.y - annotation.start.y) < 3 {
                document.annotations.removeAll { $0 === annotation }
                document.dropCheckpoint()
            } else {
                selected = annotation
            }
        }
        if case .cropping = drag, let rect = cropRect, rect.width < 3 || rect.height < 3 {
            cropRect = nil
        }
        drag = .none
        refresh()
    }

    override func mouseMoved(with event: NSEvent) {
        guard let document else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard imageRect.contains(point), let sample = pixel(at: point, in: document) else { return }
        pixelHex = sample.1
        onPixel?(sample.0, sample.1)
    }

    private func pixel(at point: CGPoint, in document: EditorDocument) -> (NSColor, String)? {
        let rect = CGRect(x: floor(point.x * document.scale), y: floor(point.y * document.scale), width: 1, height: 1)
        guard let crop = document.image.cropping(to: rect),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = NSColor(srgbRed: CGFloat(bytes[0]) / 255, green: CGFloat(bytes[1]) / 255, blue: CGFloat(bytes[2]) / 255, alpha: 1)
        return (color, String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2]))
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.command) || modifiers.contains(.control) {
            super.keyDown(with: event)
            return
        }
        let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 51, 117: deleteSelection()
        case 53: escape()
        case 36, 76: cropToSelection()
        case 48: copyPixelColor()
        case 123: nudge(-step, 0)
        case 124: nudge(step, 0)
        case 125: nudge(0, step)
        case 126: nudge(0, -step)
        default:
            guard let characters = event.charactersIgnoringModifiers?.lowercased() else {
                super.keyDown(with: event)
                return
            }
            if characters == "b", cropRect != nil {
                blurSelection()
            } else if let match = Tool.allCases.first(where: { $0.keys.contains(characters) }) {
                onToolKey?(match)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    private func copyPixelColor() {
        guard let pixelHex else { return }
        Clipboard.copy(text: pixelHex)
        Toast.show("Copied \(pixelHex)")
    }

    private func blurSelection() {
        guard let document, let rect = cropRect else { return }
        document.checkpoint()
        let annotation = Annotation(kind: .pixelate, at: rect.origin, color: color, width: lineWidth)
        annotation.end = CGPoint(x: rect.maxX, y: rect.maxY)
        annotation.style = toolStyles[.pixelate] ?? 0
        document.annotations.append(annotation)
        cropRect = nil
        refresh()
    }

    private func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let document else { return }
        if let selected {
            document.checkpoint()
            selected.translate(dx, dy)
        } else if let rect = cropRect {
            cropRect = rect.offsetBy(dx: dx, dy: dy).intersection(imageRect)
        }
        needsDisplay = true
    }

    private func escape() {
        if cropRect != nil || selected != nil {
            cropRect = nil
            selected = nil
            refresh()
        } else {
            window?.performClose(nil)
        }
    }

    private func deleteSelection() {
        guard let document, let selected else { return }
        document.checkpoint()
        document.annotations.removeAll { $0 === selected }
        self.selected = nil
        refresh()
    }

    func cropToSelection() {
        guard let document, let rect = cropRect else { return }
        if document.crop(to: rect) {
            cropRect = nil
            selected = nil
            refresh()
        }
    }

    private func beginText(at origin: CGPoint, text: String) {
        commitText()
        let field = NSTextField(frame: CGRect(x: origin.x, y: origin.y, width: 60, height: 20))
        field.font = .systemFont(ofSize: 10 + lineWidth * 3, weight: .semibold)
        field.isBordered = false
        field.focusRingType = .none
        field.drawsBackground = true
        field.backgroundColor = color
        field.textColor = color.contrasting
        field.stringValue = text
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.target = self
        field.action = #selector(textAction)
        addSubview(field)
        textField = field
        resizeTextField()
        window?.makeFirstResponder(field)
    }

    private func resizeTextField() {
        guard let field = textField, let font = field.font else { return }
        let size = ((field.stringValue.isEmpty ? "W" : field.stringValue) as NSString).size(withAttributes: [.font: font])
        field.setFrameSize(CGSize(width: max(60, ceil(size.width) + 24), height: ceil(size.height) + 6))
    }

    private func editText(_ annotation: Annotation) {
        guard let document else { return }
        document.checkpoint()
        document.annotations.removeAll { $0 === annotation }
        selected = nil
        toolColors[tool] = annotation.color
        toolWidths[tool] = annotation.width
        beginText(at: annotation.start, text: annotation.text)
        refresh()
    }

    @objc private func textAction() {
        commitText()
        window?.makeFirstResponder(self)
    }

    func controlTextDidChange(_ notification: Notification) {
        resizeTextField()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commitText()
    }

    private func commitText() {
        guard let field = textField else { return }
        textField = nil
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = field.frame.origin
        let fieldColor = field.backgroundColor ?? color
        let width = ((field.font?.pointSize ?? 19) - 10) / 3
        field.delegate = nil
        field.removeFromSuperview()
        if !value.isEmpty, let document {
            document.checkpoint()
            let annotation = Annotation(kind: .text, at: origin, color: fieldColor, width: width)
            annotation.text = value
            document.annotations.append(annotation)
        }
        refresh()
    }

    @objc func copy(_ sender: Any?) {
        guard let document, let image = document.render(rect: cropRect) else { return }
        Clipboard.copy(image: image, scale: document.scale)
        Toast.show(cropRect == nil ? "Copied image" : "Copied selection")
    }

    @objc func undo(_ sender: Any?) {
        guard let document else { return }
        commitText()
        if document.undo() {
            selected = nil
            cropRect = nil
            refresh()
        }
    }

    @objc func redo(_ sender: Any?) {
        guard let document else { return }
        if document.redo() {
            selected = nil
            cropRect = nil
            refresh()
        }
    }

    @objc func delete(_ sender: Any?) {
        deleteSelection()
    }

    @objc func paste(_ sender: Any?) {
        guard let document else { return }
        guard let shot = Clipboard.image() else {
            Toast.show("No image on the clipboard", force: true)
            return
        }
        commitText()
        let area = imageRect
        let natural = CGSize(width: CGFloat(shot.image.width) / shot.scale, height: CGFloat(shot.image.height) / shot.scale)
        let fit = min(1, area.width * 0.8 / natural.width, area.height * 0.8 / natural.height)
        let size = CGSize(width: natural.width * fit, height: natural.height * fit)
        let origin = CGPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded())
        document.checkpoint()
        let annotation = Annotation(kind: .image, at: origin, color: color, width: lineWidth)
        annotation.end = CGPoint(x: origin.x + size.width, y: origin.y + size.height)
        annotation.image = shot.image
        document.annotations.append(annotation)
        cropRect = nil
        selected = annotation
        refresh()
    }

    override func selectAll(_ sender: Any?) {
        onAddCapture?()
    }
}
