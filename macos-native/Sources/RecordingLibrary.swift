import AppKit
import AVFoundation
import Combine
import SwiftUI
import UserNotifications

/// Settings for the recordings library and its player. They live in the
/// recording preference suite beside the recorder's own settings.
enum RecordingPreferences {
    static let suite = "com.moonlight-stream.NativeGlass.Recording"
    static let defaults = UserDefaults(suiteName: suite) ?? .standard
    static let grouping = "libraryGrouping"   // "hostGame" (default), "game", "date"
    static let sort = "librarySort"           // "newest" (default), "oldest", "longest", "largest"
    static let layout = "libraryLayout"       // "grid" (default), "list"
    static let openIn = "playerOpenIn"        // "library" (default, same window), "window"
    static let autoplay = "playerAutoplay"    // Bool, default true
    static let resume = "playerResume"        // Bool, default true
    static let endAction = "playerEndAction"  // "stop" (default), "next", "loop"
    static let trimMode = "trimSaveMode"      // "copy" (default), "replace"
    static let confirmDelete = "confirmDelete" // "always" (default), "bulk", "never"
    static let positions = "playerPositions"  // [path: seconds]
    static let lastSeen = "libraryLastSeen"   // seconds since 1970
    static let notifySaved = "notifySaved"    // Bool, default false
    static let cleanupDays = "cleanupDays"    // 0 (off), 30, 60, 90
    static let cleanupGB = "cleanupGB"        // 0 (no limit), 50, 100, 250, 500
    /// Every library and player key, for Restore Defaults.
    static let libraryKeys = [grouping, sort, layout, openIn, autoplay, resume, endAction, trimMode, confirmDelete, cleanupDays, cleanupGB]

    static func string(_ key: String, _ fallback: String) -> String { defaults.string(forKey: key) ?? fallback }
    static func bool(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
}

/// One movie in the recordings folder.
struct Recording: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
    let host: String
    let game: String
    let replay: Bool
    let quality: String?
    let hdrLabel: Bool
    let date: Date
    let size: Int64
    let modified: Date
    /// The recorder is still writing it.
    let recording: Bool
    /// Waiting for, or in, the background "make seekable" re-save.
    let pendingSeekable: Bool
    /// Marked Keep: never moved to the Trash by auto-cleanup.
    let kept: Bool

    static let unknownHost = "Unknown Host"
    static let unknownGame = "Unknown Game"
}

/// Details read from the movie itself; loaded lazily and cached on disk.
struct RecordingDetails: Codable, Hashable {
    var duration: Double
    var hdr: Bool
    // For the Recordings header; nil in details cached before 1.4.5.0U (read again then).
    var width: Int? = nil
    var height: Int? = nil
    var fps: Double? = nil
    var codec: String? = nil

    /// "1920×1080 · 60 fps"
    var formatText: String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        guard let fps, fps > 0 else { return "\(width)×\(height)" }
        return "\(width)×\(height) · \(Int(fps.rounded())) fps"
    }
}

/// A group of recordings, for example one host, with sections such as games.
struct RecordingGroup: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let sections: [RecordingSection]
    var count: Int { sections.reduce(0) { $0 + $1.items.count } }
}
struct RecordingSection: Identifiable {
    let id: String
    let title: String?
    let items: [Recording]
}

/// The recordings library: watches the recordings folder, reads each file's
/// labels, and performs file actions. Work stays light while streaming: the
/// folder is only listed (no movies are opened and no thumbnails are made).
@MainActor final class RecordingLibrary: ObservableObject {
    static let shared = RecordingLibrary()
    nonisolated static let infoAttribute = RecordingSeekOptimizer.infoAttribute
    nonisolated static let inProgressAttribute = "com.moonlightlg.recording-in-progress"
    nonisolated static let keepAttribute = RecordingSeekOptimizer.keepAttribute

    @Published private(set) var items: [Recording] = []
    @Published private(set) var details: [URL: RecordingDetails] = [:]
    @Published private(set) var optimizing: [String: Double] = [:]
    @Published private(set) var streaming = false
    @Published private(set) var scanned = false
    @Published private(set) var hasNew = false
    /// A short message after auto-cleanup moved clips to the Trash.
    @Published private(set) var cleanupNotice: String?
    /// The clip open in the player, if any.
    @Published var playing: Recording?
    /// The player currently showing a clip; paused when a stream starts.
    weak var activePlayer: AVPlayer?
    var playerWindow: NSWindow?

    private var watcher: DispatchSourceFileSystemObject?
    private var watchedPath: String?
    private var rescanWork: DispatchWorkItem?
    private var detailsTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    private init() {
        if RecordingPreferences.defaults.object(forKey: RecordingPreferences.lastSeen) == nil {
            // Existing recordings are not "new" the first time the library opens.
            RecordingPreferences.defaults.set(Date().timeIntervalSince1970, forKey: RecordingPreferences.lastSeen)
        }
        observers.append(NotificationCenter.default.addObserver(forName: RecordingSeekOptimizer.progressChanged, object: nil, queue: .main) { [weak self] note in
            let path = note.userInfo?["path"] as? String
            let progress = note.userInfo?["progress"] as? Double
            Task { @MainActor in self?.seekProgress(path: path, progress: progress) }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.moonlightlg.recordingFinished"), object: nil, queue: .main) { [weak self] note in
            let path = note.userInfo?["path"] as? String
            Task { @MainActor in
                self?.scheduleRescan()
                if let path { RecordingLibrary.notifySaved(path) }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // The save folder may have changed in Settings.
            Task { @MainActor in if self?.watchedPath != self?.directory.path { self?.scheduleRescan() } }
        })
    }

    var directory: URL { RecordingSeekOptimizer.shared.directory }

    /// Starts watching the folder (cheap); call when the library appears.
    func activate() {
        if !scanned || watchedPath != directory.path { rescan() }
        if !pruned && !streaming {
            pruned = true
            Task.detached(priority: .background) { await RecordingMediaCache.shared.prune() }
        }
    }
    private var pruned = false

    func setStreaming(_ value: Bool) {
        guard streaming != value else { return }
        streaming = value
        if value {
            activePlayer?.pause()
            detailsTask?.cancel()
        } else {
            rescan()
        }
    }

    // MARK: Scanning

    func scheduleRescan() {
        rescanWork?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.rescan() } }
        rescanWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func rescan() {
        let folder = directory
        watch(folder)
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) { RecordingLibrary.read(folder) }.value
            self?.apply(found)
        }
    }

    private func apply(_ found: [Recording]) {
        items = found
        // Finishing a movie changes no folder entry, so look again until
        // every clip is done ("Recording…" badge cleared, thumbnail made).
        if !streaming, found.contains(where: \.recording) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                Task { @MainActor in self?.rescan() }
            }
        }
        scanned = true
        let lastSeen = RecordingPreferences.defaults.double(forKey: RecordingPreferences.lastSeen)
        hasNew = found.contains { !$0.recording && $0.date.timeIntervalSince1970 > lastSeen + 1 }
        let present = Set(found.map(\.url))
        details = details.filter { present.contains($0.key) }
        if let playing, !present.contains(playing.url) { self.playing = nil }
        loadDetails()
        cleanUp()
    }

    // MARK: Keep and auto-cleanup

    func setKept(_ item: Recording, _ keep: Bool) {
        if keep { RecordingSeekOptimizer.writeAttribute(item.url, Self.keepAttribute, Data([1])) }
        else { _ = item.url.withUnsafeFileSystemRepresentation { $0.map { removexattr($0, Self.keepAttribute, 0) } } }
        rescan()
    }

    /// Settings → Recordings & Player → Auto-Cleanup: moves clips older than the
    /// chosen age, then the oldest clips over the size limit, to the Trash.
    /// Never during a stream, and never clips marked Keep or still being saved.
    private func cleanUp() {
        guard !streaming else { return }
        let days = RecordingPreferences.defaults.integer(forKey: RecordingPreferences.cleanupDays)
        let limit = Int64(RecordingPreferences.defaults.integer(forKey: RecordingPreferences.cleanupGB)) * 1_000_000_000
        guard days > 0 || limit > 0 else { return }
        let removable = items.filter { !$0.kept && !$0.recording && !$0.pendingSeekable && $0.url != playing?.url && optimizing[$0.url.path] == nil }
            .sorted { $0.date < $1.date }
        var doomed: [Recording] = []
        if days > 0 {
            let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 3600)
            doomed = removable.filter { $0.date < cutoff }
        }
        if limit > 0 {
            var total = items.reduce(Int64(0)) { $0 + $1.size } - doomed.reduce(Int64(0)) { $0 + $1.size }
            for item in removable where total > limit && !doomed.contains(item) {
                doomed.append(item); total -= item.size
            }
        }
        guard !doomed.isEmpty else { return }
        let freed = trash(doomed, undoManager: nil)
        cleanupNotice = "Auto-cleanup moved \(doomed.count == 1 ? "1 clip" : "\(doomed.count) clips") to the Trash · freed \(freed.fileSizeText)"
    }

    // MARK: Notifications

    /// Settings → Recording → Notify When Saved.
    static func notifySaved(_ path: String) {
        guard RecordingPreferences.bool(RecordingPreferences.notifySaved, false) else { return }
        let item = describe(URL(fileURLWithPath: path), size: 0, created: Date(), modified: Date())
        let content = UNMutableNotificationContent()
        content.title = item.replay ? "Instant Replay Saved" : "Recording Saved"
        content.body = item.game == Recording.unknownGame ? item.name : "\(item.game) · \(item.host)"
        content.threadIdentifier = "recordings"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: path, content: content, trigger: nil))
    }

    /// Asks macOS for permission to show notifications (when the setting is turned on).
    static func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func clearCleanupNotice() { cleanupNotice = nil }

    /// Clears the "new recordings" dot.
    func markSeen() {
        RecordingPreferences.defaults.set(Date().timeIntervalSince1970, forKey: RecordingPreferences.lastSeen)
        hasNew = false
    }

    private func watch(_ folder: URL) {
        guard watchedPath != folder.path || watcher == nil else { return }
        watcher?.cancel(); watcher = nil; watchedPath = folder.path
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return } // Not created yet; retried on the next scan.
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in Task { @MainActor in self?.scheduleRescan() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    nonisolated static func read(_ folder: URL) -> [Recording] {
        let keys: [URLResourceKey] = [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return files.compactMap { url -> Recording? in
            let type = url.pathExtension.lowercased()
            guard type == "mov" || type == "mp4" || type == "m4v" else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile != false else { return nil }
            return describe(url, size: Int64(values?.fileSize ?? 0),
                            created: values?.creationDate ?? values?.contentModificationDate ?? Date.distantPast,
                            modified: values?.contentModificationDate ?? Date.distantPast)
        }
    }

    nonisolated static func describe(_ url: URL, size: Int64, created: Date, modified: Date) -> Recording {
        var host: String?, game: String?, replay = false, quality: String?, hdr = false, date = created
        if let data = RecordingSeekOptimizer.readAttribute(url, infoAttribute),
           let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            host = info["host"] as? String
            game = info["game"] as? String
            replay = (info["kind"] as? String) == "Replay"
            quality = info["quality"] as? String
            hdr = info["hdr"] as? Bool ?? false
            if let started = info["started"] as? Double { date = Date(timeIntervalSince1970: started) }
        } else {
            // Files named "Host — Game — 2026-12-03 09.15.mov" (renamed copies keep working).
            let parts = url.deletingPathExtension().lastPathComponent.components(separatedBy: " — ")
            if parts.count >= 3 {
                host = parts[0]; game = parts[1]
                replay = parts[2].hasPrefix("Replay")
            } else {
                replay = url.lastPathComponent.hasPrefix("MoonlightLG-Replay")
            }
        }
        let clean: (String?) -> String? = { value in
            guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
            return value
        }
        return Recording(url: url, host: clean(host) ?? Recording.unknownHost, game: clean(game) ?? Recording.unknownGame,
                         replay: replay, quality: quality, hdrLabel: hdr, date: date, size: size, modified: modified,
                         recording: RecordingSeekOptimizer.readAttribute(url, inProgressAttribute) != nil,
                         pendingSeekable: RecordingSeekOptimizer.hasMarker(url),
                         kept: RecordingSeekOptimizer.readAttribute(url, keepAttribute) != nil)
    }

    // MARK: Details (duration, HDR, format)

    private func loadDetails() {
        detailsTask?.cancel()
        guard !streaming else { return }
        let missing = items.filter { !$0.recording && details[$0.url] == nil }
        guard !missing.isEmpty else { return }
        detailsTask = Task { [weak self] in
            for item in missing {
                if Task.isCancelled { return }
                guard let loaded = await RecordingMediaCache.shared.details(for: item) else { continue }
                if Task.isCancelled { return }
                self?.details[item.url] = loaded
            }
        }
    }

    private func seekProgress(path: String?, progress: Double?) {
        guard let path else { return }
        if let progress { optimizing[path] = progress }
        else { optimizing[path] = nil; scheduleRescan() }
    }

    func seekProgress(for item: Recording) -> Double? { optimizing[item.url.path] }

    // MARK: Grouping

    func groups(search: String, grouping: String, sort: String) -> [RecordingGroup] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let shown = query.isEmpty ? items : items.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.host.localizedCaseInsensitiveContains(query) || $0.game.localizedCaseInsensitiveContains(query)
        }
        let sorted = shown.sorted { a, b in
            switch sort {
            case "oldest": return a.date < b.date
            case "longest": return (details[a.url]?.duration ?? 0) > (details[b.url]?.duration ?? 0)
            case "largest": return a.size > b.size
            default: return a.date > b.date
            }
        }
        // Named groups first, A–Z; "Unknown …" last.
        func ordered(_ names: [String], unknown: String) -> [String] {
            Set(names).sorted { a, b in
                if (a == unknown) != (b == unknown) { return b == unknown }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
        }
        switch grouping {
        case "game":
            return ordered(sorted.map(\.game), unknown: Recording.unknownGame).map { game in
                RecordingGroup(id: "game:" + game, title: game, symbol: "gamecontroller",
                               sections: [RecordingSection(id: game, title: nil, items: sorted.filter { $0.game == game })])
            }
        case "date":
            let calendar = Calendar.current
            var days: [Date] = []
            for item in sorted {
                let day = calendar.startOfDay(for: item.date)
                if !days.contains(day) { days.append(day) }
            }
            return days.map { day in
                let title: String
                if calendar.isDateInToday(day) { title = "Today" }
                else if calendar.isDateInYesterday(day) { title = "Yesterday" }
                else { title = day.formatted(date: .complete, time: .omitted) }
                return RecordingGroup(id: "date:\(day.timeIntervalSince1970)", title: title, symbol: "calendar",
                                      sections: [RecordingSection(id: title, title: nil, items: sorted.filter { calendar.isDate($0.date, inSameDayAs: day) })])
            }
        default: // Host, then game
            return ordered(sorted.map(\.host), unknown: Recording.unknownHost).map { host in
                let forHost = sorted.filter { $0.host == host }
                let sections = ordered(forHost.map(\.game), unknown: Recording.unknownGame).map { game in
                    RecordingSection(id: host + "/" + game, title: game, items: forHost.filter { $0.game == game })
                }
                return RecordingGroup(id: "host:" + host, title: host, symbol: "desktopcomputer", sections: sections)
            }
        }
    }

    /// The clip before or after the one playing, in library order.
    func neighbor(of item: Recording, offset: Int) -> Recording? {
        let order = groups(search: "", grouping: RecordingPreferences.string(RecordingPreferences.grouping, "hostGame"),
                           sort: RecordingPreferences.string(RecordingPreferences.sort, "newest"))
            .flatMap { $0.sections.flatMap(\.items) }.filter { !$0.recording }
        guard let index = order.firstIndex(where: { $0.url == item.url }), order.indices.contains(index + offset) else { return nil }
        return order[index + offset]
    }

    // MARK: Playback

    func play(_ item: Recording) {
        guard !item.recording else { return }
        if RecordingPreferences.string(RecordingPreferences.openIn, "library") == "window" {
            playing = nil
            openPlayerWindow(item)
        } else {
            playerWindow?.close()
            withAnimation(NativeCrimsonTheme.motion(0.25)) { playing = item }
        }
    }

    func closePlayer() {
        withAnimation(NativeCrimsonTheme.motion(0.25)) { playing = nil }
    }

    private func openPlayerWindow(_ item: Recording) {
        if let window = playerWindow, let host = window.contentViewController as? NSHostingController<AnyView> {
            host.rootView = AnyView(RecordingPlayerView(library: self, item: item, separateWindow: true).crimsonGlassTheme())
            window.makeKeyAndOrderFront(nil)
            return
        }
        let controller = NSHostingController(rootView: AnyView(RecordingPlayerView(library: self, item: item, separateWindow: true).crimsonGlassTheme()))
        let window = NSWindow(contentViewController: controller)
        window.title = "\(item.game) — \(item.host)"
        window.setContentSize(NSSize(width: 1100, height: 680))
        window.styleMask.insert(.resizable)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("recording-player")
        window.center()
        playerWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    func savedPosition(_ item: Recording) -> Double {
        (RecordingPreferences.defaults.dictionary(forKey: RecordingPreferences.positions)?[item.url.path] as? Double) ?? 0
    }

    func savePosition(_ seconds: Double?, for url: URL) {
        var positions = RecordingPreferences.defaults.dictionary(forKey: RecordingPreferences.positions) ?? [:]
        if let seconds, seconds > 0 { positions[url.path] = seconds } else { positions[url.path] = nil }
        if positions.count > 200 { // Keep the list small.
            for key in positions.keys.sorted().prefix(positions.count - 200) { positions[key] = nil }
        }
        RecordingPreferences.defaults.set(positions, forKey: RecordingPreferences.positions)
    }

    // MARK: File actions

    func reveal(_ selection: [Recording]) {
        NSWorkspace.shared.activateFileViewerSelecting(selection.map(\.url))
    }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directory)
    }

    /// Renames a recording, keeping its extension, labels and saved position.
    func rename(_ item: Recording, to newName: String) throws {
        let clean = newName.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix(".") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let target = item.url.deletingLastPathComponent().appendingPathComponent(clean).appendingPathExtension(item.url.pathExtension)
        guard target != item.url else { return }
        guard !FileManager.default.fileExists(atPath: target.path) else { throw CocoaError(.fileWriteFileExists) }
        try FileManager.default.moveItem(at: item.url, to: target)
        let position = savedPosition(item)
        savePosition(nil, for: item.url)
        if position > 0 { savePosition(position, for: target) }
        if playing?.url == item.url {
            playing = RecordingLibrary.describe(target, size: item.size, created: item.date, modified: item.modified)
        }
        rescan()
    }

    /// Moves recordings to the Trash. Undo puts them back.
    @discardableResult
    func trash(_ selection: [Recording], undoManager: UndoManager?) -> Int64 {
        var moved: [(original: URL, trashed: URL)] = []
        var freed: Int64 = 0
        for item in selection where !item.recording {
            var result: NSURL?
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &result)
                if let trashed = result as URL? { moved.append((item.url, trashed)) }
                freed += item.size
                if playing?.url == item.url { playing = nil }
            } catch {
                NSLog("MoonlightLG: could not move %@ to the Trash: %@", item.url.lastPathComponent, error.localizedDescription)
            }
        }
        if !moved.isEmpty {
            registerRestore(moved, undoManager: undoManager)
            undoManager?.setActionName(moved.count == 1 ? "Move Recording to Trash" : "Move \(moved.count) Recordings to Trash")
        }
        rescan()
        return freed
    }

    private func registerRestore(_ moved: [(original: URL, trashed: URL)], undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { target in MainActor.assumeIsolated { () -> Void in
            let library = target
            var again: [(original: URL, trashed: URL)] = []
            for entry in moved where !FileManager.default.fileExists(atPath: entry.original.path) {
                do {
                    try FileManager.default.moveItem(at: entry.trashed, to: entry.original)
                    again.append(entry)
                } catch {
                    NSLog("MoonlightLG: could not restore %@: %@", entry.original.lastPathComponent, error.localizedDescription)
                }
            }
            // Redo moves them to the Trash again.
            undoManager?.registerUndo(withTarget: library) { target in MainActor.assumeIsolated { () -> Void in
                let items = again.map { RecordingLibrary.describe($0.original, size: 0, created: Date(), modified: Date()) }
                target.trash(items, undoManager: undoManager)
            } }
            library.rescan()
        } }
    }

    // MARK: Trim

    enum TrimError: LocalizedError {
        case unavailable, failed(String)
        var errorDescription: String? {
            switch self {
            case .unavailable: return "This movie cannot be trimmed without re-encoding."
            case .failed(let reason): return reason
            }
        }
    }

    /// Saves the chosen range without re-encoding (instant, same quality).
    /// Returns the new file, or the original's URL when it was replaced.
    func trim(_ item: Recording, range: CMTimeRange, undoManager: UndoManager?) async throws -> URL {
        let asset = AVURLAsset(url: item.url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw TrimError.unavailable }
        let folder = item.url.deletingLastPathComponent()
        let base = item.name + " (Trimmed)"
        var output = folder.appendingPathComponent(base).appendingPathExtension("mov")
        var number = 2
        while FileManager.default.fileExists(atPath: output.path) {
            output = folder.appendingPathComponent("\(base) \(number)").appendingPathExtension("mov"); number += 1
        }
        session.timeRange = range
        session.metadata = (try? await asset.load(.metadata)) ?? []
        do {
            try await session.export(to: output, as: .mov)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw TrimError.failed(error.localizedDescription)
        }
        if let labels = RecordingSeekOptimizer.readAttribute(item.url, Self.infoAttribute) {
            RecordingSeekOptimizer.writeAttribute(output, Self.infoAttribute, labels)
        }
        guard RecordingPreferences.string(RecordingPreferences.trimMode, "copy") == "replace" else {
            rescan()
            return output
        }
        // Replace: the original goes to the Trash (Undo brings it back).
        var trashedURL: NSURL?
        try FileManager.default.trashItem(at: item.url, resultingItemURL: &trashedURL)
        try FileManager.default.moveItem(at: output, to: item.url)
        if item.kept { RecordingSeekOptimizer.writeAttribute(item.url, Self.keepAttribute, Data([1])) }
        savePosition(nil, for: item.url)
        if let trashed = trashedURL as URL? {
            let original = item.url
            undoManager?.registerUndo(withTarget: self) { target in MainActor.assumeIsolated { () -> Void in
                try? FileManager.default.trashItem(at: original, resultingItemURL: nil)
                try? FileManager.default.moveItem(at: trashed, to: original)
                target.rescan()
            } }
            undoManager?.setActionName("Trim Recording")
        }
        rescan()
        return item.url
    }
}

/// Thumbnails and movie details, cached in memory and in the Caches folder.
/// Nothing here runs while a stream is active.
actor RecordingMediaCache {
    static let shared = RecordingMediaCache()
    private let memory = NSCache<NSString, NSImage>()
    private let folder: URL

    init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MoonlightLG/RecordingThumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        memory.countLimit = 120
    }

    /// Changes whenever the file is replaced (for example after trimming or the seekable re-save).
    static func key(_ item: Recording) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "\(item.url.path)|\(item.size)|\(item.modified.timeIntervalSince1970)".utf8 {
            hash ^= UInt64(byte); hash = hash &* 0x100000001b3
        }
        return String(format: "%016llx", hash)
    }

    func thumbnail(for item: Recording) async -> NSImage? {
        let key = Self.key(item)
        if let image = memory.object(forKey: key as NSString) { return image }
        let file = folder.appendingPathComponent(key + ".jpg")
        if let image = NSImage(contentsOf: file) {
            memory.setObject(image, forKey: key as NSString); touch(file); return image
        }
        let asset = AVURLAsset(url: item.url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        let duration = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        // A few seconds in skips the first black or loading frames.
        let seconds = duration > 8 ? 3.0 : max(0, duration / 3)
        var frame: CGImage?
        do {
            frame = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        } catch {
            // Short or unusual clips: fall back to the first frame.
            NSLog("MoonlightLG: thumbnail at %.1fs failed for %@: %@", seconds, item.url.lastPathComponent, error.localizedDescription)
            frame = try? await generator.image(at: .zero).image
        }
        guard let cgImage = frame else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        memory.setObject(image, forKey: key as NSString)
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        if let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.75]) {
            try? data.write(to: file, options: .atomic)
        }
        return image
    }

    func details(for item: Recording) async -> RecordingDetails? {
        let file = folder.appendingPathComponent(Self.key(item) + ".json")
        if let data = try? Data(contentsOf: file), let cached = try? JSONDecoder().decode(RecordingDetails.self, from: data),
           cached.width != nil {
            return cached
        }
        let asset = AVURLAsset(url: item.url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        var details = RecordingDetails(duration: CMTimeGetSeconds(duration).isFinite ? CMTimeGetSeconds(duration) : 0, hdr: item.hdrLabel)
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            if let characteristics = try? await track.load(.mediaCharacteristics) {
                details.hdr = details.hdr || characteristics.contains(.containsHDRVideo)
            }
            if let size = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
                let shown = size.applying(transform)
                details.width = Int(abs(shown.width).rounded()); details.height = Int(abs(shown.height).rounded())
            }
            if let rate = try? await track.load(.nominalFrameRate), rate > 0 { details.fps = Double(rate) }
            if let format = try? await track.load(.formatDescriptions).first {
                details.codec = Self.codecName(CMFormatDescriptionGetMediaSubType(format))
            }
        }
        if let data = try? JSONEncoder().encode(details) { try? data.write(to: file, options: .atomic) }
        return details
    }

    static func codecName(_ code: FourCharCode) -> String {
        switch code {
        case kCMVideoCodecType_HEVC, FourCharCode(0x68657631) /* hev1 */: return "HEVC"
        case kCMVideoCodecType_H264: return "H.264"
        case FourCharCode(0x61763031) /* av01 */: return "AV1"
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes422LT,
             kCMVideoCodecType_AppleProRes422Proxy, kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ: return "ProRes"
        default:
            let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }
            return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces).uppercased() ?? "Video"
        }
    }

    /// Removes cache files unused for 30 days.
    func prune() {
        let limit = Date().addingTimeInterval(-30 * 24 * 3600)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentAccessDateKey, .contentModificationDateKey])) ?? []
        for file in files {
            let values = try? file.resourceValues(forKeys: [.contentAccessDateKey, .contentModificationDateKey])
            if (values?.contentAccessDate ?? values?.contentModificationDate ?? .distantPast) < limit {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func touch(_ file: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }
}

extension Int64 {
    /// "1.2 GB" style sizes for recordings.
    var fileSizeText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension Double {
    /// "1:02:03" or "4:05" durations.
    var durationText: String {
        guard isFinite, self > 0 else { return "—" }
        let total = Int(self.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
}
