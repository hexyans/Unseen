#!/usr/bin/env swift
// Run swift Scripts/generate-icon.swift after editing Resources/AppIcon.svg.
import AppKit

let files = FileManager.default
let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources")
guard let artwork = NSImage(contentsOf: resources.appendingPathComponent("AppIcon.svg")) else {
    fatalError("Could not load Resources/AppIcon.svg")
}

let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let iconset = temp.appendingPathComponent("AppIcon.iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? files.removeItem(at: temp) }

func render(pixels: Int) -> Data {
    let side = CGFloat(pixels)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    // A single soft shadow keeps the white fur visible on light backgrounds.
    let cg = context.cgContext
    cg.setShadow(offset: CGSize(width: 0, height: -max(0.5, side * 0.008)),
                 blur: max(1.4, side * 0.022), color: CGColor(gray: 0, alpha: 0.30))
    cg.beginTransparencyLayer(auxiliaryInfo: nil)
    artwork.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    cg.endTransparencyLayer()
    return bitmap.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try render(pixels: size * scale).write(to: iconset.appendingPathComponent(name))
    }
}

let output = temp.appendingPathComponent("AppIcon.icns")
let compiler = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                               arguments: ["-c", "icns", iconset.path, "-o", output.path])
compiler.waitUntilExit()
guard compiler.terminationStatus == 0 else { exit(compiler.terminationStatus) }
try Data(contentsOf: output).write(to: resources.appendingPathComponent("AppIcon.icns"), options: .atomic)
