import AppKit
import Testing
@testable import DonutDock

/// A 16-inch MacBook Pro, with y pointing down.
private let screen = CGRect(x: 0, y: 0, width: 2056, height: 1329)
private let dock = DockSpace(edge: .bottom, size: 93)

@Test func measuresTheDock() {
    let frame = CGRect(x: 0, y: 0, width: 2056, height: 1329)
    #expect(DockSpace(screen: frame, visible: CGRect(x: 0, y: 93, width: 2056, height: 1196)) == dock)
    #expect(DockSpace(screen: frame, visible: CGRect(x: 80, y: 0, width: 1976, height: 1289)) == DockSpace(edge: .left, size: 80))
    #expect(DockSpace(screen: frame, visible: CGRect(x: 0, y: 0, width: 1976, height: 1289)) == DockSpace(edge: .right, size: 80))
    #expect(DockSpace(screen: frame, visible: CGRect(x: 0, y: 0, width: 2056, height: 1289)) == nil, "hidden")
}

@Test(arguments: [CGFloat(1196), 1191, 1189])
func windowsThatStoppedAtTheDockReachTheBottom(height: CGFloat) {
    let window = CGRect(x: 0, y: 40, width: 2056, height: height)
    #expect(dock.filled(window, on: [screen]) == CGRect(x: 0, y: 40, width: 2056, height: 1289))
}

@Test(arguments: [
    CGRect(x: 651, y: 321, width: 754, height: 625), CGRect(x: 800, y: 372, width: 360, height: 700),
    CGRect(x: 0, y: 40, width: 2056, height: 1289), CGRect(x: 0, y: 0, width: 2056, height: 1329),
])
func otherWindowsAreLeftAlone(window: CGRect) {
    #expect(dock.filled(window, on: [screen]) == nil)
}

@Test(arguments: [CGFloat(-5), 0, 3, 8])
func terminalsMakeRoomEvenIfTheyDontQuiteReachTheEdge(gap: CGFloat) {
    #expect(dock.cleared(CGRect(x: 100, y: 200, width: 800, height: 1129 - gap), on: [screen]) == CGRect(x: 100, y: 200, width: 800, height: 1036))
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
