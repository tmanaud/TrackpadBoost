// Builds AppIcon.icns from the mark in Sources/Glyph.swift.
// Run by build.sh, copied as main.swift (top-level code) and built with Sources/Glyph.swift.
import AppKit

let out = CommandLine.arguments[1]
// Work folder, given by build.sh (removed by it), else in the temp directory.
let set = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2])
    : URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    // macOS icon grid: 824/1024 body, centred.
    let body = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.805, height: s * 0.805)
    let shape = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(colors: [NSColor(red: 0.663, green: 0.784, blue: 0.722, alpha: 1), NSColor(red: 0.373, green: 0.604, blue: 0.557, alpha: 1),
                        Glyph.teal])!.draw(in: shape, angle: -60)
    Glyph.draw(in: body.insetBy(dx: s * 0.16, dy: s * 0.16), color: .white)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! png(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try! png(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out]
try! p.run(); p.waitUntilExit()
exit(p.terminationStatus)
