import AppKit

/// The TrackpadBoost mark: the pointer arrow with speed lines behind it.
/// Drawn in code so the menu bar glyph, the panel header and the app icon
/// (`tools/makeicon.swift`) stay identical.
enum Glyph {
    static let teal = NSColor(red: 0.235, green: 0.431, blue: 0.443, alpha: 1) // #3C6E71

    /// Draws the mark in `rect` with `color`. `lines: false` draws the pointer
    /// alone (the paused state).
    static func draw(in rect: NSRect, color: NSColor, lines: Bool = true) {
        let s = min(rect.width, rect.height)
        let o = NSPoint(x: rect.midX - s / 2, y: rect.midY - s / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: o.x + x * s, y: o.y + y * s) }
        color.set()
        let arrow = NSBezierPath()
        let pts: [(CGFloat, CGFloat)] = [(0.44, 0.9), (0.44, 0.22), (0.6, 0.37), (0.7, 0.12), (0.8, 0.17), (0.7, 0.41), (0.92, 0.41)]
        arrow.move(to: p(pts[0].0, pts[0].1))
        pts.dropFirst().forEach { arrow.line(to: p($0.0, $0.1)) }
        arrow.close()
        arrow.lineJoinStyle = .round
        arrow.lineWidth = s * 0.03
        arrow.fill()
        arrow.stroke()
        guard lines else { return }
        color.withAlphaComponent(color.alphaComponent * 0.8).set()
        for (y, x0) in [(0.72, 0.16), (0.56, 0.06), (0.4, 0.16)] as [(CGFloat, CGFloat)] {
            let l = NSBezierPath()
            l.move(to: p(x0, y)); l.line(to: p(0.34, y))
            l.lineWidth = s * 0.065
            l.lineCapStyle = .round
            l.stroke()
        }
    }

    /// Template image for the menu bar.
    static func menuBar(active: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            draw(in: r, color: active ? .black : NSColor.black.withAlphaComponent(0.45), lines: active)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// The mark in white, for the panel header.
    static func white(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            draw(in: r, color: .white)
            return true
        }
    }
}

/// True in off-screen renders of the panel (built with -D PREVIEW), which
/// must never touch real devices or events.
#if PREVIEW
let isPreview = true
#else
let isPreview = false
#endif
