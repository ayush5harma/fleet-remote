// Draws the app icon: a glass orb whose dark visor is a terminal at its prompt,
// with a signal leaving it. Run as
//   swift scripts/make-icon.swift OUTPUT.png light|dark [--rounded]
// iOS masks the square itself; --rounded draws the tile for the README.
import AppKit

let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    fputs("usage: make-icon.swift OUTPUT.png light|dark [--rounded]\n", stderr)
    exit(2)
}
let dark = arguments[2] == "dark"
let rounded = arguments.contains("--rounded")
let side = 1024.0

func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    CGColor(
        srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255,
        alpha: alpha)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
// The store and the springboard want no alpha channel in the square version.
let info = rounded ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
let context = CGContext(
    data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: info.rawValue)!

if rounded {
    context.addPath(
        CGPath(
            roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerWidth: 230, cornerHeight: 230, transform: nil))
    context.clip()
}
func gradient(_ stops: [(Double, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map { CGFloat($0.0) })!
}
let pastEnds: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]

context.drawLinearGradient(
    gradient(dark ? [(0, color(0x0B1026)), (1, color(0x04050D))] : [(0, color(0x16307A)), (1, color(0x0A0F33))]),
    start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: pastEnds)

// The signal, behind the orb, inside the icon's mask.
let center = CGPoint(x: 476, y: 476), radius = 356.0
context.setLineCap(.round)
context.setLineWidth(40)
for (distance, stroke) in [(432.0, color(0x7DF3FF)), (512.0, color(0xB86BFF, 0.85))] {
    context.setStrokeColor(stroke)
    context.addArc(center: center, radius: distance, startAngle: .pi * 0.155, endAngle: .pi * 0.345, clockwise: false)
    context.strokePath()
}

// The orb: lit from the left, violet where it turns away.
let orb = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -20), blur: 70, color: color(0x02030F, 0.7))
context.setFillColor(color(0x5A55F0))
context.fillEllipse(in: orb)
context.restoreGState()
context.saveGState()
context.addEllipse(in: orb)
context.clip()
context.drawRadialGradient(
    gradient([(0, color(0x8CF8FF)), (0.34, color(0x63CBFB)), (0.62, color(0x5D7BF7)), (0.84, color(0x8A3BF0)), (1, color(0xB41BE8))]),
    startCenter: CGPoint(x: 300, y: 610), startRadius: 0, endCenter: CGPoint(x: 340, y: 580), endRadius: 660, options: pastEnds)
// A soft highlight high on the glass.
context.translateBy(x: 372, y: 728)
context.rotate(by: .pi * 0.16)
context.scaleBy(x: 1, y: 0.42)
context.drawRadialGradient(
    gradient([(0, color(0xFFFFFF, 0.6)), (1, color(0xFFFFFF, 0))]),
    startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 170, options: [])
context.restoreGState()

// The visor, tilted as if looking up at you, with the prompt on it.
context.saveGState()
context.translateBy(x: 486, y: 432)
context.rotate(by: .pi * 0.055)
let visor = CGRect(x: -262, y: -168, width: 524, height: 336)
let visorPath = CGPath(roundedRect: visor, cornerWidth: 160, cornerHeight: 160, transform: nil)
context.addPath(visorPath)
context.clip()
context.drawLinearGradient(
    gradient([(0, color(0x0A1440)), (0.6, color(0x123A86)), (1, color(0x2F7CC8))]),
    start: CGPoint(x: -120, y: 168), end: CGPoint(x: 120, y: -168), options: pastEnds)
context.addPath(visorPath)
context.setLineWidth(20)
context.setStrokeColor(color(0xBFEBFF, 0.55))
context.strokePath()
context.setLineWidth(46)
context.setLineJoin(.round)
context.setStrokeColor(color(0xFFFFFF))
context.addLines(between: [CGPoint(x: -136, y: 74), CGPoint(x: -52, y: 0), CGPoint(x: -136, y: -74)])
context.strokePath()
context.setStrokeColor(color(0x7DF3FF))
context.addLines(between: [CGPoint(x: 22, y: -74), CGPoint(x: 136, y: -74)])
context.strokePath()
context.restoreGState()

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
