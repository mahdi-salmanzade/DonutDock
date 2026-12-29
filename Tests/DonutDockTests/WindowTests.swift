import AppKit
import SwiftUI
import Testing
@testable import DonutDock

/// A 16-inch MacBook Pro below its menu bar, with y pointing down.
private let screen = CGRect(x: 0, y: 40, width: 2056, height: 1289)
private let dock = DockSpace(edge: .bottom, size: 93)

@Test func measuresTheDock() {
    let frame = CGRect(x: 0, y: 0, width: 2056, height: 1329)
    #expect(DockSpace(screen: frame, visible: CGRect(x: 0, y: 93, width: 2056, height: 1196)) == dock)
    #expect(DockSpace(screen: frame, visible: CGRect(x: 80, y: 0, width: 1976, height: 1289)) == DockSpace(edge: .left, size: 80))
    #expect(DockSpace(screen: frame, visible: CGRect(x: 0, y: 0, width: 1976, height: 1289)) == DockSpace(edge: .right, size: 80))
    #expect(DockSpace(screen: frame, visible: CGRect(x: 0, y: 0, width: 2056, height: 1289)) == nil, "hidden")
}

@Test(arguments: [CGFloat(1196), 1191, 1189, 1168])
func windowsThatStoppedAtTheDockReachTheBottom(height: CGFloat) {
    let window = CGRect(x: 0, y: 40, width: 2056, height: height)
    #expect(dock.filled(window, on: [screen]) == CGRect(x: 0, y: 40, width: 2056, height: 1289))
}

@Test(arguments: [
    CGRect(x: 651, y: 321, width: 754, height: 625), CGRect(x: 800, y: 372, width: 360, height: 700),
    CGRect(x: 0, y: 40, width: 2056, height: 1289), CGRect(x: 0, y: 0, width: 2056, height: 1329),
    // Too short to be about whole lines of text, or not as tall as it gets.
    CGRect(x: 0, y: 40, width: 2056, height: 1150), CGRect(x: 100, y: 200, width: 800, height: 1008),
])
func otherWindowsAreLeftAlone(window: CGRect) {
    #expect(dock.filled(window, on: [screen]) == nil)
}

@Test(arguments: [CGFloat(-5), 0, 3, 8])
func terminalsMakeRoomEvenIfTheyDontQuiteReachTheEdge(gap: CGFloat) {
    #expect(dock.cleared(CGRect(x: 100, y: 200, width: 800, height: 1129 - gap), on: [screen]) == CGRect(x: 100, y: 200, width: 800, height: 1036))
}

@Test func aTerminalAsTallAsItGetsMayBeALineShort() {
    // 39 lines of large text. There's no room for the 40th.
    #expect(dock.cleared(CGRect(x: 0, y: 40, width: 2056, height: 1261), on: [screen]) == CGRect(x: 0, y: 40, width: 2056, height: 1196))
    #expect(dock.cleared(CGRect(x: 0, y: 40, width: 2056, height: 1240), on: [screen]) == nil)
    #expect(dock.cleared(CGRect(x: 100, y: 200, width: 800, height: 1101), on: [screen]) == nil)
}

@Test func windowsPlacedByMacOSGetTheLastFewPoints() throws {
    let goal = try #require(dock.goal(of: CGRect(x: 0, y: 40, width: 2056, height: 1196), on: [screen]))
    #expect(goal == CGRect(x: 0, y: 40, width: 2056, height: 1289))
    // Once the Dock is gone, macOS stretches them. A terminal rounds that down to whole lines and columns.
    let terminal = CGRect(x: 0, y: 40, width: 2048, height: 1282)
    #expect(dock.filled(terminal, on: [screen], goals: [goal]) == goal)
    #expect(dock.filled(terminal.offsetBy(dx: 0, dy: -1), on: [screen], goals: [goal]) == CGRect(x: 0, y: 39, width: 2056, height: 1290), "it stays there")
    #expect(dock.filled(terminal, on: [screen]) == nil, "it might be like that on purpose")
    #expect(dock.filled(goal, on: [screen], goals: [goal]) == nil, "nothing left to do")
    #expect(dock.filled(CGRect(x: 0, y: 40, width: 1028, height: 1282), on: [screen], goals: [goal]) == nil, "that's another window")
    #expect(dock.filled(CGRect(x: 9, y: 40, width: 2040, height: 1282), on: [screen], goals: [goal]) == nil, "somebody moved it")
    // With margins around the windows, the one at the bottom is on purpose too.
    #expect(dock.goal(of: CGRect(x: 8, y: 48, width: 2040, height: 1180), on: [screen]) == nil)
}

@Test func onlyTheDocksOwnScreenMakesRoom() {
    let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080), screens = [screen, left]
    let here = CGRect(x: 0, y: 40, width: 800, height: 1289), there = CGRect(x: -1920, y: 25, width: 800, height: 1055)
    #expect(dock.cleared(here, on: screens) != nil && dock.cleared(there, on: screens) == nil)
    // At the side, the Dock is on the outermost screen.
    #expect(DockSpace(edge: .left, size: 80).cleared(there, on: screens) != nil)
    #expect(DockSpace(edge: .left, size: 80).cleared(here, on: screens) == nil)
}

@Test(arguments: [DockSpace.Edge.left, .right, .bottom])
func windowsMakeRoomAgain(edge: DockSpace.Edge) throws {
    // On a second screen, to the left of the main one and higher up.
    let screen = CGRect(x: -1920, y: -300, width: 1920, height: 1080)
    let dock = DockSpace(edge: edge, size: 80)
    let window = switch edge {
    case .left: CGRect(x: -1840, y: -270, width: 1840, height: 1050)
    case .right: CGRect(x: -1920, y: -270, width: 1840, height: 1050)
    case .bottom: CGRect(x: -1920, y: -270, width: 1920, height: 970)
    }
    let filled = try #require(dock.filled(window, on: [screen]))
    #expect(filled == CGRect(x: -1920, y: -270, width: 1920, height: 1050))
    #expect(dock.cleared(filled, on: [screen]) == window)
    #expect(dock.cleared(CGRect(x: -1500, y: 0, width: 400, height: 300), on: [screen]) == nil)
}

// MARK: The list of windows

@MainActor @Test func listsWindowsLikeTheDock() {
    let windows = [("Letter to Ann", "✓"), ("Budget 2027", "•"), ("Notes", "◆"), ("Plans", nil), ("Trip", "")].map {
        AppWindow(title: $0, mark: $1, app: .current, element: AXUIElementCreateSystemWide())
    }
    let menu = NSMenu()
    menu.addItems(for: windows) {}
    #expect(menu.items.map(\.title) == ["Letter to Ann", "Budget 2027", "Notes", "Plans", "Trip"])
    #expect(menu.items.map(\.state) == [.on, .on, .on, .off, .off])
    let checkmark = NSMenuItem().onStateImage
    #expect(menu.items.map { $0.onStateImage == checkmark } == [true, false, false, true, true])
}

@Test func longWindowNamesLoseTheirMiddle() {
    #expect("Notes".shortened(to: 5) == "Notes")
    #expect("Report draft 1".shortened(to: 9) == "Repo…ft 1")
    #expect("Report draft 2".shortened(to: 8) == "Repo…t 2")
}

// MARK: Recent files

@Test(arguments: [
    // The standard menu, in German, and with nothing in it.
    ([("Brief.txt", "_openRecentDocument:"), ("Plan.txt", "_openRecentDocument:"), ("", nil), ("Einträge löschen", "clearRecentDocuments:")], ["Brief.txt", "Plan.txt"]),
    ([("Clear Menu", "clearRecentDocuments:")], []),
    // The one of VS Code.
    ([("Reopen Closed Editor", "itemSelected:"), ("", nil), ("~/Desktop/DonutDock", "itemSelected:"), ("/Volumes/Work/site (Workspace)", "itemSelected:"),
      ("", nil), ("~/todo.md", "itemSelected:"), ("", nil), ("More…", "itemSelected:"), ("", nil), ("Clear Recently Opened…", "itemSelected:")],
     ["~/Desktop/DonutDock", "/Volumes/Work/site (Workspace)", "~/todo.md"]),
    // Not about recent files at all.
    ([("Tab", "newTab:"), ("Window", "newWindow:")], []),
] as [([(String, String?)], [String])])
func findsRecentItems(menu: [(String, String?)], recent: [String]) {
    let entries = menu.map { RecentItem.Entry(title: $0, action: $1, element: AXUIElementCreateSystemWide()) }
    #expect(RecentItem.recent(in: entries).map(\.title) == recent)
}

@Test func recentItemsGoByTheirNames() {
    #expect(RecentItem.names(for: ["~/Desktop/DonutDock", "~/work/app", "/Volumes/Disk/play/app", "~/todo.md", "/"]) == ["DonutDock", "app — work", "app — play", "todo.md", "/"])
    #expect(RecentItem.names(for: ["Results 1/2.pdf", "Plan.txt —  Trip"]) == ["Results 1/2.pdf", "Plan.txt — Trip"])  // a name may have a slash in it
}

// MARK: The guide to System Settings

@Test(arguments: [
    // The window of System Settings, and where the panel goes: after it, before it if there's no room, and never off the screen.
    (CGRect(x: 658, y: 343, width: 754, height: 625), CGRect(x: 0, y: 0, width: 2056, height: 1289), HorizontalEdge.trailing, CGPoint(x: 1424, y: 455.5)),
    (CGRect(x: 1200, y: 343, width: 754, height: 625), CGRect(x: 0, y: 0, width: 2056, height: 1289), .leading, CGPoint(x: 888, y: 455.5)),
    (CGRect(x: 658, y: -400, width: 754, height: 625), CGRect(x: 0, y: 0, width: 2056, height: 1289), .trailing, CGPoint(x: 1424, y: 0)),
    (CGRect(x: 658, y: 1000, width: 754, height: 625), CGRect(x: 0, y: 0, width: 2056, height: 1289), .trailing, CGPoint(x: 1424, y: 889)),
    (CGRect(x: -1300, y: 200, width: 754, height: 625), CGRect(x: -1920, y: 0, width: 1920, height: 1055), .trailing, CGPoint(x: -534, y: 312.5)),
    // On a 13-inch Mac set to larger text it covers a little of the window, but not the dialogs in the middle of that.
    (CGRect(x: 263, y: 80, width: 754, height: 625), CGRect(x: 0, y: 0, width: 1280, height: 775), .trailing, CGPoint(x: 980, y: 192.5)),
])
func theGuideStaysBesideSystemSettings(window: CGRect, screen: CGRect, side: HorizontalEdge, origin: CGPoint) {
    let place = PermissionGuide.place(for: CGSize(width: 300, height: 400), beside: window, on: screen)
    #expect(place.side == side && place.origin == origin)
}

@MainActor @Test func menusAreMeasuredWithoutHiddenItems() {
    let menu = NSMenu()
    menu.addItem("Quit") {}
    let size = menu.sizeWhenOpen
    #expect(size == menu.size)

    let force = menu.addItem("Force") {}
    #expect(menu.sizeWhenOpen.height > size.height)
    force.isAlternate = true
    #expect(menu.sizeWhenOpen == size)
    #expect(menu.items.map(\.title) == ["Quit", "Force"])
}
