import AppKit
import Vision

enum ImageExport {
    static func data(_ image: CGImage, format: ImageFormat, scale: CGFloat) -> Data? {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, format.typeIdentifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
            kCGImageDestinationLossyCompressionQuality: 0.9
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer as Data
    }

    static func downscaled(_ image: CGImage, by scale: CGFloat) -> CGImage {
        let width = Int((CGFloat(image.width) / scale).rounded())
        let height = Int((CGFloat(image.height) / scale).rounded())
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard width > 0, height > 0, let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage() ?? image
    }

    static func prepared(_ image: CGImage, scale: CGFloat) -> (image: CGImage, scale: CGFloat) {
        if Prefs.downscaleRetina, scale > 1 { return (downscaled(image, by: scale), 1) }
        return (image, scale)
    }

    static func filename(format: ImageFormat) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(Prefs.filePrefix)-\(formatter.string(from: Date())).\(format.fileExtension)"
    }

    static func write(_ image: CGImage, scale: CGFloat, to url: URL, format: ImageFormat) -> Bool {
        let output = prepared(image, scale: scale)
        guard let data = data(output.image, format: format, scale: output.scale) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            return true
        } catch {
            return false
        }
    }

    static func saveToFolder(_ image: CGImage, scale: CGFloat) -> URL? {
        let format = Prefs.saveFormat
        var url = Prefs.saveFolder.appendingPathComponent(filename(format: format))
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            let base = filename(format: format).replacingOccurrences(of: ".\(format.fileExtension)", with: "")
            url = Prefs.saveFolder.appendingPathComponent("\(base)-\(counter).\(format.fileExtension)")
            counter += 1
        }
        return write(image, scale: scale, to: url, format: format) ? url : nil
    }

    static func load(source: CGImageSource) -> Shot? {
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
        return Shot(image: image, scale: dpi >= 143 ? 2 : 1)
    }

    static func load(url: URL) -> Shot? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return load(source: source)
    }
}

enum Clipboard {
    static func copy(image: CGImage, scale: CGFloat) {
        let output = ImageExport.prepared(image, scale: scale)
        guard let data = ImageExport.data(output.image, format: .png, scale: output.scale) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
    }

    static func copy(text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    static func image() -> Shot? {
        let pasteboard = NSPasteboard.general
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first, let shot = ImageExport.load(url: url) {
            return shot
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type),
               let source = CGImageSourceCreateWithData(data as CFData, nil),
               let shot = ImageExport.load(source: source) {
                return shot
            }
        }
        return nil
    }
}

enum TextRecognizer {
    static func recognize(_ image: CGImage, keepLineBreaks: Bool) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let text = VNRecognizeTextRequest()
                text.recognitionLevel = .accurate
                text.usesLanguageCorrection = true
                text.automaticallyDetectsLanguage = true
                let codes = VNDetectBarcodesRequest()
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                try? handler.perform([text, codes])
                let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                let payloads = (codes.results ?? []).compactMap { $0.payloadStringValue }
                var parts: [String] = []
                if !lines.isEmpty {
                    parts.append(lines.joined(separator: keepLineBreaks ? "\n" : " "))
                }
                for payload in payloads where !parts.contains(payload) {
                    parts.append(payload)
                }
                continuation.resume(returning: parts.joined(separator: "\n"))
            }
        }
    }
}

@MainActor
enum Toast {
    private static var panel: NSPanel?
    private static var dismissal: DispatchWorkItem?

    static func show(_ message: String, force: Bool = false, duration: TimeInterval = 2.2) {
        guard force || Prefs.showToasts else { return }
        dismissal?.cancel()
        panel?.orderOut(nil)

        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingMiddle
        label.sizeToFit()
        let width = min(label.frame.width, 520) + 32
        let height = label.frame.height + 20

        let background = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        background.material = .hudWindow
        background.state = .active
        background.blendingMode = .behindWindow
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true
        label.frame = CGRect(x: 16, y: 10, width: width - 32, height: label.frame.height)
        background.addSubview(label)

        let toast = NSPanel(contentRect: background.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        toast.level = .statusBar
        toast.isOpaque = false
        toast.backgroundColor = .clear
        toast.hasShadow = true
        toast.hidesOnDeactivate = false
        toast.ignoresMouseEvents = true
        toast.isReleasedWhenClosed = false
        toast.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        toast.contentView = background

        let visible = (NSScreen.underMouse ?? NSScreen.main)?.visibleFrame ?? .zero
        toast.setFrameOrigin(CGPoint(x: visible.midX - width / 2, y: visible.maxY - height - 60))
        toast.orderFrontRegardless()
        panel = toast

        let work = DispatchWorkItem {
            Task { @MainActor in
                toast.orderOut(nil)
                if panel === toast { panel = nil }
            }
        }
        dismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

@MainActor
final class History {
    static let shared = History()

    private(set) var documents: [EditorDocument] = []
    private(set) var index = -1

    var current: EditorDocument? {
        documents.indices.contains(index) ? documents[index] : nil
    }

    var hasPrevious: Bool { index > 0 }
    var hasNext: Bool { index >= 0 && index < documents.count - 1 }

    func push(_ document: EditorDocument) {
        documents.append(document)
        if documents.count > 20 { documents.removeFirst() }
        index = documents.count - 1
    }

    func select(_ document: EditorDocument) {
        if let found = documents.firstIndex(where: { $0 === document }) {
            index = found
        } else {
            push(document)
        }
    }

    func previous() -> EditorDocument? {
        guard hasPrevious else { return nil }
        index -= 1
        return documents[index]
    }

    func next() -> EditorDocument? {
        guard hasNext else { return nil }
        index += 1
        return documents[index]
    }
}
