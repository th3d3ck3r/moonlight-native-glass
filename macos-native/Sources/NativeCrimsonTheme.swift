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
    static let accentNSColor = NSColor(srgbRed: 0.95, green: 0.19, blue: 0.32, alpha: 1)
    static let ruby = Color(red: 0.57, green: 0.025, blue: 0.15)
    static let highlight = Color(red: 1, green: 0.46, blue: 0.57)
    static let surface = Color(red: 0.045, green: 0.025, blue: 0.035)
    static let card = Color(red: 0.10, green: 0.055, blue: 0.07)
    static let windowColor = NSColor(srgbRed: 0.045, green: 0.025, blue: 0.035, alpha: 1)
    /// The original Moonlight connection backdrop (space scene).
    static let moonlightStage = Color(red: 0.015, green: 0.02, blue: 0.035)

    // Shared design tokens. Every screen reads its colors and rounding from
    // here (the engine's stream panels use app/native/nativetheme.h), so
    // Crimson Glass and the original appearance stay consistent everywhere.
    static let radiusSmall: CGFloat = 8   // selections, badges, small controls
    static let radiusCard: CGFloat = 12   // cards, thumbnails, stream panels
    static let radiusPanel: CGFloat = 16  // larger panels and focus rings around cards
    static func tint(_ crimson: Bool) -> Color { crimson ? accent : Color.accentColor }
    static func surfaceColor(_ crimson: Bool) -> Color { crimson ? surface : Color(nsColor: .windowBackgroundColor) }
    static func cardColor(_ crimson: Bool) -> Color { crimson ? card : Color(nsColor: .controlBackgroundColor) }
    static func borderColor(_ crimson: Bool) -> Color { crimson ? ruby.opacity(0.5) : Color(nsColor: .separatorColor) }
    static func selectionColor(_ crimson: Bool, active: Bool) -> Color { crimson ? (active ? ruby : card) : Color.clear }
    static func onlineColor(_ crimson: Bool) -> Color { crimson ? Color(red: 0.40, green: 0.85, blue: 0.58) : Color(nsColor: .systemGreen) }
    static func stage(_ crimson: Bool) -> Color { crimson ? surface : moonlightStage }
    /// Text and highlights drawn on the dark connection stage.
    static func stageAccent(_ crimson: Bool) -> Color { crimson ? highlight : Color(red: 0.4, green: 0.8, blue: 1) }
    static var bootResource: URL? {
        Bundle.main.url(forResource: enabled ? "crimson-moon" : "boot-moon", withExtension: "png")
    }
    @MainActor static func apply(_ enabled: Bool) {
        // Canvas previews must not restyle Xcode's own process or Dock icon.
        guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        let args = CommandLine.arguments
        let preview = args.contains("--design-preview")
        let appearance: NSAppearance.Name? = enabled || (preview && args.contains("--dark"))
            ? .darkAqua : (preview && args.contains("--light") ? .aqua : nil)
        NSApp.appearance = appearance.flatMap { NSAppearance(named: $0) }
        let name = enabled ? "crimson" : "moonlight"
        if let url = Bundle.main.url(forResource: name, withExtension: "icns"), let image = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = image
        }
        if let defaults = UserDefaults(suiteName: suite), defaults.object(forKey: key) as? Bool != enabled {
            defaults.set(enabled, forKey: key); defaults.synchronize()
            DistributedNotificationCenter.default().postNotificationName(changed, object: nil, userInfo: nil, deliverImmediately: true)
        }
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
    func body(content: Content) -> some View {
        content
            .environment(\.crimsonGlassEnabled, enabled)
            .accentColor(enabled ? NativeCrimsonTheme.accent : nil)
            .tint(enabled ? NativeCrimsonTheme.accent : Color.accentColor)
            .preferredColorScheme(enabled ? .dark : nil)
            .containerBackground(enabled ? NativeCrimsonTheme.surface : Color(nsColor: .windowBackgroundColor), for: .window)
            .background(CrimsonWindowAppearance(enabled: enabled).frame(width: 0, height: 0))
            .onAppear { NativeCrimsonTheme.apply(enabled) }
            .onChange(of: enabled) { _, value in NativeCrimsonTheme.apply(value) }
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
