import AppKit
import CoreText

// Run from the repository root: swift scripts/generate-icon.swift
// The family's formula: the app's initial and a dot in its color, on the dark canvas with the warm light.
// iOS gets an opaque, full-bleed variant; the system applies its own corner mask.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent(".build/Financas.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let fontURL = root.appendingPathComponent("Sources/Financas/Fonts/FinancasFraunces-Mark.ttf")
guard CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil) else { fatalError("Não foi possível carregar a fonte.") }

let canvas = NSColor(srgbRed: 11 / 255, green: 11 / 255, blue: 13 / 255, alpha: 1)
let accent = NSColor(srgbRed: 252 / 255, green: 160 / 255, blue: 82 / 255, alpha: 1)
let ink = NSColor(srgbRed: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)

func render(size: Int, fullBleed: Bool = false) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                  bitsPerSample: 8, samplesPerPixel: fullBleed ? 3 : 4, hasAlpha: !fullBleed,
                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let background = fullBleed
        ? NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: 1024))
        : NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 200, yRadius: 200)
    canvas.setFill()
    background.fill()

    NSGraphicsContext.saveGraphicsState()
    background.addClip()
    NSGradient(colors: [accent.withAlphaComponent(0.28), accent.withAlphaComponent(0)])!
        .draw(fromCenter: NSPoint(x: 900, y: 1000), radius: 0, toCenter: NSPoint(x: 900, y: 1000), radius: 760, options: [])
    NSGraphicsContext.restoreGraphicsState()

    let font = NSFont(name: "FinancasFraunces-Mark", size: fullBleed ? 760 : 680)!
    let text = NSMutableAttributedString(string: "f", attributes: [.font: font, .foregroundColor: ink, .kern: -28])
    text.append(NSAttributedString(string: ".", attributes: [.font: font, .foregroundColor: accent]))
    let bounds = text.size()
    text.draw(at: NSPoint(x: 512 - bounds.width / 2, y: 512 - bounds.height / 2 - font.descender * 0.2))

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try render(size: 1024).write(to: root.appendingPathComponent("Resources/AppIcon.png"))
try render(size: 1024, fullBleed: true).write(to: root.appendingPathComponent("iOS/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"))
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else { fatalError("Não foi possível gerar o ícone.") }
