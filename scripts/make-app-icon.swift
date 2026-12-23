// Draws the app icon from the shape in Sources/Tendedero/HeybeIcon.swift.
// Usage: make-icon output.png
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@main enum MakeAppIcon {
    static func main() {
        let size = 1024, space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, 1])! }
        // The macOS icon grid: an 824-point tile centered in 1024 points.
        let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil))
        context.clip()
        let shade = CGGradient(colorsSpace: space, colors: [color(0.17, 0.18, 0.21), color(0.09, 0.10, 0.12)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(shade, start: CGPoint(x: 512, y: tile.maxY), end: CGPoint(x: 512, y: tile.minY), options: [])
        let side: CGFloat = 580
        context.translateBy(x: 512 - side / 2, y: 512 - side / 2)
        context.scaleBy(x: side / 100, y: side / 100)
        context.addPath(HeybeIcon.filled)
        context.setFillColor(color(0.95, 0.91, 0.83))
        context.fillPath()
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else { exit(1) }
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        if !CGImageDestinationFinalize(destination) { exit(1) }
    }
}
