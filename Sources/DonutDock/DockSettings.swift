import AppKit

/// Changes a few of the Dock's own settings, and puts them back exactly as they were.
///
/// The original of each setting is saved before it's changed, so it survives a crash. A setting that no longer has our value
/// was changed by the user in the meantime. When it's time to restore, it's left alone.
final class DockSettings {
    private let dock: UserDefaults
    private let own: UserDefaults
    private let restartDock: @MainActor () -> Void
    private static let savedKey = "savedDockSettings"

    init(dock: UserDefaults = .dock, own: UserDefaults = .standard, restartDock: @escaping @MainActor () -> Void = DockSettings.restartDock) {
        self.dock = dock
        self.own = own
        self.restartDock = restartDock
    }

    /// Hides the Dock, and makes it wait so long before sliding out that it never does.
    static let hidden: [String: NSObject] = ["autohide": NSNumber(true), "autohide-delay": NSNumber(1_000_000.0)]

    /// Takes a hot corner away from macOS.
    static func claim(_ corner: Corner) -> [String: NSObject] { [corner.dockKey: NSNumber(1)] }

    /// Makes `wanted` the only settings that differ from the user's own. Restarts the Dock if that changes anything.
    func apply(_ wanted: [String: NSObject]) {
        var saved = saved
        var changes: [String: NSObject?] = [:]  // nil removes the setting
        for (key, ours) in wanted {
            if saved[key] == nil || value(key) != saved[key]?["ours"] { saved[key] = ["original": value(key)].compactMapValues(\.self) }
            saved[key]?["ours"] = ours
            if value(key) != ours { changes.updateValue(ours, forKey: key) }
        }
        for (key, entry) in saved where wanted[key] == nil && value(key) == entry["ours"] {
            changes.updateValue(entry["original"], forKey: key)
        }
        // Originals stay on record until they're back in place, in case we're interrupted.
        own.set(saved, forKey: Self.savedKey)
        own.synchronize()
        if !changes.isEmpty {
            for (key, value) in changes { dock.set(value, forKey: key) }
            dock.synchronize()
            restartDock()
        }
        own.set(saved.filter { wanted[$0.key] != nil }, forKey: Self.savedKey)
    }

    /// Has a hidden Dock give up its space. One that starts out hidden only does that once something wakes it, such as a minimized
    /// window that's redrawn, and until then windows keep clear of it. Telling it to hide wakes it too, even though it already does.
    func freeSpace() {
        Task {
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(1))  // it has only just been restarted
                if DockSpace.current != nil, value("autohide") as? Bool == true { await Self.tellDockToHide() }
            }
        }
    }

    /// There's no public way to do this without asking the user for another permission. It waits for the Dock to answer, so it
    /// stays off the main thread.
    @concurrent private static func tellDockToHide() async {
        guard let hide = dlsym(dlopen(nil, RTLD_LAZY), "CoreDockSetAutoHideEnabled") else { return }
        unsafeBitCast(hide, to: (@convention(c) (Bool) -> Void).self)(true)
    }

    /// Whether the user had the Dock hide itself anyway, so windows never had to make room for it.
    var hidesItself: Bool { original("autohide") as? Bool ?? false }

    /// What macOS does when the pointer hits `corner`, if anything, ignoring our own claim to it.
    func systemAction(in corner: Corner) -> String? {
        // With a modifier set, the corner does nothing unless that key is held down, so it isn't in the way.
        guard (dock.object(forKey: corner.dockKey.replacing("-corner", with: "-modifier")) as? Int ?? 0) == 0 else { return nil }
        return (original(corner.dockKey) as? Int).flatMap { Self.cornerActions[$0] }
    }

    private static let cornerActions = [
        2: "open Mission Control", 3: "show application windows", 4: "show the desktop", 5: "start the screen saver",
        6: "keep the screen saver off", 10: "put the display to sleep", 11: "open Apps", 12: "open Notification Center",
        13: "lock the screen", 14: "make a Quick Note",
    ]

    private var saved: [String: [String: NSObject]] {
        own.dictionary(forKey: Self.savedKey) as? [String: [String: NSObject]] ?? [:]
    }

    private func value(_ key: String) -> NSObject? { dock.object(forKey: key) as? NSObject }

    /// The user's own value, even while ours is in place.
    private func original(_ key: String) -> NSObject? { saved[key].map { $0["original"] } ?? value(key) }

    /// The Dock only reads these settings when it starts. macOS opens it again by itself.
    static func restartDock() { runningDocks.forEach { kill($0, SIGTERM) } }

    /// The Dock's process ID, straight from the kernel. `NSRunningApplication` can miss a Dock that has only just started,
    /// and if that one isn't restarted it stays hidden.
    static var runningDocks: [pid_t] {
        let mine = UInt32(PROC_UID_ONLY), size = MemoryLayout<pid_t>.size
        var ids = [pid_t](repeating: 0, count: Int(proc_listpids(mine, getuid(), nil, 0)) / size)
        let count = Int(proc_listpids(mine, getuid(), &ids, Int32(ids.count * size))) / size
        return ids.prefix(count).filter { id in
            var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let length = Int(proc_pidpath(id, &path, UInt32(path.count)))
            return path.prefix(length).elementsEqual("/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock".utf8)
        }
    }
}

private extension Corner {
    var dockKey: String { "wvous-\(isBottom ? "b" : "t")\(isLeft ? "l" : "r")-corner" }
}
