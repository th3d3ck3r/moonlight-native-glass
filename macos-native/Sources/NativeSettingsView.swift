import AppKit
import SwiftUI
import IOKit
import UniformTypeIdentifiers

private enum SettingsPane: String, CaseIterable, Identifiable {
    case appearance = "Appearance", games = "Library", video = "Video", audio = "Audio", input = "Input", network = "Network", overlay = "Overlay", shortcuts = "Shortcuts", recording = "Recording", library = "Recordings & Player", advanced = "Advanced"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .appearance: "paintpalette"; case .games: "square.grid.2x2"; case .video: "display"; case .audio: "speaker.wave.2"; case .recording: "record.circle"; case .library: "play.rectangle.on.rectangle"; case .input: "gamecontroller"; case .network: "network"; case .advanced: "slider.horizontal.3"; case .overlay: "rectangle.on.rectangle"; case .shortcuts: "keyboard" }
    }
    var keys: [String] {
        switch self {
        case .video: [ "fps", "bitrateKbps", "autoAdjustBitrate", "videoCodecConfig", "videoDecoderSelection", "rendererSelection", "enableHdr", "enableYUV444", "windowMode", "framePacing", "enableVsync"]
        case .audio: ["audioConfig", "playAudioOnHost", "muteOnFocusLoss"]
        case .input: ["multiController", "gamepadMouse", "backgroundGamepad", "swapFaceButtons", "absoluteMouseMode", "absoluteTouchMode", "swapMouseButtons", "reverseScrollDirection", "captureSysKeysMode"]
        case .network: ["enableMdns", "detectNetworkBlocking", "connectionWarnings"]
        case .appearance, .games, .overlay, .shortcuts, .recording, .library: []
        case .advanced: ["gameOptimizations", "quitAppAfter", "configurationWarnings", "showPerformanceOverlay", "keepAwake", "unlockBitrate", "richPresence"]
        }
    }
    /// Panes stored by the streaming engine (they need it running, and lock while streaming).
    var engine: Bool { !keys.isEmpty }
    /// Panes whose settings MoonlightLG stores itself, so it can restore their defaults.
    /// The Overlay pane has its own Restore Overlay Defaults button.
    var resettable: Bool { self == .appearance || self == .games || self == .shortcuts || self == .recording || self == .library }
    /// Searchable names of the settings in this pane, besides the engine's own fields.
    var searchTitles: [String] {
        switch self {
        case .appearance: ["Crimson Glass", "Theme", "Moonlight Theme", "Light or Dark Appearance", "Accent Color", "App Icon", "Startup Animation", "Animation Speed", "Touch Bar", "Show live stats on the main Touch Bar", "Use full Touch Bar"]
        case .games: ["Game Library", "Open at Launch", "Sort Games", "Card Size", "Favorites", "When a Stream Ends", "Quit When a Stream Ends"]
        case .video: ["Resolution", "Frame Rate Presets", "Custom Frame Rate", "Bitrate", "Custom Bitrate", "Recommended Bitrate", "Asynchronous Metal Presentation"]
        case .input: ["Mouse Diagnostics", "Capture comparison", "Controller"]
        case .network: ["Test Internet Streaming Ports", "Local Network Settings"]
        case .overlay: ["Glass Effects Over the Stream", "Statistics Overlay", "Show Graphs", "Statistics Size", "Statistics Position", "Statistics Opacity", "Warning Colors", "Statistics Shown", "Stream Controls", "Controls Position", "Choose and Order Buttons"]
        case .shortcuts: ["Stream Shortcuts", "Keyboard Shortcuts", "Close Stream Window", "Disconnect", "Full Screen", "Statistics", "Show / Hide Controls", "Keyboard Capture", "Paste Clipboard", "Minimize"]
        case .recording: ["Enable Recording Controls", "Original Stream Quality", "Custom Hardware Encoding", "Make Recordings Seekable", "Request Keyframes for Seeking", "Codec", "Recording Bitrate", "Instant Replay", "Replay Length", "Save Location", "Recordings Folder", "File Names", "Notify When Saved"]
        case .library: ["Recordings Library", "Group Recordings", "Sort Recordings", "Grid or List", "Open Clips In", "Start Playing Automatically", "Resume Where You Left Off", "When a Clip Ends", "Trimmed Clips", "Confirm Before Deleting", "Auto-Cleanup", "Keep Folder Under", "Delete Old Recordings"]
        case .audio, .advanced: []
        }
    }
}

private struct SettingMatch: Hashable {
    let title: String
    let pane: SettingsPane
}

struct NativeSettingsView: View {
    @ObservedObject var store: EngineStore
    @AppStorage(NativeCrimsonTheme.key) private var crimson = true
    @AppStorage(NativeCrimsonTheme.accentKey, store: NativeCrimsonTheme.preferences) private var themeAccent = "system"
    @AppStorage(NativeCrimsonTheme.appearanceKey, store: NativeCrimsonTheme.preferences) private var themeAppearance = "system"
    @AppStorage(NativeCrimsonTheme.iconKey, store: NativeCrimsonTheme.preferences) private var appIcon = "theme"
    @AppStorage(NativeCrimsonTheme.startupKey, store: NativeCrimsonTheme.preferences) private var startupAnimation = "full"
    @AppStorage(NativeCrimsonTheme.motionKey, store: NativeCrimsonTheme.preferences) private var animationSpeed = "normal"
    @AppStorage(NativeCrimsonTheme.animationQualityKey, store: NativeCrimsonTheme.preferences) private var animationQuality = "balanced"
    @AppStorage(NativeTouchBarPresentation.key) private var touchBarFullWidth = false
    @AppStorage(NativeTouchBarPresentation.failedKey) private var touchBarFullWidthUnavailable = false
    @AppStorage("touchBarLiveStats", store: UserDefaults(suiteName: NativeCrimsonTheme.suite)) private var touchBarLiveStats = true
    @AppStorage(EngineStore.mouseDiagnosticsKey) private var mouseDiagnostics = 0
    #if arch(arm64)
    @AppStorage(EngineStore.asyncMetalPresentationKey) private var asyncMetalPresentation = false
    #endif
    @State private var touchBarError = false
    @State private var pane = SettingsPane.video
    @State private var query = ""
    @State private var resetToken = 0
    @State private var transferMessage: String?
    @State private var nativeSize: VideoResolution?
    @State private var choseNative = false
    @State private var customFPS = false
    @State private var customBitrate = false
    @State private var bitrateDraft: Double?
    var body: some View {
        // The same split view, sidebar material and row style as the library window.
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
                .navigationSplitViewColumnWidth(220)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            VStack(spacing: 0) {
                if store.preview { Label("Design preview · Sample settings", systemImage: "photo").font(.caption).foregroundStyle(.secondary).padding(.top, 10) }
                paneContent.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                Text(transferMessage ?? (store.streamActive ? "Stream settings are locked while streaming. Overlay controls remain available." : "Changes save automatically. App updates are manual."))
                    .font(.caption).foregroundStyle(.secondary).padding(12)
            }
            .background(NativeCrimsonTheme.surfaceColor(crimson))
        }
        .crimsonGlassTheme()
        .background(NativeTouchBarAccessory(commands: [
            .init("settings.status", "Settings · \(pane.rawValue)", "gearshape", width: 200, enabled: false),
            .init("settings.touchbar", touchBarFullWidth ? "Full Width: On" : "Full Width: Off", "arrow.left.and.right", width: 154) { changeTouchBarWidth(!touchBarFullWidth) },
            .init("settings.close", "Back to App", "arrow.uturn.backward", width: 132) { store.settingsWindow?.close() }
        ], crimson: crimson).frame(width: 0, height: 0))
        .background(NativeWindowAccessor { store.settingsWindow = $0; $0?.identifier = NSUserInterfaceItemIdentifier("native-settings"); $0?.setAccessibilityIdentifier("native-settings")
            if store.preview, let window = $0 { DispatchQueue.main.async { window.makeKeyAndOrderFront(nil) } } }.frame(width: 0, height: 0))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            if let window = notification.object as? NSWindow, window === store.settingsWindow { refreshNativeResolution() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in refreshNativeResolution() }
        .onAppear {
            refreshNativeResolution()
            guard store.preview, let screen = nativeArgument("--preview-screen") else { return }
            let name = screen.replacingOccurrences(of: "settings-", with: "").capitalized
            if screen == "settings-overlay" { pane = .overlay }
            else if screen == "settings-library" { pane = .library }
            else if screen == "settings-games" { pane = .games }
            else { pane = SettingsPane(rawValue: name) ?? .video }
        }
        .alert(item: Binding(get: { store.message?.settingsScene == true ? store.message : nil }, set: { store.message = $0 })) { message in
            Alert(title: Text(message.title), message: Text(message.detail), dismissButton: .default(Text("OK")))
        }
    }

    // MARK: Sidebar and search

    private var matches: [SettingMatch] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        var found: [SettingMatch] = []
        for candidate in SettingsPane.allCases {
            let titles = candidate.keys.map(label) + candidate.searchTitles
            let hits = titles.filter { $0.localizedCaseInsensitiveContains(text) }
            if hits.isEmpty && candidate.rawValue.localizedCaseInsensitiveContains(text) {
                found.append(SettingMatch(title: candidate.rawValue, pane: candidate))
            }
            for title in hits where !found.contains(SettingMatch(title: title, pane: candidate)) {
                found.append(SettingMatch(title: title, pane: candidate))
            }
        }
        return found
    }

    private var paneSelection: Binding<SettingsPane?> {
        Binding(get: { pane }, set: { if let value = $0 { pane = value } })
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            NativeSearchField(prompt: "Search Settings", text: $query)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .accessibilityIdentifier("settings-search")
            if query.isEmpty {
                List(selection: paneSelection) {
                    ForEach(SettingsPane.allCases) { item in
                        NativeSidebarRow(symbol: item.symbol, title: item.rawValue)
                            .sidebarSelection(pane == item)
                            .tag(item)
                            .accessibilityIdentifier("settings-pane-" + item.rawValue.lowercased())
                    }
                }.listStyle(.sidebar)
            } else {
                searchResults
            }
            Divider()
            HStack(spacing: 8) {
                Button("Export…") { exportSettings() }.help("Save all MoonlightLG settings to a file")
                Button("Import…") { importSettings() }.help("Load settings from a file").disabled(store.streamActive)
            }.controlSize(.small).padding(10)
        }
    }

    @ViewBuilder private var searchResults: some View {
        let found = matches
        if found.isEmpty {
            ContentUnavailableView.search(text: query).frame(maxHeight: .infinity)
        } else {
            List {
                ForEach(found, id: \.self) { match in
                    Button { pane = match.pane; query = "" } label: {
                        NativeSidebarRow(symbol: match.pane.symbol, title: match.title, subtitle: match.pane.rawValue)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.listStyle(.sidebar)
        }
    }

    // MARK: Panes

    @ViewBuilder private var paneContent: some View {
        if store.fields.isEmpty && pane.engine {
            ContentUnavailableView("Settings Unavailable", systemImage: "gearshape", description: Text("Open the main window and connect to the streaming engine first."))
        } else {
            Form {
                if pane.engine {
                    Section(pane.rawValue) {
                        if pane == .video { resolutionPicker }
                        ForEach(pane.keys.compactMap { key in store.fields.first { $0.id == key } }) { field in preference(field) }
                    }
                    .disabled(!store.ready || store.streamActive || store.pairing != nil)
                }
                if pane == .appearance { appearanceSections }
                if pane == .recording { RecordingSettings().disabled(store.streamActive) }
                if pane == .games { GameLibrarySettings(computers: store.computers) }
                if pane == .library { LibraryPlayerSettings() }
                if pane == .overlay { OverlaySettings() }
                if pane == .shortcuts { ShortcutSettings() }
                if pane == .video { videoExtras }
                if pane == .input { inputExtras }
                if pane == .network { networkExtras }
                if pane.resettable {
                    Section {
                        Button("Restore \(pane.rawValue) Defaults") { reset(pane) }
                            .accessibilityIdentifier("settings-reset-" + pane.rawValue.lowercased())
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(crimson ? .hidden : .automatic)
            .id("\(pane.rawValue)-\(resetToken)")
        }
    }

    @ViewBuilder private var appearanceSections: some View {
        Section("Theme") {
            Toggle("Crimson Glass", isOn: $crimson).accessibilityIdentifier("crimson-glass-toggle")
            Text("Near-black surfaces, crimson accents and matching moon artwork across the library, recordings, connection screen, stream overlays and Touch Bar. Native Liquid Glass remains active on supported macOS versions. Turn off for the original Moonlight theme, which you can make light or dark and give any accent color.").foregroundStyle(.secondary)
            if !crimson {
                Picker("Appearance", selection: $themeAppearance) {
                    Text("Match System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }.accessibilityIdentifier("theme-appearance")
                Picker("Accent Color", selection: $themeAccent) {
                    Text("Mac Accent Color").tag("system")
                    ForEach(NativeCrimsonTheme.accents) { accent in
                        Label { Text(accent.name) } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(accent.color)
                        }.tag(accent.id)
                    }
                }.accessibilityIdentifier("theme-accent")
                Text("Used by the library, Settings, recordings, the connection screen, stream controls and Touch Bar. Stream panels pick up changes right away.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        Section("App") {
            Picker("App Icon", selection: $appIcon) {
                Text("Match Theme").tag("theme"); Text("Crimson").tag("crimson"); Text("Moonlight").tag("moonlight")
            }.accessibilityIdentifier("app-icon")
            Picker("Startup Animation", selection: $startupAnimation) {
                Text("Full").tag("full"); Text("Short").tag("short"); Text("Off").tag("off")
            }.accessibilityIdentifier("startup-animation")
            Picker("Animation Speed", selection: $animationSpeed) {
                Text("Normal").tag("normal"); Text("Fast").tag("fast"); Text("Off").tag("off")
            }.accessibilityIdentifier("animation-speed")
            Picker("Animation Quality", selection: $animationQuality) {
                Text("Low (lightest)").tag("low"); Text("Balanced").tag("balanced"); Text("High").tag("high"); Text("Full (heaviest)").tag("full")
            }.accessibilityIdentifier("animation-quality")
            Text("The icon changes in the Dock while MoonlightLG runs. Short plays the startup animation at double speed; Escape always skips it. Animation Speed sets the crossfades between the library, streams and the recordings player. With Reduce Motion on in System Settings, they are always off. Animation Quality sets how many pixels the startup and connection animations draw before they are scaled to the window: Low draws at most 960 × 600, Balanced 1280 × 800, High 1920 × 1200 and Full every pixel. Text and buttons stay sharp at every setting.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section("Touch Bar") {
            Toggle("Show live stats on the main Touch Bar", isOn: $touchBarLiveStats)
                .accessibilityIdentifier("touchbar-live-stats-toggle")
                .disabled(store.streamActive)
            Text("FPS, network latency and bitrate stay visible beside Capture and Controls. Full-width mode adds timing, drops and local hardware readings as space permits. The on-screen Statistics window is separate. Applies to the next stream.")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("Use full Touch Bar", isOn: Binding(get: { touchBarFullWidth }, set: changeTouchBarWidth))
                .accessibilityIdentifier("touchbar-full-width-toggle")
            Text("Off by default: keep the macOS Control Strip. On: give MoonlightLG the full app bar by hiding the strip only for MoonlightLG and its streaming window. Turn off or switch apps to restore the system strip. Applies to the active library, settings or streaming window.")
                .font(.callout).foregroundStyle(.secondary)
            Text("Uses an undocumented AppKit presentation hook only while MoonlightLG is active. Compatibility varies by macOS version; other apps keep their normal bar.")
                .font(.caption).foregroundStyle(.secondary)
            if touchBarError || touchBarFullWidthUnavailable { Text("Full-width controls could not be displayed, or the previous per-app preference could not be restored. The standard Touch Bar has been restored.").foregroundStyle(.red) }
        }
    }

    @ViewBuilder private var videoExtras: some View {
        PictureSettings(store: store).disabled(store.streamActive)
        #if arch(arm64)
        Section("Apple Silicon Experiment") {
            Toggle("Asynchronous Metal Presentation", isOn: $asyncMetalPresentation)
                .accessibilityIdentifier("async-metal-presentation-toggle")
            Text("Applies to the next stream. Select Metal, enable Vertical Sync, and use hardware video decoding for this comparison.")
                .font(.callout).foregroundStyle(.secondary)
        }.disabled(store.streamActive)
        #endif
        Section {
            Text("Automatic selections use Moonlight Qt's normal capability checks. HDR and codecs depend on your Mac, display and host.").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var inputExtras: some View {
        Section("Mouse Diagnostics") {
            Picker("Capture comparison", selection: $mouseDiagnostics) {
                Text("Off").tag(0)
                Text("Log MoonlightLG Capture").tag(1)
                Text("Log Stock Focus Behavior").tag(2)
            }.accessibilityIdentifier("mouse-capture-comparison")
            Text("Applies to the next stream. Stock focus behavior tests relative mouse mode and may require clicking the stream to capture again after switching windows. Timing and capture counts go to the stream log.")
                .font(.callout).foregroundStyle(.secondary)
        }.disabled(store.streamActive)
        Section { Text("Hide the stream window with Close Stream Window (Control–Option–Shift–Q by default). End the stream with Disconnect or Start + Select + L1 + R1. Disconnect and Exit also quits the host game. In the library, use the D-pad to select games, A to launch, and shoulder buttons to switch computers.").foregroundStyle(.secondary) }
    }

    @ViewBuilder private var networkExtras: some View {
        Section {
            Button(store.testingConnection ? "Testing Internet Streaming Ports…" : "Test Internet Streaming Ports") { store.testConnection() }
                .disabled(store.testingConnection)
            Button("Open Local Network Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
            }
            Text("Allow MoonlightLG to access your local network. Host networking and pairing are handled by the Moonlight Qt engine.").foregroundStyle(.secondary)
        }
        .disabled(!store.ready || store.streamActive || store.pairing != nil)
    }

    // MARK: Reset, export and import

    private static let overlaySuite = NativeCrimsonTheme.suite
    /// App-level preferences included in Export/Import (besides Crimson Glass and mouse diagnostics).
    private static let appKeys = LibraryPreferences.keys + [LibraryPreferences.favorites, EngineStore.streamEndKey] + PicturePreferences.keys
    private static let recorderKeys = ["enabled", "mode", "periodicKeyframes", "seekOptimize", "codec", "resolution", "fps", "bitrate", "replay", "replaySeconds", "directory", "nameStyle", RecordingPreferences.notifySaved]

    private func notifyOverlay() {
        UserDefaults(suiteName: Self.overlaySuite)?.synchronize()
        DistributedNotificationCenter.default().postNotificationName(NativeCrimsonTheme.changed, object: nil, userInfo: nil, deliverImmediately: true)
    }

    private func reset(_ target: SettingsPane) {
        switch target {
        case .appearance:
            crimson = true; touchBarLiveStats = true
            themeAccent = "system"; themeAppearance = "system"; appIcon = "theme"
            startupAnimation = "full"; animationSpeed = "normal"; animationQuality = "balanced"
            if touchBarFullWidth { changeTouchBarWidth(false) }
        case .shortcuts:
            UserDefaults(suiteName: Self.overlaySuite)?.removeObject(forKey: "shortcuts"); notifyOverlay()
        case .recording:
            let defaults = RecordingPreferences.defaults
            for key in Self.recorderKeys { defaults.removeObject(forKey: key) }
        case .library:
            for key in RecordingPreferences.libraryKeys { RecordingPreferences.defaults.removeObject(forKey: key) }
        case .games:
            for key in LibraryPreferences.keys + [EngineStore.streamEndKey] { UserDefaults.standard.removeObject(forKey: key) }
            UserDefaults(suiteName: Self.overlaySuite)?.removeObject(forKey: LibraryPreferences.headerLastFrame)
        default: break
        }
        resetToken += 1
    }

    /// JSON-safe copy of a preference domain.
    private static func portable(_ values: [String: Any], excluding: Set<String> = []) -> [String: Any] {
        values.filter { !excluding.contains($0.key) && JSONSerialization.isValidJSONObject([$0.value]) }
    }

    private var appValues: [String: Any] {
        var values: [String: Any] = [NativeCrimsonTheme.key: crimson, EngineStore.mouseDiagnosticsKey: mouseDiagnostics]
        for key in Self.appKeys { if let value = UserDefaults.standard.object(forKey: key) { values[key] = value } }
        return values
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MoonlightLG Settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["MoonlightLGVersion"] as? String ?? ""
        let channel = info["MoonlightLGReleaseChannel"] as? String ?? ""
        let document: [String: Any] = [
            "format": "MoonlightLG Settings",
            "formatVersion": 1,
            "appVersion": channel == "stable" ? version : version + channel,
            "streaming": Self.portable(store.values),
            "overlay": Self.portable(UserDefaults.standard.persistentDomain(forName: Self.overlaySuite) ?? [:]),
            "recording": Self.portable(UserDefaults.standard.persistentDomain(forName: RecordingPreferences.suite) ?? [:],
                                       excluding: [RecordingPreferences.positions, RecordingPreferences.lastSeen]),
            "app": Self.portable(appValues),
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
            transferMessage = "Settings exported to \(url.lastPathComponent)."
        } catch {
            transferMessage = "Settings could not be exported: \(error.localizedDescription)"
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url),
              let document = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              document["format"] as? String == "MoonlightLG Settings" else {
            transferMessage = "That file is not a MoonlightLG settings export."
            return
        }
        // Streaming settings: only the keys this engine knows.
        var applied = 0
        if let streaming = document["streaming"] as? [String: Any], !store.streamActive {
            for (key, value) in streaming where store.values[key] != nil {
                store.set(key, value); applied += 1
            }
        }
        if let overlay = document["overlay"] as? [String: Any], let defaults = UserDefaults(suiteName: Self.overlaySuite) {
            for (key, value) in overlay { defaults.set(value, forKey: key); applied += 1 }
            notifyOverlay()
        }
        if let recording = document["recording"] as? [String: Any] {
            for (key, value) in recording { RecordingPreferences.defaults.set(value, forKey: key); applied += 1 }
        }
        if let app = document["app"] as? [String: Any] {
            if let value = app[NativeCrimsonTheme.key] as? Bool { crimson = value; applied += 1 }
            if let value = app[EngineStore.mouseDiagnosticsKey] as? Int { mouseDiagnostics = value; applied += 1 }
            for key in Self.appKeys { if let value = app[key] { UserDefaults.standard.set(value, forKey: key); applied += 1 } }
        }
        resetToken += 1
        transferMessage = "Imported \(applied) settings from \(url.lastPathComponent)."
    }
    private func changeTouchBarWidth(_ enabled: Bool) {
        if store.preview { touchBarFullWidth = enabled; return }
        if NativeTouchBarPresentation.apply(enabled) { touchBarFullWidth = enabled; touchBarError = false }
        else { touchBarError = true }
    }
    private struct VideoResolution: Equatable {
        let width: Int
        let height: Int
        var id: String { "\(width)x\(height)" }
    }
    private var savedResolution: VideoResolution {
        VideoResolution(width: (store.values["width"] as? NSNumber)?.intValue ?? 1920,
                        height: (store.values["height"] as? NSNumber)?.intValue ?? 1080)
    }
    private var presets: [(String, VideoResolution)] {
        [("720p", VideoResolution(width: 1280, height: 720)),
         ("1080p", VideoResolution(width: 1920, height: 1080)),
         ("1440p", VideoResolution(width: 2560, height: 1440)),
         ("4K", VideoResolution(width: 3840, height: 2160))]
    }
    private var selectedResolution: String {
        if let nativeSize, nativeSize == savedResolution,
           choseNative || !presets.contains(where: { $0.1 == savedResolution }) { return "native" }
        return savedResolution.id
    }
    private var resolutionPicker: some View {
        Picker("Resolution", selection: Binding(get: { selectedResolution }, set: { choice in
            let size = choice == "native" ? nativeSize : presets.first(where: { $0.1.id == choice })?.1
            guard let size else { return }
            choseNative = choice == "native"
            if size != savedResolution { store.setResolution(width: size.width, height: size.height) }
        })) {
            ForEach(presets, id: \.0) { name, size in Text(name).tag(size.id) }
            Text(nativeSize.map { "Native (\($0.width) × \($0.height))" } ?? "Native (Unavailable)")
                .tag("native").disabled(nativeSize == nil)
            if !presets.contains(where: { $0.1 == savedResolution }), nativeSize != savedResolution {
                Text("Custom (\(savedResolution.width) × \(savedResolution.height))").tag(savedResolution.id)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("resolution-picker")
        .help("Native uses the monitor containing this Settings window. The selected dimensions are saved for future streams.")
    }
    private func refreshNativeResolution() {
        let screen = store.settingsWindow?.screen ?? NSScreen.main
        let displayID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        // Match stock Moonlight's native-mode detection, rather than logical
        // points or a scaled Retina framebuffer that can exceed panel resolution.
        let modes = CGDisplayCopyAllDisplayModes(displayID, nil) as? [CGDisplayMode] ?? []
        guard let mode = modes.first(where: { ($0.ioFlags & UInt32(kDisplayModeNativeFlag)) != 0 }),
              (320...16384).contains(mode.width), (240...16384).contains(mode.height) else {
            nativeSize = nil
            return
        }
        nativeSize = VideoResolution(width: mode.width, height: mode.height)
    }
    // MARK: Frame rate and bitrate presets

    private static let fpsPresets = [30, 60, 90, 120, 144, 240]
    private var fpsValue: Int { (store.values["fps"] as? NSNumber)?.intValue ?? 60 }
    private var bitrateValue: Int { (store.values["bitrateKbps"] as? NSNumber)?.intValue ?? 20000 }
    private var bitrateLimit: Int { (store.values["unlockBitrate"] as? Bool ?? false) ? 500000 : 150000 }
    /// The refresh rate of the display showing Settings.
    private var displayHz: Int {
        let screen = store.settingsWindow?.screen ?? NSScreen.main
        let hz = screen?.maximumFramesPerSecond ?? 60
        return hz > 0 ? hz : 60
    }
    private var fpsChoices: [Int] {
        var choices = Self.fpsPresets
        if !choices.contains(displayHz) { choices.append(displayHz); choices.sort() }
        return choices
    }
    private var fpsIsCustom: Bool { customFPS || !fpsChoices.contains(fpsValue) }
    private var bitrateIsCustom: Bool { customBitrate || bitrateValue % 500 != 0 || bitrateValue > bitrateLimit }

    private func fpsName(_ fps: Int) -> String {
        if fps == displayHz { return "\(fps) FPS (Display)" }
        return fps > displayHz ? "\(fps) FPS (above display)" : "\(fps) FPS"
    }

    /// Stock Moonlight's default bitrate for a resolution and frame rate (StreamingPreferences::getDefaultBitrate).
    static func defaultBitrate(width: Int, height: Int, fps: Int, yuv444: Bool) -> Int {
        let frameFactor = (fps <= 60 ? Double(fps) : (Double(fps) / 60).squareRoot() * 60) / 30
        let table: [(Double, Double)] = [(640 * 360, 1), (854 * 480, 2), (1280 * 720, 5), (1920 * 1080, 10), (2560 * 1440, 20), (3840 * 2160, 40)]
        let pixels = Double(width * height)
        var factor = table.last!.1
        for (index, entry) in table.enumerated() where pixels <= entry.0 {
            if pixels == entry.0 || index == 0 { factor = entry.1 }
            else {
                let lower = table[index - 1]
                factor = (pixels - lower.0) / (entry.0 - lower.0) * (entry.1 - lower.1) + lower.1
            }
            break
        }
        if yuv444 { factor *= 2 }
        return Int((factor * frameFactor).rounded()) * 1000
    }
    private var recommendedBitrate: Int {
        Self.defaultBitrate(width: (store.values["width"] as? NSNumber)?.intValue ?? 1920,
                                height: (store.values["height"] as? NSNumber)?.intValue ?? 1080,
                                fps: fpsValue, yuv444: store.values["enableYUV444"] as? Bool ?? false)
    }
    private static func mbpsText(_ kbps: Int) -> String {
        let mbps = Double(kbps) / 1000
        return mbps == mbps.rounded() ? "\(Int(mbps)) Mbps" : String(format: "%.1f Mbps", mbps)
    }

    @ViewBuilder private var frameRateRow: some View {
        LabeledContent("Frame Rate (FPS)") {
            HStack(spacing: 10) {
                if fpsIsCustom {
                    NativeIntegerPreferenceEditor(value: fpsValue, bounds: range("fps"), label: "Frame Rate (FPS)", identifier: "setting-fps") {
                        store.set("fps", $0)
                    }.frame(width: 80)
                } else {
                    Picker("Frame Rate (FPS)", selection: Binding(get: { fpsValue }, set: { store.set("fps", $0) })) {
                        ForEach(fpsChoices, id: \.self) { Text(fpsName($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .accessibilityIdentifier("fps-picker")
                }
                Toggle("Custom", isOn: Binding(get: { fpsIsCustom }, set: { on in
                    customFPS = on
                    // Leaving Custom picks the nearest preset.
                    if !on, !fpsChoices.contains(fpsValue) {
                        store.set("fps", fpsChoices.min(by: { abs($0 - fpsValue) < abs($1 - fpsValue) }) ?? 60)
                    }
                }))
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("fps-custom")
            }
        }
        .help("Presets include your display's refresh rate (\(displayHz) Hz). Custom accepts 10–480 FPS.")
    }

    @ViewBuilder private var bitrateRows: some View {
        let current = bitrateDraft.map { Int(($0 * 1000).rounded()) } ?? bitrateValue
        LabeledContent("Bitrate") {
            HStack(spacing: 10) {
                Text(Self.mbpsText(current)).monospacedDigit().foregroundStyle(.secondary)
                Toggle("Custom", isOn: Binding(get: { bitrateIsCustom }, set: { on in
                    customBitrate = on
                    if !on, bitrateValue % 500 != 0 || bitrateValue > bitrateLimit {
                        store.set("bitrateKbps", min(bitrateLimit, max(500, (bitrateValue / 500) * 500)))
                    }
                }))
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("bitrate-custom")
            }
        }
        if bitrateIsCustom {
            LabeledContent("Exact Bitrate (Kbps)") {
                NativeIntegerPreferenceEditor(value: bitrateValue, bounds: range("bitrateKbps"), label: "Bitrate (Kbps)", identifier: "setting-bitrateKbps") {
                    store.set("bitrateKbps", $0)
                }.frame(width: 100)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Slider(value: Binding(get: { bitrateDraft ?? Double(bitrateValue) / 1000 },
                                      set: { bitrateDraft = $0 }),
                       in: 0.5...(Double(bitrateLimit) / 1000), step: 0.5) {
                    Text("Bitrate")
                } minimumValueLabel: {
                    Text("0.5").font(.caption).foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Text("\(bitrateLimit / 1000)").font(.caption).foregroundStyle(.secondary)
                } onEditingChanged: { editing in
                    // Save once the drag ends instead of on every step.
                    if !editing, let draft = bitrateDraft {
                        bitrateDraft = nil
                        store.set("bitrateKbps", Int((draft * 1000).rounded()))
                    }
                }
                .labelsHidden()
                .accessibilityIdentifier("bitrate-slider")
                HStack {
                    Text("Recommended for this resolution and frame rate: \(Self.mbpsText(recommendedBitrate))")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Use Recommended") { store.set("bitrateKbps", min(recommendedBitrate, bitrateLimit)) }
                        .controlSize(.small)
                        .disabled(bitrateValue == recommendedBitrate)
                        .accessibilityIdentifier("bitrate-recommended")
                }
            }
        }
    }

    /// Vulkan is not offered on macOS: the engine always uses Metal there.
    private func shownChoices(_ field: PreferenceField) -> [PreferenceChoice] {
        field.id == "rendererSelection" ? field.choices.filter { $0.name != "RS_VULKAN" } : field.choices
    }

    @ViewBuilder private func preference(_ field: PreferenceField) -> some View {
        if field.id == "fps" {
            frameRateRow
        } else if field.id == "bitrateKbps" {
            bitrateRows
        } else if field.boolean {
            Toggle(label(field.id), isOn: Binding(get: { store.values[field.id] as? Bool ?? false }, set: { store.set(field.id, $0) }))
        } else if !field.choices.isEmpty {
            let choices = shownChoices(field)
            Picker(label(field.id), selection: Binding<Int>(get: { () -> Int in
                let value = (store.values[field.id] as? NSNumber)?.intValue ?? 0
                // A saved choice that is no longer offered shows as the first one (Automatic).
                return choices.contains { $0.value == value } ? value : (choices.first?.value ?? value)
            }, set: { store.set(field.id, $0) })) {
                ForEach(choices) { Text(choiceLabel($0.name)).tag($0.value) }
            }
        } else {
            let bounds = range(field.id)
            LabeledContent(label(field.id)) {
                NativeIntegerPreferenceEditor(value: (store.values[field.id] as? NSNumber)?.intValue ?? bounds.lowerBound,
                                              bounds: bounds, label: label(field.id), identifier: "setting-" + field.id) {
                    store.set(field.id, $0)
                }.frame(width: 100)
            }
        }
    }
    private func range(_ key: String) -> ClosedRange<Int> {
        switch key { case "width": 320...16384; case "height": 240...16384; case "fps": 10...480; case "bitrateKbps": 500...((store.values["unlockBitrate"] as? Bool ?? false) ? 500000 : 150000); default: 0...500000 }
    }
    private func label(_ key: String) -> String {
        let names = ["width": "Resolution Width (pixels)", "height": "Resolution Height (pixels)", "fps": "Frame Rate (FPS)", "bitrateKbps": "Bitrate (Kbps)",
            "autoAdjustBitrate": "Adjust Bitrate with Resolution", "videoCodecConfig": "Video Codec", "videoDecoderSelection": "Video Decoder", "rendererSelection": "Video Renderer", "enableHdr": "HDR", "enableYUV444": "4:4:4 Chroma", "windowMode": "Stream Display Mode", "framePacing": "Frame Pacing", "enableVsync": "Vertical Sync",
            "audioConfig": "Audio Channels", "playAudioOnHost": "Play Audio on Host", "muteOnFocusLoss": "Mute When App Is Inactive", "multiController": "Multiple Controllers", "gamepadMouse": "Controller Mouse Emulation", "backgroundGamepad": "Controller Input in Background", "swapFaceButtons": "Swap Controller Face Buttons", "absoluteMouseMode": "Absolute Mouse Position", "absoluteTouchMode": "Absolute Touch Position", "swapMouseButtons": "Swap Mouse Buttons", "reverseScrollDirection": "Reverse Scroll Direction", "captureSysKeysMode": "Capture System Shortcuts", "enableMdns": "Discover Computers Automatically", "detectNetworkBlocking": "Detect Blocked Network Ports", "connectionWarnings": "Connection Warnings", "gameOptimizations": "Optimize Game Settings on Host", "quitAppAfter": "Quit Host App After Disconnecting", "configurationWarnings": "Configuration Warnings", "showPerformanceOverlay": "Performance Overlay", "keepAwake": "Keep Mac Awake While Streaming", "unlockBitrate": "Allow Higher Bitrates", "richPresence": "Discord Activity"]
        return names[key] ?? key
    }
    private func choiceLabel(_ key: String) -> String {
        let labels = ["VCC_AUTO": "Automatic", "VCC_FORCE_H264": "H.264", "VCC_FORCE_HEVC": "HEVC", "VCC_FORCE_AV1": "AV1",
            "VDS_AUTO": "Automatic", "VDS_FORCE_HARDWARE": "Hardware", "VDS_FORCE_SOFTWARE": "Software",
            "RS_AUTO": "Automatic", "RS_VULKAN": "Vulkan", "RS_METAL": "Metal", "RS_AVSBDL": "AVSampleBufferDisplayLayer",
            "WM_FULLSCREEN": "Full Screen", "WM_FULLSCREEN_DESKTOP": "Borderless Full Screen", "WM_WINDOWED": "Windowed",
            "AC_STEREO": "Stereo", "AC_51_SURROUND": "5.1 Surround", "AC_71_SURROUND": "7.1 Surround", "CSK_OFF": "Never", "CSK_FULLSCREEN": "Full Screen Only", "CSK_ALWAYS": "Always"]
        return labels[key] ?? key
    }
}

// A formatted SwiftUI value TextField may defer its binding write until Return
// or focus loss. Send each valid edit from AppKit's editing notification instead,
// so quitting while the bitrate field still has focus cannot discard the edit.
// Keep incomplete/out-of-range drafts local; asynchronous engine acknowledgments
// must not replace the text/caret while the user is typing.
struct NativeIntegerPreferenceEditor: NSViewRepresentable {
    var value: Int
    var bounds: ClosedRange<Int>
    var label: String
    var identifier: String
    var changed: (Int) -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var value: Int
        var bounds: ClosedRange<Int>
        var changed: (Int) -> Void
        var submitted: Int
        init(_ owner: NativeIntegerPreferenceEditor) {
            value = owner.value; submitted = owner.value; bounds = owner.bounds; changed = owner.changed
        }
        private func submit(_ field: NSTextField, finishing: Bool) {
            if let number = Int(field.stringValue), bounds.contains(number) {
                if number != submitted { submitted = number; changed(number) }
            } else if finishing { field.stringValue = String(submitted) }
        }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            submit(field, finishing: false)
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            submit(field, finishing: true)
            field.layer?.borderWidth = 0
        }
        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, field.focusRingType == .none else { return }
            // Crimson Glass: a crimson ring instead of the system's blue one.
            field.layer?.borderColor = NSColor(srgbRed: 0.95, green: 0.19, blue: 0.32, alpha: 1).cgColor // Crimson Glass accent
            field.layer?.borderWidth = 2
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: String(value))
        field.isEditable = true; field.isSelectable = true; field.isBezeled = true
        field.bezelStyle = .roundedBezel; field.alignment = .right
        field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.delegate = context.coordinator
        field.wantsLayer = true
        field.layer?.cornerRadius = 6
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        let owner = context.coordinator
        owner.value = value; owner.bounds = bounds; owner.changed = changed
        if field.currentEditor() == nil { field.stringValue = String(value); owner.submitted = value }
        let crimson = UserDefaults.standard.object(forKey: "crimsonGlass") as? Bool ?? true // NativeCrimsonTheme.key; kept literal so the editor builds on its own
        field.focusRingType = crimson ? .none : .default
        field.setAccessibilityLabel(label); field.setAccessibilityIdentifier(identifier)
        field.toolTip = "\(label) · \(bounds.lowerBound)…\(bounds.upperBound). Valid changes save while typing."
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 100, height: max(22, nsView.fittingSize.height))
    }
}

private struct OverlaySettings: View {
    private static let defaults = UserDefaults(suiteName: "com.moonlight-stream.NativeGlass.Overlay")!
    @AppStorage("streamStatsGraphs", store: Self.defaults) private var streamStatsGraphs = true
    @AppStorage("scale", store: Self.defaults) private var scale = 1.0
    @AppStorage("position", store: Self.defaults) private var position = "topLeft"
    @AppStorage("glassStreamOverlays", store: Self.defaults) private var glassStreamOverlays = false
    @AppStorage("statsWarnings", store: Self.defaults) private var statsWarnings = true
    @AppStorage("statsOpacity", store: Self.defaults) private var statsOpacity = 1.0
    @AppStorage("controlsPosition", store: Self.defaults) private var controlsPosition = "bottom"
    @State private var buttons = Self.savedButtons()
    @State private var hiddenStats = Self.defaults.stringArray(forKey: "hiddenStats") ?? []
    /// Statistic groups; ids match NativeStreamStats::group() in app/native/nativestreamstats.h.
    private static let statGroups = [("details", "Stream Details (resolution, codec)"), ("bitrate", "Bitrate"), ("fps", "Frame Rates"),
        ("hostLatency", "Host Latency"), ("networkLatency", "Network Latency"), ("drops", "Dropped Frames"), ("timing", "Decode, Queue and Render Times"),
        ("upscaling", "Upscaling and Sharpening (MetalFX)")]
    private func shown(_ id: String) -> Binding<Bool> {
        Binding(get: { !hiddenStats.contains(id) }, set: { show in
            if show { hiddenStats.removeAll { $0 == id } } else if !hiddenStats.contains(id) { hiddenStats.append(id) }
            Self.defaults.set(hiddenStats, forKey: "hiddenStats"); notify()
        })
    }
    private static func savedButtons() -> [Int] {
        guard let saved = defaults.array(forKey: "buttons") as? [Int] else { return [2,3,1,6,7] }
        var result: [Int] = []
        for id in saved where (0..<11).contains(id) && !result.contains(id) { result.append(id) }
        return result
    }
    private let names = ["Close Stream Window", "Release / Capture Input", "Full Screen", "Statistics", "Mouse Mode", "Cursor Visibility", "Minimize", "Paste Clipboard", "Pointer Region Lock", "Disconnect and Exit", "Keyboard Capture", "Show / Hide Controls"]
    var body: some View {
        Section("Overlay Performance") {
            Toggle("Glass Effects Over the Stream", isOn: $glassStreamOverlays)
                .accessibilityIdentifier("glass-stream-overlays")
            Text("Off (recommended): statistics, controls, hardware monitor and the stream title bar use solid surfaces. Glass blur over live video is redrawn for every frame and can cause stutter while an overlay is open. Applies to the next stream.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Statistics Overlay") {
            Toggle("Show Graphs", isOn: $streamStatsGraphs).accessibilityIdentifier("stream-statistics-graphs")
            HStack { Text("Size"); Slider(value: $scale, in: 0.8...1.5, step: 0.05); Text("\(Int(scale * 100))%").monospacedDigit().frame(width: 46) }
            Picker("Position", selection: $position) {
                Text("Top Left").tag("topLeft"); Text("Top Right").tag("topRight")
                Text("Bottom Left").tag("bottomLeft"); Text("Bottom Right").tag("bottomRight")
            }
            HStack { Text("Opacity"); Slider(value: $statsOpacity, in: 0.4...1, step: 0.05); Text("\(Int(statsOpacity * 100))%").monospacedDigit().frame(width: 46) }
                .accessibilityIdentifier("stats-opacity")
            Toggle("Warning Colors", isOn: $statsWarnings).accessibilityIdentifier("stats-warnings")
            Text("Amber and red mark high network latency (30 / 60 ms), host latency (10 / 20 ms) and dropped frames (1 / 5%).").font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("Statistics Shown") {
                ForEach(Self.statGroups.indices, id: \.self) { index in
                    Toggle(Self.statGroups[index].1, isOn: shown(Self.statGroups[index].0))
                }
            }.accessibilityIdentifier("stats-shown")
            Text("Graphs show the last minute. During captured gameplay the panel passes clicks through; release input to use its Graphs toggle or scroll.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Stream Controls") {
            Picker("Position", selection: $controlsPosition) {
                Text("Bottom").tag("bottom"); Text("Top").tag("top")
            }.accessibilityIdentifier("controls-position")
            Text("Set its show/hide binding in Shortcuts, or use the Moonlight menu bar menu. The visible pointer stays inside the stream window while controls are open. Done restores input; Disconnect ends the stream.").font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("Choose and Order Buttons") {
                ForEach(buttons, id: \.self) { id in
                    HStack {
                        Text(names[id]); Spacer()
                        Button { move(id, by: -1) } label: { Image(systemName: "arrow.up") }.disabled(buttons.first == id).help("Move \(names[id]) earlier")
                        Button { move(id, by: 1) } label: { Image(systemName: "arrow.down") }.disabled(buttons.last == id).help("Move \(names[id]) later")
                        Button { buttons.removeAll { $0 == id }; saveButtons() } label: { Image(systemName: "minus.circle") }.help("Remove \(names[id])")
                    }
                }
                Menu("Add Button") { ForEach((0..<11).filter { !buttons.contains($0) }, id: \.self) { id in Button(names[id]) { buttons.append(id); saveButtons() } } }
            }
            .accessibilityIdentifier("overlay-button-customization")
            Button("Restore Overlay Defaults") {
                scale = 1; position = "topLeft"; streamStatsGraphs = true; buttons = [2,3,1,6,7]
                statsOpacity = 1; statsWarnings = true; controlsPosition = "bottom"; hiddenStats = []
                Self.defaults.removeObject(forKey: "hiddenStats")
                saveButtons(); notify()
            }
        }
        .onChange(of: streamStatsGraphs) { _, _ in notify() }
        .onChange(of: scale) { _, _ in notify() }
        .onChange(of: position) { _, _ in notify() }
        .onChange(of: statsOpacity) { _, _ in notify() }
        .onChange(of: statsWarnings) { _, _ in notify() }
        .onChange(of: controlsPosition) { _, _ in notify() }
    }
    private func move(_ id: Int, by delta: Int) {
        guard let index = buttons.firstIndex(of: id), buttons.indices.contains(index + delta) else { return }
        buttons.swapAt(index, index + delta); saveButtons()
    }
    private func saveButtons() { Self.defaults.set(buttons, forKey: "buttons"); notify() }
    private func notify() {
        Self.defaults.synchronize()
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.moonlight-stream.NativeGlass.overlaySettingsChanged"), object: nil, userInfo: nil, deliverImmediately: true)
    }
}

private struct ShortcutSettings: View {
    private static let defaults = UserDefaults(suiteName: "com.moonlight-stream.NativeGlass.Overlay")!
    @State private var shortcuts = (Self.defaults.dictionary(forKey: "shortcuts") as? [String: [String: Any]]) ?? [:]
    @State private var shortcutError: String?
    private let names = ["Close Stream Window", "Release / Capture Input", "Full Screen", "Statistics", "Mouse Mode", "Cursor Visibility", "Minimize", "Paste Clipboard", "Pointer Region Lock", "Disconnect and Exit", "Keyboard Capture", "Show / Hide Controls", "Disconnect"]
    private let defaultKeys = Array("qzxsmcdvlekob").map(String.init)
    var body: some View {
        Section("Stream Shortcuts") {
            ForEach(0..<names.count, id: \.self) { id in
                VStack(alignment: .leading) {
                    Text(names[id])
                    HStack {
                        Picker("Modifiers", selection: Binding(get: { modifiers(id) }, set: { update(id, key: key(id), modifiers: $0) })) {
                            Text("⌃⌥⇧").tag(7); Text("⌘⌥⇧").tag(14); Text("⌃⌥").tag(3); Text("⌘⌥").tag(10)
                        }.labelsHidden()
                        Picker("Key", selection: Binding(get: { key(id) }, set: { update(id, key: $0, modifiers: modifiers(id)) })) {
                            ForEach(Array("abcdefghijklmnopqrstuvwxyz").map(String.init), id: \.self) { Text($0.uppercased()).tag($0) }
                        }.labelsHidden()
                    }
                }
            }
            if let shortcutError { Text(shortcutError).foregroundStyle(.red) }
            Text("These shortcuts control Moonlight locally. Ordinary keys still go to your host. Duplicate bindings are rejected.").font(.caption).foregroundStyle(.secondary)
        }
        Section {
            Button("Restore Shortcut Defaults") {
                shortcuts = [:]; shortcutError = nil
                Self.defaults.removeObject(forKey: "shortcuts"); notify()
            }
        }
    }
    private func key(_ id: Int) -> String { shortcuts[String(id)]?["key"] as? String ?? defaultKeys[id] }
    private func modifiers(_ id: Int) -> Int { shortcuts[String(id)]?["modifiers"] as? Int ?? 7 }
    private func update(_ id: Int, key: String, modifiers: Int) {
        guard !(0..<names.count).contains(where: { $0 != id && self.key($0) == key && self.modifiers($0) == modifiers }) else { shortcutError = "This shortcut is already assigned to another stream action."; return }
        shortcuts[String(id)] = ["key": key, "modifiers": modifiers]
        Self.defaults.set(shortcuts, forKey: "shortcuts"); shortcutError = nil; notify()
    }
    private func notify() {
        Self.defaults.synchronize()
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.moonlight-stream.NativeGlass.overlaySettingsChanged"), object: nil, userInfo: nil, deliverImmediately: true)
    }
}

private struct RecordingSettings: View {
    private static let defaults = UserDefaults(suiteName: "com.moonlight-stream.NativeGlass.Recording")!
    @AppStorage("enabled", store: defaults) private var enabled = false
    @AppStorage("mode", store: defaults) private var mode = 0
    @AppStorage("periodicKeyframes", store: defaults) private var periodicKeyframes = false
    @AppStorage("seekOptimize", store: defaults) private var seekOptimize = true
    @AppStorage("codec", store: defaults) private var codec = 1
    @AppStorage("resolution", store: defaults) private var resolution = 0
    @AppStorage("fps", store: defaults) private var fps = 0
    @AppStorage("bitrate", store: defaults) private var bitrate = 30
    @AppStorage("replay", store: defaults) private var replay = false
    @AppStorage("replaySeconds", store: defaults) private var seconds = 60
    @AppStorage("directory", store: defaults) private var directory = ""
    @AppStorage("nameStyle", store: defaults) private var nameStyle = 0
    @AppStorage(RecordingPreferences.notifySaved, store: defaults) private var notifySaved = false
    var body: some View {
        Section("Recording") {
            Toggle("Enable Recording Controls", isOn: $enabled).accessibilityIdentifier("recording-enabled")
            Text("Use Record / Stop and Save Instant Replay in the stream title bar. Changes apply to the next stream.").foregroundStyle(.secondary)
        }
        Section("Video Encoding") {
            Picker("Mode", selection: $mode) {
                Text("Original Stream Quality").tag(0)
                Text("Custom Hardware Encoding").tag(1)
            }
            if mode == 0 {
                Text("Copies H.264 or HEVC video without a second video encode. Resolution, frame rate and bitrate follow the host stream. Recording and replay request a host keyframe when needed, with limited retries. A keyframe can briefly increase bandwidth; no second video encode is performed.").foregroundStyle(.secondary)
                Toggle("Request Keyframes for Seeking (Experimental)", isOn: $periodicKeyframes)
                    .accessibilityIdentifier("recording-periodic-keyframes")
                Text("During Original Stream Quality recording, asks the host for a keyframe at most once every 10 seconds. The host controls when a keyframe arrives. Applies to the next stream.").foregroundStyle(.secondary)
                Toggle("Make Recordings Seekable", isOn: $seekOptimize)
                    .accessibilityIdentifier("recording-seek-optimize")
                Text("Hosts send very few keyframes, so long original-quality recordings seek slowly. When you stop a recording, MoonlightLG re-saves it in the background with a keyframe every 2 seconds, at a high bitrate based on the original. While you are still streaming it runs slowly (at most twice real time) so the stream keeps priority, then at full speed after you disconnect. The original file is replaced only after the new one is complete.").foregroundStyle(.secondary)
            } else {
                Picker("Codec", selection: $codec) { Text("H.264").tag(1); Text("HEVC").tag(2) }
                Picker("Resolution", selection: $resolution) {
                    Text("Stream Resolution").tag(0); Text("720p").tag(720); Text("1080p").tag(1080); Text("1440p").tag(1440); Text("4K").tag(2160)
                }
                Picker("Frame Rate", selection: $fps) { Text("Stream Frame Rate").tag(0); Text("30 fps").tag(30); Text("60 fps").tag(60); Text("120 fps").tag(120) }
                Stepper("Bitrate: \(bitrate) Mbps", value: $bitrate, in: 5...150, step: 5)
                Text("Requires the VideoToolbox decoder and an available hardware encoder. Support is checked when recording starts. SDR only in this U build; use Original Stream Quality for HDR. The app reports unsupported settings and does not fall back to software encoding.").foregroundStyle(.secondary)
            }
        }.disabled(!enabled)
        Section("Instant Replay") {
            Toggle("Buffer Instant Replay", isOn: $replay)
            Picker("Replay Length", selection: $seconds) { Text("30 seconds").tag(30); Text("60 seconds").tag(60); Text("5 minutes").tag(300) }
                .disabled(!replay)
            Text("30/60 seconds use up to 256 MB of memory. Five minutes uses a disk cache capped at 2 GB. A save can temporarily retain another buffer. Clips begin at a complete keyframe, so the available duration can be shorter than requested.").foregroundStyle(.secondary)
        }.disabled(!enabled)
        Section("Save Location") {
            LabeledContent("Folder", value: directory.isEmpty ? "Movies/MoonlightLG" : directory)
            Button("Choose Folder…") {
                let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
                if panel.runModal() == .OK, let url = panel.url { directory = url.path }
            }
            Button("Show Recordings") {
                let url = directory.isEmpty ? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("MoonlightLG") : URL(fileURLWithPath: directory)
                NSWorkspace.shared.open(url)
            }
            Picker("File Names", selection: $nameStyle) {
                Text("Host — Game — Date").tag(0); Text("Game — Date").tag(1)
                Text("Game — Host — Date").tag(2); Text("Date — Game").tag(3)
            }.accessibilityIdentifier("recording-name-style")
            Toggle("Notify When Saved", isOn: $notifySaved)
                .accessibilityIdentifier("recording-notify")
                .onChange(of: notifySaved) { _, on in if on { RecordingLibrary.requestNotificationPermission() } }
            Text("Audio is captured independently of local mute. Movies are written in fragments so a partial file may remain playable after an interruption. Disk limits and writer errors stop recording while the stream continues.").foregroundStyle(.secondary)
        }
    }
}

/// Settings for the Recordings library and its built-in player.
private struct LibraryPlayerSettings: View {
    @AppStorage(RecordingPreferences.grouping, store: RecordingPreferences.defaults) private var grouping = "hostGame"
    @AppStorage(RecordingPreferences.sort, store: RecordingPreferences.defaults) private var sort = "newest"
    @AppStorage(RecordingPreferences.layout, store: RecordingPreferences.defaults) private var layout = "grid"
    @AppStorage(RecordingPreferences.openIn, store: RecordingPreferences.defaults) private var openIn = "library"
    @AppStorage(RecordingPreferences.autoplay, store: RecordingPreferences.defaults) private var autoplay = true
    @AppStorage(RecordingPreferences.resume, store: RecordingPreferences.defaults) private var resume = true
    @AppStorage(RecordingPreferences.endAction, store: RecordingPreferences.defaults) private var endAction = "stop"
    @AppStorage(RecordingPreferences.trimMode, store: RecordingPreferences.defaults) private var trimMode = "copy"
    @AppStorage(RecordingPreferences.confirmDelete, store: RecordingPreferences.defaults) private var confirmDelete = "always"
    @AppStorage(RecordingPreferences.cleanupDays, store: RecordingPreferences.defaults) private var cleanupDays = 0
    @AppStorage(RecordingPreferences.cleanupGB, store: RecordingPreferences.defaults) private var cleanupGB = 0
    var body: some View {
        Section("Recordings Library") {
            Picker("Group Recordings", selection: $grouping) {
                Text("Host, then Game").tag("hostGame"); Text("Game").tag("game"); Text("Date").tag("date")
            }.accessibilityIdentifier("library-grouping")
            Picker("Sort Within Groups", selection: $sort) {
                Text("Newest First").tag("newest"); Text("Oldest First").tag("oldest")
                Text("Longest First").tag("longest"); Text("Largest First").tag("largest")
            }
            Picker("Layout", selection: $layout) { Text("Grid").tag("grid"); Text("List").tag("list") }
            Text("Open Recordings in the library sidebar. Thumbnails and lengths are read only while you are not streaming.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section("Player") {
            Picker("Open Clips In", selection: $openIn) {
                Text("The Library Window").tag("library"); Text("A Separate Window").tag("window")
            }.accessibilityIdentifier("player-open-in")
            Toggle("Start Playing Automatically", isOn: $autoplay)
            Toggle("Resume Where You Left Off", isOn: $resume)
            Picker("When a Clip Ends", selection: $endAction) {
                Text("Stop").tag("stop"); Text("Play the Next Clip").tag("next"); Text("Loop").tag("loop")
            }
            Text("Shift–Left Arrow and Shift–Right Arrow move between clips. Command–[ goes back to Recordings.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section("Trim and Delete") {
            Picker("Trimmed Clips", selection: $trimMode) {
                Text("Save as a New Copy").tag("copy"); Text("Replace the Original").tag("replace")
            }
            Text("Trimming never re-encodes: it is instant and keeps the original quality. Replacing moves the original to the Trash, and Edit → Undo brings it back.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Confirm Before Deleting", selection: $confirmDelete) {
                Text("Always").tag("always"); Text("Only When Deleting Several").tag("bulk"); Text("Never").tag("never")
            }
            Text("Deleted recordings go to the Trash. Edit → Undo restores them.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section("Auto-Cleanup") {
            Picker("Delete Old Recordings", selection: $cleanupDays) {
                Text("Never").tag(0); Text("After 30 Days").tag(30); Text("After 60 Days").tag(60); Text("After 90 Days").tag(90)
            }.accessibilityIdentifier("recordings-cleanup-age")
            Picker("Keep Folder Under", selection: $cleanupGB) {
                Text("No Limit").tag(0); Text("50 GB").tag(50); Text("100 GB").tag(100); Text("250 GB").tag(250); Text("500 GB").tag(500)
            }.accessibilityIdentifier("recordings-cleanup-size")
            Text("Off by default. When on, the oldest clips go to the Trash whenever MoonlightLG checks the recordings folder (at launch, after a stream and while Recordings is open), never during a stream. Clips marked Keep (Control-click a clip) are never removed.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// Settings for the game library and what happens when a stream ends.
private struct GameLibrarySettings: View {
    let computers: [Computer]
    @AppStorage(LibraryPreferences.launchHost) private var launchHost = "last"
    @AppStorage(LibraryPreferences.sort) private var gameSort = "host"
    @AppStorage(LibraryPreferences.cardSize) private var cardSize = "medium"
    @AppStorage(LibraryPreferences.favorites) private var favoritesText = ""
    @AppStorage(EngineStore.streamEndKey) private var streamEnd = "library"
    @AppStorage(LibraryPreferences.headerLastFrame, store: UserDefaults(suiteName: NativeCrimsonTheme.suite)) private var headerLastFrame = true
    var body: some View {
        Section("Computer Page") {
            Toggle("Use Last Stream Frame as Header", isOn: $headerLastFrame)
                .accessibilityIdentifier("library-header-last-frame")
            LabeledContent("Saved Frames") {
                Button("Delete Saved Frames") { ComputerBackdrop.forget() }
            }
            Text("When a stream ends, its last picture is kept as a small image on this Mac and shown blurred behind the computer's name. Without one, the computer's Desktop picture or box art is used.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section("Game Library") {
            Picker("Open at Launch", selection: $launchHost) {
                Text("Last Used Computer").tag("last")
                ForEach(computers) { Text($0.name).tag($0.id) }
                if launchHost != "last" && !computers.contains(where: { $0.id == launchHost }) {
                    Text("Unavailable Computer").tag(launchHost)
                }
            }.accessibilityIdentifier("library-launch-host")
            Picker("Sort Games", selection: $gameSort) {
                Text("Host Order").tag("host"); Text("Name").tag("name"); Text("Recently Played").tag("recent")
            }
            Picker("Card Size", selection: $cardSize) {
                Text("Small").tag("small"); Text("Medium").tag("medium"); Text("Large").tag("large")
            }
            LabeledContent("Favorites") {
                Button("Clear Favorites") { favoritesText = "" }.disabled(favoritesText.isEmpty)
            }
            Text("Favorites stay at the top of each computer's games. Add one from a game's context menu (Control-click). Sorting is also in the library's Options menu, and card size is on each computer's page.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section("Streaming") {
            Picker("When a Stream Ends", selection: $streamEnd) {
                Text("Show the Library").tag("library"); Text("Quit MoonlightLG").tag("quit")
            }.accessibilityIdentifier("stream-end-action")
            Text("Applies when you disconnect, not when you hide the stream window or use Switch Host. Recordings still being made seekable continue the next time MoonlightLG opens.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// Settings → Video: MetalFX upscaling, sharpening and brightness. They apply to
/// the next stream, use the Metal renderer, and show on the stats overlay and Touch Bar.
private struct PictureSettings: View {
    @ObservedObject var store: EngineStore
    @AppStorage(PicturePreferences.upscaling) private var upscaling = "off"
    @AppStorage(PicturePreferences.upscaleGuard) private var upscaleGuard = "balanced"
    @AppStorage(PicturePreferences.upscaleTarget) private var upscaleTarget = "panel"
    @AppStorage(PicturePreferences.windowedSync) private var windowedSync = "fast"
    @AppStorage(PicturePreferences.sharpness) private var sharpness = 0
    @AppStorage(PicturePreferences.sdrBrightness) private var sdrBrightness = 100
    @AppStorage(PicturePreferences.hdrPaperWhite) private var paperWhite = 0
    @AppStorage(PicturePreferences.hdrPeak) private var peak = 0

    private var streamSize: String {
        let width = (store.values["width"] as? NSNumber)?.intValue ?? 1920
        let height = (store.values["height"] as? NSNumber)?.intValue ?? 1080
        return "\(width) × \(height)"
    }

    var body: some View {
        Section("Latency") {
            Picker("V-Sync Mode", selection: $windowedSync) {
                Text("Fast: no tearing, each frame drawn as it arrives").tag("fast")
                Text("Fast, but off in a window (lowest delay there, may tear)").tag("off")
                Text("Standard: waits for the display's timer").tag("standard")
            }
            .accessibilityIdentifier("video-windowed-sync")
            Text("Applies while Vertical Sync is on, in a window and in full screen. Works best with Asynchronous Metal Presentation. Metal renderer only.")
                .font(.callout).foregroundStyle(.secondary)
        }
        #if arch(arm64)
        Section("Upscaling") {
            Picker("Upscaling", selection: $upscaling) {
                Text("Off").tag("off")
                Text("MetalFX").tag("metalfx")
            }
            .accessibilityIdentifier("picture-upscaling")
            if upscaling == "metalfx" {
                LabeledContent("Quick Setup") {
                    HStack {
                        Button("Stream 1080p") { store.setResolution(width: 1920, height: 1080) }
                        Button("Stream 1440p") { store.setResolution(width: 2560, height: 1440) }
                    }
                }
                Picker("Upscale To", selection: $upscaleTarget) {
                    Text("The screen's real resolution (faster)").tag("panel")
                    Text("The window's full drawn size").tag("window")
                }
                .accessibilityIdentifier("picture-upscale-target")
                Picker("If MetalFX Is Slow", selection: $upscaleGuard) {
                    Text("Pause above 40% of a frame").tag("balanced")
                    Text("Pause above 15% of a frame (lowest latency)").tag("strict")
                    Text("Never pause").tag("never")
                }
                .accessibilityIdentifier("picture-upscale-guard")
                Text("Streams at \(streamSize) and upscales with Apple's MetalFX when the window is larger. On a scaled display, such as More Space, macOS draws more pixels than the screen has; the faster choice upscales only to the screen's real pixels and lets the last step fill the window. While you resize, it uses standard scaling until you let go. If upscaling stays slower than you chose here for about two seconds, it pauses for that stream. The stats overlay and the Touch Bar show the sizes and the time it takes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        #endif
        Section("Picture") {
            LabeledContent("Sharpening") {
                HStack {
                    Slider(value: Binding(get: { Double(sharpness) }, set: { sharpness = Int($0.rounded()) }), in: 0...100, step: 5)
                        .frame(maxWidth: 220)
                    Text(sharpness == 0 ? "Off" : "\(sharpness)%").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
            .accessibilityIdentifier("picture-sharpness")
            Text("Crisper edges and text, with or without upscaling. Limited to each pixel's neighbours, so it adds no halos.")
                .font(.callout).foregroundStyle(.secondary)
            LabeledContent("SDR Brightness") {
                HStack {
                    Slider(value: Binding(get: { Double(sdrBrightness) }, set: { sdrBrightness = Int($0.rounded()) }), in: 100...300, step: 10)
                        .frame(maxWidth: 220)
                    Text(sdrBrightness <= 100 ? "Standard" : "\(sdrBrightness)%").monospacedDigit().frame(width: 70, alignment: .trailing)
                }
            }
            .accessibilityIdentifier("picture-sdr-brightness")
            Text("Brightens streams that are not HDR on displays that can go brighter than normal white, such as a MacBook Pro's XDR display or an HDR monitor. Other displays are unchanged.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section("HDR Brightness") {
            Picker("Paper White", selection: $paperWhite) {
                Text("Automatic (203 nits)").tag(0)
                ForEach([100, 150, 250, 300, 400], id: \.self) { Text("\($0) nits").tag($0) }
            }
            .accessibilityIdentifier("picture-paper-white")
            Picker("Peak Brightness Limit", selection: $peak) {
                Text("From the Host").tag(0)
                ForEach([400, 600, 800, 1000, 1600], id: \.self) { Text("\($0) nits").tag($0) }
            }
            .accessibilityIdentifier("picture-peak")
            Text("Paper white sets how bright normal content in an HDR stream looks; higher is brighter. The peak limit caps the brightest highlights macOS maps to your display. Both only change the HDR information given to macOS, so they cost nothing.")
                .font(.callout).foregroundStyle(.secondary)
        }
        Section {
            Text("Applies to the next stream. These use the Metal renderer, which Automatic always picks on macOS, and are off by default.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Restore Picture Defaults") {
                for key in PicturePreferences.keys { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
    }
}
