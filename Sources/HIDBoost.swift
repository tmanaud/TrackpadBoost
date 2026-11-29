import Foundation
import IOKit
import IOKit.hid

/// Drives the hidden per-device pointer gain of every trackpad and mouse, live.
///
/// - `HIDPointerAccelerationMultiplier` (16.16 fixed point): linear gain applied
///   after the acceleration curve. macOS sets about 0.5333 for trackpads (it
///   varies slightly per device); any value is accepted, so it goes well past
///   the 3.0 cap of System Settings. Mice use the same key (in the same
///   IOHIDPointerScrollFilter code path), usually unset. Unset and 0 mean the
///   same to macOS: no multiplier of its own (1.0), so the speed is exactly
///   the System Settings one. A baseline that was unset is put back as 0,
///   macOS's own default state, never as an explicit 1.0. After a restart the key is unset until
///   something writes it, and macOS then uses 1.0: that is the baseline then.
///
/// Writes need a "monitor" event system client (type 1); the public simple
/// client refuses them. This app never registers an event callback on it and
/// never schedules it, so it observes no input. Values are not persisted by the
/// OS: they are lost when a device reconnects, so the controller re-applies them.
///
/// Ownership: before its first write to a device, `HIDBoost` reads the value
/// macOS had (the baseline) and computes every gain from it. `release` puts
/// the baseline back, only if the current value is still the one written here
/// (anyone else's change is left alone); a device never boosted is never
/// written to. What counts as "written" is the value read back after the
/// write, so a driver that rounds it is still restored. The baselines and
/// written values are also kept in the preferences, per device key (several
/// services can share one), so a launch after a crash finds a device still
/// boosted and restores it (`recover`).
///
/// A baseline is capped at `maxBaseline`: macOS itself sets about 0.53
/// (trackpads) or nothing (1.0), so a higher value is someone's boost (another
/// copy of this app, a stale value), and taking it as the baseline would
/// multiply gains on every scan.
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
    private var owned: [UInt64: Owned] = [:]
    private let d = UserDefaults.standard

    /// Highest value taken as a baseline (2.0); see the type comment.
    static let maxBaseline = 0x20000

    private struct Owned: Equatable {
        let key: String
        /// The value macOS had; 0 when it had none (unset or 0).
        let original: Int
        let written: Int
        /// The value gains are computed from.
        var baseline: Int { original == 0 ? HIDBoost.unsetValue : original }
    }

    /// A trackpad or a mouse.
    struct Device {
        let registryID: UInt64
        let name: String
        let builtIn: Bool
        let transport: String
        let mouse: Bool
        let service: IOHIDServiceClient

        static let mousePrefix = "mouse:"
        /// Settings and crash-recovery key: the product name, prefixed for a
        /// mouse so a mouse and a trackpad never share one.
        var key: String { mouse ? Self.mousePrefix + name : name }
    }

    /// The trackpads and mice connected right now, or nil when the HID event
    /// system refuses a client (not the same as "no device").
    func scan() -> [Device]? {
        guard let c = createClient(kCFAllocatorDefault, 1, nil)?.takeRetainedValue() else { return nil }
        client = c
        let services = (IOHIDEventSystemClientCopyServices(c) as? [IOHIDServiceClient]) ?? []
        let pads = services.compactMap { s -> Device? in
            let mouse: Bool
            switch IOHIDServiceClientCopyProperty(s, "HIDPointerAccelerationType" as CFString) as? String {
            case "HIDTrackpadAcceleration": mouse = false
            case "HIDMouseAcceleration": mouse = true
            default: return nil
            }
            let transport = IOHIDServiceClientCopyProperty(s, "Transport" as CFString) as? String ?? ""
            return Device(registryID: (IOHIDServiceClientGetRegistryID(s) as? NSNumber)?.uint64Value ?? 0,
                          name: IOHIDServiceClientCopyProperty(s, "Product" as CFString) as? String ?? (mouse ? "Mouse" : "Trackpad"),
                          builtIn: !mouse && !["Bluetooth", "USB", "Bluetooth Low Energy"].contains(transport),
                          transport: transport, mouse: mouse, service: s)
        }
        // Registry IDs change on reconnect: drop what is gone.
        let live = Set(pads.map(\.registryID))
        let gone = owned.filter { !live.contains($0.key) }
        owned = owned.filter { live.contains($0.key) }
        Set(gone.values.map(\.key)).forEach(persist)
        return pads
    }

    private func current(_ pad: Device) -> Int? {
        (IOHIDServiceClientCopyProperty(pad.service, Self.key) as? NSNumber)?.intValue
    }

    /// Writes `value`; returns what the device holds afterwards (`value` when
    /// it does not report the key back), or nil when it refused the write.
    private func write(_ value: Int, to pad: Device) -> Int? {
        #if PREVIEW
        return value // off-screen panel render: never touch the real devices
        #else
        guard IOHIDServiceClientSetProperty(pad.service, Self.key, NSNumber(value: value)) else { return nil }
        return current(pad) ?? value
        #endif
    }

    /// Restores the devices left boosted by a previous run that did not exit
    /// cleanly: every connected service whose value is still one that run
    /// wrote under the same key. A key's record is used once, and only while
    /// no service of that key is owned by this run.
    func recover(_ pads: [Device]) {
        let ownedKeys = Set(owned.values.map(\.key))
        for key in Set(pads.map(\.key)) where !ownedKeys.contains(key) {
            let saved = persisted(key)
            guard !saved.isEmpty else { continue }
            for pad in pads where pad.key == key {
                if let now = current(pad), let s = saved.first(where: { $0.written == now }),
                   (0...Self.maxBaseline).contains(s.baseline) {
                    _ = write(s.baseline, to: pad) // 0: macOS's default state
                }
            }
            persist(key)
        }
    }

    /// Sets `gain` (1 = the speed macOS had) on `pad`. Returns false when the
    /// device refused the value.
    @discardableResult
    func apply(gain: Double, to pad: Device) -> Bool {
        let now = current(pad)
        let original: Int
        if let o = owned[pad.registryID], now == o.written || now == nil {
            original = o.original
        } else if let now, now > 0 {
            original = min(now, Self.maxBaseline) // first write, or macOS reset the value since ours
        } else {
            // Unset (as after a restart) or 0: macOS then uses 1.0
            // (IOHIDPointerScrollFilter::setupAcceleration). Remembered as 0.
            original = 0
        }
        let baseline = original == 0 ? Self.unsetValue : original
        // A bad value (0, NaN, infinite) would make Int() trap: stay in a sane range.
        let g = gain.isFinite ? min(max(gain, 0.1), 16) : 1
        let value = Int((Double(baseline) * g).rounded())
        if value == baseline { release(pad); return true } // ×1: macOS's own state
        let prior = owned[pad.registryID]
        if prior?.written == value && now == value { return true } // already there
        // Record before writing: a crash between the two still leaves a record.
        owned[pad.registryID] = Owned(key: pad.key, original: original, written: value)
        persist(pad.key)
        guard let held = write(value, to: pad) else {
            owned[pad.registryID] = prior // what the device may still hold
            release(pad)
            return false
        }
        if held != value { owned[pad.registryID] = Owned(key: pad.key, original: original, written: held); persist(pad.key) }
        return true
    }

    /// Gives a device back its baseline, if this app changed it.
    func release(_ pad: Device) {
        guard let o = owned.removeValue(forKey: pad.registryID) else { return }
        let now = current(pad)
        if now == o.written || now == nil { _ = write(o.original, to: pad) }
        persist(o.key)
    }

    /// Restores every device changed by this app (quit, logout, signals).
    func releaseAll() { scan()?.forEach(release) }

    // MARK: crash recovery state, by device key (registry IDs change)

    /// The (original, written) pairs saved for `key` (original 0: macOS had no
    /// value). Reads the older single-pair format too.
    private func persisted(_ key: String) -> [(baseline: Int, written: Int)] {
        let v = d.dictionary(forKey: "hidOwned")?[key]
        if let a = v as? [Int], a.count == 2 { return [(a[0], a[1])] }
        return (v as? [[Int]] ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
    }

    /// Saves what this run owns under `key` (removes the entry when nothing).
    private func persist(_ key: String) {
        var pairs: [[Int]] = []
        for o in owned.values where o.key == key && !pairs.contains([o.original, o.written]) {
            pairs.append([o.original, o.written])
        }
        pairs.sort { $0.lexicographicallyPrecedes($1) }
        var all = d.dictionary(forKey: "hidOwned") ?? [:]
        let new: [[Int]]? = pairs.isEmpty ? nil : pairs
        if (all[key] as? [[Int]]) == new && !(all[key] is [Int]) { return } // unchanged
        all[key] = new
        d.set(all, forKey: "hidOwned")
    }
}

@_silgen_name("IOHIDEventSystemClientCreateWithType")
private func createClient(_ allocator: CFAllocator?, _ type: Int32, _ options: CFDictionary?) -> Unmanaged<IOHIDEventSystemClient>?
