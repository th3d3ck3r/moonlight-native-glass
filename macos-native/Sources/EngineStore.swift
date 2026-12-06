import AppKit
import SwiftUI
import Darwin

/// One serialized read queue per helper; only complete events cross to the UI.
final class EngineChannel {
    let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var decoder = EngineLineDecoder()
    private let readQueue = DispatchQueue(label: "moonlight.native.events")
    private let exited = DispatchSemaphore(value: 0)
    var onEvent: (([String: Any]) -> Void)?
    var onExit: ((Int32) -> Void)?
    private(set) var diagnosticURL: URL?
    private var diagnosticHandle: FileHandle?
    private var closed = false
    var stopRequested: Bool { closed }

    init(executable: URL, arguments: [String], mouseDiagnostics: Int = 0, asyncMetalPresentation: Bool = false,
         pictureEnvironment: [String: String] = [:]) {
        // A helper can close stdin before exiting. Let FileHandle surface EPIPE
        // as a send error instead of allowing SIGPIPE to terminate the frontend.
        signal(SIGPIPE, SIG_IGN)
        process.executableURL = executable
        process.arguments = arguments
        let nativeStream = arguments.starts(with: ["native", "stream"])
        if nativeStream {
            process.qualityOfService = .userInteractive
        }
        if mouseDiagnostics != 0 || nativeStream {
            var environment = ProcessInfo.processInfo.environment
            if mouseDiagnostics != 0 {
                environment["MOONLIGHTLG_MOUSE_DIAGNOSTICS"] = String(mouseDiagnostics)
            }
            if nativeStream {
                environment["MOONLIGHTLG_ASYNC_METAL_PRESENTATION"] = asyncMetalPresentation ? "1" : "0"
                environment.merge(pictureEnvironment) { _, new in new }
            }
            process.environment = environment
        }
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardInput = input
        process.standardOutput = output
        // Keep real helper diagnostics instead of discarding the only evidence
        // of a streaming teardown fault. Logging never enters the JSON pipe.
        let directory = nativeEngineLogDirectory()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let role = arguments.contains("stream") ? "stream" : "discovery"
        let log = directory.appendingPathComponent("\(role)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).log")
        if FileManager.default.createFile(atPath: log.path, contents: nil), let handle = try? FileHandle(forWritingTo: log) {
            diagnosticURL = log; diagnosticHandle = handle; process.standardError = handle
        } else { process.standardError = FileHandle.standardError }

    }
    func start() throws {
        // A blocking pipe reader runs off the UI thread; EOF drains all events
        // before reporting termination. No per-frame polling or UI animation.
        try process.run()
        input.fileHandleForReading.closeFile()
        output.fileHandleForWriting.closeFile()
        readQueue.async { [weak self] in
            guard let self else { return }
            while true {
                let data = self.output.fileHandleForReading.availableData
                if data.isEmpty { break }
                do {
                    for event in try self.decoder.append(data) {
                        DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
                    }
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        self?.onEvent?(["event": "error", "message": "The streaming engine returned an invalid response."])
                        self?.stop()
                    }
                    break
                }
            }
            self.process.waitUntilExit()
            self.exited.signal() // Independent of MainActor/UI callbacks during app termination.
            try? self.diagnosticHandle?.close()
            self.diagnosticHandle = nil
            let code = self.process.terminationStatus
            DispatchQueue.main.async { [weak self] in self?.onExit?(code) }
        }
    }
    var terminationDescription: String {
        process.terminationReason == .uncaughtSignal ? "signal \(process.terminationStatus)" : "exit \(process.terminationStatus)"
    }
    func send(_ request: [String: Any]) throws {
        guard process.isRunning, !closed else { throw CocoaError(.fileWriteUnknown) }
        var data = try JSONSerialization.data(withJSONObject: request)
        data.append(0x0A)
        try input.fileHandleForWriting.write(contentsOf: data)
    }
    func stopGracefully(_ request: [String: Any]) throws {
        try send(request)
        closed = true // Ignore late messages and classify the eventual exit as intentional.
        try? input.fileHandleForWriting.close()
    }
    func waitForExit(timeout: TimeInterval) -> Bool {
        if !process.isRunning { return true }
        return exited.wait(timeout: .now() + timeout) == .success
    }
    func stop() {
        guard !closed else { return }
        closed = true
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
}

struct NativeMessage: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    var settingsScene = false
}
struct PairingRequest: Identifiable {
    let id = UUID()
    let computer: Computer
    let pin: String
}

@MainActor final class EngineStore: ObservableObject {
    @Published var computers: [Computer] = []
    @Published var values: [String: Any] = [:]
    @Published var fields: [PreferenceField] = []
    @Published var ready = false
    @Published var status = "Starting streaming engine…"
    @Published var message: NativeMessage?
    @Published var pairing: PairingRequest?
    @Published var testingConnection = false
    @Published var addingHost = false
    @Published var menuState = NativeMenuState()
    @Published var streamWindowExists = false
    private var streamWindowToken: String?
    private var menuRequestID: UInt32 = 0
    private var menuDeadlines: [UInt32: Task<Void, Never>] = [:]
    private var menuActions: [UInt32: Int] = [:]
    @Published var streamActive = false
    @Published var streamStarted = false
    /// Bumped when the engine has saved a stream's last frame, the computer page's header picture.
    @Published var backdropVersion = 0
    static let backdropSaved = Notification.Name("com.moonlight-stream.NativeGlass.backdropSaved")
    private var backdropObserver: NSObjectProtocol?
    @Published var connectionJourney: ConnectionJourney?
    private var retryAfterExit = false
    private var connectionDeadline: Task<Void, Never>?
    @Published var quitRequired: String?
    @Published var warnings: [String] = []
    @Published var selectedID: String? {
        // Choosing a computer anywhere (Touch Bar, controller, Switch Host) leaves Recordings.
        didSet {
            guard selectedID != oldValue else { return }
            recordingsSelected = false
            if !preview, let selectedID { defaults.set(selectedID, forKey: Self.lastComputerKey) }
        }
    }
    // Library preferences shared with LibraryView (LibraryPreferences), kept as
    // plain keys so this file builds on its own for the engine tests.
    static let lastComputerKey = "libraryLastComputer"
    static let lastPlayedKey = "libraryLastPlayed"
    static let launchHostKey = "libraryLaunchHost"
    static let streamEndKey = "streamEndAction"   // "library" (default) or "quit"
    /// When each game was last started, keyed "computerID/appID".
    var lastPlayed: [String: Double] { defaults.dictionary(forKey: Self.lastPlayedKey) as? [String: Double] ?? [:] }
    /// Settings → Library → Open at Launch: a chosen computer, or the last one used.
    private var launchComputerID: String? {
        let choice = defaults.string(forKey: Self.launchHostKey) ?? "last"
        return choice == "last" ? defaults.string(forKey: Self.lastComputerKey) : choice
    }
    // Computers are discovered one by one, so the launch choice may arrive after
    // another computer was shown; switch to it then, unless the user picked one.
    private var launchSelectionPending = true
    private var provisionalSelectionID: String?
    private func applyLaunchSelection() {
        guard launchSelectionPending else { return }
        if let wanted = launchComputerID, computers.contains(where: { $0.id == wanted }) {
            if selectedID == nil || selectedID == provisionalSelectionID { selectedID = wanted }
            launchSelectionPending = false
        } else if selectedID == nil {
            selectedID = computers.first?.id
            provisionalSelectionID = selectedID
        } else if selectedID != provisionalSelectionID {
            launchSelectionPending = false // The user chose a computer.
        }
    }
    /// The Recordings entry in the library sidebar is selected (instead of a computer).
    @Published var recordingsSelected = false
    weak var settingsWindow: NSWindow?
    weak var libraryWindow: NSWindow? {
        // The library and the stream swap in place with our own crossfade.
        didSet { libraryWindow?.animationBehavior = .none }
    }
    /// Where the one visible window is: the library's frame when a stream
    /// starts, then the stream window's frame as the helper reports it.
    private var sharedFrame: NSRect?
    private var librarySwap = 0
    /// The computer the current stream belongs to (for Switch Host).
    @Published private(set) var streamComputerID: String?
    /// The game the current stream is playing (for Resume in the library).
    @Published private(set) var streamGameID: Int?
    /// Set when "Window Mode (Next Stream)" was chosen during this stream;
    /// that explicit choice wins over the mode the stream ended in.
    private var windowModeChosenThisStream = false
    let preview: Bool
    private var channel: EngineChannel?
    private var stream: EngineChannel?
    private var shuttingDown = false
    private var pendingStream: (id: String, computer: Computer, game: Game)?
    private var hostDeadline: Task<Void, Never>?
    private var launchDeadline: Task<Void, Never>?
    private let executableOverride: URL?
    private let streamHandoffTimeout: Duration
    private let defaults: UserDefaults
    static let mouseDiagnosticsKey = "mouseDiagnosticsMode"
    static let asyncMetalPresentationKey = "asyncMetalPresentation"
    private static let computerOrderKey = "libraryComputerOrder"
    private var computerOrder: [String]

    var selected: Computer? { computers.first { $0.id == selectedID } }
    var executable: URL? {
        executableOverride ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MoonlightLGEngine.app/Contents/MacOS/Moonlight")
    }

    init(preview: Bool = false, executable: URL? = nil, streamHandoffTimeout: Duration = .seconds(15),
         defaults: UserDefaults = .standard) {
        self.preview = preview
        executableOverride = executable
        self.streamHandoffTimeout = streamHandoffTimeout
        self.defaults = defaults
        computerOrder = preview ? [] : defaults.stringArray(forKey: Self.computerOrderKey) ?? []
        if preview {
            computers = [Computer(id: "preview-computer", name: "Gaming PC", online: true, unknown: false,
                paired: true, runningApp: 0, address: "192.168.1.20", localAddress: "192.168.1.20",
                serverVersion: "Sunshine", gpu: "Gaming GPU", supported: true,
                apps: [Game(id: 1, name: "Desktop", hdr: false, hidden: false, artwork: ""),
                       Game(id: 2, name: "Steam", hdr: true, hidden: false, artwork: "")])]
            if let screen = nativeArgument("--preview-screen") {
                if screen == "empty" { computers = [] }
                else if ["offline", "unpaired", "loading"].contains(screen), let host = computers.first {
                    computers = [Computer(id: host.id, name: host.name, online: screen != "offline" && screen != "loading", unknown: screen == "loading",
                        paired: screen != "unpaired", runningApp: 0, address: host.address, localAddress: host.localAddress,
                        serverVersion: host.serverVersion, gpu: host.gpu, supported: true, apps: [])]
                }
            }
            if let path = nativeArgument("--settings-fixture"),
               let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                values = event["values"] as? [String: Any] ?? [:]
                fields = (try? decodeEngineValue(event["schema"] ?? [], as: [PreferenceField].self)) ?? []
            }
            selectedID = computers.first?.id
            ready = true
            status = "Design preview — sample computers and games"
            if let screen = nativeArgument("--preview-screen"), screen.hasPrefix("connection-"),
               let host = computers.first, let game = host.apps.first {
                var journey = ConnectionJourney(computer: host, game: game)
                journey.detail = "Starting video stream…"
                if screen == "connection-orbit" { journey.phase = .connected; journey.connectedAt = Date().addingTimeInterval(-3); journey.detail = "Connected · Awaiting Continue" }
                if screen == "connection-error" { journey.phase = .failed; journey.error = "Could not connect to Gaming PC. Check the host and try again." }
                connectionJourney = journey
            }
        }
    }

    func start() {
        guard !preview, channel == nil, let executable else { return }
        if backdropObserver == nil {
            backdropObserver = DistributedNotificationCenter.default().addObserver(forName: Self.backdropSaved, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.backdropVersion += 1 }
            }
        }
        shuttingDown = false
        ready = false
        let helper = EngineChannel(executable: executable, arguments: ["native"])
        helper.onEvent = { [weak self, weak helper] event in
            guard let self, !self.shuttingDown, self.channel === helper else { return }
            self.receive(event)
        }
        helper.onExit = { [weak self, weak helper] code in
            guard let self, let helper, self.channel === helper else { return }
            self.ready = false
            self.channel = nil
            self.pairing = nil; self.addingHost = false; self.testingConnection = false
            self.hostDeadline?.cancel()
            let launchWasPending = self.pendingStream != nil
            if launchWasPending {
                self.launchDeadline?.cancel()
                self.pendingStream = nil; self.streamActive = false; self.streamStarted = false
            }
            if !self.shuttingDown {
                let detail = "The streaming engine stopped (\(helper.terminationDescription)). Use Refresh to restart it."
                if launchWasPending { self.connectionFailed(detail) }
                else if self.connectionJourney?.phase != .failed { self.fail(detail) }
            }
        }
        channel = helper
        do { try helper.start() } catch { channel = nil; fail("Could not start the bundled streaming engine: \(error.localizedDescription)") }
    }

    private func receive(_ event: [String: Any]) {
        do {
            switch event["event"] as? String {
            case "ready":
                guard event["protocol"] as? Int == 1 else { fail("This app and streaming engine use incompatible protocols."); channel?.stop(); return }
                ready = true; status = "Discovering computers on your local network…"
            case "hosts":
                let discovered = try decodeEngineValue(event["hosts"] ?? [], as: [Computer].self)
                let ranks = Dictionary(computerOrder.enumerated().map { ($0.element, $0.offset) },
                                       uniquingKeysWith: { first, _ in first })
                computers = discovered.sorted {
                    let left = ranks[$0.id, default: .max], right = ranks[$1.id, default: .max]
                    if left != right { return left < right }
                    let names = $0.name.localizedStandardCompare($1.name)
                    return names == .orderedSame ? $0.id < $1.id : names == .orderedAscending
                }
                applyLaunchSelection()
                if !computers.contains(where: { $0.id == selectedID }) { selectedID = computers.first?.id }
                status = computers.isEmpty ? "Looking for computers…" : "\(computers.count) computer\(computers.count == 1 ? "" : "s")"
            case "settings":
                let schema = try decodeEngineValue(event["schema"] ?? [], as: [PreferenceField].self)
                values = event["values"] as? [String: Any] ?? [:]
                fields = schema
                menuState.nextMode = [1: 2, 0: 1, 2: 0][(values["windowMode"] as? NSNumber)?.intValue ?? 0] ?? 1
            case "artwork":
                if let host = event["host"] as? String, let app = event["app"] as? Int, let url = event["url"] as? String,
                   let h = computers.firstIndex(where: { $0.id == host }), let a = computers[h].apps.firstIndex(where: { $0.id == app }) {
                    computers[h].apps[a].artwork = url
                }
            case "hostAdded": addingHost = false; hostDeadline?.cancel()
            case "paired": pairing = nil
            case "connectionTest":
                testingConnection = false
                let result = event["result"] as? Int ?? -1
                let detail = result == 0 ? "Internet streaming ports are reachable. This test does not check your local host or its firewall." : result == -1 ? "The Internet streaming port test was inconclusive. Check your network connection and try again." : "These Internet streaming ports appear blocked: \(event["ports"] as? String ?? "Not reported")."
                message = NativeMessage(title: "Connection Test", detail: detail, settingsScene: settingsWindow?.isKeyWindow == true)
            case "paused":
                if let request = pendingStream, event["requestID"] as? String == request.id {
                    launchDeadline?.cancel(); pendingStream = nil
                    runStream(request.computer, game: request.game)
                }
            case "error":
                testingConnection = false; addingHost = false; hostDeadline?.cancel(); pairing = nil
                let launchWasPending = pendingStream != nil
                if launchWasPending { let journey = connectionJourney; cancelLaunch(); connectionJourney = journey }
                let detail = event["message"] as? String ?? "The engine could not complete this request."
                if launchWasPending { connectionFailed(detail) } else { fail(detail) }
            default: break
            }
        } catch {
            let launchWasPending = pendingStream != nil
            if launchWasPending { let journey = connectionJourney; cancelLaunch(); connectionJourney = journey }
            let detail = "Could not read the engine response: \(error.localizedDescription)"
            if launchWasPending { connectionFailed(detail) } else { fail(detail) }
            channel?.stop()
        }
    }

    @discardableResult func send(_ action: String, _ data: [String: Any] = [:]) -> Bool {
        guard !preview else { return false }
        var request = data; request["command"] = action
        do { guard let channel else { throw CocoaError(.fileWriteUnknown) }; try channel.send(request); return true }
        catch {
            ready = false; channel?.stop()
            fail("Could not send the request to the engine. Use Refresh to reconnect.")
            return false
        }
    }
    func requestArtwork(_ computer: Computer, game: Game) {
        guard !streamActive, !preview, game.artwork.isEmpty else { return }
        send("artwork", ["host": computer.id, "app": game.id])
    }
    func testConnection() {
        guard !testingConnection else { return }
        testingConnection = true
        if !send("testConnection") { testingConnection = false }
    }
    func moveComputer(_ id: String, by offset: Int) {
        guard offset == -1 || offset == 1,
              let index = computers.firstIndex(where: { $0.id == id }),
              computers.indices.contains(index + offset) else { return }

        // Keep places for hosts absent from this discovery snapshot.
        let neighbor = computers[index + offset].id
        let saved = Set(computerOrder)
        computerOrder.append(contentsOf: computers.map(\.id).filter { !saved.contains($0) })
        if let from = computerOrder.firstIndex(of: id), let to = computerOrder.firstIndex(of: neighbor) {
            computerOrder.swapAt(from, to)
            if !preview { defaults.set(computerOrder, forKey: Self.computerOrderKey) }
            computers.swapAt(index, index + offset)
        }
    }

    func refresh() { if channel == nil { start() } else { send("snapshot") } }
    func add(_ address: String) {
        guard !addingHost else { return }
        hostDeadline?.cancel()
        addingHost = true
        guard send("addHost", ["address": address]) else { addingHost = false; return }
        hostDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(35))
            guard !Task.isCancelled, let self, self.addingHost else { return }
            self.addingHost = false
            self.fail("The computer has not responded yet. Check Local Network permission and its address.")
        }
    }
    func pair(_ computer: Computer) {
        guard pairing == nil else { return }
        let pin = String(format: "%04d", Int.random(in: 0...9999))
        pairing = PairingRequest(computer: computer, pin: pin)
        if !send("pair", ["host": computer.id, "pin": pin]) { pairing = nil }
    }
    func set(_ key: String, _ value: Any) {
        var changes: [String: Any] = [key: value]
        // Match the stock UI: turning off higher bitrates also clamps the value.
        if key == "unlockBitrate", value as? Bool == false {
            changes["bitrateKbps"] = min((values["bitrateKbps"] as? NSNumber)?.intValue ?? 150000, 150000)
        }
        send("settings", ["values": changes])
    }
    func setResolution(width: Int, height: Int) {
        // One transaction preserves the engine's stock automatic bitrate update.
        if preview { values["width"] = width; values["height"] = height; return }
        send("settings", ["values": ["width": width, "height": height]])
    }
    func startStream(_ computer: Computer, game: Game) {
        guard ready, !streamActive, pairing == nil, !addingHost, !testingConnection, !preview,
              computer.online, !computer.unknown, computer.paired, computer.supported else { return }
        streamActive = true; streamStarted = false; warnings = []
        var played = lastPlayed
        played["\(computer.id)/\(game.id)"] = Date().timeIntervalSince1970
        defaults.set(played, forKey: Self.lastPlayedKey)
        connectionJourney = ConnectionJourney(computer: computer, game: game)
        status = "Preparing \(game.name)…"
        let requestID = UUID().uuidString
        pendingStream = (requestID, computer, game)
        guard send("pause", ["requestID": requestID]) else {
            pendingStream = nil; streamActive = false
            connectionFailed(message?.detail ?? "Could not prepare the connection."); message = nil
            return
        }
        launchDeadline?.cancel()
        launchDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, self.pendingStream?.id == requestID else { return }
            let journey = self.connectionJourney
            self.cancelLaunch(); self.connectionJourney = journey
            self.connectionFailed("The streaming engine did not prepare the launch. Use Refresh and try again.")
        }
    }
    private func runStream(_ computer: Computer, game: Game) {
        guard let executable else { streamActive = false; connectionFailed("The bundled streaming engine is missing."); return }
        let screen = libraryWindow?.screen ?? NSApp.keyWindow?.screen ?? NSScreen.main
        let displayID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let bounds = CGDisplayBounds(displayID)
        let x = Int(bounds.midX), y = Int(bounds.midY)
        let token = UUID().uuidString
        streamWindowToken = token
        menuState = NativeMenuState(token: token, nextMode: [1: 2, 0: 1, 2: 0][(values["windowMode"] as? NSNumber)?.intValue ?? 0] ?? 1)
        streamWindowExists = false
        var arguments = ["native", "stream", computer.id, String(game.id), String(x), String(y), token, "await-continue", computer.name, game.name]
        // One window: the stream opens exactly where the library is.
        // (A retry keeps the last frame while the library is hidden.)
        if let library = libraryWindow, library.isVisible, !library.isMiniaturized, !library.styleMask.contains(.fullScreen) {
            sharedFrame = library.frame
        }
        if let frame = sharedFrame {
            arguments += [frame.origin.x, frame.origin.y, frame.width, frame.height].map { String(format: "%.1f", $0) }
        }
        streamComputerID = computer.id
        streamGameID = game.id
        windowModeChosenThisStream = false
        let helper = EngineChannel(executable: executable, arguments: arguments,
                                   mouseDiagnostics: defaults.integer(forKey: Self.mouseDiagnosticsKey),
                                   asyncMetalPresentation: defaults.bool(forKey: Self.asyncMetalPresentationKey),
                                   pictureEnvironment: PicturePreferences.environment(defaults))
        helper.onEvent = { [weak self, weak helper] event in
            guard let self, !self.shuttingDown, self.stream === helper, helper?.stopRequested == false else { return }
            switch event["event"] as? String {
            case "stage":
                self.status = event["message"] as? String ?? "Starting stream…"
                if self.connectionJourney?.phase == .connecting { self.connectionJourney?.detail = self.status }
            case "connectionWindowOpened":
                // One-window mode: the connection screen fades in over the
                // library, which hides once it is covered (connectionWindowShown).
                if self.sharedFrame == nil { self.fadeOutLibrary() }
                else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                        guard let self, self.stream === helper, self.connectionJourney != nil else { return }
                        self.libraryWindow?.orderOut(nil) // fallback if the shown event never arrives
                    }
                }
            case "connectionWindowShown":
                self.librarySwap &+= 1
                self.libraryWindow?.orderOut(nil)
                self.libraryWindow?.alphaValue = 1
            case "connectionCancelled":
                self.connectionJourney = nil
                try? helper?.stopGracefully(["command":"cancelStream"])
                self.revealLibrary()
            case "connectionRetry": self.retryAfterExit = true
            case "connected":
                guard self.connectionJourney?.phase == .connecting else { return }
                self.connectionJourney?.phase = .connected
                self.connectionJourney?.connectedAt = Date()
                self.connectionJourney?.detail = "Connected · Awaiting Continue"
                self.status = "Connected to \(computer.name)"
            case "windowOpened":
                self.streamWindowExists = true
                self.streamStarted = true; self.status = "Streaming \(game.name)"
                self.menuState.exists = true
                self.menuAction(210)
                if self.connectionJourney?.phase == .entering {
                    self.connectionDeadline?.cancel()
                    self.connectionJourney = nil
                    self.fadeOutLibrary()
                }
            case "windowWillHide":
                // Show Library / close button: crossfade to the library in place.
                if let frame = self.reportedFrame(event) { self.sharedFrame = frame }
                self.revealLibrary()
            case "windowHidden":
                self.menuState.visible = false
                if let frame = self.reportedFrame(event) { self.sharedFrame = frame }
                if self.libraryWindow?.isVisible != true { self.revealLibrary() }
            case "windowRestored":
                if let frame = self.reportedFrame(event) { self.sharedFrame = frame }
                self.fadeOutLibrary()
            case "windowModeAtClose":
                // Keep the window mode the stream ended in (fullscreen vs windowed)
                // for the next stream, unless a mode was explicitly chosen for it.
                guard !self.windowModeChosenThisStream,
                      let mode = (event["windowMode"] as? NSNumber)?.intValue, (0...2).contains(mode),
                      mode != (self.values["windowMode"] as? NSNumber)?.intValue else { break }
                self.set("windowMode", mode)
                self.menuState.nextMode = [1: 2, 0: 1, 2: 0][mode] ?? self.menuState.nextMode
            case "windowClosed":
                self.clearMenuRequests()
                self.streamWindowExists = false; self.menuState = NativeMenuState()
                // The stream ended: the library returns where the stream was,
                // or MoonlightLG quits (Settings → Library → When a Stream Ends).
                if let frame = self.reportedFrame(event) { self.sharedFrame = frame }
                let switching = self.switchingHost
                self.switchingHost = false
                if !switching, !self.preview, self.defaults.string(forKey: Self.streamEndKey) == "quit" {
                    NSApp.terminate(nil)
                } else {
                    self.revealLibrary()
                }
            case "menuActionAcknowledged":
                if let number = event["requestID"] as? NSNumber, let action = event["action"] as? Int {
                    let id = number.uint32Value
                    if self.menuActions[id] == action {
                        self.menuDeadlines.removeValue(forKey: id)?.cancel()
                        self.menuActions.removeValue(forKey: id)
                    }
                }
            case "menuState":
                self.menuState.windowNumber = (event["windowNumber"] as? NSNumber)?.uint32Value ?? 0
                self.menuState.visible = event["visible"] as? Bool ?? false
                self.menuState.captured = event["captured"] as? Bool ?? false
                self.menuState.statistics = event["statistics"] as? Bool ?? false
                self.menuState.controls = event["controls"] as? Bool ?? false
                self.menuState.muted = event["muted"] as? Bool ?? false
                self.menuState.mode = event["mode"] as? Int ?? 0
            case "enteringStream", "streaming":
                self.beginStreamHandoff()
            case "warning": self.warnings.append(event["message"] as? String ?? "")
            case "quitRequired": self.quitRequired = event["app"] as? String
            case "error": self.connectionFailed(event["message"] as? String ?? "Streaming failed.")
            default: break
            }
        }
        helper.onExit = { [weak self, weak helper] code in
            guard let self, let helper, self.stream === helper else { return }
            self.clearMenuRequests()
            self.streamWindowExists = false; self.streamWindowToken = nil; self.menuState = NativeMenuState()
            self.stream = nil; self.streamActive = false; self.streamStarted = false; self.quitRequired = nil
            self.connectionDeadline?.cancel()
            if self.connectionJourney != nil {
                self.connectionJourney?.phase = .failed
                self.connectionJourney?.error = self.connectionJourney?.error ?? "The connection ended before entering the stream."
                self.connectionJourney?.detail = "Connection ended"
            }
            self.status = "Stream ended"
            if self.retryAfterExit {
                self.retryAfterExit = false
                self.send("resume"); self.retryConnection(); return
            }
            if let journey = self.connectionJourney {
                self.connectionJourney = nil
                if !self.shuttingDown { self.fail(journey.error ?? "The connection ended before entering the stream.") }
                self.revealLibrary()
            }
            if !self.shuttingDown { self.send("resume") }
            if !self.shuttingDown && !helper.stopRequested && code != 0 && self.message == nil && self.connectionJourney == nil { self.fail("The streaming engine stopped unexpectedly (\(helper.terminationDescription)). Open Engine Logs from the menu bar and save the stream log and macOS crash report.") }
            if !self.shuttingDown && self.message != nil { self.revealLibrary() }
            // Whatever ended the helper, never leave the user with no window.
            if !self.shuttingDown && self.libraryWindow?.isVisible != true { self.revealLibrary() }
            self.streamComputerID = nil
            self.streamGameID = nil
        }
        stream = helper
        do { try helper.start() } catch {
            stream = nil; streamWindowToken = nil; streamActive = false
            send("resume"); connectionFailed(error.localizedDescription)
        }
    }
    private func clearMenuRequests() {
        for task in menuDeadlines.values { task.cancel() }
        menuDeadlines.removeAll(); menuActions.removeAll()
    }
    func menuAction(_ action: Int) {
        if (204...206).contains(action) {
            guard streamWindowExists else { return }
            menuState.nextMode = action - 204
            windowModeChosenThisStream = true
            // Discovery remains responsive while polling is paused. Save through
            // its normal validated transaction; the streaming helper has its own
            // preference snapshot, so this takes effect only on the next launch.
            set("windowMode", [2, 0, 1][action - 204])
            return
        }
        guard streamWindowExists, let token = streamWindowToken, let stream else { return }
        guard [100, 200, 201, 202, 203, 207, 208, 209, 210, 212, 213, 214, 215, 216, 217, 219].contains(action) else { return }
        menuRequestID = menuRequestID == .max ? 1 : menuRequestID + 1
        let id = menuRequestID
        do {
            try stream.send(["command": "menuAction", "token": token, "action": action, "requestID": id])
            menuActions[id] = action
            menuDeadlines[id] = Task { [weak self, weak stream] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self, self.stream === stream, self.streamWindowToken == token,
                      self.menuActions.removeValue(forKey: id) != nil else { return }
                self.menuDeadlines.removeValue(forKey: id)
                self.fail("The streaming engine did not acknowledge menu action \(action). Open Engine Logs to inspect the stream log.")
            }
        } catch { fail("Could not send the stream menu command. \(error.localizedDescription)") }
    }
    // MARK: One window: library and stream swap in place

    private static let swapDuration = 0.25
    /// Settings → Appearance → Animation Speed: 1, 0.5 (fast) or 0 (off, or Reduce Motion).
    /// Read directly from the shared suite (NativeCrimsonTheme.motionKey) so this
    /// file still builds on its own for the engine tests.
    private var motionScale: Double {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return 0 }
        switch UserDefaults(suiteName: "com.moonlight-stream.NativeGlass.Overlay")?.string(forKey: "animationSpeed") {
        case "fast": return 0.5
        case "off": return 0
        default: return 1
        }
    }
    private var reduceMotion: Bool { motionScale == 0 }

    private func reportedFrame(_ event: [String: Any]) -> NSRect? {
        guard let values = event["frame"] as? [NSNumber], values.count == 4 else { return nil }
        let frame = NSRect(x: values[0].doubleValue, y: values[1].doubleValue,
                           width: values[2].doubleValue, height: values[3].doubleValue)
        guard frame.width >= 200, frame.height >= 150,
              NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) else { return nil }
        return frame
    }

    /// Fades the library out while the stream window fades in at the same frame.
    func fadeOutLibrary() {
        guard let window = libraryWindow, window.isVisible else { return }
        librarySwap &+= 1
        let swap = librarySwap
        if reduceMotion || window.styleMask.contains(.fullScreen) { window.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.swapDuration * self.motionScale
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak window] in
            Task { @MainActor in
                guard let window, self?.librarySwap == swap else { return }
                window.orderOut(nil)
                window.alphaValue = 1
            }
        })
    }

    /// Shows the library exactly where the stream window is (or was), fading in.
    func revealLibrary(at frame: NSRect? = nil) {
        guard let window = libraryWindow, !shuttingDown else { return }
        librarySwap &+= 1
        if window.isMiniaturized { window.deminiaturize(nil) }
        if let frame = frame ?? sharedFrame, !window.styleMask.contains(.fullScreen) {
            let minimum = window.minSize
            var target = frame
            target.size.width = max(target.width, minimum.width)
            target.size.height = max(target.height, minimum.height)
            window.setFrame(target, display: false)
        }
        NSApp.activate(ignoringOtherApps: true)
        if reduceMotion || (window.isVisible && window.alphaValue >= 1) {
            window.alphaValue = 1
            window.makeKeyAndOrderFront(nil)
            return
        }
        if !window.isVisible { window.alphaValue = 0 }
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.swapDuration * self.motionScale
            window.animator().alphaValue = 1
        }
    }

    /// Ends the current stream (leaving its game running) and shows the
    /// library in the same place with another computer selected.
    func switchHost(to id: String) {
        selectedID = id
        if streamWindowExists { switchingHost = true; menuAction(212) } else { revealLibrary() }
    }
    /// Set while Switch Host ends a stream, so "Quit When a Stream Ends" does not apply.
    private var switchingHost = false

    /// True while a stream is running but its window is hidden (closed with the
    /// close button or Close Stream Window): the library can bring it back.
    var canResumeStream: Bool { streamStarted && streamWindowExists && !menuState.visible }

    /// Whether this library card is the game the current stream is playing.
    func isStreaming(_ computer: Computer, _ game: Game) -> Bool {
        streamStarted && streamWindowExists && streamComputerID == computer.id && streamGameID == game.id
    }

    func restoreStreamWindow() {
        guard connectionJourney == nil else {
            if let stream { try? stream.send(["command":"showConnectionWindow"]) }
            else { libraryWindow?.makeKeyAndOrderFront(nil) }
            return
        }
        guard streamWindowExists, let token = streamWindowToken else { return }
        // One window: the stream window comes back where the library is now.
        var userInfo: [AnyHashable: Any]?
        if let library = libraryWindow, library.isVisible, !library.isMiniaturized, !library.styleMask.contains(.fullScreen) {
            let frame = library.frame
            sharedFrame = frame
            userInfo = ["frame": [frame.origin.x, frame.origin.y, frame.width, frame.height]]
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.moonlight-stream.NativeGlass.restoreStreamWindow"),
            object: token, userInfo: userInfo, deliverImmediately: true)
    }
    func showStreamControls() {
        guard streamWindowExists, let token = streamWindowToken else { return }
        restoreStreamWindow()
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.moonlight-stream.NativeGlass.toggleStreamControls"), object: token, userInfo: nil, deliverImmediately: true)
    }
    func confirmQuit() {
        quitRequired = nil
        do { try stream?.send(["command": "confirmQuit"]) } catch { connectionFailed(error.localizedDescription) }
    }
    func continueToStream() {
        if preview { connectionJourney = nil; return }
        guard connectionJourney?.phase == .connected, let stream else { return }
        do {
            try stream.send(["command": "continueStream"])
            beginStreamHandoff()
        } catch { connectionFailed(error.localizedDescription) }
    }
    private func beginStreamHandoff() {
        // Both the hosted connection button and frontend commands reach here.
        // Duplicate acknowledgements must not extend the deadline.
        guard connectionJourney?.phase == .connected, let stream else { return }
        connectionJourney?.phase = .entering
        connectionJourney?.continueRequested = true
        connectionJourney?.detail = "Opening stream window…"
        connectionDeadline?.cancel()
        connectionDeadline = Task { [weak self, weak stream] in
            guard let timeout = self?.streamHandoffTimeout else { return }
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, self.stream === stream,
                  self.connectionJourney?.phase == .entering, !self.streamWindowExists else { return }
            // The library is hidden while the helper owns Apollo. Restore it
            // and cancel the stuck helper so the user can actually see/retry.
            self.cancelLaunch()
            self.fail("The stream window did not open. The connection was cancelled; try again.")
            self.revealLibrary()
        }
    }
    func retryConnection() {
        guard !streamActive, let journey = connectionJourney, journey.phase == .failed else { return }
        connectionJourney = nil
        message = nil
        startStream(journey.computer, game: journey.game)
    }
    func cancelLaunch() {
        connectionDeadline?.cancel()
        let waiting = connectionJourney?.connectedAt != nil && connectionJourney?.continueRequested == false && !streamWindowExists
        connectionJourney = nil
        quitRequired = nil; launchDeadline?.cancel(); pendingStream = nil
        if waiting, let stream {
            do { try stream.stopGracefully(["command": "cancelStream"]) }
            catch { stream.stop() }
        } else { stream?.stop() }
        if stream == nil { streamActive = false; status = "Launch cancelled"; send("resume") }
    }
    func dismissQuitConfirmation() {
        // SwiftUI may dismiss before invoking a selected button. Defer until
        // its action has cleared quitRequired; outside-click/Escape still cancels.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.quitRequired != nil else { return }
            self.cancelLaunch()
        }
    }
    func fail(_ detail: String) {
        message = NativeMessage(title: "MoonlightLG", detail: detail, settingsScene: settingsWindow?.isKeyWindow == true)
    }
    private func connectionFailed(_ detail: String) {
        if connectionJourney != nil {
            connectionJourney?.phase = .failed; connectionJourney?.error = detail
            connectionJourney?.detail = "Connection failed"
        } else { fail(detail) }
    }
    func shutdown(waitForDiscovery: Bool = false) {
        clearMenuRequests()
        connectionDeadline?.cancel(); connectionJourney = nil
        shuttingDown = true; hostDeadline?.cancel(); launchDeadline?.cancel(); pendingStream = nil
        // Preserve FIFO ordering: a valid settings edit may already be in the
        // helper's stdin when Quit arrives. SIGTERM could discard it before Qt
        // reads/saves it. Close discovery only after its queued requests drain.
        if let channel, !channel.stopRequested {
            do { try channel.stopGracefully(["command": "shutdown"]) }
            catch { channel.stop() }
        }
        stream?.stop()
        // Only applicationWillTerminate requests this bounded wait. Keep the
        // stdout reader alive until discovery finishes queued saves: closing it
        // first makes the real Qt helper stop on EPIPE after an earlier reply.
        // The reader signals directly from its queue, never through MainActor.
        if waitForDiscovery, let channel, !channel.waitForExit(timeout: 2), channel.process.isRunning {
            channel.process.terminate()
        }
    }
}


/// Settings → Video → Upscaling and Picture. The Metal renderer reads them per
/// stream from MOONLIGHTLG_* environment variables (vt_metal.mm); all are off by default.
enum PicturePreferences {
    static let upscaling = "pictureUpscaling"          // "off" or "metalfx"
    static let upscaleTarget = "pictureUpscaleTarget"  // "panel" (the screen's real pixels) or "window"
    static let windowedSync = "videoWindowedSync"        // "fast" (default), "off" or "standard"
    static let upscaleGuard = "pictureUpscaleGuard"    // "balanced" (40% of a frame), "strict" (15%) or "never"
    static let sharpness = "pictureSharpness"          // 0–100 %
    static let sdrBrightness = "pictureSdrBrightness"  // 100–300 %, 100 = standard
    static let hdrPaperWhite = "pictureHdrPaperWhite"  // nits, 0 = automatic (203)
    static let hdrPeak = "pictureHdrPeak"              // nits, 0 = the host's
    static let keys = [windowedSync, upscaling, upscaleTarget, upscaleGuard, sharpness, sdrBrightness, hdrPaperWhite, hdrPeak]

    static func environment(_ defaults: UserDefaults) -> [String: String] {
        var environment: [String: String] = [:]
        if defaults.string(forKey: upscaling) == "metalfx" {
            environment["MOONLIGHTLG_UPSCALING"] = "metalfx"
            if defaults.string(forKey: upscaleTarget) == "window" { environment["MOONLIGHTLG_UPSCALE_TARGET"] = "window" }
            if let guardMode = defaults.string(forKey: upscaleGuard), guardMode == "strict" || guardMode == "never" {
                environment["MOONLIGHTLG_UPSCALE_GUARD"] = guardMode
            }
        }
        let sharp = min(100, max(0, defaults.integer(forKey: sharpness)))
        if sharp > 0 { environment["MOONLIGHTLG_SHARPNESS"] = String(sharp) }
        let sdr = defaults.integer(forKey: sdrBrightness)
        if sdr > 100 { environment["MOONLIGHTLG_SDR_BRIGHTNESS"] = String(min(sdr, 300)) }
        let paper = defaults.integer(forKey: hdrPaperWhite)
        if paper > 0 { environment["MOONLIGHTLG_HDR_PAPER_WHITE"] = String(paper) }
        let peak = defaults.integer(forKey: hdrPeak)
        if peak > 0 { environment["MOONLIGHTLG_HDR_PEAK"] = String(peak) }
        // These live in the Metal renderer, so Automatic picks it while any is on.
        if !environment.isEmpty { environment["MOONLIGHTLG_METAL_EFFECTS"] = "1" }
        // Not an effect: it does not make Automatic pick Metal.
        if let mode = defaults.string(forKey: windowedSync), mode == "off" || mode == "standard" {
            environment["MOONLIGHTLG_WINDOWED_SYNC"] = mode
        }
        return environment
    }
}
