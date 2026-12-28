import AppKit
import OSLog

private nonisolated let log = Logger(subsystem: "app.donutdock.DonutDock", category: "actions")

/// What clicking and right-clicking an item does.
extension DockItem {
    var icon: NSImage {
        let image: NSImage = switch kind {
        case .trash: NSImage(named: Self.trashIsFull ? NSImage.trashFullName : NSImage.trashEmptyName) ?? NSImage()
        case .file where !url.isFileURL: NSWorkspace.shared.icon(for: .internetLocation)
        case .app, .file: NSWorkspace.shared.icon(forFile: url.path)
        }
        image.size = NSSize(width: 128, height: 128)  // or it's drawn from the 32-point version
        return image
    }

    /// macOS only lets apps with Full Disk Access look in the Trash. For everyone else it's always drawn empty.
    private static var trashIsFull: Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: URL.trashDirectory.path))?.contains { $0 != ".DS_Store" } ?? false
    }

    private var running: NSRunningApplication? {
        kind == .app ? NSWorkspace.shared.runningApplications.first { ($0.bundleIdentifier ?? $0.bundleURL?.path) == id } : nil
    }

    func open() {
        guard kind == .app else {
            NSWorkspace.shared.open(url)
            return
        }
        // Just like a click in the Dock: this starts the app, or brings it forward and has it show a window.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [name] _, error in
            if let error { log.error("Couldn't open \(name, privacy: .public): \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// `done` closes the donut.
    func addActions(to menu: NSMenu, done: @escaping () -> Void) {
        menu.addItem(running == nil ? "Open" : "Show") { done(); open() }
        if url.isFileURL, kind != .trash {
            menu.addItem("Show in Finder") { done(); NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        guard let running else { return }
        menu.addItem(.separator())
        menu.addItem("Hide") { done(); running.hide() }
        guard id != "com.apple.finder" else { return }
        menu.addItem("Quit") { done(); running.terminate() }
        // Hold Option, as in the Dock.
        let force = menu.addItem("Force Quit") { done(); running.forceTerminate() }
        force.isAlternate = true
        force.keyEquivalentModifierMask = .option
    }
}

extension NSMenu {
    @discardableResult
    func addItem(_ title: String, run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
        item.target = action
        item.representedObject = action  // menu items don't keep their target around
        addItem(item)
        return item
    }
}

private final class MenuAction: NSObject {
    private let closure: () -> Void
    init(_ closure: @escaping () -> Void) { self.closure = closure }
    @objc func run() { closure() }
}
