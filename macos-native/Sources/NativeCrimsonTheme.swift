import AppKit
import SwiftUI

// Presentation-only preferences; the engine reads the same suite for its native
// glass panels. No streaming preferences or input/window geometry are changed.
enum NativeCrimsonTheme {
    static let key = "crimsonGlass"
    static let suite = "com.moonlight-stream.NativeGlass.Overlay"
    static let changed = Notification.Name("com.moonlight-stream.NativeGlass.overlaySettingsChanged")
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static let accent = Color(red: 0.95, green: 0.19, blue: 0.32)
    static let ruby = Color(red: 0.57, green: 0.025, blue: 0.15)
    static let highlight = Color(red: 1, green: 0.46, blue: 0.57)
    static let surface = Color(red: 0.045, green: 0.025, blue: 0.035)
    static let card = Color(red: 0.10, green: 0.055, blue: 0.07)
    static let windowColor = NSColor(srgbRed: 0.045, green: 0.025, blue: 0.035, alpha: 1)
    /// AppKit versions of the accent and Touch Bar button colors (nativetheme.h has the engine's copy).
    static let accentColor = NSColor(srgbRed: 0.95, green: 0.19, blue: 0.32, alpha: 1)
    static let controlColor = NSColor(srgbRed: 0.12, green: 0.035, blue: 0.055, alpha: 1)
    /// The original Moonlight backdrop behind the startup and connection scenes.
    static let moonlightStageColor = NSColor(srgbRed: 7 / 255, green: 12 / 255, blue: 25 / 255, alpha: 1)
    static let moonlightStage = Color(nsColor: moonlightStageColor)
    /// Highlights on the Moonlight stage when the Mac's own accent is used.
    static let moonlightGlow = Color(red: 0.4, green: 0.8, blue: 1)

    // MARK: Appearance preferences
    // Stored in the shared suite so the streaming engine's panels read the
    // same values (app/native/nativetheme.h). crimsonGlass itself stays in the
    // app's own defaults and is mirrored into the suite by apply(_:).
    static let accentKey = "themeAccent"          // Moonlight theme: "system" or an id in `accents`
    static let appearanceKey = "themeAppearance"  // Moonlight theme: "system", "light", "dark"
    static let iconKey = "appIcon"                // "theme", "crimson", "moonlight"
    static let startupKey = "startupAnimation"    // "full", "short", "off"
    static let motionKey = "animationSpeed"       // "normal", "fast", "off"
    static let animationQualityKey = "animationQuality" // "low", "balanced", "high", "full"
    static let preferences = UserDefaults(suiteName: suite) ?? .standard
    /// Accent choices for the Moonlight theme (Crimson Glass always uses crimson).
    /// Keep the RGB values in step with nativeThemeCustomAccent() in nativetheme.h.
    struct Accent: Identifiable {
        let id: String, name: String, red: Double, green: Double, blue: Double
        var color: Color { Color(red: red, green: green, blue: blue) }
        var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    }
    static let accents = [
        Accent(id: "crimson", name: "Crimson", red: 0.95, green: 0.19, blue: 0.32),
        Accent(id: "sapphire", name: "Sapphire", red: 0.22, green: 0.48, blue: 0.96),
        Accent(id: "emerald", name: "Emerald", red: 0.16, green: 0.74, blue: 0.47),
        Accent(id: "amber", name: "Amber", red: 0.98, green: 0.66, blue: 0.16),
        Accent(id: "violet", name: "Violet", red: 0.60, green: 0.40, blue: 0.96)]
    /// The Moonlight theme's chosen accent, or nil for the Mac's own accent color.
    static var customAccent: Color? {
        let id = preferences.string(forKey: accentKey) ?? "system"
        return accents.first { $0.id == id }?.color
    }
    static var customAccentNSColor: NSColor? {
        let id = preferences.string(forKey: accentKey) ?? "system"
        return accents.first { $0.id == id }?.nsColor
    }
    /// 1 at normal speed, 0.5 when fast, 0 when animations are off (or Reduce Motion is on).
    static var motionScale: Double {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return 0 }
        switch preferences.string(forKey: motionKey) { case "fast": return 0.5; case "off": return 0; default: return 1 }
    }
    /// A crossfade scaled by the Animation Speed setting; nil when animations are off.
    static func motion(_ duration: Double) -> Animation? {
        let scale = motionScale
        return scale > 0 ? .easeInOut(duration: duration * scale) : nil
    }
    /// Startup animation playback speed: 1 (full), 2 (short) or 0 (off).
    static var startupSpeed: Double {
        switch preferences.string(forKey: startupKey) { case "short": return 2; case "off": return 0; default: return 1 }
    }

    // Shared design tokens. Every screen reads its colors and rounding from
    // here (the engine's stream panels use app/native/nativetheme.h), so
    // Crimson Glass and the original appearance stay consistent everywhere.
    static let radiusSmall: CGFloat = 8   // selections, badges, small controls
    static let radiusCard: CGFloat = 12   // cards, thumbnails, stream panels
    static let radiusPanel: CGFloat = 16  // larger panels and focus rings around cards
    /// Crimson, the chosen Moonlight accent, or the Mac's accent color.
    static func tint(_ crimson: Bool) -> Color { crimson ? accent : (customAccent ?? Color.accentColor) }
    static func surfaceColor(_ crimson: Bool) -> Color { crimson ? surface : Color(nsColor: .windowBackgroundColor) }
    static func cardColor(_ crimson: Bool) -> Color { crimson ? card : Color(nsColor: .controlBackgroundColor) }
    static func borderColor(_ crimson: Bool) -> Color { crimson ? ruby.opacity(0.5) : Color(nsColor: .separatorColor) }
    static func selectionColor(_ crimson: Bool, active: Bool) -> Color { crimson ? (active ? ruby : card) : Color.clear }
    static func onlineColor(_ crimson: Bool) -> Color { crimson ? Color(red: 0.40, green: 0.85, blue: 0.58) : Color(nsColor: .systemGreen) }
    static func stage(_ crimson: Bool) -> Color { crimson ? surface : moonlightStage }
    /// Text and highlights drawn on the dark connection stage.
    static func stageAccent(_ crimson: Bool) -> Color { crimson ? highlight : (customAccent ?? moonlightGlow) }
    static var bootResource: URL? {
        Bundle.main.url(forResource: enabled ? "crimson-moon" : "boot-moon", withExtension: "png")
    }
    @MainActor static func apply(_ enabled: Bool) {
        // Canvas previews must not restyle Xcode's own process or Dock icon.
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        let args = CommandLine.arguments
        let preview = args.contains("--design-preview")
        let mode = preferences.string(forKey: appearanceKey) ?? "system"
        let appearance: NSAppearance.Name?
        if enabled || (preview && args.contains("--dark")) { appearance = .darkAqua }
        else if preview && args.contains("--light") { appearance = .aqua }
        else { appearance = mode == "dark" ? .darkAqua : (mode == "light" ? .aqua : nil) }
        NSApp.appearance = appearance.flatMap { NSAppearance(named: $0) }
        let icon = preferences.string(forKey: iconKey) ?? "theme"
        let name = icon == "crimson" || icon == "moonlight" ? icon : (enabled ? "crimson" : "moonlight")
        if let url = Bundle.main.url(forResource: name, withExtension: "icns"), let image = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = image
        }
        if preferences.object(forKey: key) as? Bool != enabled {
            preferences.set(enabled, forKey: key)
            notifyEngine()
        }
    }
    /// Tells a running stream's panels to reload theme settings.
    static func notifyEngine() {
        preferences.synchronize()
        DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: nil, deliverImmediately: true)
    }
}

private struct CrimsonEnvironmentKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var crimsonGlassEnabled: Bool {
        get { self[CrimsonEnvironmentKey.self] }
        set { self[CrimsonEnvironmentKey.self] = newValue }
    }
}

private struct CrimsonWindowAppearance: NSViewRepresentable {
    let enabled: Bool
    final class WindowView: NSView {
        var enabled = true
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        func apply() {
            guard let window else { return }
            window.appearance = enabled ? NSAppearance(named: .darkAqua) : nil
            window.backgroundColor = enabled ? NativeCrimsonTheme.windowColor : .windowBackgroundColor
            // Extend the same background beneath the real native toolbar.
            // Keep the toolbar, traffic lights and glass controls intact.
            if enabled || window.titleVisibility != .hidden { window.titlebarAppearsTransparent = enabled }
        }
    }
    func makeNSView(context: Context) -> WindowView { let v = WindowView(); v.enabled = enabled; return v }
    func updateNSView(_ view: WindowView, context: Context) { view.enabled = enabled; view.apply() }
}

private struct CrimsonThemeModifier: ViewModifier {
    @AppStorage(NativeCrimsonTheme.key) private var enabled = true
    @AppStorage(NativeCrimsonTheme.accentKey, store: NativeCrimsonTheme.preferences) private var accentID = "system"
    @AppStorage(NativeCrimsonTheme.appearanceKey, store: NativeCrimsonTheme.preferences) private var mode = "system"
    @AppStorage(NativeCrimsonTheme.iconKey, store: NativeCrimsonTheme.preferences) private var icon = "theme"
    private var accent: Color? { enabled ? NativeCrimsonTheme.accent : NativeCrimsonTheme.customAccent }
    private var scheme: ColorScheme? { enabled || mode == "dark" ? .dark : (mode == "light" ? .light : nil) }
    func body(content: Content) -> some View {
        content
            .environment(\.crimsonGlassEnabled, enabled)
            .accentColor(accent)
            .tint(accent ?? Color.accentColor)
            .preferredColorScheme(scheme)
            .containerBackground(enabled ? NativeCrimsonTheme.surface : Color(nsColor: .windowBackgroundColor), for: .window)
            .background(CrimsonWindowAppearance(enabled: enabled).frame(width: 0, height: 0))
            .onAppear { NativeCrimsonTheme.apply(enabled) }
            .onChange(of: enabled) { _, value in NativeCrimsonTheme.apply(value) }
            .onChange(of: mode) { _, _ in NativeCrimsonTheme.apply(enabled); NativeCrimsonTheme.notifyEngine() }
            .onChange(of: icon) { _, _ in NativeCrimsonTheme.apply(enabled) }
            .onChange(of: accentID) { _, _ in NativeCrimsonTheme.notifyEngine() }
    }
}

extension View {
    func crimsonGlassTheme() -> some View { modifier(CrimsonThemeModifier()) }
}

// MARK: Shared sidebar look (library and Settings)

/// Paints the Crimson Glass selection inside List's native selection, so
/// the library and Settings sidebars select rows the same way.
private struct SidebarSelectionModifier: ViewModifier {
    let selected: Bool
    @Environment(\.crimsonGlassEnabled) private var crimson
    @Environment(\.controlActiveState) private var activeState
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(selected ? NativeCrimsonTheme.selectionColor(crimson, active: activeState != .inactive) : Color.clear,
                        in: RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusSmall))
            .padding(.horizontal, -8).padding(.vertical, -2)
    }
}

extension View {
    func sidebarSelection(_ selected: Bool) -> some View { modifier(SidebarSelectionModifier(selected: selected)) }
}

/// One sidebar row: a gray symbol, a title, an optional subtitle and an optional status dot.
struct NativeSidebarRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var dot: Color? = nil
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).lineLimit(1)
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if let dot { Circle().fill(dot).frame(width: 6, height: 6).accessibilityHidden(true) }
        }
        .padding(.vertical, subtitle == nil ? 3 : 4)
        .accessibilityElement(children: .combine)
    }
}

/// The search field used in sidebars: themed focus ring instead of the system blue one.
struct NativeSearchField: View {
    let prompt: String
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.crimsonGlassEnabled) private var crimson
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(NativeCrimsonTheme.cardColor(crimson), in: RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusSmall))
        .overlay(RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusSmall)
            .strokeBorder(focused ? NativeCrimsonTheme.tint(crimson) : NativeCrimsonTheme.borderColor(crimson), lineWidth: focused ? 1.5 : 0.5))
        .focusEffectDisabled()
    }
}
