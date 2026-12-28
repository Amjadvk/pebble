import AppKit
import Combine
import Sparkle
import SwiftUI

// MARK: - Model

final class PebbleModel: ObservableObject {
    enum Status { case off, on, blockedByPointerColor, needsLogout, failed }

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "enabled"); sync() } }
    @Published var matching: Bool { didSet { defaults.set(matching, forKey: "matching"); sync(force: true) } }
    @Published var look: Look { didSet { if look != oldValue { store(look, "look"); applySoon() } } }
    @Published var saved: [SavedLook] { didSet { store(saved, "savedLooks") } }
    @Published private(set) var status = Status.off

    private let defaults: UserDefaults
    private var timer: Timer?
    private var pendingApply: DispatchWorkItem?
    private var lastApply = Date.distantPast

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["enabled": true, "matching": true])
        enabled = defaults.bool(forKey: "enabled")
        matching = defaults.bool(forKey: "matching")
        func load<T: Decodable>(_ key: String) -> T? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }

        // Version 1 stored one flat colour and a size. Carry them over.
        var flat = Look()
        flat.fill = .solid; flat.outline = false; flat.shadow = false
        flat.color = RGBA(0.23, 0.50, 0.96)
        let height = defaults.double(forKey: "height")
        if height > 0 { flat.height = height }
        let old = defaults.array(forKey: "color") as? [Double]
        if let old, old.count == 4 { flat.color = RGBA(old[0], old[1], old[2], old[3]) }
        flat.color2 = flat.color.shifted(hue: -0.04, brightness: 0.95)
        var first = Look()
        first.height = flat.height
        if old != nil {
            first.color = flat.color.shifted(hue: 0.025, brightness: 1.04)
            first.color2 = flat.color2
        }
        look = load("look") ?? first
        saved = load("savedLooks") ?? {
            var ocean = Look(), glass = Look(), ink = Look()
            glass.fill = .glass
            ink.shape = .arrow; ink.fill = .solid; ink.color = RGBA(0.08, 0.08, 0.10); ink.color2 = RGBA(0.35, 0.35, 0.40)
            ocean.height = flat.height; glass.height = flat.height; ink.height = flat.height
            return (old == nil ? [] : [SavedLook(name: "Gradient", look: first)])
                + [SavedLook(name: "Flat", look: flat), SavedLook(name: "Ocean", look: ocean),
                   SavedLook(name: "Glass", look: glass), SavedLook(name: "Ink", look: ink)]
        }()
    }

    func start() {
        sync(force: true)
        // macOS can put its own cursors back (wake, display changes, pointer settings), so keep checking.
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.sync() }
        timer?.tolerance = 2
    }

    func stop() {
        timer?.invalidate()
        pendingApply?.cancel()
        CursorKind.allCases.forEach(putBack)
    }

    private func store<T: Encodable>(_ value: T, _ key: String) { defaults.set(try? JSONEncoder().encode(value), forKey: key) }

    /// Dragging a slider changes the look many times a second; registering that often would lag.
    private func applySoon() {
        pendingApply?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.lastApply = Date()
            self?.sync(force: true)
        }
        pendingApply = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.02, 0.12 - Date().timeIntervalSince(lastApply)), execute: work)
    }

    // MARK: Saved looks

    var currentSaved: SavedLook? { saved.first { $0.look == look } }

    func save(as name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.append(SavedLook(name: trimmed.isEmpty ? "Look \(saved.count + 1)" : trimmed, look: look))
    }

    // MARK: Applying

    /// Launch argument for testing only.
    private var ignoresPointerColor: Bool { defaults.bool(forKey: "ignorePointerColor") }

    /// With a custom pointer colour set, macOS redraws its own tinted arrow on every pointer change,
    /// so a replacement can never stick.
    private var pointerColorIsCustom: Bool {
        if ignoresPointerColor { return false }
        let domain = "com.apple.universalaccess" as CFString
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue("cursorIsCustomized" as CFString, domain) as? Bool) ?? false
    }

    /// Fingerprints of what we last registered, so our cursor is never mistaken for the system's own.
    private lazy var applied = defaults.dictionary(forKey: "fingerprints") as? [String: String] ?? [:] {
        didSet { defaults.set(applied, forKey: "fingerprints") }
    }
    private func isOurs(_ c: CursorImage, _ kind: CursorKind) -> Bool {
        if applied[kind.rawValue] == CursorEngine.fingerprint(c) { return true }
        // Version 1 remembered only the arrow's size and click point.
        guard kind == .arrow, let old = defaults.array(forKey: "applied") as? [Double], old.count == 4 else { return false }
        return zip([c.size.width, c.size.height, c.hotSpot.x, c.hotSpot.y], old).allSatisfy { abs($0 - $1) < 0.05 }
    }

    private func sync(force: Bool = false) {
        guard enabled else { CursorKind.allCases.forEach(putBack); return set(.off) }
        guard !pointerColorIsCustom else { CursorKind.allCases.forEach(putBack); return set(.blockedByPointerColor) }
        let result = apply(.arrow, force: force)
        for kind in [CursorKind.beam, .hand] {
            // The arrow decides the status; the other two are extras and retry on the next check.
            if matching, result == .on { _ = apply(kind, force: force) } else { putBack(kind) }
        }
        set(result)
    }

    private func apply(_ kind: CursorKind, force: Bool) -> Status {
        let name = CursorEngine.name(kind), current = CursorEngine.read(name)
        let ours = current.map { isOurs($0, kind) } ?? false
        if ours && !force { return .on }
        if !ours && kind != .hand {
            guard let current else { return .failed }
            // Never save a leftover tinted cursor as the original: quitting would bring the old colour back.
            if !ignoresPointerColor && CursorEngine.isTinted(current) { return .needsLogout }
            guard CursorEngine.backup(current, kind) else { return .failed }
        }
        let worked = CursorEngine.write(Artwork.cursor(kind, look), to: name)
        if let now = CursorEngine.read(name), worked { applied[kind.rawValue] = CursorEngine.fingerprint(now) }
        if kind == .arrow { defaults.removeObject(forKey: "applied") }
        CursorEngine.refresh(kind, ifShowing: current)
        return worked ? .on : .failed
    }

    private func putBack(_ kind: CursorKind) {
        guard let current = CursorEngine.read(CursorEngine.name(kind)), isOurs(current, kind),
              CursorEngine.restore(kind) else { return }
        applied[kind.rawValue] = nil
        if kind == .arrow { defaults.removeObject(forKey: "applied") }
        CursorEngine.refresh(kind, ifShowing: current)
    }

    private func set(_ s: Status) { if status != s { status = s } }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = PebbleModel()
    private var window: NSWindow?
    private let updater = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ note: Notification) {
        // Opened by "Open at login": put the cursor on quietly, with no window or Dock icon.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)

        // Put the cursors back on logout or `kill` as well as on a normal quit.
        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: s, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signals.append(source)
        }

        NSApp.mainMenu = makeMenu()
        model.start()
        updater.startUpdater()
        // Even at login, show the window when the cursor couldn't be changed: it says what to do.
        if atLogin, [.on, .off].contains(model.status) { goToBackground() } else { showWindow() }
    }

    func applicationWillTerminate(_ note: Notification) { model.stop() }

    /// Opening Pebble again while it runs in the background brings the window back.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func showWindow() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "Pebble"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ note: Notification) { goToBackground() }

    /// The cursor needs Pebble running, but not in the way: no window, no Dock icon.
    private func goToBackground() {
        if model.enabled { NSApp.setActivationPolicy(.accessory) } else { NSApp.terminate(nil) }
    }

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem(), sub = NSMenu(title: title)
            item.submenu = sub
            bar.addItem(item)
            return sub
        }
        // Items without a target go to whichever window or text field is active.
        let app = menu("Pebble")
        app.addItem(withTitle: "About Pebble", action: #selector(showAbout), keyEquivalent: "").target = self
        app.addItem(withTitle: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                    keyEquivalent: "").target = updater
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Pebble", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Pebble", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = menu("Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windows = menu("Window")
        windows.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = windows
        return bar
    }

    @objc private func showAbout() {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .version: "",  // hides the build number after "Version 2.0"
            .credits: NSAttributedString(string: "A softer cursor, in your own colour.", attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: centred,
            ]),
        ])
    }
}
