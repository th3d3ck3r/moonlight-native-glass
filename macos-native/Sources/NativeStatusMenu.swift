import AppKit
import Combine

@MainActor final class NativeStatusMenu: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var open: (() -> Void)?
    var settings: (() -> Void)?
    var controls: (() -> Void)?
    var library: (() -> Void)?
    /// Other computers that can be switched to (id, name).
    var hosts: (() -> [(id: String, name: String)])?
    var switchHost: ((String) -> Void)?
    var perform: ((Int) -> Void)?
    var state = NativeMenuState() {
        didSet {
            if let activeMenu { refreshMenu(activeMenu) }
        }
    }
    private var stateObservation: AnyCancellable?
    private var activeMenu: NSMenu?
    private var restoreInputAfterMenu = true
    private let menuGlyph: NSImage?
    private let streamingGlyph: NSImage?
    private var streamingObservation: AnyCancellable?
    private var streamStarted = false
    private let crescent: NSImage?
    private let fullMoon: NSImage?
    private var windowObservation: AnyCancellable?
    private let crimsonCrescent: NSImage?
    private let crimsonFullMoon: NSImage?
    private var themeObservation: AnyCancellable?
    private var windowExists = false

    init(resourceURL: URL? = Bundle.main.resourceURL) {
        func load(_ name: String) -> NSImage? {
            guard let url = resourceURL?.appendingPathComponent(name), let source = NSImage(contentsOf: url) else { return nil }
            let size = NSSize(width: 18, height: 18)
            // Dock icons receive macOS's rounded mask. Status items render the
            // raw resource, so clip both cached states to the same rounded shape.
            let image = NSImage(size: size, flipped: false) { bounds in
                NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).addClip()
                source.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
                return true
            }
            image.isTemplate = false
            return image
        }
        let suppliedGlyph = resourceURL.flatMap { NSImage(contentsOf: $0.appendingPathComponent("MenuBarMoonlightLG.png")) }
        let newGlyph = NSImage(named: "MenuBarMoonlightLG") ?? suppliedGlyph
        newGlyph?.size = NSSize(width: 18, height: 18)
        newGlyph?.isTemplate = true
        menuGlyph = newGlyph
        let suppliedStreamingGlyph = resourceURL.flatMap { NSImage(contentsOf: $0.appendingPathComponent("MenuBarMoonlightLGStreaming.png")) }
        let activeGlyph = NSImage(named: "MenuBarMoonlightLGStreaming") ?? suppliedStreamingGlyph
        activeGlyph?.size = NSSize(width: 18, height: 18)
        activeGlyph?.isTemplate = false
        streamingGlyph = activeGlyph
        crescent = load("moonlight.icns")
        fullMoon = load("full-moon.png")
        crimsonCrescent = load("crimson-moon.png")
        crimsonFullMoon = load("crimson-full-moon.png")
        super.init()
        updateWindowState(false)
        themeObservation = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }; self.updateWindowState(self.windowExists)
            }
        item.button?.setAccessibilityIdentifier("native-status-item")
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

    }
    func bind(to windowState: Published<Bool>.Publisher) {
        windowObservation = windowState.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] exists in
            self?.updateWindowState(exists)
        }
    }
    /// The engine reports this only after the stream has actually started. An
    /// Apollo/Continue window already exists before that point and stays idle.
    func bindStreaming(to publisher: Published<Bool>.Publisher) {
        streamingObservation = publisher.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] started in
            guard let self else { return }
            self.streamStarted = started
            self.updateWindowState(self.windowExists)
        }
    }
    private func updateWindowState(_ exists: Bool) {
        windowExists = exists
        let idle = NativeCrimsonTheme.enabled ? (crimsonCrescent ?? crescent) : crescent
        let active = NativeCrimsonTheme.enabled ? (crimsonFullMoon ?? fullMoon ?? idle) : (fullMoon ?? idle)
        item.button?.image = streamStarted ? (streamingGlyph ?? menuGlyph ?? active) : (menuGlyph ?? idle)
        item.button?.contentTintColor = nil
        let state = streamStarted ? "streaming" : (exists ? "stream window open" : "no stream window")
        item.button?.setAccessibilityLabel("MoonlightLG — " + state)
        item.button?.toolTip = nil
        item.button?.setAccessibilityHelp("Click to restore the stream window or open the library. Right-click for stream actions and settings.")
    }
    func bindState(to publisher: Published<NativeMenuState>.Publisher) {
        stateObservation = publisher.receive(on: DispatchQueue.main).sink { [weak self] in self?.state = $0 }
    }
    func makeMenu() -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false
        func entry(_ title: String, _ tag: Int, _ enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.target = self; item.tag = tag; item.isEnabled = enabled; menu.addItem(item)
        }
        entry(state.visible ? "Hide Stream Window" : "Restore Stream Window", 200, state.exists)
        entry("Open Library", -1)
        entry(state.controls ? "Hide Stream Controls" : "Show Stream Controls", 100, state.exists)
        entry(state.captured ? "Release Input" : "Capture Input", state.captured ? 202 : 201, state.exists)
        entry(state.statistics ? "Hide Statistics" : "Show Statistics", state.statistics ? 208 : 203, state.exists)
        let modes = NSMenu(); modes.autoenablesItems = false
        for (index, title) in ["Windowed", "Full Screen", "Borderless Full Screen"].enumerated() {
            let item = NSMenuItem(title: title, action: #selector(menuAction(_:)), keyEquivalent: "")
            item.target = self; item.tag = 204 + index; item.state = state.nextMode == index && state.exists ? .on : .off
            item.isEnabled = state.exists; modes.addItem(item)
        }
        let mode = NSMenuItem(title: "Window Mode (Next Stream)", action: nil, keyEquivalent: ""); mode.submenu = modes; mode.isEnabled = state.exists; mode.tag = Self.windowModeTag; menu.addItem(mode)
        entry(state.muted ? "Unmute Stream Audio" : "Mute Stream Audio", 207, state.exists)
        let recording = UserDefaults(suiteName: "com.moonlight-stream.NativeGlass.Recording")!
        entry("Record / Stop", 217, state.exists && state.token?.isEmpty == false && recording.bool(forKey: "enabled"))
        entry("Save Instant Replay", 219, state.exists && state.token?.isEmpty == false && recording.bool(forKey: "enabled") && recording.bool(forKey: "replay"))
        menu.addItem(.separator())
        // Switch Host: disconnect (leaving the game running) and show the
        // library in the same place with the other computer selected.
        let others = hosts?() ?? []
        let switchMenu = NSMenu(); switchMenu.autoenablesItems = false
        for host in others {
            let item = NSMenuItem(title: host.name, action: #selector(switchHostAction(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = host.id; switchMenu.addItem(item)
        }
        let switchItem = NSMenuItem(title: "Switch Host", action: nil, keyEquivalent: "")
        switchItem.submenu = switchMenu; switchItem.isEnabled = state.exists && !others.isEmpty; switchItem.tag = Self.switchHostTag
        menu.addItem(switchItem)
        entry("Disconnect", 212, state.exists)
        entry("Disconnect and Exit Host Game…", 209, state.exists)
        menu.addItem(.separator())
        entry("Settings…", -2); entry("Open Engine Logs", -3); entry("About MoonlightLG", -4)
        menu.addItem(.separator()); entry("Quit MoonlightLG", -6)
        return menu
    }
    private func refreshMenu(_ menu: NSMenu) {
        let fresh = makeMenu()
        for (item, updated) in zip(menu.items, fresh.items) {
            guard !item.isSeparatorItem else { continue }
            item.title = updated.title; item.tag = updated.tag; item.isEnabled = updated.isEnabled
            if item.tag == Self.switchHostTag { let hosts = updated.submenu; updated.submenu = nil; item.submenu = hosts; continue }
            if let submenu = item.submenu {
                for mode in submenu.items { mode.isEnabled = state.exists; mode.state = state.exists && mode.tag == 204 + state.nextMode ? .on : .off }
            }
        }
    }
    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            guard let button = item.button else { return }
            restoreInputAfterMenu = true
            perform?(213)
            let menu = makeMenu(); activeMenu = menu
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
            activeMenu = nil
            perform?(restoreInputAfterMenu ? 214 : 215)
        } else { open?() }
    }
    @objc func menuAction(_ sender: NSMenuItem) {
        let tag = sender.tag
        if tag < 0 { restoreInputAfterMenu = false }
        switch tag {
        case -1: library?()
        case -2: settings?()
        case -3:
            try? FileManager.default.createDirectory(at: nativeEngineLogDirectory(), withIntermediateDirectories: true)
            NSWorkspace.shared.open(nativeEngineLogDirectory())
        case -4: about?()
        case -6: NSApp.terminate(nil)
        case 200: if state.exists { if state.visible { perform?(200) } else { open?() } }
        case 209:
            // The helper owns the stream window. It presents and resolves the
            // confirmation there; frontend AppKit cannot attach across processes.
            if state.exists { perform?(216) }
        default: if state.exists { perform?(tag) }
        }
    }
    @objc func switchHostAction(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        restoreInputAfterMenu = false
        switchHost?(id)
    }
    private static let windowModeTag = -100
    private static let switchHostTag = -101
    var about: (() -> Void)?
}
