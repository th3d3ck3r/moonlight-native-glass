import AppKit
import SwiftUI
import CoreImage
import ImageIO

/// Library display preferences (app defaults). Keep in step with the Library pane in Settings.
enum LibraryPreferences {
    static let cardSize = "libraryCardSize"   // "small", "medium" (default), "large"
    static let sort = "libraryGameSort"       // "host" (host order, default), "name", "recent"
    static let favorites = "libraryFavorites" // "computerID/appID" lines
    static let launchHost = "libraryLaunchHost" // "last" (default) or a computer id
    static let keys = [cardSize, sort, launchHost]
    static func cardWidth(_ size: String) -> CGFloat { size == "small" ? 120 : (size == "large" ? 190 : 150) }
    static func favoriteKey(_ computer: String, _ game: Int) -> String { "\(computer)/\(game)" }
    /// Shared with the engine, which saves the frames (on unless turned off).
    static let headerLastFrame = "headerLastFrame"
}

struct LibraryView: View {
    @Environment(\.crimsonGlassEnabled) private var crimson
    @ObservedObject var store: EngineStore
    var interactive = true
    var sizesPreviewWindow = true
    var reportWindow: ((NSWindow?) -> Void)? = nil
    @Environment(\.openSettings) private var openSettings
    @State private var previewConfigured = false
    @State private var search = ""
    @State private var showHidden = false
    @State private var addPresented = false
    @State private var details: Computer?
    @State private var removal: Computer?
    @State private var quitApp: Computer?
    @State private var rename: Computer?
    @FocusState private var focusedGame: Int?
    @StateObject private var controller = NativeControllerNavigation()
    @State private var columnCount = 4
    @AppStorage(LibraryPreferences.cardSize) private var cardSize = "medium"
    @AppStorage(LibraryPreferences.sort) private var gameSort = "host"
    @AppStorage(LibraryPreferences.favorites) private var favoritesText = ""

    private var favorites: Set<String> { Set(favoritesText.split(separator: "\n").map(String.init)) }
    private func isFavorite(_ computer: Computer, _ game: Game) -> Bool {
        favorites.contains(LibraryPreferences.favoriteKey(computer.id, game.id))
    }
    private func toggleFavorite(_ computer: Computer, _ game: Game) {
        var set = favorites
        let key = LibraryPreferences.favoriteKey(computer.id, game.id)
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
        favoritesText = set.sorted().joined(separator: "\n")
    }
    /// Shown games: favorites first, then the chosen order (host order, A–Z or recently played).
    private var games: [Game] {
        guard let computer = store.selected else { return [] }
        let shown = computer.apps.filter { (showHidden || !$0.hidden || $0.id == computer.runningApp) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
        let starred = favorites
        let played = store.lastPlayed
        let order = Dictionary(shown.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return shown.sorted { a, b in
            let fa = starred.contains(LibraryPreferences.favoriteKey(computer.id, a.id))
            let fb = starred.contains(LibraryPreferences.favoriteKey(computer.id, b.id))
            if fa != fb { return fa }
            switch gameSort {
            case "name":
                let names = a.name.localizedStandardCompare(b.name)
                if names != .orderedSame { return names == .orderedAscending }
            case "recent":
                let pa = played[LibraryPreferences.favoriteKey(computer.id, a.id)] ?? 0
                let pb = played[LibraryPreferences.favoriteKey(computer.id, b.id)] ?? 0
                if pa != pb { return pa > pb }
            default: break
            }
            return order[a.id, default: 0] < order[b.id, default: 0]
        }
    }
    private var controlsEnabled: Bool { store.ready && store.connectionJourney == nil && !store.streamActive && store.pairing == nil && !store.addingHost && !store.testingConnection }

    private var touchCommands: [NativeTouchBarCommand] {
        guard store.connectionJourney == nil else { return [] }
        let selected = store.selected
        let game = games.first { $0.id == focusedGame }
        let index = store.computers.firstIndex { $0.id == store.selectedID } ?? 0
        var commands: [NativeTouchBarCommand] = [
            .init("library.status", selected.map { "\($0.name)\n\($0.status) · \($0.apps.count) games" } ?? "MoonlightLG\n\(store.status)", "moon.fill", width: 178, enabled: false),
            .init("library.previous", "", "chevron.left", width: 36, enabled: controlsEnabled && index > 0) {
                store.selectedID = store.computers[index - 1].id
            },
            .init("library.next", "", "chevron.right", width: 36, enabled: controlsEnabled && index + 1 < store.computers.count) {
                store.selectedID = store.computers[index + 1].id
            },
            .init("library.refresh", "Refresh", "arrow.clockwise", width: 82, enabled: controlsEnabled) { store.refresh() }
        ]
        if let selected, !selected.online {
            commands.append(.init("library.host", "Wake", "power", width: 126, enabled: controlsEnabled) { store.send("wake", ["host": selected.id]) })
        } else if let selected, !selected.paired {
            commands.append(.init("library.host", "Pair", "link", width: 126, enabled: controlsEnabled) { store.pair(selected) })
        } else {
            commands.append(.init("library.host", game.map { "Play \($0.name)" } ?? "Select a game", "play.fill", width: 126,
                                  enabled: controlsEnabled && selected?.supported == true && game != nil) {
                if let selected, let game { store.startStream(selected, game: game) }
            })
        }
        commands.append(.init("library.add", "Add", "plus", width: 58, enabled: controlsEnabled) { addPresented = true })
        commands.append(.init("library.settings", "Settings", "gearshape", width: 86) { openSettings() })
        return commands
    }

    // The library view is split into stages so the Swift compiler can
    // type-check each part quickly (newer SDKs time out on one long chain).
    var body: some View {
        withDialogs
        .onReceive(NotificationCenter.default.publisher(for: .nativeAddComputer)) { _ in if controlsEnabled { addPresented = true } }
        .onAppear { configureController(); configurePreviewScreen() }
        .onDisappear { controller.stop() }
        .onChange(of: interactive) { _, enabled in if enabled { configureController() } else { controller.stop() } }
        .onChange(of: store.streamActive) { _, active in if active { controller.stop() } else { configureController() } }
        .onChange(of: store.connectionJourney?.id) { _, id in if id != nil { controller.stop() } else { configureController() } }
        .onChange(of: store.selectedID) { _, _ in focusedGame = nil; search = "" }
        .onChange(of: store.recordingsSelected) { _, selected in
            focusedGame = nil; search = ""
            if !selected { RecordingLibrary.shared.playing = nil }
        }
    }

    private var splitView: some View {
        NavigationSplitView { sidebar } detail: { detail }
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            Section("Computers") {
                ForEach(store.computers) { computer in
                    ComputerRow(computer: computer)
                        // Paint inside the native selection without replacing
                        // List's selection binding, focus or keyboard handling.
                        .sidebarSelection(store.selectedID == computer.id && !store.recordingsSelected)
                        .tag(computer.id)
                        .contextMenu { computerActions(computer) }
                }
            }
            Section("Library") {
                RecordingsSidebarRow(library: RecordingLibrary.shared)
                    .sidebarSelection(store.recordingsSelected)
                    .tag(Self.recordingsTag)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 340)
        .navigationTitle("Computers")
    }

    /// The sidebar selects either a computer or the Recordings library.
    private static let recordingsTag = "moonlightlg.sidebar.recordings"
    private var sidebarSelection: Binding<String?> {
        Binding(get: { store.recordingsSelected ? Self.recordingsTag : store.selectedID },
                set: { value in
                    if value == Self.recordingsTag {
                        store.recordingsSelected = true
                    } else {
                        store.recordingsSelected = false
                        store.selectedID = value
                    }
                })
    }

    private var detailTitle: String {
        store.recordingsSelected ? "Recordings" : (store.selected?.name ?? "MoonlightLG")
    }

    @ViewBuilder private var detailContent: some View {
        if store.recordingsSelected { RecordingsView(library: RecordingLibrary.shared, search: search) }
        else if let computer = store.selected { library(computer) }
        else { computersOverview }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if store.preview {
                Label("Design preview · Sample content", systemImage: "photo")
                    .font(.callout).foregroundStyle(.secondary).padding(10)
            }
            detailContent
            statusBar
        }
        .background(NativeCrimsonTheme.surfaceColor(crimson))
        .navigationTitle(detailTitle)
        .searchable(text: $search, prompt: store.recordingsSelected ? "Search recordings" : "Search games")
        .toolbar {
            ToolbarItemGroup {
                Button { addPresented = true } label: { Label("Add Computer", systemImage: "plus") }
                    .help("Add a computer by hostname or IP address").disabled(!controlsEnabled)
                Button { store.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .help("Refresh computers").disabled(store.streamActive)
                if let computer = store.selected, !store.recordingsSelected {
                    Button { details = computer } label: { Label("Computer Details", systemImage: "info.circle") }
                        .help("Show computer details")
                }
                Menu {
                    Toggle("Show Hidden Games", isOn: $showHidden)
                    Divider()
                    Picker("Sort Games", selection: $gameSort) {
                        Text("Host Order").tag("host"); Text("Name").tag("name"); Text("Recently Played").tag("recent")
                    }
                } label: { Label("Library Options", systemImage: "line.3.horizontal.decrease.circle") }
                .help("Game library options")
                SettingsLink { Label("Settings", systemImage: "gearshape") }.help("Streaming settings")
            }
        }
    }

    private var withSheets: some View {
        splitView
        .crimsonGlassTheme()
        .background(NativeTouchBarAccessory(commands: touchCommands, crimson: crimson, artState: .idle).frame(width: 0, height: 0))
        .sheet(isPresented: $addPresented) { AddComputerSheet(store: store).crimsonGlassTheme() }
        .sheet(item: $store.pairing) { request in PairingSheet(request: request).crimsonGlassTheme().interactiveDismissDisabled() }
        .sheet(item: $details) { ComputerDetailsSheet(computer: $0).crimsonGlassTheme() }
        .sheet(item: $rename) { RenameComputerSheet(store: store, computer: $0).crimsonGlassTheme() }
        .background(NativeWindowAccessor { libraryWindowAttached($0) }.frame(width: 0, height: 0))
    }

    private var withDialogs: some View {
        withSheets
        .alert(item: libraryMessage) { message in Alert(title: Text(message.title), message: Text(message.detail), dismissButton: .default(Text("OK"))) }
        .confirmationDialog("Remove \(removal?.name ?? "computer")?", isPresented: removalPresented, titleVisibility: .visible) {
            if let computer = removal { Button("Remove Computer", role: .destructive) { store.send("remove", ["host": computer.id]); ComputerBackdrop.forget(computer.id) } }
        } message: { Text("This removes the saved computer and pairing from this app.") }
        .confirmationDialog("Quit the running app?", isPresented: quitAppPresented, titleVisibility: .visible) {
            if let computer = quitApp { Button("Quit App", role: .destructive) { store.send("quitApp", ["host": computer.id]) } }
        } message: { Text("Unsaved progress on the host may be lost.") }
        .confirmationDialog("Quit \(store.quitRequired ?? "the running app")?", isPresented: quitRequiredPresented, titleVisibility: .visible) {
            Button("Quit and Start Selected Game", role: .destructive) { store.confirmQuit() }
            Button("Cancel", role: .cancel) { store.cancelLaunch() }
        } message: { Text("Unsaved progress in the running app may be lost.") }
        .overlay { previewConnection }
    }

    /// The connection screen drawn inside the library, for UI-test previews only.
    @ViewBuilder private var previewConnection: some View {
        if store.preview, let journey = store.connectionJourney {
            let frame: Double? = Double(nativeArgument("--connection-frame") ?? "")
            let reduceMotion: Bool? = CommandLine.arguments.contains("--connection-reduce-motion") ? true : nil
            NativeConnectionView(journey: journey, warnings: store.warnings, canRetry: !store.streamActive,
                previewTime: frame, reduceMotionOverride: reduceMotion,
                cancel: { store.cancelLaunch() }, proceed: { store.continueToStream() }, retry: { store.retryConnection() })
                .id(journey.id)
        }
    }

    private func libraryWindowAttached(_ window: NSWindow?) {
        // A removed view reports nil; never forget the library window.
        if let window { store.libraryWindow = window }
        window?.identifier = NSUserInterfaceItemIdentifier("native-library")
        window?.setAccessibilityIdentifier("native-library")
        reportWindow?(window)
        if store.preview && sizesPreviewWindow {
            let compact = CommandLine.arguments.contains("--compact")
            window?.setContentSize(NSSize(width: compact ? 680 : 1080, height: compact ? 460 : 720))
        }
    }

    private var libraryMessage: Binding<NativeMessage?> {
        Binding(get: { store.message?.settingsScene == false ? store.message : nil }, set: { store.message = $0 })
    }
    private var removalPresented: Binding<Bool> {
        Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })
    }
    private var quitAppPresented: Binding<Bool> {
        Binding(get: { quitApp != nil }, set: { if !$0 { quitApp = nil } })
    }
    private var quitRequiredPresented: Binding<Bool> {
        Binding(get: { store.quitRequired != nil }, set: { if !$0 { store.dismissQuitConfirmation() } })
    }

    /// A computer's home: a header with its backdrop, details and main action,
    /// then its apps.
    private func library(_ computer: Computer) -> some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ComputerHero(computer: computer, summary: summary(computer), width: geometry.size.width,
                                 // The engine saved a stream's last frame (Disconnect, ⇧⌃⌥Q).
                                 refresh: store.backdropVersion) {
                        heroAction(computer)
                        SettingsLink { HeroCircleLabel(symbol: "slider.horizontal.3") }
                            .buttonStyle(.plain).help("Streaming settings")
                        Menu { computerActions(computer) } label: { HeroCircleLabel(symbol: "ellipsis") }
                            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
                            .help("More actions for \(computer.name)")
                    }
                    apps(computer)
                }
            }
            .onAppear { columnCount = columns(geometry.size.width) }
            .onChange(of: geometry.size.width) { _, width in columnCount = columns(width) }
            .onChange(of: cardSize) { _, _ in columnCount = columns(geometry.size.width) }
        }
    }

    /// The header's second line: state, then the stream resolution and frame rate.
    private func summary(_ computer: Computer) -> String {
        let width = (store.values["width"] as? NSNumber)?.intValue ?? 1920
        let height = (store.values["height"] as? NSNumber)?.intValue ?? 1080
        let fps = (store.values["fps"] as? NSNumber)?.intValue ?? 60
        return "\(computer.status) · \(width)×\(height) · \(fps) fps"
    }

    /// The header's main button: resume, connect to Desktop or the running app,
    /// pair or wake, matching the computer's state.
    @ViewBuilder private func heroAction(_ computer: Computer) -> some View {
        let visible = computer.apps.filter { !$0.hidden || $0.id == computer.runningApp }
        if let streaming = computer.apps.first(where: { store.isStreaming(computer, $0) }) {
            HeroPrimaryButton(title: "Resume \(streaming.name)", symbol: "play.fill") { store.restoreStreamWindow() }
                .accessibilityIdentifier("library-hero-resume")
        } else if computer.unknown {
            HeroPrimaryButton(title: "Checking Connection…", symbol: "hourglass") {}.disabled(true)
        } else if !computer.online {
            HeroPrimaryButton(title: "Wake Computer", symbol: "power") { store.send("wake", ["host": computer.id]) }
                .disabled(!controlsEnabled)
        } else if !computer.paired {
            HeroPrimaryButton(title: "Pair Computer", symbol: "link") { store.pair(computer) }.disabled(!controlsEnabled)
        } else if let target = visible.first(where: { $0.id == computer.runningApp }) ?? visible.first(where: { $0.name == "Desktop" }) ?? games.first {
            HeroPrimaryButton(title: target.name == "Desktop" ? "Connect to Desktop" : "Play \(target.name)", symbol: "play.fill") {
                store.startStream(computer, game: target)
            }
            .disabled(!controlsEnabled || !computer.supported)
            .accessibilityIdentifier("library-hero-play")
        }
    }

    @ViewBuilder private func apps(_ computer: Computer) -> some View {
        if computer.unknown {
            VStack(spacing: 12) {
                ProgressView()
                Text("Checking Connection…").font(.headline)
                Text("Contacting your computer's streaming service.").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: 280)
        } else if !computer.online {
            empty("Computer Offline", "Start the host's streaming service and check Local Network permission in System Settings.", symbol: "network.slash")
        } else if !computer.paired {
            empty("Pair Your Computer", "Pair with Sunshine or a compatible host to see your games and apps.", symbol: "link")
        } else if !computer.supported {
            empty("Host Version Not Supported", "Update the streaming service on your computer, then refresh its connection.", symbol: "exclamationmark.triangle")
        } else {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Apps").font(.title2.weight(.semibold))
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.3x3").foregroundStyle(.secondary)
                        Slider(value: cardSizeStep, in: 0...2, step: 1).frame(width: 110).controlSize(.small)
                        Image(systemName: "square.grid.2x2").foregroundStyle(.secondary)
                    }
                    .help("Card size").accessibilityElement(children: .combine).accessibilityLabel("Card size")
                }
                if games.isEmpty {
                    empty(search.isEmpty ? "No Games Yet" : "No Matching Games", search.isEmpty ? "Your host's app list will appear here when available. Use Refresh to check again." : "Try a different search.", symbol: "gamecontroller")
                } else {
                    gameGrid(computer)
                }
            }.padding(.horizontal, 40).padding(.vertical, 28)
        }
    }

    /// Card size as a slider position: small, medium, large.
    private var cardSizeStep: Binding<Double> {
        let sizes = ["small", "medium", "large"]
        return Binding(get: { Double(sizes.firstIndex(of: cardSize) ?? 1) },
                       set: { cardSize = sizes[min(2, max(0, Int($0.rounded())))] })
    }

    private func gameGrid(_ computer: Computer) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: LibraryPreferences.cardWidth(cardSize),
                                              maximum: LibraryPreferences.cardWidth(cardSize) * 1.43), spacing: 20)], spacing: 24) {
            ForEach(games) { game in
                let resumable = store.isStreaming(computer, game)
                Button { if resumable { store.restoreStreamWindow() } else { store.startStream(computer, game: game) } } label: {
                    GameCard(game: game, running: computer.runningApp == game.id, favorite: isFavorite(computer, game))
                        .padding(4)
                        .overlay(RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusPanel).strokeBorder(focusedGame == game.id ? NativeCrimsonTheme.tint(crimson) : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .focused($focusedGame, equals: game.id)
                .onMoveCommand { moveGames($0) }
                .help(resumable ? "Return to the \(game.name) stream" : "Stream \(game.name)")
                .onAppear { store.requestArtwork(computer, game: game) }
                // The game being streamed stays clickable: it brings the stream back.
                .disabled(!resumable && (!controlsEnabled || !computer.supported))
                .contextMenu {
                    Button("Stream \(game.name)") { store.startStream(computer, game: game) }.disabled(!controlsEnabled)
                    Button(isFavorite(computer, game) ? "Remove from Favorites" : "Add to Favorites") { toggleFavorite(computer, game) }
                    Button(game.hidden ? "Show Game" : "Hide Game") {
                        store.send("hideGame", ["host": computer.id, "app": game.id, "hidden": !game.hidden])
                    }.disabled(!controlsEnabled)
                    if computer.runningApp == game.id { Button("Quit App…", role: .destructive) { quitApp = computer }.disabled(!controlsEnabled) }
                }
            }
        }
    }

    private var computersOverview: some View {
        Group {
            if store.computers.isEmpty {
                VStack(spacing: 18) {
                    empty("Your Computers", "Computers running Sunshine or a compatible streaming host appear here. You can also add one by address.", symbol: "desktopcomputer")
                    Button("Add Computer…") { addPresented = true }.disabled(!controlsEnabled).padding(.bottom, 32)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))], spacing: 20) {
                        ForEach(store.computers) { computer in
                            Button { store.selectedID = computer.id } label: {
                                VStack(spacing: 14) {
                                    Image(systemName: "desktopcomputer").font(.system(size: 48)).foregroundStyle(.secondary)
                                    Text(computer.name).font(.headline)
                                    Text(computer.status).font(.callout).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity).padding(28)
                                    .background(NativeCrimsonTheme.cardColor(crimson), in: RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusCard))
                            }.buttonStyle(.plain)
                        }
                    }.padding(24)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func empty(_ title: String, _ description: String, symbol: String) -> some View {
        ContentUnavailableView { Label(title, systemImage: symbol) } description: { Text(description).frame(maxWidth: 430) }
            .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
    }
    private var statusBar: some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            HStack(spacing: 8) {
                if !store.ready || (store.streamActive && !store.streamStarted) { ProgressView().controlSize(.small) }
                Text(store.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                if store.streamActive && !store.streamStarted { Button("Cancel") { store.cancelLaunch() }.controlSize(.small) }
                if store.canResumeStream {
                    NativePrimaryButton(title: "Resume Stream", symbol: "play.fill") { store.restoreStreamWindow() }
                        .accessibilityIdentifier("library-resume-stream")
                        .help("Bring the stream back (it kept running while hidden)")
                }
            }.padding(.horizontal, 16).padding(.bottom, 9)
            if store.streamStarted {
                Text("Hide the stream window with Close Stream Window (see Settings → Shortcuts). End the stream with Disconnect or Start + Select + L1 + R1 on your controller. Disconnect and Exit also quits the host game.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 9)
            }
            if !store.warnings.isEmpty {
                Label(store.warnings.joined(separator: "\n"), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 9)
            }
        }
    }
    @ViewBuilder private func computerActions(_ computer: Computer) -> some View {
        Button("Computer Details…") { details = computer }
        Button("Rename…") { rename = computer }.disabled(!controlsEnabled)
        if computer.online && !computer.paired { Button("Pair Computer…") { store.pair(computer) }.disabled(!controlsEnabled) }
        Button("Wake Computer") { store.send("wake", ["host": computer.id]) }.disabled(!controlsEnabled)
        if computer.runningApp != 0 { Button("Quit Running App…", role: .destructive) { quitApp = computer }.disabled(!controlsEnabled) }
        if store.computers.count > 1, let index = store.computers.firstIndex(where: { $0.id == computer.id }) {
            Divider()
            Button { store.moveComputer(computer.id, by: -1) } label: { Label("Move Up", systemImage: "arrow.up") }
                .disabled(!controlsEnabled || index == 0)
            Button { store.moveComputer(computer.id, by: 1) } label: { Label("Move Down", systemImage: "arrow.down") }
                .disabled(!controlsEnabled || index == store.computers.count - 1)
        }
        Divider()
        Button("Remove Computer…", role: .destructive) { removal = computer }.disabled(!controlsEnabled)
    }
    /// Grid columns at this width, for arrow-key and controller navigation.
    private func columns(_ width: CGFloat) -> Int {
        max(1, Int((width - 88) / (LibraryPreferences.cardWidth(cardSize) + 20)))
    }
    private func moveGames(_ direction: MoveCommandDirection) {
        guard !games.isEmpty else { return }
        let index = games.firstIndex { $0.id == focusedGame } ?? 0
        let delta: Int
        switch direction { case .left: delta = -1; case .right: delta = 1; case .up: delta = -columnCount; case .down: delta = columnCount; default: delta = 0 }
        focusedGame = games[min(max(0, index + delta), games.count - 1)].id
    }
    /// UI-test preview screens. Kept out of `body` so newer Swift compilers
    /// can type-check the view in reasonable time.
    private func configurePreviewScreen() {
        guard store.preview, !previewConfigured else { return }
        previewConfigured = true
        guard let screen = nativeArgument("--preview-screen") else { return }
        if screen.hasPrefix("settings-") {
            openSettings()
        } else if screen == "add" {
            addPresented = true
        } else if screen == "details" {
            details = store.selected
        } else if screen == "recordings" {
            store.recordingsSelected = true
        } else if screen == "pair", let computer = store.selected {
            store.pairing = PairingRequest(computer: computer, pin: "1234")
        }
    }

    private func configureController() {
        guard interactive else { controller.stop(); return }
        guard !store.streamActive && store.connectionJourney == nil else { controller.stop(); return }
        controller.start(move: { direction in if store.libraryWindow?.isKeyWindow == true { moveGames(direction) } }, select: {
            guard controlsEnabled, store.libraryWindow?.isKeyWindow == true, let computer = store.selected else { return }
            if !computer.paired && computer.online { store.pair(computer) }
            else if let game = games.first(where: { $0.id == focusedGame }) ?? games.first { store.startStream(computer, game: game) }
        }, changeComputer: { delta in
            guard store.libraryWindow?.isKeyWindow == true, !store.computers.isEmpty else { return }
            let index = store.computers.firstIndex { $0.id == store.selectedID } ?? 0
            store.selectedID = store.computers[min(max(0, index + delta), store.computers.count - 1)].id
        })
    }
}

struct ComputerRow: View {
    let computer: Computer
    @Environment(\.crimsonGlassEnabled) private var crimson
    var body: some View {
        NativeSidebarRow(symbol: "desktopcomputer", title: computer.name, subtitle: computer.status,
                         dot: computer.online ? NativeCrimsonTheme.onlineColor(crimson) : Color.secondary)
    }
}

struct NativePrimaryButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        if #available(macOS 26, *), !reduceTransparency {
            Button(action: action) { Label(title, systemImage: symbol) }.buttonStyle(.glassProminent)
        } else {
            Button(action: action) { Label(title, systemImage: symbol) }.buttonStyle(.borderedProminent)
        }
    }
}

struct GameCard: View {
    let game: Game
    let running: Bool
    var favorite = false
    @Environment(\.crimsonGlassEnabled) private var crimson
    @State private var artwork: NSImage?
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusCard).fill(NativeCrimsonTheme.cardColor(crimson))
                if let artwork { Image(nsImage: artwork).resizable().scaledToFill().clipped() }
                else { Image(systemName: game.name == "Desktop" ? "desktopcomputer" : "gamecontroller").font(.system(size: 38)).foregroundStyle(.secondary) }
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusCard))
            .overlay(alignment: .topTrailing) {
                if favorite {
                    Image(systemName: "star.fill").font(.caption.weight(.bold)).foregroundStyle(NativeCrimsonTheme.tint(crimson))
                        .padding(6).background(Color.black.opacity(0.55), in: Circle()).padding(8)
                        .accessibilityLabel("Favorite")
                }
            }
            .overlay(RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusCard).strokeBorder(hover ? NativeCrimsonTheme.tint(crimson) : NativeCrimsonTheme.borderColor(crimson), lineWidth: hover ? 2 : 0.5))
            Text(game.name).font(.headline).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if running { Label("Running", systemImage: "play.fill").font(.caption).foregroundStyle(.secondary) }
            else if game.hidden { Label("Hidden", systemImage: "eye.slash").font(.caption).foregroundStyle(.secondary) }
            else if game.hdr { Label("HDR", systemImage: "sun.max").font(.caption).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .task(id: game.artwork) {
            artwork = nil
            guard let url = URL(string: game.artwork), url.isFileURL else { return }
            let data = await Task.detached(priority: .utility) { try? Data(contentsOf: url, options: .mappedIfSafe) }.value
            guard !Task.isCancelled, let data else { return }
            artwork = NSImage(data: data)
        }
    }
}

/// A page header: a frosted picture behind an icon, caption, large title,
/// summary, detail chips and actions, fading into the page below. Shared by
/// the computer page and Recordings. Layout inspired by Moonlight macOS Enhanced
/// (github.com/skyhua0224/moonlight-macos-enhanced).
struct NativeHeroChip {
    let symbol: String?
    let text: String
    /// Status badges (Replay, Kept, …) use the accent.
    var tinted = false
}

struct NativeHero<Actions: View>: View {
    let symbol: String
    var caption: String? = nil
    let title: String
    let summary: String
    var summarySymbol: String? = nil
    let chips: [NativeHeroChip]
    let picture: NSImage?
    /// Changes with every new picture, so the old one fades out as the new one fades in.
    let pictureID: String
    let width: CGFloat
    @ViewBuilder let actions: Actions
    @Environment(\.crimsonGlassEnabled) private var crimson

    /// About a third of the window, like a wallpaper banner.
    private var height: CGFloat { min(500, max(340, width * 0.36)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.system(size: 30, weight: .medium))
                .foregroundStyle(NativeCrimsonTheme.tint(crimson))
                .frame(width: 68, height: 68)
                .background(NativeCrimsonTheme.tint(crimson).opacity(0.18), in: RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusPanel))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let caption { Text(caption).font(.callout).foregroundStyle(.secondary) }
                Text(title).font(.system(size: 40, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            Group {
                if let summarySymbol { Label(summary, systemImage: summarySymbol) } else { Text(summary) }
            }.font(.title3).foregroundStyle(.secondary).lineLimit(1)
            if !chips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chips.indices, id: \.self) { index in chip(chips[index]) }
                    }
                }
            }
            HStack(spacing: 12) { actions }.padding(.top, 6)
        }
        .padding(.horizontal, 40).padding(.top, 40).padding(.bottom, 32)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
        .background { backdropLayer }
        .clipped()
    }

    @ViewBuilder private func chip(_ chip: NativeHeroChip) -> some View {
        Group {
            if let symbol = chip.symbol { Label(chip.text, systemImage: symbol) } else { Text(chip.text) }
        }
        .font(.callout).lineLimit(1).textSelection(.enabled)
        .foregroundStyle(chip.tinted ? NativeCrimsonTheme.tint(crimson) : Color.primary)
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(chip.tinted ? NativeCrimsonTheme.tint(crimson).opacity(0.16) : NativeCrimsonTheme.cardColor(crimson).opacity(0.8), in: Capsule())
        .overlay(Capsule().strokeBorder(NativeCrimsonTheme.borderColor(crimson), lineWidth: 0.5))
    }

    private var backdropLayer: some View {
        ZStack {
            NativeCrimsonTheme.surfaceColor(crimson)
            if let picture {
                // Already blurred once (FrostedPicture); drawn as a plain image.
                Image(nsImage: picture).resizable().scaledToFill()
                    .id(pictureID).transition(.opacity)
                // Keep the text readable on any picture.
                LinearGradient(colors: [NativeCrimsonTheme.surfaceColor(crimson).opacity(0.65), .clear], startPoint: .leading, endPoint: .trailing)
            } else {
                RadialGradient(colors: [NativeCrimsonTheme.tint(crimson).opacity(0.28), .clear], center: .topTrailing, startRadius: 0, endRadius: 520)
            }
            // Fade into the page so the content below sits on the normal surface.
            LinearGradient(colors: [.clear, NativeCrimsonTheme.surfaceColor(crimson)], startPoint: .center, endPoint: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// The top of a computer's home: its frosted picture, name, state, addresses and host details.
struct ComputerHero<Actions: View>: View {
    let computer: Computer
    let summary: String
    let width: CGFloat
    var refresh = 0
    @ViewBuilder let actions: Actions
    @State private var picture: NSImage?
    @State private var pictureID = UUID().uuidString

    private var chips: [NativeHeroChip] {
        var list: [NativeHeroChip] = []
        if !computer.address.isEmpty { list.append(.init(symbol: "network", text: computer.address)) }
        if !computer.localAddress.isEmpty && computer.localAddress != computer.address { list.append(.init(symbol: "house", text: "Local \(computer.localAddress)")) }
        if !computer.gpu.isEmpty { list.append(.init(symbol: "cpu", text: computer.gpu)) }
        if !computer.serverVersion.isEmpty { list.append(.init(symbol: "server.rack", text: "Host \(computer.serverVersion)")) }
        return list
    }

    var body: some View {
        NativeHero(symbol: "desktopcomputer", title: computer.name, summary: summary,
                   summarySymbol: computer.online ? "checkmark.circle" : "network.slash",
                   chips: chips, picture: picture, pictureID: pictureID, width: width) { actions }
        // Width in 100 pt steps, so resizing does not re-blur every frame.
        .task(id: "\(computer.id)/\(computer.apps.map(\.artwork).joined())/\(refresh)/\(Int(width / 100))") {
            let next = await ComputerBackdrop.load(computer, displayWidth: width, grey: !computer.online && !computer.unknown)
            guard !Task.isCancelled, next !== picture else { return }
            withAnimation(NativeCrimsonTheme.motion(0.8)) { picture = next; pictureID = UUID().uuidString }
        }
    }
}

/// Blurs a picture once for a header (never while drawing), and caches it.
enum FrostedPicture {
    private static let cache = NSCache<NSString, NSImage>()
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// Decodes a file at up to 1280 px, then frosts it.
    static func file(_ url: URL, radius: CGFloat, displayWidth: CGFloat, grey: Bool = false) -> NSImage? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let key = "\(url.path)/\(modified)/\(radius)/\(Int(displayWidth / 100))/\(grey)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280] as CFDictionary) else { return nil }
        return frost(decoded, key: key, radius: radius, displayWidth: displayWidth, grey: grey)
    }

    /// Frosts a picture already in memory; `key` names it in the cache.
    static func image(_ image: NSImage, key: String, radius: CGFloat, displayWidth: CGFloat) -> NSImage? {
        let full = "\(key)/\(radius)/\(Int(displayWidth / 100))"
        if let hit = cache.object(forKey: full as NSString) { return hit }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return frost(cg, key: full, radius: radius, displayWidth: displayWidth, grey: false)
    }

    /// Gaussian blur of `radius` points at the shown width, colors lifted a little;
    /// grey and darker for a computer that is off.
    private static func frost(_ picture: CGImage, key: String, radius: CGFloat, displayWidth: CGFloat, grey: Bool) -> NSImage? {
        let input = CIImage(cgImage: picture)
        var output = input.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(max(1, radius * CGFloat(picture.width) / max(displayWidth, 200))))
        output = output.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: grey ? 0 : 1.15,
            kCIInputBrightnessKey: grey ? -0.08 : 0])
        guard let result = context.createCGImage(output.cropped(to: input.extent), from: input.extent) else { return nil }
        let image = NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
        cache.setObject(image, forKey: key as NSString)
        return image
    }
}

/// The header picture of a computer, blurred once and cached, never while drawing.
/// Order: the newest stream's last frame of any of its apps (saved by the engine
/// when a stream ends, see app/native/nativebackdrop.mm),
/// else a wide Desktop picture from the host, else any box art; nil draws the gradient.
enum ComputerBackdrop {
    static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MoonlightLG/LastFrames", isDirectory: true)
    }
    private static func safe(_ value: String) -> String { value.filter { $0.isLetter || $0.isNumber || $0 == "-" } }
    static func frameURL(_ computer: String, _ app: Int) -> URL? {
        folder?.appendingPathComponent("\(safe(computer))-\(app).jpg")
    }
    /// Deletes a computer's saved frames (removed computer), or all of them.
    static func forget(_ computer: String? = nil) {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let prefix = computer.map { safe($0) + "-" }
        for file in files where prefix == nil || file.lastPathComponent.hasPrefix(prefix!) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func load(_ computer: Computer, displayWidth: CGFloat, grey: Bool) async -> NSImage? {
        let lastFrames = UserDefaults(suiteName: NativeCrimsonTheme.suite)?.object(forKey: LibraryPreferences.headerLastFrame) as? Bool ?? true
        let apps = computer.apps.filter { !$0.hidden }.map { (id: $0.id, desktop: $0.name == "Desktop", artwork: $0.artwork) }
        let id = computer.id
        return await Task.detached(priority: .userInitiated) { () -> NSImage? in
            var candidates: [(url: URL, radius: CGFloat)] = []
            if lastFrames {
                var best: (url: URL, date: Date, desktop: Bool)?
                for app in apps {
                    guard let url = frameURL(id, app.id),
                          let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
                    // Where you left off: the newest frame of any app (Desktop only breaks a tie).
                    if best == nil || date > best!.date || (date == best!.date && app.desktop && !best!.desktop) {
                        best = (url, date, app.desktop)
                    }
                }
                // A small 960 px frame, so it is shown frosted.
                if let best { candidates.append((best.url, 25)) }
            }
            let art = apps.compactMap { app -> (URL, Bool)? in
                guard let url = URL(string: app.artwork), url.isFileURL else { return nil }
                return (url, app.desktop)
            }
            if let desktop = art.first(where: { $0.1 && isWide($0.0) }) { candidates.append((desktop.0, 8)) }
            if let any = art.first { candidates.append((any.0, 30)) }
            for candidate in candidates {
                if let image = FrostedPicture.file(candidate.url, radius: candidate.radius, displayWidth: displayWidth, grey: grey) { return image }
            }
            return nil
        }.value
    }

    private static func isWide(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double else { return false }
        return width >= height * 1.2
    }
}

/// The header's main action: a large rounded button.
struct HeroPrimaryButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.crimsonGlassEnabled) private var crimson
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.title3.weight(.semibold)).lineLimit(1)
                .padding(.horizontal, 26).padding(.vertical, 13)
                .foregroundStyle(.white)
                .background(NativeCrimsonTheme.tint(crimson).opacity(enabled ? 1 : 0.45), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A round secondary button in the header.
struct HeroCircleLabel: View {
    let symbol: String
    @Environment(\.crimsonGlassEnabled) private var crimson
    var body: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            .frame(width: 48, height: 48)
            .background(NativeCrimsonTheme.cardColor(crimson).opacity(0.85), in: Circle())
            .overlay(Circle().strokeBorder(NativeCrimsonTheme.borderColor(crimson), lineWidth: 0.5))
            .contentShape(Circle())
    }
}
