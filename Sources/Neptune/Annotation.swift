import AppKit

enum AnnotationKind {
    case arrow, line, rect, oval, text, pen, highlighter, pixelate, spotlight, counter, measure, magnifier, image
}

final class Annotation {
    let kind: AnnotationKind
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var text = ""
    var number = 1
    var color: NSColor
    var width: CGFloat
    var style = 0
    var image: CGImage?

    private var pixelCache: (rect: CGRect, source: CGImage, image: CGImage)?
    private var eraseCache: (rect: CGRect, source: CGImage, color: CGColor)?

    static func styleNames(for kind: AnnotationKind) -> [String] {
        switch kind {
        case .arrow: return ["Bold", "Classic", "Slim", "Double"]
        case .rect, .oval: return ["Outline", "Filled"]
        case .line: return ["Solid", "Dashed"]
        case .pixelate: return ["Blur", "Erase"]
        case .spotlight: return ["Rect", "Oval"]
        case .image: return ["100%", "50%"]
        default: return []
        }
    }

    init(kind: AnnotationKind, at point: CGPoint, color: NSColor, width: CGFloat) {
        self.kind = kind
        self.start = point
        self.end = point
        self.color = color
        self.width = width
    }

    func copy() -> Annotation {
        let other = Annotation(kind: kind, at: start, color: color, width: width)
        other.end = end
        other.points = points
        other.text = text
        other.number = number
        other.style = style
        other.image = image
        return other
    }

    var isSegment: Bool { kind == .arrow || kind == .line || kind == .measure }
    var isBox: Bool { kind == .rect || kind == .oval || kind == .pixelate || kind == .spotlight || kind == .magnifier || kind == .image }
    var isStroke: Bool { kind == .pen || kind == .highlighter }

    var box: CGRect { CGRect(from: start, to: end) }

    var strokeWidth: CGFloat {
        kind == .highlighter ? max(14, width * 5) : width
    }

    var fontSize: CGFloat { 10 + width * 3 }

    var textAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: color.contrasting]
    }

    var textSize: CGSize {
        let size = (text as NSString).size(withAttributes: textAttributes)
        return CGSize(width: ceil(size.width) + 14, height: ceil(size.height) + 6)
    }

    var counterRadius: CGFloat { 9 + width * 1.5 }

    var frame: CGRect {
        switch kind {
        case .arrow, .line, .measure:
            return box.insetBy(dx: -max(6, width * 3), dy: -max(6, width * 3))
        case .rect, .oval, .pixelate, .spotlight, .magnifier, .image:
            return box
        case .text:
            return CGRect(origin: start, size: textSize)
        case .counter:
            let r = counterRadius
            return CGRect(x: start.x - r, y: start.y - r, width: r * 2, height: r * 2)
        case .pen, .highlighter:
            guard let first = points.first else { return .zero }
            var rect = CGRect(origin: first, size: .zero)
            for point in points { rect = rect.union(CGRect(origin: point, size: .zero)) }
            return rect.insetBy(dx: -strokeWidth / 2, dy: -strokeWidth / 2)
        }
    }

    func hitTest(_ p: CGPoint) -> Bool {
        let tolerance = max(6, strokeWidth / 2 + 3)
        switch kind {
        case .arrow, .line, .measure:
            return segmentDistance(p, start, end) <= tolerance
        case .rect:
            if style == 1 { return box.contains(p) }
            return box.insetBy(dx: -tolerance, dy: -tolerance).contains(p) && !box.insetBy(dx: tolerance, dy: tolerance).contains(p)
        case .oval:
            let b = box
            guard b.width > 0, b.height > 0 else { return false }
            func inside(_ rect: CGRect) -> Bool {
                guard rect.width > 0, rect.height > 0, !rect.isNull else { return false }
                let nx = (p.x - rect.midX) / (rect.width / 2)
                let ny = (p.y - rect.midY) / (rect.height / 2)
                return nx * nx + ny * ny <= 1
            }
            if style == 1 { return inside(b) }
            return inside(b.insetBy(dx: -tolerance, dy: -tolerance)) && !inside(b.insetBy(dx: tolerance, dy: tolerance))
        case .pixelate, .spotlight, .text, .counter, .magnifier, .image:
            return frame.contains(p)
        case .pen, .highlighter:
            if points.count == 1 { return hypot(p.x - points[0].x, p.y - points[0].y) <= tolerance }
            for index in 1..<max(1, points.count) where segmentDistance(p, points[index - 1], points[index]) <= tolerance {
                return true
            }
            return false
        }
    }

    func translate(_ dx: CGFloat, _ dy: CGFloat) {
        start.x += dx
        start.y += dy
        end.x += dx
        end.y += dy
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }

    func normalize() {
        guard isBox else { return }
        let b = box
        start = b.origin
        end = CGPoint(x: b.maxX, y: b.maxY)
    }

    var handles: [CGPoint] {
        if isSegment { return [start, end] }
        if isBox {
            let midX = (start.x + end.x) / 2
            let midY = (start.y + end.y) / 2
            return [
                start, CGPoint(x: end.x, y: start.y), end, CGPoint(x: start.x, y: end.y),
                CGPoint(x: midX, y: start.y), CGPoint(x: end.x, y: midY),
                CGPoint(x: midX, y: end.y), CGPoint(x: start.x, y: midY)
            ]
        }
        return []
    }

    func moveHandle(_ index: Int, to p: CGPoint) {
        if isSegment {
            if index == 0 { start = p } else { end = p }
            return
        }
        switch index {
        case 0: start = p
        case 1: end.x = p.x; start.y = p.y
        case 2: end = p
        case 3: start.x = p.x; end.y = p.y
        case 4: start.y = p.y
        case 5: end.x = p.x
        case 6: end.y = p.y
        default: start.x = p.x
        }
    }

    func draw(in ctx: CGContext, document: EditorDocument) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch kind {
        case .arrow:
            drawArrow(ctx)
        case .line:
            if style == 1 {
                ctx.setLineCap(.butt)
                ctx.setLineDash(phase: 0, lengths: [max(4, width * 2.5), max(3, width * 2)])
            }
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()
        case .rect:
            let b = box
            let radius = min(3, b.width / 2, b.height / 2)
            ctx.addPath(CGPath(roundedRect: b, cornerWidth: radius, cornerHeight: radius, transform: nil))
            if style == 1 { ctx.fillPath() } else { ctx.strokePath() }
        case .oval:
            if style == 1 { ctx.fillEllipse(in: box) } else { ctx.strokeEllipse(in: box) }
        case .magnifier:
            drawMagnifier(ctx, document: document)
        case .image:
            if let image {
                ctx.setAlpha(style == 1 ? 0.5 : 1)
                ctx.interpolationQuality = .high
                drawFlipped(image, in: box, ctx: ctx)
            }
        case .pen, .highlighter:
            drawStroke(ctx)
        case .pixelate:
            drawPixelate(ctx, document: document)
        case .spotlight:
            break
        case .text:
            drawText(ctx)
        case .counter:
            drawCounter(ctx)
        case .measure:
            drawMeasure(ctx, scale: document.scale)
        }
    }

    private func drawArrow(_ ctx: CGContext) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        let ux = dx / length
        let uy = dy / length

        func offset(_ point: CGPoint, along: CGFloat, across: CGFloat) -> CGPoint {
            CGPoint(x: point.x + ux * along - uy * across, y: point.y + uy * along + ux * across)
        }

        func head(at tip: CGPoint, direction: CGFloat, size: CGFloat) {
            ctx.move(to: tip)
            ctx.addLine(to: offset(tip, along: -size * direction, across: size * 0.42))
            ctx.addLine(to: offset(tip, along: -size * direction, across: -size * 0.42))
            ctx.closePath()
            ctx.fillPath()
        }

        switch style {
        case 0:
            let headLength = min(length * 0.6, max(18, width * 7))
            let headHalf = headLength * 0.52
            let neck = max(2, width * 1.3)
            let tail = max(0.8, width * 0.35)
            ctx.move(to: offset(start, along: 0, across: tail))
            ctx.addLine(to: offset(end, along: -headLength, across: neck))
            ctx.addLine(to: offset(end, along: -headLength * 1.08, across: headHalf))
            ctx.addLine(to: end)
            ctx.addLine(to: offset(end, along: -headLength * 1.08, across: -headHalf))
            ctx.addLine(to: offset(end, along: -headLength, across: -neck))
            ctx.addLine(to: offset(start, along: 0, across: -tail))
            ctx.closePath()
            ctx.fillPath()
        case 2:
            let size = min(length, max(10, width * 4))
            ctx.setLineWidth(max(1, width * 0.6))
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.move(to: offset(end, along: -size, across: size * 0.5))
            ctx.addLine(to: end)
            ctx.addLine(to: offset(end, along: -size, across: -size * 0.5))
            ctx.strokePath()
        default:
            let size = min(length / (style == 3 ? 2 : 1), max(12, width * 4.5))
            ctx.move(to: style == 3 ? offset(start, along: size * 0.8, across: 0) : start)
            ctx.addLine(to: offset(end, along: -size * 0.8, across: 0))
            ctx.strokePath()
            head(at: end, direction: 1, size: size)
            if style == 3 { head(at: start, direction: -1, size: size) }
        }
    }

    private func drawStroke(_ ctx: CGContext) {
        guard let first = points.first else { return }
        if kind == .highlighter {
            ctx.setStrokeColor(color.withAlphaComponent(0.45).cgColor)
            ctx.setFillColor(color.withAlphaComponent(0.45).cgColor)
            ctx.setLineCap(.butt)
            ctx.setBlendMode(.multiply)
        }
        if points.count == 1 {
            let r = strokeWidth / 2
            ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: r * 2, height: r * 2))
            return
        }
        ctx.move(to: first)
        if points.count == 2 {
            ctx.addLine(to: points[1])
        } else {
            for index in 1..<(points.count - 1) {
                let current = points[index]
                let next = points[index + 1]
                ctx.addQuadCurve(to: CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2), control: current)
            }
            ctx.addLine(to: points[points.count - 1])
        }
        ctx.strokePath()
    }

    private func drawMagnifier(_ ctx: CGContext, document: EditorDocument) {
        let b = box
        guard b.width >= 4, b.height >= 4 else { return }
        let zoom: CGFloat = 2
        let scale = document.scale
        let source = CGRect(
            x: (b.midX - b.width / (2 * zoom)) * scale, y: (b.midY - b.height / (2 * zoom)) * scale,
            width: b.width / zoom * scale, height: b.height / zoom * scale
        ).integral.intersection(CGRect(x: 0, y: 0, width: document.image.width, height: document.image.height))
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 10, color: CGColor(gray: 0, alpha: 0.4))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fillEllipse(in: b)
        ctx.restoreGState()
        if !source.isNull, source.width >= 1, source.height >= 1, let crop = document.image.cropping(to: source) {
            let target = CGRect(
                x: b.midX + (source.minX / scale - b.midX) * zoom, y: b.midY + (source.minY / scale - b.midY) * zoom,
                width: source.width / scale * zoom, height: source.height / scale * zoom
            )
            ctx.saveGState()
            ctx.addEllipse(in: b)
            ctx.clip()
            ctx.interpolationQuality = .high
            drawFlipped(crop, in: target, ctx: ctx)
            ctx.restoreGState()
        }
        ctx.setLineWidth(max(2, width))
        ctx.strokeEllipse(in: b)
    }

    private func averageColor(of image: CGImage, in rect: CGRect) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let crop = image.cropping(to: rect), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let side = 8
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        guard let small = CGContext(
            data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        small.interpolationQuality = .medium
        small.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
        var r = 0, g = 0, b = 0
        for index in 0..<(side * side) {
            r += Int(bytes[index * 4])
            g += Int(bytes[index * 4 + 1])
            b += Int(bytes[index * 4 + 2])
        }
        let total = CGFloat(side * side) * 255
        return (CGFloat(r) / total, CGFloat(g) / total, CGFloat(b) / total)
    }

    private func drawErase(_ ctx: CGContext, document: EditorDocument, rect: CGRect) {
        if eraseCache == nil || eraseCache!.rect != rect || eraseCache!.source !== document.image {
            let scale = document.scale
            let p = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
            let strips = [
                CGRect(x: p.minX, y: p.minY, width: p.width, height: 2),
                CGRect(x: p.minX, y: p.maxY - 2, width: p.width, height: 2),
                CGRect(x: p.minX, y: p.minY, width: 2, height: p.height),
                CGRect(x: p.maxX - 2, y: p.minY, width: 2, height: p.height)
            ]
            let samples = strips.compactMap { averageColor(of: document.image, in: $0) }
            guard !samples.isEmpty else { return }
            let count = CGFloat(samples.count)
            let color = CGColor(
                srgbRed: samples.map(\.r).reduce(0, +) / count,
                green: samples.map(\.g).reduce(0, +) / count,
                blue: samples.map(\.b).reduce(0, +) / count,
                alpha: 1
            )
            eraseCache = (rect, document.image, color)
        }
        guard let cache = eraseCache else { return }
        ctx.setFillColor(cache.color)
        ctx.fill(rect)
    }

    private func drawPixelate(_ ctx: CGContext, document: EditorDocument) {
        let rect = box.intersection(document.imageRect)
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return }
        if style == 1 {
            drawErase(ctx, document: document, rect: rect)
            return
        }
        if pixelCache == nil || pixelCache!.rect != rect || pixelCache!.source !== document.image {
            let scale = document.scale
            let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
            guard let crop = document.image.cropping(to: pixels) else { return }
            let block = 9 * scale
            let smallWidth = max(1, Int(pixels.width / block))
            let smallHeight = max(1, Int(pixels.height / block))
            guard let small = CGContext(
                data: nil, width: smallWidth, height: smallHeight, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            small.interpolationQuality = .medium
            small.draw(crop, in: CGRect(x: 0, y: 0, width: smallWidth, height: smallHeight))
            guard let image = small.makeImage() else { return }
            pixelCache = (rect, document.image, image)
        }
        guard let cache = pixelCache else { return }
        ctx.interpolationQuality = .none
        drawFlipped(cache.image, in: rect, ctx: ctx)
    }

    private func drawText(_ ctx: CGContext) {
        let rect = CGRect(origin: start, size: textSize)
        let radius = min(5, rect.height / 2)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        ctx.fillPath()
        (text as NSString).draw(at: CGPoint(x: start.x + 7, y: start.y + 3), withAttributes: textAttributes)
    }

    private func drawCounter(_ ctx: CGContext) {
        let rect = frame
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(color.contrasting.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: rect.insetBy(dx: 1.5, dy: 1.5))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: counterRadius * 1.05, weight: .bold),
            .foregroundColor: color.contrasting
        ]
        let label = "\(number)" as NSString
        let size = label.size(withAttributes: attributes)
        label.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attributes)
    }

    private func drawMeasure(_ ctx: CGContext, scale: CGFloat) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }
        let ux = dx / length
        let uy = dy / length
        ctx.setLineWidth(max(1, width / 2))
        ctx.setLineCap(.butt)
        ctx.move(to: start)
        ctx.addLine(to: end)
        for point in [start, end] {
            ctx.move(to: CGPoint(x: point.x - uy * 6, y: point.y + ux * 6))
            ctx.addLine(to: CGPoint(x: point.x + uy * 6, y: point.y - ux * 6))
        }
        ctx.strokePath()
        let pixelWidth = Int((abs(dx) * scale).rounded())
        let pixelHeight = Int((abs(dy) * scale).rounded())
        let label: String
        if pixelHeight == 0 {
            label = "\(pixelWidth) px"
        } else if pixelWidth == 0 {
            label = "\(pixelHeight) px"
        } else {
            label = "\(pixelWidth) × \(pixelHeight) px"
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: color.contrasting
        ]
        let size = (label as NSString).size(withAttributes: attributes)
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let rect = CGRect(x: mid.x - size.width / 2 - 5, y: mid.y - size.height / 2 - 2, width: size.width + 10, height: size.height + 4)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.fillPath()
        (label as NSString).draw(at: CGPoint(x: rect.minX + 5, y: rect.minY + 2), withAttributes: attributes)
    }
}

struct Backdrop: Equatable {
    static let presets: [(String, String)] = [
        ("#7F7FD5", "#91EAE4"), ("#FF9A8B", "#FF6A88"), ("#43C6AC", "#191654"),
        ("#F7971E", "#FFD200"), ("#2C3E50", "#4CA1AF"), ("#E6E9F0", "#FFFFFF")
    ]

    var preset = 0
    var padding: CGFloat = 48

    var colors: [CGColor] {
        let pair = Backdrop.presets[min(max(0, preset), Backdrop.presets.count - 1)]
        return [(NSColor(hex: pair.0) ?? .gray).cgColor, (NSColor(hex: pair.1) ?? .white).cgColor]
    }
}

final class EditorDocument {
    private struct State {
        let image: CGImage
        let annotations: [Annotation]
        let backdrop: Backdrop?
    }

    private(set) var image: CGImage
    private(set) var backdrop: Backdrop?
    let scale: CGFloat
    var annotations: [Annotation] = []

    private var undoStack: [State] = []
    private var redoStack: [State] = []

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = max(1, scale)
    }

    convenience init(shot: Shot) {
        self.init(image: shot.image, scale: shot.scale)
    }

    var size: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    var imageRect: CGRect {
        CGRect(origin: .zero, size: size)
    }

    var canvasRect: CGRect {
        guard let backdrop else { return imageRect }
        return imageRect.insetBy(dx: -backdrop.padding, dy: -backdrop.padding)
    }

    var pixelDescription: String {
        "\(image.width) × \(image.height) px"
    }

    private func snapshot() -> State {
        State(image: image, annotations: annotations.map { $0.copy() }, backdrop: backdrop)
    }

    private func apply(_ state: State) {
        image = state.image
        annotations = state.annotations
        backdrop = state.backdrop
    }

    func checkpoint() {
        undoStack.append(snapshot())
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func dropCheckpoint() {
        _ = undoStack.popLast()
    }

    func undo() -> Bool {
        guard let state = undoStack.popLast() else { return false }
        redoStack.append(snapshot())
        apply(state)
        return true
    }

    func redo() -> Bool {
        guard let state = redoStack.popLast() else { return false }
        undoStack.append(snapshot())
        apply(state)
        return true
    }

    func setBackdrop(_ value: Backdrop?) {
        guard value != backdrop else { return }
        checkpoint()
        backdrop = value
    }

    func crop(to rect: CGRect) -> Bool {
        let clipped = rect.intersection(imageRect)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return false }
        let pixels = CGRect(
            x: clipped.minX * scale, y: clipped.minY * scale,
            width: clipped.width * scale, height: clipped.height * scale
        ).integral
        guard let cropped = image.cropping(to: pixels) else { return false }
        checkpoint()
        image = cropped
        let dx = -pixels.minX / scale
        let dy = -pixels.minY / scale
        annotations.forEach { $0.translate(dx, dy) }
        return true
    }

    func append(_ shot: Shot) -> Bool {
        let factor = scale / shot.scale
        let addWidth = Int((CGFloat(shot.image.width) * factor).rounded())
        let addHeight = Int((CGFloat(shot.image.height) * factor).rounded())
        let width = max(image.width, addWidth)
        let height = image.height + addHeight
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard addWidth > 0, addHeight > 0, let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: addHeight, width: image.width, height: image.height))
        ctx.draw(shot.image, in: CGRect(x: 0, y: 0, width: addWidth, height: addHeight))
        guard let merged = ctx.makeImage() else { return false }
        checkpoint()
        image = merged
        return true
    }

    private func drawBase(in ctx: CGContext, interpolation: CGInterpolationQuality) {
        let full = imageRect
        ctx.saveGState()
        ctx.interpolationQuality = interpolation
        drawFlipped(image, in: full, ctx: ctx)
        ctx.restoreGState()

        for annotation in annotations where annotation.kind == .pixelate {
            annotation.draw(in: ctx, document: self)
        }

        let spots = annotations.filter { $0.kind == .spotlight }
        if !spots.isEmpty {
            ctx.saveGState()
            ctx.clip(to: full)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
            ctx.fill(full)
            ctx.setBlendMode(.clear)
            for spot in spots {
                let b = spot.box
                if spot.style == 1 {
                    ctx.addEllipse(in: b)
                } else {
                    let radius = min(6, b.width / 2, b.height / 2)
                    ctx.addPath(CGPath(roundedRect: b, cornerWidth: radius, cornerHeight: radius, transform: nil))
                }
            }
            ctx.fillPath()
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }

    func drawContent(in ctx: CGContext, interpolation: CGInterpolationQuality) {
        if let backdrop {
            let canvas = canvasRect
            ctx.saveGState()
            ctx.clip(to: canvas)
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: backdrop.colors as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    gradient, start: CGPoint(x: canvas.minX, y: canvas.minY),
                    end: CGPoint(x: canvas.maxX, y: canvas.maxY), options: []
                )
            }
            ctx.restoreGState()
            let full = imageRect
            let radius = min(10, full.width / 2, full.height / 2)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 26 * abs(ctx.ctm.a), color: CGColor(gray: 0, alpha: 0.45))
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.addPath(CGPath(roundedRect: full, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
            drawBase(in: ctx, interpolation: interpolation)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        } else {
            drawBase(in: ctx, interpolation: interpolation)
        }

        for annotation in annotations where annotation.kind != .pixelate && annotation.kind != .spotlight {
            annotation.draw(in: ctx, document: self)
        }
    }

    func render(rect: CGRect? = nil) -> CGImage? {
        let bounds = canvasRect
        let target = (rect ?? bounds).intersection(bounds)
        guard !target.isNull else { return nil }
        let pixelWidth = Int((target.width * scale).rounded())
        let pixelHeight = Int((target.height * scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let fallback = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let preferred = image.colorSpace ?? fallback
        let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: preferred, bitmapInfo: info)
            ?? CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0, space: fallback, bitmapInfo: info)
        guard let ctx = context else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.translateBy(x: -target.minX, y: -target.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        drawContent(in: ctx, interpolation: .high)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}
