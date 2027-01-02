import AppKit

/// Changes a few of the Dock's own settings, and puts them back exactly as they were.
///
/// The original of each setting is saved before it's changed, so it survives a crash. A setting that no longer has our value
/// was changed by the user in the meantime. When it's time to restore, it's left alone.
final class DockSettings {
    private let dock: UserDefaults
    private let own: UserDefaults
    private let running: any RunningDock
    private static let savedKey = "savedDockSettings"

    private var corner = Corner.bottomLeft
    private var checksLeft = 0
    /// Where the running Dock was sent. Only once each time it starts, so it can still be moved in System Settings.
    private var moved: (process: pid_t, place: DockPlace)?
    /// Runs while a hidden Dock is out.
    private var hiding: Task<Void, Never>?
    /// The size of the Dock while it's tiny.
    private var usualSize: Float?
    /// It comes out for a moment when we resize it, though never far enough to see. Until then, that's why.
    private var isOursUntil = ContinuousClock.now

    init(dock: UserDefaults = .dock, own: UserDefaults = .standard, running: any RunningDock = SystemDock()) {
        self.dock = dock
        self.own = own
        self.running = running
    }

    /// Hides the Dock, and makes it wait so long before sliding out that it never does.
    static let hidden: [String: NSObject] = ["autohide": NSNumber(true), "autohide-delay": NSNumber(1_000_000.0)]

    /// Takes a hot corner away from macOS.
    static func claim(_ corner: Corner) -> [String: NSObject] { [corner.dockKey: NSNumber(1)] }

    /// Makes `wanted` the only settings that differ from the user's own. Restarts the Dock if that changes anything.
    func apply(_ wanted: [String: NSObject]) {
        saveOriginals(of: wanted)  // they stay on record until they're back in place, in case we're interrupted
        var changes: [String: NSObject?] = originals { wanted[$0] == nil }
        for (key, ours) in wanted where value(key) != ours { changes.updateValue(ours, forKey: key) }
        if change(changes) { restart() }
        saved = saved.filter { wanted[$0.key] != nil }
    }

    /// Sees to a Dock that's hidden. Call this when it may have been restarted, or when the user may have shown or hidden it.
    ///
    /// First it has to give up its space. One that starts out hidden only does that once something wakes it, such as a minimized
    /// window that's redrawn, and until then windows keep clear of it. Telling it to hide wakes it too, even though it already does.
    ///
    /// Then it goes to the donut's side of the screen, so that's where windows go when they're minimized. It never takes up any space
    /// there. Its settings keep saying where the user has it, and that's where it is again when it's restarted.
    func settle(near corner: Corner) {
        self.corner = corner
        if place(near: corner) == nil { bringBack() }  // right away, because the user may be looking at it
        let isBusy = checksLeft > 0
        checksLeft = 10
        guard !isBusy else { return }
        Task {
            while checksLeft > 0 {
                try? await Task.sleep(for: .seconds(1))  // it may have only just been restarted
                await check(near: self.corner)
                checksLeft -= 1
            }
        }
    }

    /// Takes the next step, if there is one.
    func check(near corner: Corner) async {
        guard isHidden, let process = running.process else { return }
        running.watch { [weak self] in self?.dockChanged(isOut: $0) }
        if running.takesSpace { return await running.hide() }
        guard let place = place(near: corner) else { return bringBack() }
        saveOriginals(of: place.settings)
        if moved?.process != process || moved?.place != place {
            moved = (process, place)
            usualSize = nil
            isOursUntil = .now + .milliseconds(500)
            await running.move(to: place)
            await written("orientation", of: place.settings)
        }
        change(originals { place.settings[$0] != nil })
    }

    /// Mission Control slides the Dock in even if it's hidden, and only puts it away again when it closes. Nothing keeps it from doing
    /// that, and the Dock doesn't listen when it's told to hide until it's all the way out. But it does listen when it's told to be
    /// another size. So it gets too small to notice, and it's hidden again as soon as possible.
    ///
    /// Once it's gone it gets its usual size back, because that decides where windows go when they're minimized.
    private func dockChanged(isOut: Bool) {
        hiding?.cancel()
        hiding = nil
        if isOut {
            let isOurs = ContinuousClock.now < isOursUntil
            hiding = Task {
                if !isOurs { await shrink() }
                // It comes out again when the user goes to another space in Mission Control.
                while !Task.isCancelled, isHidden {
                    await running.hide()
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        } else if let size = usualSize {
            usualSize = nil
            Task { await resize(to: size) }
        }
    }

    private func shrink() async {
        guard isHidden, usualSize == nil, let size = await running.size(), size >= 0 else { return }
        usualSize = size
        await resize(to: DockPlace.tiny)
    }

    /// The Dock writes its size in its settings, and that's where the user's own size belongs.
    private func resize(to size: Float) async {
        let ours = DockPlace.settings(for: size)
        saveOriginals(of: ours)
        isOursUntil = .now + .milliseconds(500)
        await running.resize(to: size)
        Task {  // even if this one is canceled
            await written("tilesize", of: ours)
            change(originals { ours[$0] != nil })
        }
    }

    /// The Dock writes down what it was told, but sometimes only after a moment.
    private func written(_ key: String, of settings: [String: NSObject]) async {
        for _ in 0..<40 where value(key) != settings[key] { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Where a hidden Dock should wait. Nil if it has to be where the user has it.
    private func place(near corner: Corner) -> DockPlace? {
        let place = DockPlace(near: corner)
        return isHidden && running.canMove(to: place) ? place : nil
    }

    private func bringBack() {
        if let moved, moved.process == running.process { restart() }
    }

    private func restart() {
        moved = nil
        running.restart()
    }

    private var isHidden: Bool { value("autohide") as? Bool == true }

    /// Whether the user had the Dock hide itself anyway, so windows never had to make room for it.
    var hidesItself: Bool { original("autohide") as? Bool ?? false }

    /// What macOS does when the pointer hits `corner`, if anything, ignoring our own claim to it.
    func systemAction(in corner: Corner) -> String? {
        // With a modifier set, the corner does nothing unless that key is held down, so it isn't in the way.
        guard (dock.object(forKey: corner.dockKey.replacing("-corner", with: "-modifier")) as? Int ?? 0) == 0 else { return nil }
        return (original(corner.dockKey) as? Int).flatMap { Self.cornerActions[$0] }.map { String(localized: $0) }
    }

    private static let cornerActions: [Int: LocalizedStringResource] = [
        2: "open Mission Control", 3: "show application windows", 4: "show the desktop", 5: "start the screen saver",
        6: "keep the screen saver off", 10: "put the display to sleep", 11: "open Apps", 12: "open Notification Center",
        13: "lock the screen", 14: "make a Quick Note",
    ]

    private var saved: [String: [String: NSObject]] {
        get { own.dictionary(forKey: Self.savedKey) as? [String: [String: NSObject]] ?? [:] }
        set { own.set(newValue, forKey: Self.savedKey) }
    }

    /// Call this before these settings get our values.
    private func saveOriginals(of settings: [String: NSObject]) {
        var saved = saved
        for (key, ours) in settings {
            if saved[key] == nil || value(key) != saved[key]?["ours"] { saved[key] = ["original": value(key)].compactMapValues(\.self) }
            saved[key]?["ours"] = ours
        }
        self.saved = saved
        own.synchronize()
    }

    /// What it takes to undo our changes to some of the settings.
    private func originals(where isIncluded: (String) -> Bool) -> [String: NSObject?] {
        let ours = saved.filter { isIncluded($0.key) && $0.value["ours"] == value($0.key) && $0.value["ours"] != $0.value["original"] }
        return ours.mapValues { $0["original"] }
    }

    /// Nil removes a setting. Returns whether there was anything to change.
    @discardableResult private func change(_ settings: [String: NSObject?]) -> Bool {
        guard !settings.isEmpty else { return false }
        for (key, value) in settings { dock.set(value, forKey: key) }
        dock.synchronize()
        return true
    }

    private func value(_ key: String) -> NSObject? { dock.object(forKey: key) as? NSObject }

    /// The user's own value, even while ours is in place.
    private func original(_ key: String) -> NSObject? { saved[key].map { $0["original"] } ?? value(key) }
}

private extension Corner {
    var dockKey: String { "wvous-\(isBottom ? "b" : "t")\(isLeft ? "l" : "r")-corner" }
}
