// Generates the ClipDeck app icon (Resources/AppIcon.icns).
//
//   swift scripts/make-icon.swift Resources/AppIcon.icns
//
// Draws a 1024px master with AppKit, downsamples it with CoreGraphics into an
// .iconset, and hands that to iconutil. Requires no external assets.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    fputs("usage: make-icon.swift <output.icns>\n", stderr)
    exit(1)
}
let outputURL = URL(fileURLWithPath: arguments[1])
let fileManager = FileManager.default

// MARK: - Drawing

func drawMaster(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let context = NSGraphicsContext.current?.cgContext else {
        image.unlockFocus()
        return image
    }

    context.clear(CGRect(x: 0, y: 0, width: size, height: size))

    // macOS icon grid: the artwork sits inside ~80% of the canvas.
    let inset = size * 0.10
    let body = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = body.width * 0.224
    let shape = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

    if let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.20, green: 0.30, blue: 0.88, alpha: 1),
        ending: NSColor(calibratedRed: 0.58, green: 0.30, blue: 0.94, alpha: 1)
    ) {
        gradient.draw(in: shape, angle: -70)
    }

    // Soft top highlight so the tile does not look flat (fades out toward the middle).
    context.saveGState()
    shape.addClip()
    let highlight = NSGradient(
        colors: [NSColor.white.withAlphaComponent(0.0), NSColor.white.withAlphaComponent(0.0), NSColor.white.withAlphaComponent(0.16)]
    )
    highlight?.draw(from: NSPoint(x: body.midX, y: body.midY), to: NSPoint(x: body.midX, y: body.maxY), options: [])
    context.restoreGState()

    // White SF Symbol glyph.
    let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.42, weight: .medium)
    if let symbol = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) {
        let glyphBounds = CGRect(origin: .zero, size: symbol.size)
        let tinted = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            NSColor.white.set()
            rect.fill(using: .sourceIn)
            return true
        }
        let origin = NSPoint(x: body.midX - glyphBounds.midX, y: body.midY - glyphBounds.midY)
        tinted.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
    }

    image.unlockFocus()
    return image
}

func writePNG(from image: CGImage, maxPixelSize: Int, to url: URL) throws {
    let ratio = CGFloat(maxPixelSize) / CGFloat(max(image.width, image.height))
    let width = max(1, Int((CGFloat(image.width) * ratio).rounded()))
    let height = max(1, Int((CGFloat(image.height) * ratio).rounded()))
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let scaled = context.makeImage() else { return }
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return }
    CGImageDestinationAddImage(destination, scaled, nil)
    CGImageDestinationFinalize(destination)
}

// MARK: - Main

var masterRect = CGRect(origin: .zero, size: CGSize(width: 1024, height: 1024))
guard let master = drawMaster(size: 1024).cgImage(forProposedRect: &masterRect, context: nil, hints: nil) else {
    fputs("could not render master icon\n", stderr)
    exit(1)
}

let iconset = fileManager.temporaryDirectory.appending(path: "ClipDeck.iconset")
try? fileManager.removeItem(at: iconset)
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for variant in variants {
    try writePNG(from: master, maxPixelSize: variant.pixels, to: iconset.appending(path: "\(variant.name).png"))
}

try fileManager.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try? fileManager.removeItem(at: outputURL)

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()
try? fileManager.removeItem(at: iconset)

guard process.terminationStatus == 0 else {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}
print("✓ wrote \(outputURL.path)")
