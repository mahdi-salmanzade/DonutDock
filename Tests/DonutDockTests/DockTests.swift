import AppKit
import Testing
@testable import DonutDock

private func app(_ id: String, running: Bool = false) -> DockItem {
    DockItem(id: id, name: id, url: URL(filePath: "/\(id).app"), kind: .app, isRunning: running)
}

private func tile(_ path: String, type: String = "file-tile") -> [String: Any] {
    ["tile-type": type, "tile-data": ["file-data": ["_CFURLString": URL(filePath: path).absoluteString, "_CFURLStringType": 15]]]
}

private var spacer: [String: Any] { ["tile-type": "spacer-tile", "tile-data": [String: Any]()] }
private var calculator: [String: Any] { tile("/System/Applications/Calculator.app") }
private var chess: [String: Any] { tile("/System/Applications/Chess.app") }

// MARK: What's in the donut

@Test func readsTheDocksApps() {
    let contents = DockContents(apps: [calculator, spacer, chess, tile("/Applications/Long Gone.app")],
                                others: [tile("/Users/Shared", type: "directory-tile")], recent: nil,
                                running: [app("com.apple.Chess"), app("com.example.other")])
    #expect(contents.pinned.map(\.name) == ["Finder", "Calculator", "Chess"])
    #expect(contents.pinned.map(\.startsGroup) == [false, false, true])
    #expect(contents.pinned.map(\.isRunning) == [false, false, true])
    #expect(contents.others.map(\.name) == ["com.example.other", "Shared", "Trash"])
    #expect(contents.others.map(\.startsGroup) == [true, true, false])
}

@Test func anAppIsOnlyShownOnce() {
    let contents = DockContents(apps: [calculator, calculator], others: nil, recent: [calculator, chess], running: [])
    #expect((contents.pinned + contents.others).map(\.name) == ["Finder", "Calculator", "Chess", "Trash"])
}

@Test(arguments: [
    (pinned: 5, others: 3, size: 14, rings: [8]),       // all in one ring
    (pinned: 19, others: 4, size: 14, rings: [14, 9]),  // a donut in a donut
    (pinned: 19, others: 4, size: 12, rings: [12, 11]),
    (pinned: 10, others: 5, size: 14, rings: [10, 5]),  // pinned apps keep a ring to themselves
    (pinned: 30, others: 6, size: 14, rings: [14, 14, 8]),
    (pinned: 14, others: 20, size: 14, rings: [14, 14, 6]),
])
func ringsNestAsTheDockGrows(pinned: Int, others: Int, size: Int, rings: [Int]) {
    let contents = DockContents(pinned: (0..<pinned).map { app("p\($0)") }, others: (0..<others).map { app("o\($0)") })
    #expect(contents.rings(of: size).map(\.count) == rings)
    #expect(contents.rings(of: size).flatMap(\.self) == contents.pinned + contents.others)
}

@Test func quarterHasTheMostUsedThenTheOpenApps() {
    let ranked = (0..<20).map { app("\($0)", running: [1, 7, 15].contains($0)) }
    let arcs = DockContents.arcs(ranked: ranked, capacities: [4, 6, 8])
    #expect(arcs.map { $0.map(\.id) } == [["0", "1", "2", "3"], ["7", "15", "4", "5", "6", "8"]])
}

@Test func quarterGrowsToFitEveryOpenApp() {
    let ranked = (0..<30).map { app("\($0)", running: $0 < 15) }
    let arcs = DockContents.arcs(ranked: ranked, capacities: [4, 6, 8])
    #expect(arcs.map(\.count) == [4, 6, 5])
    #expect(!arcs.joined().contains { !$0.isRunning })
}

@Test func quarterCopesWithVeryFewApps() {
    #expect(DockContents.arcs(ranked: [], capacities: [4, 6, 8]).isEmpty)
    #expect(DockContents.arcs(ranked: [app("a")], capacities: [4, 6, 8]).map(\.count) == [1])
    #expect(DockContents.arcs(ranked: (0..<5).map { app("\($0)") }, capacities: [4, 6, 8]).map(\.count) == [4, 1])
}

@Test func readsBadges() {
    #expect(Badges.text(in: ["label": "3"]) == "3")
    #expect(Badges.text(in: ["label": "99+"]) == "99+")
    #expect(Badges.text(in: ["label": " "]) == nil)
    #expect(Badges.text(in: ["label": NSNull()]) == nil)
    #expect(Badges.text(in: [String: Any]()) == nil)
    #expect(Badges.text(in: nil) == nil)
}

@Test @MainActor func aBadgeStaysHidden() {
    let name = "badge-tests-\(UUID())", defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    func badges() -> Badges {
        let badges = Badges(defaults: defaults) { ["mail": "3", "chat": "99+"] }
        badges.refresh()
        return badges
    }
    /// What the menu offers, after choosing it.
    func choose(_ badges: Badges, _ id: String) -> [String] {
        let menu = NSMenu()
        badges.addAction(to: menu, for: id)
        if let item = menu.items.first, let action = item.action { _ = item.target?.perform(action) }
        return menu.items.map(\.title)
    }
    let first = badges()
    #expect(choose(first, "notes") == [])  // it has none
    #expect(choose(first, "chat") == ["Hide Badge"])
    #expect(first.current == ["mail": "3"])
    let second = badges()  // after starting again
    #expect(second.current == ["mail": "3"])
    #expect(choose(second, "chat") == ["Show Badge"])
    #expect(second.current == ["mail": "3", "chat": "99+"])
}

// MARK: Changing the Dock's settings

extension UserDefaults {
    /// Settings of its own for a test, in the temporary folder rather than in ~/Library/Preferences.
    static func temporary() -> UserDefaults {
        UserDefaults(suiteName: FileManager.default.temporaryDirectory.appending(path: "DonutDockTests-\(UUID().uuidString)").path)!
    }
}

/// A pretend Dock, so the tests never touch the real one.
@MainActor private final class FakeDock {
    let dock = UserDefaults.temporary(), own = UserDefaults.temporary()
    private(set) var restarts = 0
    private(set) lazy var settings = DockSettings(dock: dock, own: own) { [unowned self] in restarts += 1 }

    init(_ values: [String: Any]) { values.forEach { dock.set($1, forKey: $0) } }
    /// As if the app had been closed and opened again.
    func relaunch() -> DockSettings { DockSettings(dock: dock, own: own) { [unowned self] in restarts += 1 } }
    var delay: Double? { dock.object(forKey: "autohide-delay") as? Double }
}

@MainActor @Test func hidesTheDockAndPutsItBack() {
    let fake = FakeDock(["autohide": false])
    fake.settings.apply(DockSettings.hidden)
    #expect(fake.dock.bool(forKey: "autohide") && fake.delay == 1_000_000)
    #expect(!fake.settings.hidesItself, "that's us, not the user")
    fake.settings.apply([:])
    #expect(fake.dock.object(forKey: "autohide") as? Bool == false)
    #expect(fake.delay == nil, "a setting that wasn't there before is removed again")
    #expect(fake.restarts == 2)
}

@MainActor @Test func restoresAfterACrash() {
    let fake = FakeDock(["autohide": true, "autohide-delay": 0.2])
    fake.settings.apply(DockSettings.hidden)
    let next = fake.relaunch()
    next.apply(DockSettings.hidden)
    #expect(fake.restarts == 1, "nothing changed, so the Dock is left in peace")
    #expect(next.hidesItself)
    next.apply([:])
    #expect(fake.dock.bool(forKey: "autohide") && fake.delay == 0.2)
}

@MainActor @Test func leavesTheUsersOwnChangesAlone() {
    let fake = FakeDock(["autohide": false])
    fake.settings.apply(DockSettings.hidden)
    fake.dock.set(0.5, forKey: "autohide-delay")
    fake.settings.apply([:])
    #expect(fake.delay == 0.5)
}

@MainActor @Test func goesBackToTheUsersLatestChoice() {
    let fake = FakeDock(["wvous-bl-corner": 10])
    fake.settings.apply(DockSettings.claim(.bottomLeft))
    fake.dock.set(2, forKey: "wvous-bl-corner")
    fake.settings.apply(DockSettings.claim(.bottomLeft))
    #expect(fake.dock.integer(forKey: "wvous-bl-corner") == 1)
    #expect(fake.settings.systemAction(in: .bottomLeft) == "open Mission Control")
    fake.settings.apply([:])
    #expect(fake.dock.integer(forKey: "wvous-bl-corner") == 2)
}

@MainActor @Test func borrowsOneHotCornerAtATime() {
    let fake = FakeDock(["wvous-bl-corner": 10, "wvous-br-corner": 13, "wvous-tr-corner": 5, "wvous-tr-modifier": 131_072])
    #expect(fake.settings.systemAction(in: .bottomLeft) == "put the display to sleep")
    #expect(fake.settings.systemAction(in: .topLeft) == nil)
    #expect(fake.settings.systemAction(in: .topRight) == nil, "it needs a key held down, so it isn't in the way")

    fake.settings.apply(DockSettings.claim(.bottomLeft))
    #expect(fake.dock.integer(forKey: "wvous-bl-corner") == 1)
    #expect(fake.settings.systemAction(in: .bottomLeft) == "put the display to sleep", "still known while it's borrowed")

    fake.settings.apply(DockSettings.claim(.bottomRight))
    #expect(fake.dock.integer(forKey: "wvous-bl-corner") == 10)
    #expect(fake.dock.integer(forKey: "wvous-br-corner") == 1)
    fake.settings.apply([:])
    #expect(fake.dock.integer(forKey: "wvous-br-corner") == 13)
}

@MainActor @Test func findsTheDockThatIsRunning() {
    #expect(DockSettings.runningDocks.count == 1)
    #expect(DockSettings.runningDocks.first == NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.dock" }?.processIdentifier)
}

// MARK: Most used

@MainActor @Test func recentUseCountsForMore() {
    let defaults = UserDefaults.temporary(), usage = Usage(defaults: defaults)
    let now = Date.now, week: TimeInterval = 7 * 24 * 60 * 60
    for _ in 0..<10 { usage.record("old", now: now - 3 * week) }
    for _ in 0..<3 { usage.record("new", now: now) }
    #expect(abs(usage.score("old", now: now) - 1.25) < 0.001)
    #expect(usage.score("new", now: now) > usage.score("old", now: now))
    #expect(usage.score("never", now: now) == 0)
    #expect(Usage(defaults: defaults).entries == usage.entries, "it's remembered")
}
