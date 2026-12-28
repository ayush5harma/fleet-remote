// Draws the app icon: a terminal card at its prompt, with a second card turned
// behind it. Redrawn from the owner's picture, whose coordinates (512 x 450,
// y down) and colours are kept below. Run as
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

// The tile.
context.drawLinearGradient(
    gradient(dark ? [(0, color(0x16211F)), (1, color(0x070C0B))] : [(0, color(0xFCFDFD)), (1, color(0xEAF1EF))]),
    start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: pastEnds)

// From here on in the picture's own coordinates, its cards centred on the tile.
context.translateBy(x: side / 2, y: side / 2)
context.scaleBy(x: 2.1, y: -2.1)
context.translateBy(x: -242, y: -210)

func card(_ width: Double, _ height: Double, radius: Double, turned degrees: Double) -> CGPath {
    var turn = CGAffineTransform(translationX: 242, y: 210).rotated(by: degrees * .pi / 180)
    return CGPath(
        roundedRect: CGRect(x: -width / 2, y: -height / 2, width: width, height: height),
        cornerWidth: radius, cornerHeight: radius, transform: &turn)
}
let front = card(370, 286, radius: 42, turned: 0)
let back = card(334, 326, radius: 56, turned: -8.7)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -14), blur: 44, color: color(0x03201A, dark ? 0.7 : 0.28))
context.addPath(back)
context.setFillColor(color(0x4BCA70))
context.fillPath()
context.restoreGState()

// The card behind: green above, running from green to sky blue below.
context.saveGState()
context.addPath(back)
context.clip()
context.clip(to: CGRect(x: 0, y: 0, width: 512, height: 210))
context.drawLinearGradient(
    gradient([(0, color(0x5ACD7B)), (1, color(0x4ACA6F))]),
    start: CGPoint(x: 150, y: 55), end: CGPoint(x: 330, y: 55), options: pastEnds)
context.restoreGState()
context.saveGState()
context.addPath(back)
context.clip()
context.clip(to: CGRect(x: 0, y: 210, width: 512, height: 240))
context.drawLinearGradient(
    gradient([(0, color(0x15AE6E)), (0.17, color(0x1DB87C)), (0.42, color(0x49BEAB)), (0.7, color(0x66C8DA)), (0.85, color(0x80CDF4)), (1, color(0x9AD3F6))]),
    start: CGPoint(x: 115, y: 360), end: CGPoint(x: 340, y: 360), options: pastEnds)
context.restoreGState()

// The front card is dark glass: bright where the card behind lies under it,
// near black in the two slivers where it does not.
context.saveGState()
context.addPath(front)
context.clip()
context.drawLinearGradient(
    gradient([(0, color(0x0F2C28)), (1, color(0x0B3029))]),
    start: CGPoint(x: 242, y: 67), end: CGPoint(x: 242, y: 353), options: pastEnds)
context.setShadow(offset: .zero, blur: 14, color: color(0x0E5240, 0.9))
context.addPath(back)
context.setFillColor(color(0x0D4638))
context.fillPath()
context.setShadow(offset: .zero, blur: 0, color: nil)
context.addPath(back)
context.clip()
context.drawLinearGradient(
    gradient([(0, color(0x0F2F2A)), (0.25, color(0x0E3B32)), (0.55, color(0x0C5A46)), (0.83, color(0x107954)), (1, color(0x0B8559))]),
    start: CGPoint(x: 242, y: 72), end: CGPoint(x: 242, y: 345), options: pastEnds)
context.restoreGState()

// The prompt.
context.setLineCap(.round)
context.setLineJoin(.round)
context.setStrokeColor(color(0xFCFCFC))
context.setLineWidth(25)
context.addLines(between: [CGPoint(x: 129, y: 128), CGPoint(x: 192, y: 162), CGPoint(x: 129, y: 196)])
context.strokePath()
context.setLineWidth(27)
context.addLines(between: [CGPoint(x: 221, y: 223), CGPoint(x: 297, y: 223)])
context.strokePath()

let image = NSBitmapImageRep(cgImage: context.makeImage()!)
try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
