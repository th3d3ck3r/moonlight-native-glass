import AppKit
import AVFoundation
import AVKit
import SwiftUI

/// The Recordings entry in the library sidebar.
struct RecordingsSidebarRow: View {
    @ObservedObject var library: RecordingLibrary
    @Environment(\.crimsonGlassEnabled) private var crimson
    private var subtitle: String {
        if library.hasNew { return "New clips" }
        guard library.scanned else { return "Loading…" }
        let count = library.items.count
        if count == 0 { return "No clips yet" }
        let size = library.items.reduce(Int64(0)) { $0 + $1.size }.fileSizeText
        return count == 1 ? "1 clip · \(size)" : "\(count) clips · \(size)"
    }
    var body: some View {
        NativeSidebarRow(symbol: "play.rectangle.on.rectangle", title: "Recordings", subtitle: subtitle,
                         dot: library.hasNew ? NativeCrimsonTheme.tint(crimson) : nil)
        .accessibilityIdentifier("sidebar-recordings")
        .onAppear { library.activate() }
    }
}

/// Recordings grouped by host, then game (or by game or date), with playback in place.
struct RecordingsView: View {
    @ObservedObject var library: RecordingLibrary
    let search: String
    @Environment(\.crimsonGlassEnabled) private var crimson
    @Environment(\.undoManager) private var undoManager
    @AppStorage(RecordingPreferences.grouping, store: RecordingPreferences.defaults) private var grouping = "hostGame"
    @AppStorage(RecordingPreferences.sort, store: RecordingPreferences.defaults) private var sort = "newest"
    @AppStorage(RecordingPreferences.layout, store: RecordingPreferences.defaults) private var layout = "grid"
    @AppStorage(RecordingPreferences.confirmDelete, store: RecordingPreferences.defaults) private var confirmDelete = "always"
    @State private var selecting = false
    @State private var selection = Set<URL>()
    @State private var renaming: Recording?
    @State private var pendingDelete: [Recording] = []
    @State private var notice: String?
    /// The clip shown in the header (click a clip); nil means the newest.
    @State private var featuredURL: URL?

    var body: some View {
        ZStack {
            if let playing = library.playing {
                RecordingPlayerView(library: library, item: playing, separateWindow: false)
                    .transition(.opacity)
            } else {
                browser.transition(.opacity)
            }
        }
        .animation(NativeCrimsonTheme.motion(0.25), value: library.playing?.url)
        .onAppear { library.activate(); library.markSeen() }
        .onDisappear { library.clearCleanupNotice() }
        .onChange(of: library.items.count) { _, _ in library.markSeen() }
        .sheet(item: $renaming) { RenameRecordingSheet(library: library, item: $0).crimsonGlassTheme() }
        .confirmationDialog(deleteTitle, isPresented: deletePresented, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { performDelete(pendingDelete) }
        } message: {
            Text("Frees \(pendingSize.fileSizeText). Undo with Edit → Undo, or restore from the Trash.")
        }
    }

    // MARK: Browser

    private var groups: [RecordingGroup] { library.groups(search: search, grouping: grouping, sort: sort) }

    private var browser: some View {
        VStack(spacing: 0) {
            content
            if selecting { selectionBar }
        }
    }

    /// The clicked clip, else the newest finished one, else the newest.
    private var featured: Recording? {
        if let featuredURL, let item = library.items.first(where: { $0.url == featuredURL }) { return item }
        return library.items.filter { !$0.recording }.max(by: { $0.date < $1.date }) ?? library.items.max(by: { $0.date < $1.date })
    }

    private var summary: String {
        if let notice { return notice }
        if let cleanup = library.cleanupNotice { return cleanup }
        let total = library.items.reduce(Int64(0)) { $0 + $1.size }
        let count = library.items.count
        return count == 1 ? "1 clip · \(total.fileSizeText)" : "\(count) clips · \(total.fileSizeText)"
    }

    /// The heading over the clips, with the grouping, sort, layout and selection controls.
    private var clipsBar: some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(library.items.isEmpty ? "Recordings" : "Clips").font(.title2.weight(.semibold))
                Text(summary).font(.callout).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            }
            Spacer()
            Picker("Group", selection: $grouping) {
                Text("Host, then Game").tag("hostGame")
                Text("Game").tag("game")
                Text("Date").tag("date")
            }.pickerStyle(.menu).fixedSize().help("Group recordings")
            Picker("Sort", selection: $sort) {
                Text("Newest First").tag("newest")
                Text("Oldest First").tag("oldest")
                Text("Longest First").tag("longest")
                Text("Largest First").tag("largest")
            }.pickerStyle(.menu).labelsHidden().fixedSize().help("Sort within each group")
            Picker("Layout", selection: $layout) {
                Image(systemName: "square.grid.2x2").accessibilityLabel("Grid").tag("grid")
                Image(systemName: "list.bullet").accessibilityLabel("List").tag("list")
            }.pickerStyle(.segmented).labelsHidden().fixedSize().help("Grid or list")
            Button(selecting ? "Done" : "Select") {
                selecting.toggle(); if !selecting { selection.removeAll() }
            }.disabled(library.items.isEmpty).accessibilityIdentifier("recordings-select")
            Button { library.revealFolder() } label: { Label("Show Folder", systemImage: "folder") }
                .labelStyle(.iconOnly).help("Show the recordings folder in Finder")
        }
        .padding(.horizontal, 40).padding(.top, 8).padding(.bottom, 4)
    }

    @ViewBuilder private var content: some View {
        if !library.scanned {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if library.items.isEmpty {
            clipsBar.padding(.top, 18)
            Divider()
            ContentUnavailableView {
                Label("No Recordings Yet", systemImage: "record.circle")
            } description: {
                Text("Turn on recording in Settings → Recording, then use Record or Save Instant Replay in the stream's title bar. Clips appear here, grouped by computer and game.")
                    .frame(maxWidth: 440)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let shown = groups
            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let featured { hero(featured, width: geometry.size.width) }
                        clipsBar
                        if shown.isEmpty {
                            ContentUnavailableView.search(text: search).frame(maxWidth: .infinity, minHeight: 240)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 30) {
                                ForEach(shown) { group in groupView(group) }
                            }.padding(.horizontal, 40).padding(.vertical, 20)
                        }
                    }
                }
            }
        }
    }

    private func groupView(_ group: RecordingGroup) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(group.title, systemImage: group.symbol).font(.title3.weight(.semibold))
                Text("\(group.count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            ForEach(group.sections) { section in
                VStack(alignment: .leading, spacing: 10) {
                    if let title = section.title {
                        Text(title).font(.headline).foregroundStyle(.secondary).padding(.leading, 2)
                    }
                    itemsView(section.items)
                }
            }
        }
    }

    @ViewBuilder private func itemsView(_ items: [Recording]) -> some View {
        if layout == "list" {
            VStack(spacing: 4) {
                ForEach(items) { item in cell(item, compact: true) }
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 300), spacing: 18)], alignment: .leading, spacing: 20) {
                ForEach(items) { item in cell(item, compact: false) }
            }
        }
    }

    private func cell(_ item: Recording, compact: Bool) -> some View {
        Button { open(item) } label: {
            RecordingCard(item: item, details: library.details[item.url], progress: library.seekProgress(for: item),
                          streaming: library.streaming, selecting: selecting,
                          selected: selecting ? selection.contains(item.url) : featured?.url == item.url, compact: compact)
        }
        .buttonStyle(.plain)
        // Click shows the clip in the header; double-click plays it.
        .simultaneousGesture(TapGesture(count: 2).onEnded { if !selecting && !item.recording { library.play(item) } })
        .help(item.recording ? "Still recording" : (selecting ? "Select \(item.name)" : "Show \(item.name) in the header · double-click to play"))
        .contextMenu { actions(item) }
    }

    @ViewBuilder private func actions(_ item: Recording) -> some View {
        Button("Play") { library.play(item) }.disabled(item.recording)
        Button("Rename…") { renaming = item }.disabled(item.recording)
        Button("Show in Finder") { library.reveal([item]) }
        ShareLink(item: item.url) { Label("Share…", systemImage: "square.and.arrow.up") }
        Button(item.kept ? "Don't Keep" : "Keep (Never Auto-Delete)") { library.setKept(item, !item.kept) }.disabled(item.recording)
        Divider()
        Button("Move to Trash", role: .destructive) { requestDelete([item]) }.disabled(item.recording)
    }

    private func open(_ item: Recording) {
        if selecting {
            if selection.contains(item.url) { selection.remove(item.url) } else if !item.recording { selection.insert(item.url) }
        } else {
            withAnimation(NativeCrimsonTheme.motion(0.25)) { featuredURL = item.url }
        }
    }

    // MARK: Header

    private func hero(_ item: Recording, width: CGFloat) -> some View {
        RecordingHero(library: library, item: item, details: library.details[item.url],
                      newest: featuredURL == nil || featuredURL == library.items.max(by: { $0.date < $1.date })?.url, width: width) {
            HeroPrimaryButton(title: "Play", symbol: "play.fill") { library.play(item) }
                .disabled(item.recording)
                .accessibilityIdentifier("recordings-hero-play")
            Button { library.reveal([item]) } label: { HeroCircleLabel(symbol: "folder") }
                .buttonStyle(.plain).help("Show in Finder")
            Menu { actions(item) } label: { HeroCircleLabel(symbol: "ellipsis") }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
                .help("More actions for \(item.name)")
        }
    }

    private var selectedItems: [Recording] { library.items.filter { selection.contains($0.url) } }

    private var selectionBar: some View {
        let chosen = selectedItems
        let size = chosen.reduce(Int64(0)) { $0 + $1.size }
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Text(chosen.isEmpty ? "Select recordings" : "\(chosen.count) selected · \(size.fileSizeText)")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Select All") { selection = Set(library.items.filter { !$0.recording }.map(\.url)) }
                Button("Show in Finder") { library.reveal(chosen) }.disabled(chosen.isEmpty)
                Button("Move to Trash", role: .destructive) { requestDelete(chosen) }.disabled(chosen.isEmpty)
                    .accessibilityIdentifier("recordings-delete-selected")
            }.padding(.horizontal, 20).padding(.vertical, 10)
        }
    }

    // MARK: Deleting

    private var deleteTitle: String {
        pendingDelete.count == 1 ? "Move “\(pendingDelete[0].name)” to the Trash?" : "Move \(pendingDelete.count) recordings to the Trash?"
    }
    private var pendingSize: Int64 { pendingDelete.reduce(Int64(0)) { $0 + $1.size } }
    private var deletePresented: Binding<Bool> {
        Binding(get: { !pendingDelete.isEmpty }, set: { if !$0 { pendingDelete = [] } })
    }

    private func requestDelete(_ items: [Recording]) {
        guard !items.isEmpty else { return }
        if confirmDelete == "never" || (confirmDelete == "bulk" && items.count == 1) { performDelete(items) }
        else { pendingDelete = items }
    }

    private func performDelete(_ items: [Recording]) {
        let count = items.count
        let freed = library.trash(items, undoManager: undoManager)
        pendingDelete = []
        selection.subtract(items.map(\.url))
        if selection.isEmpty { selecting = false }
        let text = (count == 1 ? "Moved 1 recording" : "Moved \(count) recordings") + " to the Trash · freed \(freed.fileSizeText)"
        notice = text
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if notice == text { notice = nil } }
    }
}

/// A recording's thumbnail with its status badges.
struct RecordingThumbnail: View {
    let item: Recording
    let details: RecordingDetails?
    let progress: Double?
    let streaming: Bool
    var compact = false
    @Environment(\.crimsonGlassEnabled) private var crimson
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: compact ? NativeCrimsonTheme.radiusSmall : NativeCrimsonTheme.radiusCard)
                .fill(NativeCrimsonTheme.cardColor(crimson))
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: item.recording ? "record.circle" : "film").font(.system(size: compact ? 18 : 30))
                    .foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: compact ? NativeCrimsonTheme.radiusSmall : NativeCrimsonTheme.radiusCard))
        .overlay(alignment: .topLeading) { if !compact { badges.padding(8) } }
        .overlay(alignment: .bottomTrailing) {
            if !compact, let duration = details?.duration, duration > 0 {
                RecordingBadge(text: duration.durationText).padding(8)
            }
        }
        // Retry when the clip finishes writing, when a stream ends, or when the file changes.
        .task(id: "\(RecordingMediaCache.key(item))|\(streaming)|\(item.recording)") {
            // No thumbnails are made while streaming or while a file is still being written.
            guard !streaming, !item.recording else { return }
            image = await RecordingMediaCache.shared.thumbnail(for: item)
        }
    }

    @ViewBuilder var badges: some View {
        HStack(spacing: 5) {
            if item.recording {
                RecordingBadge(text: "Recording…", symbol: "record.circle.fill", tint: .red)
            } else if let progress {
                RecordingBadge(text: "Making seekable… \(Int(progress * 100))%", symbol: "arrow.triangle.2.circlepath")
            } else if item.pendingSeekable {
                RecordingBadge(text: "Making seekable…", symbol: "arrow.triangle.2.circlepath")
            }
            if item.replay { RecordingBadge(text: "Replay", symbol: "gobackward") }
            if item.kept { RecordingBadge(text: "Kept", symbol: "pin.fill") }
            if details?.hdr ?? item.hdrLabel { RecordingBadge(text: "HDR") }
        }
    }
}

struct RecordingBadge: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .white
    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).foregroundStyle(tint) }
            Text(text).foregroundStyle(.white)
        }
        .font(.caption2.weight(.semibold)).monospacedDigit()
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Color.black.opacity(0.6), in: Capsule())
    }
}

/// One recording as a grid card or a list row.
struct RecordingCard: View {
    let item: Recording
    let details: RecordingDetails?
    let progress: Double?
    let streaming: Bool
    let selecting: Bool
    let selected: Bool
    let compact: Bool
    @Environment(\.crimsonGlassEnabled) private var crimson
    @State private var hover = false

    private var subtitle: String {
        let date = item.date.formatted(date: .abbreviated, time: .shortened)
        return "\(date) · \(item.size.fileSizeText)"
    }
    private var highlighted: Bool { hover || selected }

    var body: some View {
        Group { if compact { row } else { card } }
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var thumbnail: some View {
        RecordingThumbnail(item: item, details: details, progress: progress, streaming: streaming, compact: compact)
    }

    private var checkmark: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title3).symbolRenderingMode(.palette)
            .foregroundStyle(.white, selected ? NativeCrimsonTheme.tint(crimson) : Color.black.opacity(0.35))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            thumbnail
                .overlay(RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusCard)
                    .strokeBorder(highlighted ? NativeCrimsonTheme.tint(crimson) : NativeCrimsonTheme.borderColor(crimson), lineWidth: highlighted ? 2 : 0.5))
                .overlay(alignment: .topTrailing) { if selecting { checkmark.padding(8) } }
            Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            if selecting { checkmark }
            thumbnail.frame(width: 96)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            RecordingThumbnail(item: item, details: details, progress: progress, streaming: true, compact: true).badges
            Text(details?.duration.durationText ?? "—").font(.callout).foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(highlighted ? NativeCrimsonTheme.cardColor(crimson) : Color.clear,
                    in: RoundedRectangle(cornerRadius: NativeCrimsonTheme.radiusSmall))
    }
}

struct RenameRecordingSheet: View {
    @ObservedObject var library: RecordingLibrary
    let item: Recording
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var failure: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Recording").font(.headline)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).frame(width: 400).onSubmit(save)
                .accessibilityIdentifier("recording-rename-field")
            if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .onAppear { name = item.name }
    }
    private func save() {
        do { try library.rename(item, to: name); dismiss() }
        catch { failure = (error as? CocoaError)?.code == .fileWriteFileExists ? "A recording with that name already exists." : "That name can't be used." }
    }
}

// MARK: Player

/// Plays a recording with Apple's player: scrubbing previews, speed,
/// Picture in Picture, full screen and HDR, plus lossless trimming.
struct RecordingPlayerView: View {
    @ObservedObject var library: RecordingLibrary
    let item: Recording
    let separateWindow: Bool
    @StateObject private var controller = RecordingPlayerController()
    @Environment(\.undoManager) private var undoManager
    @Environment(\.crimsonGlassEnabled) private var crimson
    @AppStorage(RecordingPreferences.confirmDelete, store: RecordingPreferences.defaults) private var confirmDelete = "always"
    @State private var shown: Recording?
    @State private var confirmTrash = false
    @State private var notice: String?

    private var current: Recording { shown ?? item }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            PlayerSurface(controller: controller)
                .overlay(alignment: .bottom) {
                    if let notice {
                        RecordingBadge(text: notice).font(.callout).padding(.bottom, 70).transition(.opacity)
                    }
                }
        }
        .background(Color.black)
        .onAppear { load() }
        .onDisappear { controller.stop() }
        .onChange(of: item.url) { _, _ in shown = nil; load() }
        .onChange(of: shown?.url) { _, _ in load() }
        .confirmationDialog("Move “\(current.name)” to the Trash?", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { trash() }
        } message: { Text("Undo with Edit → Undo, or restore it from the Trash.") }
    }

    private var previous: Recording? { library.neighbor(of: current, offset: -1) }
    private var next: Recording? { library.neighbor(of: current, offset: 1) }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { back() } label: { Label(separateWindow ? "Close" : "Recordings", systemImage: "chevron.left") }
                .labelStyle(.titleAndIcon)
                .keyboardShortcut("[", modifiers: .command)
                .help(separateWindow ? "Close the player" : "Back to Recordings")
                .accessibilityIdentifier("player-back")
            VStack(alignment: .leading, spacing: 2) {
                Text(current.game == Recording.unknownGame ? current.name : current.game).font(.headline).lineLimit(1)
                Text("\(current.host) · \(current.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.padding(.leading, 6)
            Spacer()
            Button { if let previous { go(previous) } } label: { Label("Previous Recording", systemImage: "backward.end") }
                .keyboardShortcut(.leftArrow, modifiers: .shift).disabled(previous == nil)
                .help("Previous recording (Shift–Left Arrow)")
            Button { if let next { go(next) } } label: { Label("Next Recording", systemImage: "forward.end") }
                .keyboardShortcut(.rightArrow, modifiers: .shift).disabled(next == nil)
                .help("Next recording (Shift–Right Arrow)")
            Divider().frame(height: 18)
            Button { trim() } label: { Label("Trim", systemImage: "scissors") }
                .disabled(controller.busy || controller.trimming)
                .help("Trim without re-encoding (instant, same quality)")
                .accessibilityIdentifier("player-trim")
            ShareLink(item: current.url) { Label("Share", systemImage: "square.and.arrow.up") }
                .help("Share this recording")
            Button { library.reveal([current]) } label: { Label("Show in Finder", systemImage: "folder") }
                .help("Show in Finder")
            Button { if confirmDelete == "always" { confirmTrash = true } else { trash() } } label: { Label("Move to Trash", systemImage: "trash") }
                .help("Move to Trash")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(NativeCrimsonTheme.surfaceColor(crimson))
    }

    private func load() {
        controller.onEnd = { if let next { go(next) } }
        controller.load(current)
    }

    private func go(_ item: Recording) {
        if separateWindow { shown = item; library.playerWindow?.title = "\(item.game) — \(item.host)" }
        else { library.playing = item }
    }

    private func back() {
        controller.stop()
        if separateWindow { library.playerWindow?.close() } else { library.closePlayer() }
    }

    private func trash() {
        let gone = current
        let following = next ?? previous
        controller.stop()
        library.trash([gone], undoManager: undoManager)
        if let following { go(following) } else { back() }
    }

    private func trim() {
        controller.beginTrim(current, undoManager: undoManager) { text in
            withAnimation { notice = text }
            Task { try? await Task.sleep(nanoseconds: 4_000_000_000); if notice == text { withAnimation { notice = nil } } }
        }
    }
}

@MainActor final class RecordingPlayerController: ObservableObject {
    let player = AVPlayer()
    weak var view: AVPlayerView?
    @Published private(set) var trimming = false
    @Published private(set) var busy = false
    var onEnd: (() -> Void)?
    private var url: URL?
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?

    func load(_ item: Recording) {
        guard url != item.url else { return }
        savePosition()
        url = item.url
        let playerItem = AVPlayerItem(url: item.url)
        player.replaceCurrentItem(with: playerItem)
        let library = RecordingLibrary.shared
        library.activePlayer = player
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.ended() }
        }
        if timeObserver == nil {
            timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1), queue: .main) { [weak self] _ in
                Task { @MainActor in self?.savePosition() }
            }
        }
        let resume = RecordingPreferences.bool(RecordingPreferences.resume, true) ? library.savedPosition(item) : 0
        if resume > 5 {
            playerItem.seek(to: CMTime(seconds: resume, preferredTimescale: 600), completionHandler: nil)
        }
        if RecordingPreferences.bool(RecordingPreferences.autoplay, true) && !library.streaming { player.play() }
    }

    /// Remembers where playback stopped, so the clip resumes there next time.
    func savePosition() {
        guard let url, let item = player.currentItem else { return }
        let time = item.currentTime().seconds, duration = item.duration.seconds
        guard time.isFinite else { return }
        let nearEnd = duration.isFinite && time > duration - 5
        RecordingLibrary.shared.savePosition(nearEnd || time < 5 ? nil : time, for: url)
    }

    private func ended() {
        if let url { RecordingLibrary.shared.savePosition(nil, for: url) }
        switch RecordingPreferences.string(RecordingPreferences.endAction, "stop") {
        case "loop": player.seek(to: .zero); player.play()
        case "next": onEnd?()
        default: break
        }
    }

    func stop() {
        savePosition()
        player.pause()
        player.replaceCurrentItem(with: nil)
        url = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver); self.endObserver = nil }
        if let timeObserver { player.removeTimeObserver(timeObserver); self.timeObserver = nil }
        if RecordingLibrary.shared.activePlayer === player { RecordingLibrary.shared.activePlayer = nil }
    }

    /// Shows the player's trim handles, then saves the range without re-encoding.
    func beginTrim(_ item: Recording, undoManager: UndoManager?, report: @escaping (String) -> Void) {
        guard let view, view.canBeginTrimming else { report("This recording can't be trimmed."); return }
        trimming = true
        view.beginTrimming { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.trimming = false
                guard result == .okButton, let playerItem = self.player.currentItem else { return }
                let start = playerItem.reversePlaybackEndTime.isValid ? playerItem.reversePlaybackEndTime : .zero
                let end = playerItem.forwardPlaybackEndTime.isValid ? playerItem.forwardPlaybackEndTime : playerItem.duration
                guard end.isValid, CMTimeCompare(end, start) > 0 else { return }
                self.busy = true
                do {
                    let output = try await RecordingLibrary.shared.trim(item, range: CMTimeRange(start: start, end: end), undoManager: undoManager)
                    if output == item.url {
                        report("Trimmed. The original is in the Trash.")
                        self.url = nil
                        self.load(item) // The file was replaced; reload it.
                    } else {
                        report("Saved “\(output.deletingPathExtension().lastPathComponent)”.")
                        playerItem.reversePlaybackEndTime = .invalid
                        playerItem.forwardPlaybackEndTime = .invalid
                    }
                } catch {
                    report(error.localizedDescription)
                }
                self.busy = false
            }
        }
    }
}

/// Apple's movie player view.
struct PlayerSurface: NSViewRepresentable {
    let controller: RecordingPlayerController
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = controller.player
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = true
        view.setAccessibilityIdentifier("recording-player")
        controller.view = view
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== controller.player { view.player = controller.player }
        controller.view = view
    }
}

/// The Recordings header: the shown clip's thumbnail frosted behind its game,
/// host, date and length, and file details where a computer shows addresses.
struct RecordingHero<Actions: View>: View {
    @ObservedObject var library: RecordingLibrary
    let item: Recording
    let details: RecordingDetails?
    let newest: Bool
    let width: CGFloat
    @ViewBuilder let actions: Actions
    @State private var picture: NSImage?
    @State private var pictureID = UUID().uuidString

    private var title: String { item.game == Recording.unknownGame ? item.name : item.game }
    private var summary: String {
        var parts: [String] = []
        if item.host != Recording.unknownHost { parts.append(item.host) }
        parts.append(item.date.formatted(date: .abbreviated, time: .shortened))
        if let duration = details?.duration, duration > 0 { parts.append(duration.durationText) }
        return parts.joined(separator: " · ")
    }
    private var chips: [NativeHeroChip] {
        var list: [NativeHeroChip] = []
        if item.recording { list.append(.init(symbol: "record.circle", text: "Recording…", tinted: true)) }
        if item.replay { list.append(.init(symbol: "gobackward", text: "Replay", tinted: true)) }
        if item.kept { list.append(.init(symbol: "pin.fill", text: "Kept", tinted: true)) }
        if let format = details?.formatText { list.append(.init(symbol: "film", text: format)) }
        let codec = [details?.codec, item.quality].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        if !codec.isEmpty { list.append(.init(symbol: "square.stack.3d.up", text: codec)) }
        if details?.hdr ?? item.hdrLabel { list.append(.init(symbol: "sun.max", text: "HDR")) }
        list.append(.init(symbol: "internaldrive", text: item.size.fileSizeText))
        list.append(.init(symbol: "doc", text: item.url.lastPathComponent))
        let folder = item.url.deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        list.append(.init(symbol: "folder", text: folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder))
        return list
    }

    var body: some View {
        NativeHero(symbol: "film", caption: newest ? "Latest recording" : "Selected recording", title: title, summary: summary,
                   chips: chips, picture: picture, pictureID: pictureID, width: width) { actions }
        // Width in 100 pt steps, so resizing does not re-blur every frame.
        .task(id: "\(RecordingMediaCache.key(item))|\(library.streaming)|\(item.recording)|\(Int(width / 100))") {
            // Thumbnails are not made while streaming or while the file is still being written.
            guard !library.streaming, !item.recording,
                  let thumbnail = await RecordingMediaCache.shared.thumbnail(for: item) else { return }
            let key = RecordingMediaCache.key(item)
            let shownWidth = width
            let next = await Task.detached(priority: .userInitiated) {
                FrostedPicture.image(thumbnail, key: "recording/" + key, radius: 25, displayWidth: shownWidth)
            }.value
            guard !Task.isCancelled, let next, next !== picture else { return }
            withAnimation(NativeCrimsonTheme.motion(0.6)) { picture = next; pictureID = UUID().uuidString }
        }
    }
}
