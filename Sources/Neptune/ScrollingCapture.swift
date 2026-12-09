import AppKit

struct RowSignature {
    let hashes: [UInt64]
    let plain: [Bool]

    init?(image: CGImage, scale: CGFloat) {
        let width = image.width
        let height = image.height
        guard width > 8, height > 8, let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = ctx.data else { return nil }
        let pixels = data.bindMemory(to: UInt32.self, capacity: width * height)
        let left = min(width - 2, Int(8 * scale))
        let right = max(left + 1, width - Int(24 * scale))
        var hashes = [UInt64](repeating: 0, count: height)
        var plain = [Bool](repeating: true, count: height)
        for y in 0..<height {
            let row = pixels + y * width
            let first = row[left] & 0x00F8F8F8
            var hash: UInt64 = 1469598103934665603
            var uniform = true
            var x = left
            while x < right {
                let value = row[x] & 0x00F8F8F8
                hash = (hash ^ UInt64(value)) &* 1099511628211
                if value != first { uniform = false }
                x += 2
            }
            hashes[y] = hash
            plain[y] = uniform
        }
        self.hashes = hashes
        self.plain = plain
    }

    func isSame(as other: RowSignature) -> Bool {
        guard hashes.count == other.hashes.count else { return false }
        var equal = 0
        for index in 0..<hashes.count where hashes[index] == other.hashes[index] { equal += 1 }
        return Double(equal) >= Double(hashes.count) * 0.985
    }

    func shift(to later: RowSignature) -> Int? {
        let height = hashes.count
        guard height == later.hashes.count, height > 40 else { return nil }
        let minimumOverlap = max(24, height / 10)
        var best: (offset: Int, score: Double)?
        var offset = 1
        while offset <= height - minimumOverlap {
            var compared = 0
            var matched = 0
            var index = 0
            let limit = height - offset
            while index < limit {
                if !later.plain[index] || !plain[index + offset] {
                    compared += 1
                    if later.hashes[index] == hashes[index + offset] { matched += 1 }
                }
                index += 1
            }
            if compared >= 16 {
                let score = Double(matched) / Double(compared)
                if score > (best?.score ?? 0) + 0.02 { best = (offset, score) }
            }
            offset += 1
        }
        guard let best, best.score >= 0.6 else { return nil }
        return best.offset
    }
}

@MainActor
final class ScrollingCapture {
    private var stopped = false
    private var hud: NSPanel?
    private var escapeToken: Int?
    private var stopHandler: CloseHandler?

    static func run(rect: CGRect, screen: NSScreen, upward: Bool) async -> Shot? {
        let session = ScrollingCapture()
        return await session.capture(rect: rect, screen: screen, upward: upward)
    }

    private func showHUD(near rect: CGRect, screen: NSScreen) {
        let label = NSTextField(labelWithString: "Scrolling capture…  Esc to finish")
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let handler = CloseHandler { [weak self] in self?.stopped = true }
        stopHandler = handler
        let button = NSButton(title: "Done", target: handler, action: #selector(CloseHandler.fire))
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.sizeToFit()

        let width = label.frame.width + button.frame.width + 44
        let height: CGFloat = 36
        let background = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 9
        background.layer?.masksToBounds = true
        label.frame.origin = CGPoint(x: 14, y: (height - label.frame.height) / 2)
        button.frame.origin = CGPoint(x: width - button.frame.width - 12, y: (height - button.frame.height) / 2)
        background.addSubview(label)
        background.addSubview(button)

        let panel = NSPanel(contentRect: background.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = background

        let visible = screen.visibleFrame
        var origin = CGPoint(x: rect.midX - width / 2, y: rect.minY - height - 10)
        if origin.y < visible.minY + 4 { origin.y = rect.maxY + 10 }
        if origin.y + height > visible.maxY { origin.y = visible.maxY - height - 4 }
        origin.x = min(max(visible.minX + 4, origin.x), visible.maxX - width - 4)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        hud = panel
    }

    private func cleanup() {
        if let escapeToken { HotkeyManager.shared.unregisterTemporary(escapeToken) }
        escapeToken = nil
        hud?.orderOut(nil)
        hud = nil
    }

    private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func frame(_ rect: CGRect, _ screen: NSScreen) async -> (shot: Shot, rows: RowSignature)? {
        guard let shot = await ScreenCapturer.captureRect(rect, on: screen, excludingSelf: true),
              let rows = RowSignature(image: shot.image, scale: shot.scale) else { return nil }
        return (shot, rows)
    }

    private func capture(rect: CGRect, screen: NSScreen, upward: Bool) async -> Shot? {
        showHUD(near: rect, screen: screen)
        escapeToken = HotkeyManager.shared.registerTemporary(keyCode: 53) { [weak self] in self?.stopped = true }
        defer { cleanup() }

        let center = CGPoint(x: rect.midX, y: NSScreen.primaryHeight - rect.midY)
        CGWarpMouseCursorPosition(center)
        CGAssociateMouseAndMouseCursorPosition(1)
        await pause(0.25)

        guard var previous = await frame(rect, screen) else { return nil }
        let scale = previous.shot.scale
        let width = previous.shot.image.width
        let frameHeight = previous.shot.image.height
        var strips: [CGImage] = [previous.shot.image]
        var total = frameHeight
        let maxHeight = Prefs.scrollMaxHeight
        let speed = Prefs.scrollSpeed
        let delay = 0.6 - 0.42 * speed
        let amount = Int32(max(40, rect.height * (0.3 + 0.25 * speed)))
        var idle = 0

        while !stopped, total < maxHeight {
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: upward ? amount : -amount, wheel2: 0, wheel3: 0
            )
            event?.location = center
            event?.post(tap: .cghidEventTap)
            await pause(delay)
            guard let current = await frame(rect, screen), current.shot.image.height == frameHeight else { break }
            if current.rows.isSame(as: previous.rows) {
                idle += 1
                if idle >= 2 { break }
                continue
            }
            idle = 0
            let offset = upward ? current.rows.shift(to: previous.rows) : previous.rows.shift(to: current.rows)
            guard let offset else {
                Toast.show("Scrolling capture stopped: could not match frames", force: true)
                break
            }
            let stripRect = upward
                ? CGRect(x: 0, y: 0, width: width, height: offset)
                : CGRect(x: 0, y: frameHeight - offset, width: width, height: offset)
            guard let strip = current.shot.image.cropping(to: stripRect) else { break }
            if upward {
                strips.insert(strip, at: 0)
            } else {
                strips.append(strip)
            }
            total += offset
            previous = current
        }

        if total >= maxHeight { Toast.show("Reached max height \(maxHeight) px") }

        let space = previous.shot.image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let context = CGContext(data: nil, width: width, height: total, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
            ?? CGContext(data: nil, width: width, height: total, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)
        guard let ctx = context else { return nil }
        var top = 0
        for strip in strips {
            ctx.draw(strip, in: CGRect(x: 0, y: total - top - strip.height, width: width, height: strip.height))
            top += strip.height
        }
        guard let image = ctx.makeImage() else { return nil }
        return Shot(image: image, scale: scale)
    }
}
