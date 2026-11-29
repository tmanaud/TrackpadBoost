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
///
/// The tap runs on its own thread (`TapThread`), not the main one: while it
/// exists every pointer move waits for its callback, so a busy main thread
/// (a rescan, SwiftUI) must not freeze the cursor. `lock` guards the state
/// shared between the two threads.
final class AxisTap {
    private let lock = NSLock()
    private var _yScales: [UInt64: Double] = [:]
    /// Vertical scale per trackpad registry ID.
    var yScales: [UInt64: Double] {
        get { lock.lock(); defer { lock.unlock() }; return _yScales }
        set { lock.lock(); _yScales = newValue; lock.unlock() }
    }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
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
        if isPreview { return true } // off-screen panel render: never tap real events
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
        refreshDisplays()
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)!
        lock.lock(); tap = t; source = src; lock.unlock()
        CFRunLoopAddSource(TapThread.shared.runLoop, src, .commonModes)
        CFRunLoopWakeUp(TapThread.shared.runLoop)
        CGEvent.tapEnable(tap: t, enable: true)
        return CGEvent.tapIsEnabled(tap: t)
    }

    func stop() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t, enable: false)
        if let src = source { CFRunLoopRemoveSource(TapThread.shared.runLoop, src, .commonModes) }
        CFMachPortInvalidate(t)
        lock.lock()
        tap = nil
        source = nil
        lastSet = nil
        dyRemainder = 0
        lock.unlock()
    }

    func refreshDisplays() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return }
        let bounds = ids.prefix(Int(n)).map { CGDisplayBounds($0) }
        lock.lock(); displays = bounds; lock.unlock()
    }

    /// Runs on the tap thread.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> CGEvent {
        lock.lock(); defer { lock.unlock() }
        if type == .tapDisabledByTimeout {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: true) }
            return event
        }
        // Disabled by user input (secure input): left off; `start` turns it
        // back on at the next rescan if it is still wanted.
        if type == .tapDisabledByUserInput { return event }
        guard let id = TouchActivity.activeDevice(), let yScale = _yScales[id], yScale != 1 else {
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

/// A thread that only runs a run loop, for the event tap.
private final class TapThread: Thread {
    static let shared: TapThread = {
        let t = TapThread()
        t.name = "AxisTap"
        t.qualityOfService = .userInteractive
        t.start()
        t.ready.wait()
        return t
    }()

    private let ready = DispatchSemaphore(value: 0)
    private(set) var runLoop: CFRunLoop!

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // A run loop with no source returns at once: keep an empty one in it.
        var ctx = CFRunLoopSourceContext()
        CFRunLoopAddSource(runLoop, CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &ctx), .commonModes)
        ready.signal()
        while true { CFRunLoopRun() }
    }
}

private func axisTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    let me = Unmanaged<AxisTap>.fromOpaque(info).takeUnretainedValue()
    return Unmanaged.passUnretained(me.handle(type, event))
}
