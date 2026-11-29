// Draws the ClipStack app icon at every size the asset catalog needs.
// Usage: swift Scripts/make-icon.swift [output .appiconset directory]
//
// The icon is drawn as vectors at each size (no scaling of a bitmap), so small sizes stay sharp.
// Motif: a stack of clipboard cards on a blue squircle; the front card holds an accent bar
// and two text lines. Layout follows the macOS grid: an 824 pt body on a 1024 pt canvas.
import AppKit
import CoreGraphics

let outputDirectory = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "ClipStack/Resources/Assets.xcassets/AppIcon.appiconset"

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func roundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(in context: CGContext, size: CGFloat) {
    let scale = size / 1024
    context.scaleBy(x: scale, y: scale)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // Body with the standard macOS drop shadow.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = roundedRect(body, radius: 185)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.30))
    context.addPath(bodyPath)
    context.setFillColor(color(0x3A55E0))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bodyPath)
    context.clip()
    let background = CGGradient(
        colorsSpace: space, colors: [color(0x6C9BFF), color(0x4A6CF6), color(0x2F3FC8)] as CFArray,
        locations: [0, 0.55, 1])!
    context.drawLinearGradient(
        background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Soft light from the top.
    let glow = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    context.drawRadialGradient(
        glow, startCenter: CGPoint(x: 380, y: 900), startRadius: 0, endCenter: CGPoint(x: 380, y: 900), endRadius: 620,
        options: [])
    context.restoreGState()

    // The stack: two cards behind, one in front.
    let cardWidth: CGFloat = 540
    let cardHeight: CGFloat = 400
    let center = CGPoint(x: 512, y: 470)
    let layers: [(dy: CGFloat, scale: CGFloat, alpha: CGFloat)] = [(150, 0.80, 0.35), (78, 0.90, 0.6)]
    for layer in layers {
        let width = cardWidth * layer.scale
        let height = cardHeight * layer.scale
        let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2 + layer.dy, width: width, height: height)
        context.addPath(roundedRect(rect, radius: 46 * layer.scale))
        context.setFillColor(color(0xFFFFFF, layer.alpha))
        context.fillPath()
    }

    let front = CGRect(x: center.x - cardWidth / 2, y: center.y - cardHeight / 2, width: cardWidth, height: cardHeight)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: color(0x101A66, 0.45))
    context.addPath(roundedRect(front, radius: 50))
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    // Card content: accent bar and two text lines; bold enough to read at 32 px.
    let inset: CGFloat = 62
    let bar = CGRect(x: front.minX + inset, y: front.maxY - inset - 58, width: 250, height: 58)
    context.addPath(roundedRect(bar, radius: 29))
    context.setFillColor(color(0x4A6CF6))
    context.fillPath()
    let lines: [(y: CGFloat, width: CGFloat)] = [(front.minY + 182, 416), (front.minY + inset + 18, 300)]
    for line in lines {
        context.addPath(roundedRect(CGRect(x: front.minX + inset, y: line.y, width: line.width, height: 44), radius: 22))
        context.setFillColor(color(0xC9D1E6))
        context.fillPath()
    }
}

func render(pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.setShouldAntialias(true)
    drawIcon(in: context, size: CGFloat(pixels))
    let representation = NSBitmapImageRep(cgImage: context.makeImage()!)
    return representation.representation(using: .png, properties: [:])!
}

let entries: [(size: Int, scale: Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
]
var images: [String] = []
for entry in entries {
    let pixels = entry.size * entry.scale
    let name = "icon_\(entry.size)x\(entry.size)\(entry.scale == 2 ? "@2x" : "").png"
    let url = URL(fileURLWithPath: outputDirectory).appendingPathComponent(name)
    try render(pixels: pixels).write(to: url)
    images.append(
        #"    { "filename" : "\#(name)", "idiom" : "mac", "scale" : "\#(entry.scale)x", "size" : "\#(entry.size)x\#(entry.size)" }"#
    )
}
let contents = "{\n  \"images\" : [\n" + images.joined(separator: ",\n") + "\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
try contents.write(
    to: URL(fileURLWithPath: outputDirectory).appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
print("Wrote \(entries.count) icon images to \(outputDirectory)")
