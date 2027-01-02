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
    #expect(contents.others.map(\.name) == ["com.example.other", "Shared", "DonutDock", "Trash"])
    #expect(contents.others.map(\.startsGroup) == [true, true, false, false])
}

@Test func anAppIsOnlyShownOnce() {
    let contents = DockContents(apps: [calculator, calculator], others: nil, recent: [calculator, chess], running: [])
    #expect((contents.pinned + contents.others).map(\.name) == ["Finder", "Calculator", "Chess", "DonutDock", "Trash"])
}

@Test func donutDockHasOnePlaceOfItsOwn() {
    let own = DockItem.donutDock
    let contents = DockContents(apps: [calculator], others: nil, recent: nil, running: [app(own.id)])
    #expect((contents.pinned + contents.others).map(\.name) == ["Finder", "Calculator", "DonutDock", "Trash"], "even if it's in the Dock too")
    #expect(!contents.apps.contains { $0.id == own.id }, "it doesn't compete with the apps")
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
    #expect(arcs.map { $0.map(\.id) } == [["0", "1", "2", "3"], ["7", "15", "4", "5", "6", DockItem.donutDock.id]])
}

@Test func quarterGrowsToFitEveryOpenApp() {
    let ranked = (0..<30).map { app("\($0)", running: $0 < 15) }
    let arcs = DockContents.arcs(ranked: ranked, capacities: [4, 6, 8])
    #expect(arcs.map(\.count) == [4, 6, 6])
    #expect(!arcs.joined().contains { !$0.isRunning })
    #expect(arcs[1].last == .donutDock, "always in the same place")
}

@Test func quarterCopesWithVeryFewApps() {
    #expect(DockContents.arcs(ranked: [], capacities: [4, 6, 8]) == [[.donutDock]])
    #expect(DockContents.arcs(ranked: [app("a")], capacities: [4, 6, 8]).map(\.count) == [2])
    #expect(DockContents.arcs(ranked: (0..<5).map { app("\($0)") }, capacities: [4, 6, 8]).map(\.count) == [4, 2])
}

/// Without the first of these, the Finder would delete everything straight away.
@Test func emptyingTheTrashAsksFirst() {
    #expect(Trash.Request.empty.options.contains(.alwaysInteract))
    let event = Trash.Request.empty.event(to: .currentProcess())
    #expect(event.eventClass == NSHFSTypeCodeFromFileType("'fndr'") && event.eventID == NSHFSTypeCodeFromFileType("'empt'"))
    #expect(event.numberOfItems == 0)
}

@MainActor @Test func onlyAFullTrashCanBeEmptied() {
    _ = NSApplication.shared  // without an app, every item is dimmed
    let menu = NSMenu()
    DockItem.trash.addActions(to: menu) {}
    menu.update()
    #expect(menu.items.map(\.title) == ["Open", "Empty Trash"])
    #expect(menu.items.map(\.isEnabled) == [true, Trash.isFull])
    #expect(DockItem.trash.icon.name() == (Trash.isFull ? NSImage.trashFullName : NSImage.trashEmptyName))
}

@Test func readsBadges() {
    #expect(Badges.text(in: ["label": "3"]) == "3")
    #expect(Badges.text(in: ["label": "99+"]) == "99+")
    #expect(Badges.text(in: ["label": " "]) == nil)
    #expect(Badges.text(in: ["label": NSNull()]) == nil)
    #expect(Badges.text(in: [String: Any]()) == nil)
    #expect(Badges.text(in: nil) == nil)
}

@MainActor @Test func aBadgeStaysHidden() {
    let defaults = UserDefaults.temporary()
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
@MainActor private final class FakeDock: RunningDock {
    let dock = UserDefaults.temporary(), own = UserDefaults.temporary()
    private(set) lazy var settings = DockSettings(dock: dock, own: own, running: self)

    init(_ values: [String: Any]) { values.forEach { dock.set($1, forKey: $0) } }
    /// As if the app had been closed and opened again.
    func relaunch() -> DockSettings { DockSettings(dock: dock, own: own, running: self) }
    var delay: Double? { dock.object(forKey: "autohide-delay") as? Double }
    var edge: String? { dock.string(forKey: "orientation") }
    var tileSize: Int? { dock.object(forKey: "tilesize") as? Int }

    // The one that's running
    private(set) var restarts = 0
    private(set) var moves: [DockPlace] = []
    /// Nil if it's where its settings say.
    private(set) var place: DockPlace?
    private(set) var takesSpace = true
    var canMove = true
    var process: pid_t? { pid_t(100 + restarts) }

    func restart() { (restarts, place, takesSpace) = (restarts + 1, nil, true) }
    func hide() async { (takesSpace, hides) = (false, hides + 1) }
    private(set) var hides = 0
    private var changed: (Bool) -> Void = { _ in }
    private var isOut = false
    func watch(_ changed: @escaping (Bool) -> Void) { self.changed = changed }
    func comesOut(_ isOut: Bool) {
        self.isOut = isOut
        changed(isOut)
    }
    func canMove(to place: DockPlace) -> Bool { canMove }
    func move(to place: DockPlace) async {
        #expect(!takesSpace, "it would take up space at the side")
        moves.append(place)
        self.place = place
        size = place.size
        writeDownPlace()
    }
    private(set) lazy var size = Float((tileSize ?? 48) - 16) / 112
    func size() async -> Float? { size }
    /// Comes out for a moment if it isn't out yet, like the real one.
    func resize(to size: Float) async {
        let wasOut = isOut
        if !wasOut { comesOut(true) }
        self.size = size
        dock.set(Int(16 + 112 * size), forKey: "tilesize")
        if !wasOut { comesOut(false) }
    }
    func writeDownPlace() { place?.settings.forEach { dock.set($1, forKey: $0) } }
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
    #expect(SystemDock.processes.count == 1)
    #expect(SystemDock().process == NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.dock" }?.processIdentifier)
}

// MARK: Where the hidden Dock waits

@Test(arguments: [(Corner.bottomLeft, "left", 128), (.bottomRight, "right", 128), (.topLeft, "left", 16), (.topRight, "right", 16)])
func minimizedWindowsGoTowardsTheDonut(corner: Corner, edge: String, tileSize: Int) {
    let settings = DockPlace(near: corner).settings
    #expect(settings["orientation"] as? String == edge)
    #expect(settings["tilesize"] as? Int == tileSize)
}

@MainActor @Test func aHiddenDockWaitsOnTheDonutsSide() async {
    let fake = FakeDock(["autohide": false, "tilesize": 73])
    await fake.settings.check(near: .bottomRight)
    #expect(fake.moves.isEmpty && fake.takesSpace, "it isn't hidden")

    fake.settings.apply(DockSettings.hidden)
    await fake.settings.check(near: .bottomRight)
    #expect(fake.moves.isEmpty && !fake.takesSpace, "it has to give up its space first")
    await fake.settings.check(near: .bottomRight)
    #expect(fake.place == DockPlace(near: .bottomRight))
    #expect(fake.edge == nil && fake.tileSize == 73, "its settings still say where the user has it")

    await fake.settings.check(near: .topLeft)
    await fake.settings.check(near: .topLeft)
    #expect(fake.moves == [DockPlace(near: .bottomRight), DockPlace(near: .topLeft)], "once for each corner")
    #expect(fake.edge == nil && fake.tileSize == 73)

    fake.writeDownPlace()  // in case it ever does that again by itself
    fake.settings.apply([:])
    #expect(fake.edge == nil && fake.tileSize == 73 && fake.place == nil)
    #expect(fake.restarts == 2, "once to hide it and once to have it back")
}

@MainActor @Test func theDockGoesBackWhenTheUserShowsIt() async {
    let fake = FakeDock(["autohide": false])
    fake.settings.apply(DockSettings.hidden)
    for _ in 0..<3 { await fake.settings.check(near: .bottomLeft) }
    #expect(fake.place != nil && fake.restarts == 1)
    fake.dock.set(false, forKey: "autohide")  // Option-Command-D
    fake.settings.settle(near: .bottomLeft)
    #expect(fake.place == nil && fake.restarts == 2, "without waiting for the next check")
    for _ in 0..<3 { await fake.settings.check(near: .bottomLeft) }
    #expect(fake.place == nil && fake.restarts == 2)
    fake.dock.set(true, forKey: "autohide")
    for _ in 0..<3 { await fake.settings.check(near: .bottomLeft) }
    #expect(fake.place != nil && fake.restarts == 2)
}

@MainActor @Test func theDockDoesNotStayOutInMissionControl() async throws {
    let fake = FakeDock(["autohide": false])
    fake.settings.apply(DockSettings.hidden)
    for _ in 0..<2 { await fake.settings.check(near: .bottomLeft) }
    let before = fake.hides
    fake.comesOut(true)
    while fake.hides < before + 3 { try await Task.sleep(for: .milliseconds(10)) }  // it may not listen the first time
    fake.comesOut(false)
    let after = fake.hides
    try await Task.sleep(for: .milliseconds(200))
    #expect(fake.hides <= after + 1, "it's gone")

    fake.dock.set(false, forKey: "autohide")  // Option-Command-D
    let shown = fake.hides
    fake.comesOut(true)
    try await Task.sleep(for: .milliseconds(200))
    #expect(fake.hides == shown, "the user wants it there")
}

@MainActor @Test(arguments: [true, false]) func theDockIsTooSmallToNoticeInMissionControl(canMove: Bool) async throws {
    let fake = FakeDock(["autohide": false, "tilesize": 73])
    fake.canMove = canMove
    fake.settings.apply(DockSettings.hidden)
    for _ in 0..<2 { await fake.settings.check(near: .bottomLeft) }
    let usual = fake.size
    #expect(usual == (canMove ? 1 : Float(73 - 16) / 112))

    for _ in 0..<2 {
        try await Task.sleep(for: .milliseconds(600))  // it was resized just now, so it's expected to come out
        fake.comesOut(true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(fake.size == DockPlace.tiny)
        #expect(fake.tileSize == 73, "its settings still say what the user wants")
        fake.comesOut(false)
        try await Task.sleep(for: .milliseconds(200))
        #expect(fake.size == usual, "that's where minimized windows go, and it doesn't shrink again because of this")
        #expect(fake.tileSize == 73)
    }

    try await Task.sleep(for: .milliseconds(600))
    fake.dock.set(false, forKey: "autohide")  // Option-Command-D
    fake.comesOut(true)
    try await Task.sleep(for: .milliseconds(200))
    #expect(fake.size == usual, "the user wants to see it")
}

@MainActor @Test func aCrashInMissionControlDoesNotLeaveATinyDock() async throws {
    let fake = FakeDock(["autohide": false, "tilesize": 73])
    fake.settings.apply(DockSettings.hidden)
    for _ in 0..<2 { await fake.settings.check(near: .bottomLeft) }
    try await Task.sleep(for: .milliseconds(600))
    fake.comesOut(true)
    try await Task.sleep(for: .milliseconds(200))
    fake.dock.set(2, forKey: "tilesize")  // as if the crash came before it was put back
    fake.relaunch().apply([:])
    #expect(fake.tileSize == 73)
}

@MainActor @Test func theDockStaysPutIfItWouldBeInTheWay() async {
    let fake = FakeDock(["autohide": false])
    fake.settings.apply(DockSettings.hidden)
    for _ in 0..<3 { await fake.settings.check(near: .bottomLeft) }
    fake.canMove = false  // Stage Manager was turned on
    for _ in 0..<3 { await fake.settings.check(near: .bottomLeft) }
    #expect(fake.place == nil && fake.restarts == 2 && !fake.takesSpace)
    fake.canMove = true
    for _ in 0..<3 { await fake.settings.check(near: .bottomLeft) }
    #expect(fake.place != nil && fake.restarts == 2)
}

@MainActor @Test func aCrashDoesNotMoveTheUsersDock() async {
    let fake = FakeDock(["autohide": false, "orientation": "right", "tilesize": 48])
    fake.settings.apply(DockSettings.hidden)
    for _ in 0..<2 { await fake.settings.check(near: .bottomLeft) }
    fake.writeDownPlace()  // as if the crash came before it was put back
    #expect(fake.edge == "left")
    fake.relaunch().apply(DockSettings.hidden)
    #expect(fake.edge == "right" && fake.tileSize == 48 && fake.restarts == 2)
}

@MainActor @Test func aDockThatIsThereAnywayIsLeftInPeace() async {
    let fake = FakeDock(["autohide": false, "orientation": "left", "tilesize": 128])
    fake.settings.apply(DockSettings.hidden)
    for _ in 0..<3 { await fake.settings.check(near: .bottomLeft) }
    fake.settings.apply(DockSettings.hidden)
    #expect(fake.restarts == 1)
    fake.settings.apply([:])
    #expect(fake.edge == "left" && fake.tileSize == 128)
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
