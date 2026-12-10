import AppKit
import ScreenCaptureKit

struct Shot {
    let image: CGImage
    let scale: CGFloat
}

@MainActor
enum ScreenCapturer {
    static func canCapture() async -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        return (try? await shareable()) != nil
    }

    private static func shareable() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    private static func capture(display: SCDisplay, content: SCShareableContent, excludingSelf: Bool) async throws -> Shot {
        let filter: SCContentFilter
        if excludingSelf, let me = content.applications.first(where: { $0.processID == getpid() }) {
            filter = SCContentFilter(display: display, excludingApplications: [me], exceptingWindows: [])
        } else {
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * scale).rounded())
        config.height = Int((filter.contentRect.height * scale).rounded())
        config.showsCursor = false
        config.captureResolution = .best
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Shot(image: image, scale: scale)
    }

    static func captureScreen(_ screen: NSScreen, excludingSelf: Bool = false) async -> Shot? {
        guard let id = screen.displayID,
              let content = try? await shareable(),
              let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        return try? await capture(display: display, content: content, excludingSelf: excludingSelf)
    }

    static func captureAllScreens() async -> [CGDirectDisplayID: Shot] {
        guard let content = try? await shareable() else { return [:] }
        var result: [CGDirectDisplayID: Shot] = [:]
        for display in content.displays {
            if let shot = try? await capture(display: display, content: content, excludingSelf: false) {
                result[display.displayID] = shot
            }
        }
        return result
    }

    static func crop(_ shot: Shot, rect: CGRect, on screen: NSScreen) -> Shot? {
        let frame = screen.frame
        let pixels = CGRect(
            x: (rect.minX - frame.minX) * shot.scale,
            y: (frame.maxY - rect.maxY) * shot.scale,
            width: rect.width * shot.scale,
            height: rect.height * shot.scale
        ).integral
        guard let image = shot.image.cropping(to: pixels) else { return nil }
        return Shot(image: image, scale: shot.scale)
    }

    static func captureRect(_ rect: CGRect, on screen: NSScreen, excludingSelf: Bool = false) async -> Shot? {
        guard let shot = await captureScreen(screen, excludingSelf: excludingSelf) else { return nil }
        return crop(shot, rect: rect, on: screen)
    }

    static func captureWindow(id: CGWindowID) async -> Shot? {
        guard let content = try? await shareable(),
              let window = content.windows.first(where: { $0.windowID == id }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((window.frame.width * scale).rounded())
        config.height = Int((window.frame.height * scale).rounded())
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = false
        config.captureResolution = .best
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        return Shot(image: image, scale: scale)
    }

    static func decorateWindow(_ shot: Shot, screen: NSScreen?) -> Shot {
        let mode = Prefs.windowBackground
        if mode == .trim { return shot }
        let scale = shot.scale
        let width = CGFloat(shot.image.width)
        let height = CGFloat(shot.image.height)
        var padX = 56 * scale
        var padTop = 40 * scale
        var padBottom = 72 * scale
        if mode != .transparent {
            let pad = max(64 * scale, max(width, height) * 0.07)
            padX = pad
            padTop = pad
            padBottom = pad
        }
        let canvasWidth = Int(width + padX * 2)
        let canvasHeight = Int(height + padTop + padBottom)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: canvasWidth, height: canvasHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return shot }
        let full = CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight)
        if mode == .solid {
            ctx.setFillColor(Prefs.solidColor.cgColor)
            ctx.fill(full)
        } else if mode == .wallpaper {
            drawWallpaper(in: ctx, rect: full, screen: screen)
        }
        ctx.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 36 * scale, color: CGColor(gray: 0, alpha: 0.5))
        ctx.draw(shot.image, in: CGRect(x: padX, y: padBottom, width: width, height: height))
        guard let output = ctx.makeImage() else { return shot }
        return Shot(image: output, scale: scale)
    }

    private static func drawWallpaper(in ctx: CGContext, rect: CGRect, screen: NSScreen?) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        if let screen = screen ?? NSScreen.main,
           let url = NSWorkspace.shared.desktopImageURL(for: screen),
           let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let wallpaper = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            let ratio = max(rect.width / CGFloat(wallpaper.width), rect.height / CGFloat(wallpaper.height))
            let size = CGSize(width: CGFloat(wallpaper.width) * ratio, height: CGFloat(wallpaper.height) * ratio)
            ctx.saveGState()
            ctx.clip(to: rect)
            ctx.draw(wallpaper, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            ctx.restoreGState()
            return
        }
        let colors = [CGColor(red: 0.16, green: 0.25, blue: 0.55, alpha: 1), CGColor(red: 0.36, green: 0.62, blue: 0.95, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY), options: [])
        }
    }
}
