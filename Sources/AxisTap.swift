import AppKit
import CoreGraphics

/// Event tap that scales the vertical component of pointer motion, so the
/// horizontal axis can run faster than the vertical one.
///
/// The HID multiplier boosts both axes; this tap brings Y back down by the
/// `yScales` entry of the trackpad with fingers on it (see `TouchActivity`).
/// Moves from any other device (a mouse) pass through untouched. It rewrites
/// the location of each move/drag event before the window server positions
/// the cursor. It receives pointer moves and drags only, never key presses.
/// Needs the Accessibility permission.
final class AxisTap {
    /// Vertical scale per trackpad registry ID.
    var yScales: [UInt64: Double] = [:]
    private var tap: CFMachPort?
    /// The cursor position this tap set last: the base of the next move, so a
    /// location clamped at a screen edge is never used as the previous point.
    private var lastSet: CGPoint?
    /// Fraction of a vertical delta not delivered yet (deltas are integers).
    private var dyRemainder = 0.0
    /// Display bounds, refreshed by `refreshDisplays()` (not per event).
    private var displays: [CGRect] = []

    static func hasPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// Makes sure the tap exists and is enabled; returns whether it is.
    @discardableResult
    func start() -> Bool {
        if let t = tap {
            if CGEvent.tapIsEnabled(tap: t) { return true }
            CGEvent.tapEnable(tap: t, enable: true)
            if CGEvent.tapIsEnabled(tap: t) { return true }
            stop() // dead tap: create a new one
        }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: axisTapCallback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = t
        refreshDisplays()
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        return CGEvent.tapIsEnabled(tap: t)
    }

    func stop() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false)
        CFMachPortInvalidate(t)
        tap = nil
        lastSet = nil
        dyRemainder = 0
    }

    func refreshDisplays() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return }
        displays = ids.prefix(Int(n)).map { CGDisplayBounds($0) }
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return event
        }
        guard let id = TouchActivity.activeDevice(), let yScale = yScales[id], yScale != 1 else {
            lastSet = nil
            dyRemainder = 0
            return event
        }
        let loc = event.location
        let dx = event.getDoubleValueField(.mouseEventDeltaX)
        let dy = event.getDoubleValueField(.mouseEventDeltaY)
        // Previous cursor position: ours when it matches this event horizontally
        // (X is never changed here), else where the cursor is now.
        var prev: CGPoint
        if let l = lastSet, abs(loc.x - dx - l.x) < 2 {
            prev = l
        } else {
            prev = CGEvent(source: nil)?.location ?? CGPoint(x: loc.x - dx, y: loc.y - dy)
            dyRemainder = 0
        }
        var p = CGPoint(x: loc.x, y: prev.y + dy * yScale)
        if let b = displays.first(where: { $0.contains(CGPoint(x: loc.x, y: prev.y)) }) ?? displays.first(where: { $0.contains(loc) }) {
            p.y = min(max(p.y, b.minY), b.maxY - 1)
        }
        event.location = p
        // Integer delta for apps that read deltas (games, 3D views): carry the fraction.
        let scaled = dy * yScale + dyRemainder
        let whole = scaled.rounded(.towardZero)
        dyRemainder = scaled - whole
        event.setDoubleValueField(.mouseEventDeltaY, value: whole)
        lastSet = p
        return event
    }
}

private func axisTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    let me = Unmanaged<AxisTap>.fromOpaque(info).takeUnretainedValue()
    return Unmanaged.passUnretained(me.handle(type, event))
}
