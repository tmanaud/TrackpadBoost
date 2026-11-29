import Foundation
import IOKit

/// Knows which trackpad has fingers on it right now, through the private
/// MultitouchSupport framework. Pointer events (CGEvent) carry no device
/// identity, and the HID event stream does not deliver pointer motion to
/// monitor clients, so this is how the event tap tells the internal trackpad,
/// the Magic Trackpad and a mouse apart.
///
/// A trackpad counts as active only while its latest frame has at least one
/// finger and arrived within `window` seconds: a lifted finger sends a frame
/// with no finger, which ends it at once. Limit: a palm resting on a trackpad
/// while a mouse moves still makes the mouse count as that trackpad.
///
/// Devices are keyed by the registry ID of their multitouch service, which is
/// also the registry ID of the matching `IOHIDServiceClient`. Monitoring runs
/// only while some trackpad has split axes (`sync`), and stops otherwise.
/// Only trackpads are monitored: a Magic Mouse is a multitouch device too, and
/// a hand resting on it would otherwise take over as the active device.
enum TouchActivity {
    private struct Device {
        let ref: AnyObject // keeps the MTDevice alive
        let registryID: UInt64
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var devices: [UInt: Device] = [:] // by MTDevice pointer
    nonisolated(unsafe) private static var touching: [UInt64: Bool] = [:]
    nonisolated(unsafe) private static var lastFrame: [UInt64: TimeInterval] = [:]

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime } // monotonic

    /// Monitors exactly the connected multitouch devices whose registry ID is
    /// in `trackpads`: starts the new ones, stops the others. An empty set
    /// stops everything.
    static func sync(trackpads: Set<UInt64>) {
        if isPreview { return } // off-screen panel render: never monitor real devices
        var live: [UInt: (AnyObject, UInt64)] = [:]
        if !trackpads.isEmpty, let list = MTDeviceCreateList()?.takeRetainedValue() as? [AnyObject] {
            for obj in list {
                let dev = OpaquePointer(Unmanaged.passUnretained(obj).toOpaque())
                var rid: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(MTDeviceGetService(dev), &rid) == KERN_SUCCESS,
                      rid != 0, trackpads.contains(rid) else { continue }
                live[UInt(bitPattern: dev)] = (obj, rid)
            }
        }
        lock.lock()
        let gone = devices.filter { live[$0.key] == nil }
        let new = live.filter { devices[$0.key] == nil }
        lock.unlock()

        for (key, d) in gone {
            let dev = OpaquePointer(bitPattern: key)!
            MTUnregisterContactFrameCallback(dev, frameCallback)
            _ = MTDeviceStop(dev)
            lock.lock()
            devices[key] = nil
            touching[d.registryID] = nil
            lastFrame[d.registryID] = nil
            lock.unlock()
        }
        for (key, (obj, rid)) in new {
            let dev = OpaquePointer(bitPattern: key)!
            lock.lock(); devices[key] = Device(ref: obj, registryID: rid); lock.unlock()
            MTRegisterContactFrameCallback(dev, frameCallback)
            if MTDeviceStart(dev, 0) != 0 {
                // Not started: forget it so the next sync retries.
                MTUnregisterContactFrameCallback(dev, frameCallback)
                lock.lock(); devices[key] = nil; lock.unlock()
            }
        }
    }

    /// The registry IDs of the trackpads being monitored.
    static var monitored: Set<UInt64> {
        lock.lock(); defer { lock.unlock() }
        return Set(devices.values.map(\.registryID))
    }

    /// The trackpad with fingers on it now; the most recent one if several.
    static func activeDevice(window: TimeInterval = 0.1) -> UInt64? {
        let t = now
        lock.lock(); defer { lock.unlock() }
        return lastFrame.filter { touching[$0.key] == true && t - $0.value < window }.max { $0.value < $1.value }?.key
    }

    fileprivate static func frame(_ dev: OpaquePointer, fingers: Int32) {
        let t = now
        lock.lock()
        if let id = devices[UInt(bitPattern: dev)]?.registryID {
            touching[id] = fingers > 0
            lastFrame[id] = t
        }
        lock.unlock()
    }
}

private let frameCallback: MTFrameCallback = { dev, _, fingers, _, _ in
    if let dev { TouchActivity.frame(dev, fingers: fingers) }
    return 0
}

private typealias MTFrameCallback = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
@_silgen_name("MTDeviceCreateList") private func MTDeviceCreateList() -> Unmanaged<CFArray>?
@_silgen_name("MTRegisterContactFrameCallback") private func MTRegisterContactFrameCallback(_ d: OpaquePointer, _ cb: MTFrameCallback)
@_silgen_name("MTUnregisterContactFrameCallback") private func MTUnregisterContactFrameCallback(_ d: OpaquePointer, _ cb: MTFrameCallback)
@_silgen_name("MTDeviceStart") private func MTDeviceStart(_ d: OpaquePointer, _ mode: Int32) -> Int32
@_silgen_name("MTDeviceStop") private func MTDeviceStop(_ d: OpaquePointer) -> Int32
@_silgen_name("MTDeviceGetService") private func MTDeviceGetService(_ d: OpaquePointer) -> io_service_t
