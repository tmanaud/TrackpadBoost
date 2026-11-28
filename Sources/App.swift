import AppKit
import ServiceManagement
import SwiftUI

/// Settings of one trackpad, keyed by its product name (stable across reconnects,
/// unlike the registry ID).
struct PadConfig: Codable, Equatable {
    var enabled = true
    /// Both axes, relative to the system speed (the vertical one when split).
    var speed = 1.5
    /// When on, X gets `speed * horizontalRatio`, Y stays at `speed`.
    var horizontal = false
    var horizontalRatio = 1.0

    static let speedRange = 0.5...8.0

    init() {}

    /// Missing fields (settings from another version) take their defaults
    /// instead of failing the whole entry.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PadConfig()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? d.speed
        horizontal = try c.decodeIfPresent(Bool.self, forKey: .horizontal) ?? d.horizontal
        horizontalRatio = try c.decodeIfPresent(Double.self, forKey: .horizontalRatio) ?? d.horizontalRatio
    }

    /// The same settings with both speeds inside `speedRange` (a missing or
    /// zero ratio counts as 1).
    func sanitized() -> PadConfig {
        var c = self
        func clamp(_ v: Double, _ fallback: Double) -> Double {
            v.isFinite && v > 0 ? min(max(v, Self.speedRange.lowerBound), Self.speedRange.upperBound) : fallback
        }
        c.speed = clamp(speed, 1)
        let h = clamp(c.speed * horizontalRatio, c.speed)
        c.horizontalRatio = h / c.speed
        return c
    }

    /// `new` applied over `self`, kept valid: speeds in range, and splitting
    /// the axes starts with the horizontal speed equal to the vertical one.
    func updated(to new: PadConfig) -> PadConfig {
        var n = new
        if n.horizontal && !horizontal { n.horizontalRatio = 1 }
        return n.sanitized()
    }

    /// Horizontal speed when the axes are split. Setting it keeps the vertical
    /// speed (`speed`) unchanged.
    var horizontalSpeed: Double {
        get { speed * horizontalRatio }
        set { horizontalRatio = newValue / speed }
    }

    /// Vertical speed when the axes are split. Setting it keeps the horizontal
    /// speed unchanged.
    var verticalSpeed: Double {
        get { speed }
        set { let h = horizontalSpeed; speed = newValue; horizontalRatio = h / newValue }
    }

    /// Decodes the saved dictionary entry by entry: an unreadable entry is
    /// skipped, not the whole dictionary.
    static func decodeAll(_ data: Data?) -> [String: PadConfig] {
        guard let data, let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: PadConfig] = [:]
        for (name, value) in raw {
            guard let dict = value as? [String: Any], JSONSerialization.isValidJSONObject(dict),
                  let d = try? JSONSerialization.data(withJSONObject: dict),
                  let c = try? JSONDecoder().decode(PadConfig.self, from: d) else { continue }
            out[name] = c.sanitized()
        }
        return out
    }
}

struct PadInfo: Identifiable, Equatable {
    let name: String
    let builtIn: Bool
    let transport: String
    /// False for a trackpad that has settings but is not connected now.
    let connected: Bool
    var id: String { name }

    /// What a person calls it, not the raw HID product name.
    var title: String {
        if builtIn { return "MacBook" }
        if name.localizedCaseInsensitiveContains("Magic Trackpad") { return "Magic Trackpad" }
        return name
    }

    var subtitle: String {
        if !connected { return "Not connected" }
        if builtIn { return "Built in" }
        return transport.isEmpty ? "Connected" : "\(transport.replacingOccurrences(of: " Low Energy", with: "")) · connected"
    }
}

@MainActor
final class Controller: ObservableObject {
    private let d = UserDefaults.standard
    private let hid = HIDBoost()
    private let tap = AxisTap()
    private var timers: [Timer] = []
    private var observers: [NSObjectProtocol] = []
    private var pendingSave: DispatchWorkItem?
    /// Trackpads of the last scan; gains are written to these without rescanning.
    private var found: [HIDBoost.Trackpad] = []

    @Published var enabled: Bool { didSet { changed() } }
    @Published var configs: [String: PadConfig] { didSet { changed() } }
    @Published private(set) var pads: [PadInfo] = []
    /// Set when the trackpads cannot be read or macOS refuses the event tap.
    @Published private(set) var status = ""
    /// The Accessibility permission. Until it is given nothing is boosted and the
    /// panel shows every setting greyed out, under a card asking for it.
    @Published private(set) var hasPermission = AxisTap.hasPermission(prompt: false)
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    /// Config for a trackpad seen for the first time: the settings of the
    /// earlier single-config version if any, else the defaults.
    private let newPadConfig: PadConfig

    init() {
        d.register(defaults: ["enabled": true])
        enabled = d.bool(forKey: "enabled")
        var legacy = PadConfig()
        if d.object(forKey: "speed") != nil {
            legacy.speed = d.double(forKey: "speed")
            legacy.horizontal = d.bool(forKey: "horizontalBoost")
            legacy.horizontalRatio = d.double(forKey: "horizontalRatio")
        }
        newPadConfig = legacy.sanitized()
        configs = PadConfig.decodeAll(d.data(forKey: "pads"))
        rescan()
        // The OS forgets the values when a trackpad reconnects: rescan and
        // re-apply regularly and after wake.
        timers.append(Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rescan() }
        })
        // Notice within a second when the permission is given or withdrawn.
        timers.append(Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if AxisTap.hasPermission(prompt: false) != self.hasPermission { self.rescan() }
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.rescan() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tap.refreshDisplays() }
        })
    }

    func config(_ name: String) -> PadConfig { configs[name] ?? newPadConfig }

    func setConfig(_ name: String, _ new: PadConfig) {
        let updated = config(name).updated(to: new)
        if configs[name] != updated { configs[name] = updated }
    }

    /// A setting changed: write the gains now, save a moment later (a slider
    /// drag changes it many times a second).
    private func changed() {
        applyGains()
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    private func saveNow() {
        pendingSave = nil
        d.set(enabled, forKey: "enabled")
        d.set(try? JSONEncoder().encode(configs), forKey: "pads")
    }

    /// Reads the connected trackpads, then writes the gains.
    func rescan() {
        guard let list = hid.scan() else {
            status = "Cannot read the trackpads"
            return // keep the last list: a failed read is not a disconnection
        }
        found = list
        list.forEach(hid.recover)
        var info = list.map { PadInfo(name: $0.name, builtIn: $0.builtIn, transport: $0.transport, connected: true) }
        let names = Set(info.map(\.name))
        info += configs.keys.filter { !names.contains($0) }.map {
            PadInfo(name: $0, builtIn: $0.localizedCaseInsensitiveContains("Internal"), transport: "", connected: false)
        }
        info.sort { ($0.connected ? 0 : 1, $0.builtIn ? 0 : 1, $0.name) < ($1.connected ? 0 : 1, $1.builtIn ? 0 : 1, $1.name) }
        if info != pads { pads = info }
        applyGains(syncTouch: true)
    }

    /// Writes each trackpad's gain and the tap's vertical scales. Without the
    /// permission, or when off, gives every trackpad back its own speed.
    private func applyGains(syncTouch: Bool = false) {
        let granted = AxisTap.hasPermission(prompt: false)
        if granted != hasPermission { hasPermission = granted }
        func split(_ pad: HIDBoost.Trackpad) -> Bool {
            let c = config(pad.name); return c.enabled && c.horizontal && abs(c.horizontalRatio - 1) > 0.001
        }
        let wantTap = granted && enabled && found.contains(where: split)
        // Touch monitoring: resynced on each scan (devices come and go); on a
        // setting change, only started or stopped.
        if syncTouch || wantTap == TouchActivity.monitored.isEmpty { TouchActivity.sync(enabled: wantTap) }
        var tapOK = false
        var problem = ""
        if wantTap {
            tapOK = tap.start()
            if !tapOK { problem = "macOS refused the separate horizontal speed" }
        } else {
            tap.stop()
        }

        var yScales: [UInt64: Double] = [:]
        let touch = TouchActivity.monitored
        for pad in found {
            let c = config(pad.name)
            guard granted, enabled, c.enabled else { hid.release(pad); continue }
            // The split needs the tap and touch monitoring of this trackpad; without
            // them, boosting X would boost Y too: fall back to one speed.
            let ratio = tapOK && split(pad) && touch.contains(pad.registryID) ? c.horizontalRatio : 1
            if hid.apply(gain: c.speed * ratio, to: pad) {
                if ratio != 1 { yScales[pad.registryID] = 1 / ratio }
            } else {
                problem = "A trackpad refused the new speed"
            }
        }
        tap.yScales = yScales
        if status != problem { status = problem }
    }

    #if PREVIEW
    func previewPermission(_ v: Bool) { hasPermission = v }
    #endif

    /// First click: the macOS prompt. Later clicks (the prompt shows only once):
    /// the Accessibility list in System Settings.
    func requestPermission() {
        if !d.bool(forKey: "askedPermission") {
            d.set(true, forKey: "askedPermission")
            _ = AxisTap.hasPermission(prompt: true)
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch {
            NSLog("TrackpadBoost: login item: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Restores every trackpad and stops the tap. Called on every way out:
    /// Quit, logout, and termination signals.
    func shutdown() {
        if pendingSave != nil { saveNow() }
        timers.forEach { $0.invalidate() }
        timers = []
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0); NotificationCenter.default.removeObserver($0) }
        observers = []
        tap.stop()
        TouchActivity.sync(enabled: false)
        hid.releaseAll()
    }

    func quit() { NSApp.terminate(nil) } // applicationWillTerminate calls shutdown()
}
