import Foundation
import IOKit
import IOKit.hid

/// Drives the hidden per-device pointer gain of every trackpad, live.
///
/// - `HIDPointerAccelerationMultiplier` (16.16 fixed point): linear gain applied
///   after the acceleration curve. macOS sets about 0.5333 for trackpads (it
///   varies slightly per device); any value is accepted, so it goes well past
///   the 3.0 cap of System Settings. After a restart the key is unset until
///   something writes it, and macOS then uses 1.0: that is the baseline then.
///
/// Writes need a "monitor" event system client (type 1); the public simple
/// client refuses them. This app never registers an event callback on it and
/// never schedules it, so it observes no input. Values are not persisted by the
/// OS: they are lost when a device reconnects, so the controller re-applies them.
///
/// Ownership: before its first write to a trackpad, `HIDBoost` reads the value
/// macOS had (the baseline) and computes every gain from it. `release` puts
/// the baseline back, only if the current value is still the one written here
/// (anyone else's change is left alone); a trackpad never boosted is never
/// written to. The baseline and the written value are also kept in the
/// preferences, so a launch after a crash finds a trackpad still boosted and
/// restores it (`recover`).
///
/// A client that is not scheduled on a run loop keeps the service list it had
/// when it was created: a trackpad that connects later (the Magic Trackpad,
/// still pairing when the app opens at login) never shows up in it. So each
/// `scan()` opens a fresh client.
final class HIDBoost {
    private static let key = "HIDPointerAccelerationMultiplier" as CFString
    /// What macOS applies when the key is unset or 0: 1.0 in 16.16 fixed point.
    private static let unsetValue = 0x10000

    /// The client of the last scan, kept alive while its services are written to.
    private var client: IOHIDEventSystemClient?
    private var owned: [UInt64: (baseline: Int, written: Int)] = [:]
    private var recovered: Set<UInt64> = []
    private let d = UserDefaults.standard

    struct Trackpad {
        let registryID: UInt64
        let name: String
        let builtIn: Bool
        let transport: String
        let service: IOHIDServiceClient
    }

    /// The trackpads connected right now, or nil when the HID event system
    /// refuses a client (not the same as "no trackpad").
    func scan() -> [Trackpad]? {
        guard let c = createClient(kCFAllocatorDefault, 1, nil)?.takeRetainedValue() else { return nil }
        client = c
        let services = (IOHIDEventSystemClientCopyServices(c) as? [IOHIDServiceClient]) ?? []
        let pads = services.compactMap { s -> Trackpad? in
            guard (IOHIDServiceClientCopyProperty(s, "HIDPointerAccelerationType" as CFString) as? String) == "HIDTrackpadAcceleration" else { return nil }
            let transport = IOHIDServiceClientCopyProperty(s, "Transport" as CFString) as? String ?? ""
            return Trackpad(registryID: (IOHIDServiceClientGetRegistryID(s) as? NSNumber)?.uint64Value ?? 0,
                            name: IOHIDServiceClientCopyProperty(s, "Product" as CFString) as? String ?? "Trackpad",
                            builtIn: !["Bluetooth", "USB", "Bluetooth Low Energy"].contains(transport),
                            transport: transport, service: s)
        }
        // Registry IDs change on reconnect: drop what is gone.
        let live = Set(pads.map(\.registryID))
        owned = owned.filter { live.contains($0.key) }
        recovered.formIntersection(live)
        return pads
    }

    private func current(_ pad: Trackpad) -> Int? {
        (IOHIDServiceClientCopyProperty(pad.service, Self.key) as? NSNumber)?.intValue
    }

    private func write(_ value: Int, to pad: Trackpad) -> Bool {
        #if PREVIEW
        return true // off-screen panel render: never touch the real trackpads
        #else
        guard IOHIDServiceClientSetProperty(pad.service, Self.key, NSNumber(value: value)) else { return false }
        return current(pad) == value
        #endif
    }

    /// Restores a trackpad left boosted by a previous run that did not exit
    /// cleanly. Runs once per connected trackpad.
    func recover(_ pad: Trackpad) {
        guard !recovered.contains(pad.registryID) else { return }
        recovered.insert(pad.registryID)
        guard owned[pad.registryID] == nil, let saved = persisted(pad.name) else { return }
        if current(pad) == saved.written { _ = write(saved.baseline, to: pad) }
        persist(pad.name, nil)
    }

    /// Sets `gain` (1 = the speed macOS had) on `pad`. Returns false when the
    /// device refused the value.
    @discardableResult
    func apply(gain: Double, to pad: Trackpad) -> Bool {
        let now = current(pad)
        var baseline: Int
        if let o = owned[pad.registryID], now == o.written {
            baseline = o.baseline
        } else if let now, now > 0 {
            baseline = now // first write, or macOS reset the value since ours
        } else {
            // Unset (as after a restart) or 0: macOS then uses 1.0
            // (IOHIDPointerScrollFilter::setupAcceleration), so that is the baseline.
            baseline = Self.unsetValue
        }
        // A bad value (0, NaN, infinite) would make Int() trap: stay in a sane range.
        let g = gain.isFinite ? min(max(gain, 0.1), 16) : 1
        let value = Int((Double(baseline) * g).rounded())
        if value == baseline { release(pad); return true }
        guard write(value, to: pad) else { release(pad); return false }
        owned[pad.registryID] = (baseline, value)
        persist(pad.name, (baseline, value))
        return true
    }

    /// Gives a trackpad back its baseline, if this app changed it.
    func release(_ pad: Trackpad) {
        guard let o = owned.removeValue(forKey: pad.registryID) else { return }
        if current(pad) == o.written { _ = write(o.baseline, to: pad) }
        persist(pad.name, nil)
    }

    /// Restores every trackpad changed by this app (quit, logout, signals).
    func releaseAll() { scan()?.forEach(release) }

    // MARK: crash recovery state, by product name (registry IDs change)

    private func persisted(_ name: String) -> (baseline: Int, written: Int)? {
        guard let a = (d.dictionary(forKey: "hidOwned")?[name] as? [Int]), a.count == 2 else { return nil }
        return (a[0], a[1])
    }

    private func persist(_ name: String, _ v: (baseline: Int, written: Int)?) {
        var all = d.dictionary(forKey: "hidOwned") ?? [:]
        let old = all[name] as? [Int]
        let new = v.map { [$0.baseline, $0.written] }
        guard old != new else { return }
        all[name] = new
        d.set(all, forKey: "hidOwned")
    }
}

@_silgen_name("IOHIDEventSystemClientCreateWithType")
private func createClient(_ allocator: CFAllocator?, _ type: Int32, _ options: CFDictionary?) -> Unmanaged<IOHIDEventSystemClient>?
