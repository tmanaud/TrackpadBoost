// Renders the menu bar panel off-screen, with sample devices, for the README.
// Built with -D PREVIEW, so nothing is ever written to a real device:
//   swiftc -parse-as-library -D PREVIEW -target arm64-apple-macos14 \
//     -F /System/Library/PrivateFrameworks -framework MultitouchSupport \
//     Sources/*.swift tools/renderpanel.swift -o /tmp/renderpanel
//   /tmp/renderpanel /tmp/panel   # writes /tmp/panel-light.png and /tmp/panel-dark.png
// The light one, under a capture of the menu bar strip, is docs/menubar.png.
import AppKit
import SwiftUI

@main
struct RenderPanel {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "panel"
        let c = Controller()
        c.previewPermission(true)
        c.previewPads([
            PadInfo(name: "Apple Internal Keyboard / Trackpad", builtIn: true, transport: "", mouse: false, connected: true),
            PadInfo(name: "MX Master 3S", builtIn: false, transport: "Bluetooth", mouse: true, connected: true),
        ])
        var mac = PadConfig()
        mac.speed = 2; mac.horizontal = true; mac.horizontalRatio = 2 // ↔ ×4, ↕ ×2
        c.configs = ["Apple Internal Keyboard / Trackpad": mac]
        var mouse = PadConfig()
        mouse.speed = 1.5
        c.configs["mouse:MX Master 3S"] = mouse
        for (scheme, suffix) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            let bg = scheme == .light ? Color(white: 0.93) : Color(white: 0.17)
            let view = MenuView(c: c)
                .background(bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: view)
            r.scale = 2
            guard let img = r.cgImage else { fatalError("render failed") }
            let rep = NSBitmapImageRep(cgImage: img)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)-\(suffix).png"))
        }
        c.shutdown()
    }
}
