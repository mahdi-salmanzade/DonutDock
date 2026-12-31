import AppKit
import OSLog

private nonisolated let log = Logger(subsystem: "app.donutdock.DonutDock", category: "actions")

/// What clicking and right-clicking an item does.
extension DockItem {
    var icon: NSImage {
        let image: NSImage = switch kind {
        case .trash: NSImage(named: Trash.isFull ? NSImage.trashFullName : NSImage.trashEmptyName) ?? NSImage()
        case .file where !url.isFileURL: NSWorkspace.shared.icon(for: .internetLocation)
        case .app, .file, .folder, .donutDock: NSWorkspace.shared.icon(forFile: url.path)
        }
        image.size = NSSize(width: 128, height: 128)  // or it's drawn from the 32-point version
        return image
    }

    private var running: NSRunningApplication? {
        kind == .app ? NSWorkspace.shared.runningApplications.first { ($0.bundleIdentifier ?? $0.bundleURL?.path) == id } : nil
    }

    func open() {
        switch kind {
        case .app, .donutDock: break
        case .file, .folder: return _ = NSWorkspace.shared.open(url)
        case .trash: return Trash.open()
        }
        // Just like a click in the Dock: this starts the app, or brings it forward and has it show a window.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [name] _, error in
            if let error { log.error("Couldn't open \(name, privacy: .public): \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// The app's open windows and what it opened last, if the user lets us ask for them.
    func lists() async -> (windows: [AppWindow], recents: [RecentItem]) {
        guard let running, WindowAccess.current.includes(running) else { return ([], []) }
        let start = ContinuousClock.now
        async let windows = AppWindow.all(of: running)
        async let recents = RecentItem.all(of: running)
        let lists = await (windows, recents)
        log.info("\(name, privacy: .public) lists \(lists.0.count) windows and \(lists.1.count) recent items after \(start.duration(to: .now), privacy: .public)")
        return lists
    }

    /// Files are for taking elsewhere, unlike apps and the folder that's open.
    nonisolated var canBeCopied: Bool { kind == .file && url.isFileURL && id != Folder.finderID }

    /// Like Copy in the Finder: it can be pasted into a folder, a message and so on.
    func copy(to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
    }

    /// `done` closes the donut.
    func addActions(to menu: NSMenu, windows: [AppWindow] = [], recents: [RecentItem] = [], done: @escaping () -> Void) {
        menu.addItems(for: windows, done: done)
        if !windows.isEmpty { menu.addItem(.separator()) }
        menu.addItems(for: recents, done: done)
        if !recents.isEmpty { menu.addItem(.separator()) }
        if running == nil { menu.addItem("Open") { done(); open() } }
        if canBeCopied { menu.addItem("Copy") { done(); copy() } }
        if url.isFileURL, kind != .trash {
            menu.addItem("Show in Finder") { done(); NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        if kind == .trash {
            let empty = menu.addItem("Empty Trash") { done(); Trash.empty() }
            if !Trash.isFull { empty.action = nil }  // it's still there, but dimmed, as in the Dock
        }
        guard let running else { return }
        menu.addItem(.separator())
        if let showAll = running.showAllWindows { menu.addItem("Show All Windows") { done(); showAll() } }
        if running.isHidden { menu.addItem("Show") { done(); open() } } else { menu.addItem("Hide") { done(); running.hide() } }
        guard id != "com.apple.finder" else { return }
        menu.addItem("Quit") { done(); running.terminate() }
        // Hold Option, as in the Dock.
        let force = menu.addItem("Force Quit") { done(); running.forceTerminate() }
        force.isAlternate = true
        force.keyEquivalentModifierMask = .option
    }
}

private extension NSRunningApplication {
    /// Lays out all its windows side by side, like the item of that name in the Dock's menu. That's the Dock's doing, and there's
    /// no public way to ask for it. Nil if a future macOS takes the private one away.
    var showAllWindows: (() -> Void)? {
        guard let send = Self.sendToDock else { return nil }
        return { [self] in
            activate()
            Task {
                let deadline = ContinuousClock.now + .seconds(1)
                while !isActive, .now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
                if isActive { _ = send("com.apple.expose.front.awake" as CFString, 0) }  // it's always about the app in front
            }
        }
    }

    private typealias SendToDock = @convention(c) (CFString, Int32) -> Int32
    private static let sendToDock = dlsym(dlopen(nil, RTLD_LAZY), "CoreDockSendNotification").map { unsafeBitCast($0, to: SendToDock.self) }
}

extension NSMenu {
    @discardableResult
    func addItem(_ title: LocalizedStringResource, run: @escaping () -> Void) -> NSMenuItem {
        addItem(verbatim: String(localized: title), run: run)
    }

    /// For titles that aren't ours to translate, such as a window's.
    @discardableResult
    func addItem(verbatim title: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
        item.target = action
        item.representedObject = action  // menu items don't keep their target around
        addItem(item)
        return item
    }

    /// `size` has room for the items that only take another's place while a key is held, too.
    var sizeWhenOpen: CGSize {
        let alternates = items.enumerated().filter(\.element.isAlternate)
        alternates.reversed().forEach { removeItem(at: $0.offset) }
        defer { alternates.forEach { insertItem($0.element, at: $0.offset) } }
        return size
    }
}

private final class MenuAction: NSObject {
    private let closure: () -> Void
    init(_ closure: @escaping () -> Void) { self.closure = closure }
    @objc func run() { closure() }
}
