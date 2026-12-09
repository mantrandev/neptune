import AppKit

let output = CommandLine.arguments[1]
let side = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let space = CGColorSpaceCreateDeviceRGB()

let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.clip()

let sky = CGGradient(colorsSpace: space, colors: [
    CGColor(red: 0.04, green: 0.06, blue: 0.20, alpha: 1),
    CGColor(red: 0.10, green: 0.20, blue: 0.52, alpha: 1)
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(sky, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])

let radius: CGFloat = 200
let ringWidth: CGFloat = 330
let ringHeight: CGFloat = 92
let ringStroke: CGFloat = 24
let ringRect = CGRect(x: -ringWidth, y: -ringHeight, width: ringWidth * 2, height: ringHeight * 2)

ctx.translateBy(x: 512, y: 512)
ctx.rotate(by: -0.36)

func strokeRing(upperHalf: Bool) {
    ctx.saveGState()
    ctx.clip(to: CGRect(x: -600, y: upperHalf ? 0 : -600, width: 1200, height: 600))
    ctx.setStrokeColor(CGColor(red: 0.80, green: 0.92, blue: 1, alpha: 1))
    ctx.setLineWidth(ringStroke)
    ctx.strokeEllipse(in: ringRect)
    ctx.restoreGState()
}

strokeRing(upperHalf: true)

ctx.saveGState()
ctx.addEllipse(in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
ctx.clip()
let planet = CGGradient(colorsSpace: space, colors: [
    CGColor(red: 0.50, green: 0.84, blue: 1.0, alpha: 1),
    CGColor(red: 0.22, green: 0.47, blue: 0.97, alpha: 1),
    CGColor(red: 0.10, green: 0.20, blue: 0.66, alpha: 1)
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawRadialGradient(
    planet, startCenter: CGPoint(x: -70, y: 85), startRadius: 0,
    endCenter: .zero, endRadius: radius * 1.2,
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.09))
ctx.fill(CGRect(x: -radius, y: 58, width: radius * 2, height: 30))
ctx.fill(CGRect(x: -radius, y: -122, width: radius * 2, height: 20))
ctx.clip(to: CGRect(x: -600, y: -600, width: 1200, height: 600))
ctx.setStrokeColor(CGColor(red: 0.03, green: 0.07, blue: 0.30, alpha: 0.35))
ctx.setLineWidth(ringStroke)
ctx.strokeEllipse(in: ringRect.offsetBy(dx: 0, dy: -18))
ctx.restoreGState()

strokeRing(upperHalf: false)

NSGraphicsContext.current = nil
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
