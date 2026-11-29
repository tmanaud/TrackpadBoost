import SwiftUI

private let teal = Color(nsColor: Glyph.teal)

/// The menu bar panel: header with the main switch, one card per trackpad
/// and per connected mouse, then login and quit. Text kept to a minimum. Until the Accessibility
/// permission is given, a card asks for it and every setting is greyed out
/// (visible, so the user sees what becomes adjustable).
struct MenuView: View {
    @ObservedObject var c: Controller

    var body: some View {
        VStack(spacing: 10) {
            Header(enabled: $c.enabled, locked: !c.hasPermission)
            if !c.hasPermission { PermissionCard(c: c) }
            Group {
                ForEach(c.pads) { pad in
                    PadCard(pad: pad, config: binding(pad.id))
                        .disabled(!c.enabled)
                        .opacity(c.enabled ? 1 : 0.5)
                }
                if c.pads.isEmpty {
                    Card { Text("No trackpad or mouse").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
            .disabled(!c.hasPermission)
            .opacity(c.hasPermission ? 1 : 0.45)
            .saturation(c.hasPermission ? 1 : 0)
            if !c.status.isEmpty {
                Card {
                    Label(c.status, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            VStack(spacing: 8) {
                HStack {
                    Text("Open at login")
                    Spacer()
                    Toggle("", isOn: Binding(get: { c.launchAtLogin }, set: { c.setLaunchAtLogin($0) }))
                        .labelsHidden().panelSwitch().controlSize(.small)
                }
                Button { c.quit() } label: {
                    HStack { Text("Quit"); Spacer(); Text("⌘Q").foregroundStyle(.secondary) }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("q")
                .help("Restores the macOS speed")
            }
            .padding(.horizontal, 6)
        }
        .padding(12)
        .frame(width: 320)
        .tint(teal)
    }

    private func binding(_ key: String) -> Binding<PadConfig> {
        Binding(get: { c.config(key) }, set: { c.setConfig(key, $0) })
    }
}

extension View {
    /// The switch style of the panel. Off-screen renders (PREVIEW) draw it in
    /// SwiftUI: ImageRenderer cannot draw the AppKit switch.
    @ViewBuilder func panelSwitch() -> some View {
        #if PREVIEW
        toggleStyle(DrawnSwitch())
        #else
        toggleStyle(.switch)
        #endif
    }
}

#if PREVIEW
private struct DrawnSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Capsule()
            .fill(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
            .frame(width: 36, height: 20)
            .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                Circle().fill(.white).shadow(color: .black.opacity(0.25), radius: 0.5, y: 0.5).padding(2)
            }
    }
}
#endif

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(.background.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Logo, name and the main on/off switch.
private struct Header: View {
    @Binding var enabled: Bool
    let locked: Bool
    private var on: Bool { enabled && !locked }
    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: Glyph.white(size: 22))
                .frame(width: 36, height: 36)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text("TrackpadBoost").font(.system(size: 17, weight: .bold))
            Spacer()
            Toggle("", isOn: $enabled).labelsHidden().panelSwitch().tint(.white.opacity(0.35))
                .disabled(locked)
        }
        .foregroundStyle(.white)
        .padding(12)
        .background(LinearGradient(colors: on
                                       ? [teal, Color(red: 0.373, green: 0.604, blue: 0.557), Color(red: 0.663, green: 0.784, blue: 0.722)]
                                       : [Color.gray, Color.gray.opacity(0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct PadCard: View {
    let pad: PadInfo
    @Binding var config: PadConfig

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: pad.mouse ? "computermouse.fill" : pad.builtIn ? "laptopcomputer" : "hand.point.up.left.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(teal)
                        .frame(width: 28, height: 28)
                        .background(teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(pad.title).font(.system(size: 14, weight: .semibold))
                    if !pad.connected {
                        Image(systemName: "wifi.slash").font(.caption).foregroundStyle(.secondary).help("Not connected")
                    }
                    Spacer()
                    Toggle("", isOn: $config.enabled).labelsHidden().panelSwitch()
                }
                if config.enabled {
                    if pad.mouse {
                        // One speed: the event tap cannot tell a mouse's moves apart.
                        SpeedRow(icon: "arrow.up.and.down.and.arrow.left.and.right", value: $config.speed)
                    } else if config.horizontal {
                        SpeedRow(icon: "arrow.left.and.right", value: $config.horizontalSpeed)
                        LinkButton(split: $config.horizontal)
                        SpeedRow(icon: "arrow.up.and.down", value: $config.verticalSpeed)
                    } else {
                        SpeedRow(icon: "arrow.up.and.down.and.arrow.left.and.right", value: $config.speed)
                        LinkButton(split: $config.horizontal)
                    }
                }
            }
        }
        .opacity(pad.connected ? 1 : 0.6)
    }
}

/// The chain link between the two speed rows: joined, one speed for both
/// axes; broken, a horizontal and a vertical speed. Under the single row when
/// joined, so it sits where the second row appears.
private struct LinkButton: View {
    @Binding var split: Bool
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.secondary.opacity(0.25)).frame(height: 1)
            Button { split.toggle() } label: {
                Image(systemName: "link")
                    .font(.system(size: 12, weight: .semibold))
                    .overlay {
                        if split { Rectangle().frame(width: 1.5, height: 17).rotationEffect(.degrees(45)) }
                    }
                    .frame(width: 26, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(split ? Color.secondary : teal)
            .help(split ? "Same speed on both axes" : "Separate horizontal and vertical speeds")
            Rectangle().fill(.secondary.opacity(0.25)).frame(height: 1)
        }
        .padding(.vertical, -4)
    }
}

/// Axis icon, log slider and value.
private struct SpeedRow: View {
    let icon: String
    @Binding var value: Double

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 18, height: 20)
            LogSlider(value: $value)
            Text(Self.format(value)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(teal).frame(width: 40, height: 20, alignment: .trailing)
        }
    }

    static func format(_ v: Double) -> String {
        v < 1 ? String(format: "×%.2f", v) : String(format: "×%.1f", v)
    }
}

/// Slider on a log2 scale from ×0.5 to ×8: each doubling takes the same width,
/// so the low values get more room. Major ticks at each power of two (labelled),
/// minor ticks at quarter steps inside each octave, which bunch up towards the
/// next power of two and show the log scale. The fill runs from ×1 (macOS
/// speed) to the value. Snaps to ×1 when close.
private struct LogSlider: View {
    @Binding var value: Double
    @Environment(\.isEnabled) private var isEnabled

    static let lo = 0.5, hi = 8.0
    private static let majors: [(Double, String)] = [(0.5, "½"), (1, "1"), (2, "2"), (4, "4"), (8, "8")]
    private static let minors: [Double] = stride(from: 0, to: 4, by: 1).flatMap { o -> [Double] in
        let a = 0.5 * pow(2, Double(o)); return [1.25, 1.5, 1.75].map { a * $0 }
    }
    private let knob: CGFloat = 16

    private static func t(_ v: Double) -> Double { (log2(v) - log2(lo)) / (log2(hi) - log2(lo)) }

    var body: some View {
        VStack(spacing: 1) {
            GeometryReader { g in
                let inset = knob / 2, w = g.size.width - knob
                let x = { (v: Double) in inset + CGFloat(Self.t(v)) * w }
                let mid = g.size.height / 2
                ZStack {
                    Canvas { ctx, size in
                        // Track, then the fill from ×1 to the value.
                        ctx.fill(Path(roundedRect: CGRect(x: inset, y: mid - 2, width: w, height: 4), cornerRadius: 2),
                                 with: .color(.secondary.opacity(0.25)))
                        let a = min(x(1), x(value)), b = max(x(1), x(value))
                        ctx.fill(Path(roundedRect: CGRect(x: a, y: mid - 2, width: b - a, height: 4), cornerRadius: 2),
                                 with: .color(teal))
                        for v in Self.minors {
                            ctx.fill(Path(CGRect(x: x(v) - 0.5, y: mid + 4, width: 1, height: 3)), with: .color(.secondary.opacity(0.45)))
                        }
                        for (v, _) in Self.majors {
                            let h: CGFloat = v == 1 ? 8 : 6
                            ctx.fill(Path(CGRect(x: x(v) - 0.5, y: mid + 4, width: v == 1 ? 1.5 : 1, height: h)),
                                     with: .color(v == 1 ? teal : .secondary.opacity(0.8)))
                        }
                    }
                    Circle().fill(.white).shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                        .frame(width: knob, height: knob)
                        .position(x: x(value), y: mid)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    guard isEnabled else { return }
                    let t = min(max((g.location.x - inset) / w, 0), 1)
                    var v = pow(2, log2(Self.lo) + Double(t) * (log2(Self.hi) - log2(Self.lo)))
                    if abs(log2(v)) < 0.04 { v = 1 }
                    value = (v * 100).rounded() / 100
                })
            }
            .frame(height: 20)
            GeometryReader { g in
                let w = g.size.width - knob
                ForEach(Self.majors, id: \.0) { v, label in
                    Text(label).font(.system(size: 9, weight: v == 1 ? .bold : .regular))
                        .foregroundStyle(v == 1 ? teal : .secondary)
                        .position(x: knob / 2 + CGFloat(Self.t(v)) * w, y: 5)
                }
            }
            .frame(height: 10)
        }
    }
}

/// Shown above the greyed settings until the Accessibility permission is given.
private struct PermissionCard: View {
    @ObservedObject var c: Controller
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                        .frame(width: 28, height: 28)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("Permission required").font(.system(size: 14, weight: .semibold))
                }
                Text("TrackpadBoost needs Accessibility access to adjust your trackpads and mice. Nothing works until it is allowed.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button { c.requestPermission() } label: {
                    Text("Allow Accessibility").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.orange.opacity(0.5), lineWidth: 1))
    }
}

#if !PREVIEW
/// Owns the controller so every way out restores the trackpads: Quit and
/// logout (`applicationWillTerminate`), and termination signals (`kill`,
/// `pkill`, Ctrl-C), which would otherwise end the process at once.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = Controller()
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if controller.duplicate { NSApp.terminate(nil); return }
        for sig in [SIGTERM, SIGINT, SIGHUP, SIGQUIT] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                self?.controller.shutdown()
                exit(0)
            }
            src.resume()
            signalSources.append(src)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.shutdown()
    }
}

@main
struct TrackpadBoostApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        MenuBarExtra {
            MenuView(c: delegate.controller)
        } label: {
            MenuBarLabel(c: delegate.controller)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Active glyph only when the app actually boosts (on, and permission given).
private struct MenuBarLabel: View {
    @ObservedObject var c: Controller
    var body: some View { Image(nsImage: Glyph.menuBar(active: c.enabled && c.hasPermission)) }
}
#endif
