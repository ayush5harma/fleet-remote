// Draws the app icon: a grid of four panes with one lit, the pane that waits
// for you, and a signal arc leaving it. Run as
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
let background = dark ? [color(0x10181C), color(0x05090B)] : [color(0x0E6F78), color(0x07363F)]
context.drawLinearGradient(
    CGGradient(colorsSpace: space, colors: background as CFArray, locations: [0, 1])!,
    start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])

let pane = 270.0, gap = 44.0, left = 220.0, bottom = 190.0
for row in 0..<2 {
    for column in 0..<2 {
        let lit = row == 1 && column == 1
        let frame = CGRect(
            x: left + Double(column) * (pane + gap), y: bottom + Double(row) * (pane + gap), width: pane, height: pane)
        context.addPath(CGPath(roundedRect: frame, cornerWidth: 58, cornerHeight: 58, transform: nil))
        context.setFillColor(lit ? color(0xFFC857) : color(0xFFFFFF, dark ? 0.16 : 0.24))
        context.fillPath()
    }
}

// The arcs start at the lit pane's corner and stay inside the icon's mask.
let origin = CGPoint(x: left + 2 * pane + gap - 40, y: bottom + 2 * pane + gap - 40)
context.setLineCap(.round)
context.setLineWidth(38)
for (radius, alpha) in [(118.0, 1.0), (196.0, 0.6)] {
    context.setStrokeColor(color(0xFFC857, alpha))
    context.addArc(center: origin, radius: radius, startAngle: .pi * 0.06, endAngle: .pi * 0.44, clockwise: false)
    context.strokePath()
}

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
