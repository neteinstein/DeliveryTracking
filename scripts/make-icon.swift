// Draws the app icon, a parcel on a rounded tile, and writes Support/AppIcon.icns.
//
//   swift scripts/make-icon.swift
//
// Run from the repository's root. Only needed when the icon changes: the result is committed.
import AppKit

/// The icon at `size` pixels: macOS's rounded tile with its margin, a warm gradient, and the
/// parcel glyph in white.
func icon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    let side = CGFloat(size)
    // Apple's grid: the tile is 824 of 1024 points, with a 185-point corner.
    let tile = NSRect(x: side * 100 / 1024, y: side * 100 / 1024, width: side * 824 / 1024, height: side * 824 / 1024)
    let shape = NSBezierPath(roundedRect: tile, xRadius: side * 185 / 1024, yRadius: side * 185 / 1024)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = side * 0.022
    shadow.shadowOffset = NSSize(width: 0, height: -side * 0.012)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(red: 1.0, green: 0.71, blue: 0.25, alpha: 1),
                        NSColor(red: 0.93, green: 0.42, blue: 0.13, alpha: 1)])!
        .draw(in: shape, angle: -90)

    // A soft light from above, inside the tile.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    let configuration = NSImage.SymbolConfiguration(pointSize: side * 0.44, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    guard let glyph = NSImage(systemSymbolName: "shippingbox.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(configuration) else { fatalError("no parcel symbol on this system") }
    let glyphSize = glyph.size
    let origin = NSPoint(x: tile.midX - glyphSize.width / 2, y: tile.midY - glyphSize.height / 2 - side * 0.004)
    NSGraphicsContext.saveGraphicsState()
    let glyphShadow = NSShadow()
    glyphShadow.shadowColor = NSColor(red: 0.45, green: 0.16, blue: 0, alpha: 0.35)
    glyphShadow.shadowBlurRadius = side * 0.02
    glyphShadow.shadowOffset = NSSize(width: 0, height: -side * 0.01)
    glyphShadow.set()
    glyph.draw(in: NSRect(origin: origin, size: glyphSize))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fileManager = FileManager.default
let iconset = fileManager.temporaryDirectory.appendingPathComponent("DeliveryHub-\(ProcessInfo.processInfo.processIdentifier).iconset")
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: iconset) }

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        let data = icon(size: points * scale).representation(using: .png, properties: [:])!
        try data.write(to: iconset.appendingPathComponent(name))
    }
}

let output = URL(fileURLWithPath: "Support/AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(output.path)")
