import AppKit
import Carbon.HIToolbox
import Testing
@testable import DonutDock

private let screen = CGRect(x: 100, y: 50, width: 1000, height: 800)

@Test(arguments: [
    (Corner.bottomLeft, CGPoint(x: 100, y: 50)), (.bottomLeft, CGPoint(x: 101, y: 51)),
    (.bottomRight, CGPoint(x: 1099.5, y: 50)), (.topLeft, CGPoint(x: 100, y: 849)), (.topRight, CGPoint(x: 1099, y: 850)),
])
func findsTheCorner(corner: Corner, pointer: CGPoint) {
    #expect(corner.isHit(by: pointer, in: screen))
    #expect(Corner.allCases.filter { $0.isHit(by: pointer, in: screen) } == [corner])
}

@Test(arguments: [CGPoint(x: 100, y: 60), CGPoint(x: 110, y: 50), CGPoint(x: 600, y: 400), CGPoint(x: 90, y: 40)])
func ignoresTheEdgesAndEverythingElse(pointer: CGPoint) {
    #expect(!Corner.allCases.contains { $0.isHit(by: pointer, in: screen) })
}

@MainActor @Test func restingInTheCornerTriggersOncePerVisit() async throws {
    let screen = try #require(NSScreen.screens.first)
    let corner = Corner.bottomLeft.point(in: screen.frame), elsewhere = CGPoint(x: corner.x + 300, y: corner.y + 300)
    var count = 0
    let trigger = CornerTrigger(isDragging: { false }) { _, _ in count += 1 }
    trigger.corner = .bottomLeft

    trigger.pointerMoved(to: corner)
    trigger.pointerMoved(to: elsewhere)
    try await Task.sleep(for: .milliseconds(200))
    #expect(count == 0, "passing through")

    for _ in 0..<2 {
        trigger.pointerMoved(to: corner)
        try await Task.sleep(for: .milliseconds(200))
    }
    #expect(count == 1, "resting")

    trigger.pointerMoved(to: elsewhere)
    trigger.pointerMoved(to: corner)
    try await Task.sleep(for: .milliseconds(200))
    #expect(count == 2, "coming back")
}

@MainActor @Test func droppingSomethingInTheCornerDoesNothing() async throws {
    let screen = try #require(NSScreen.screens.first)
    let corner = Corner.bottomLeft.point(in: screen.frame)
    var isDragging = true, count = 0
    let trigger = CornerTrigger(isDragging: { isDragging }) { _, _ in count += 1 }
    trigger.corner = .bottomLeft

    trigger.pointerMoved(to: corner)
    isDragging = false
    trigger.pointerMoved(to: CGPoint(x: corner.x + 1, y: corner.y))
    try await Task.sleep(for: .milliseconds(200))
    #expect(count == 0)
}

@Test func goingBackToTheCornerIsNotTheFirstVisit() {
    var pointer = CornerReturn()
    /// Goes to each of these distances from the corner, and then there.
    func returns(by way: CGFloat...) -> Bool {
        for distance in way { pointer.pointerMoved(to: distance, circle: 76) }
        return pointer.pointerArrived()
    }
    let first = returns(by: 300, 20), inside = returns(by: 60), out = returns(by: 77, 200, 20), again = returns()
    #expect(!first, "it hasn't been there yet")
    #expect(!inside, "it never left the circle")
    #expect(out)
    #expect(!again, "once for each time it was out")
}

@MainActor private func press(_ key: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(key))!
}

@MainActor @Test func shortcutsAreNamedLikeInMenus() {
    #expect(Shortcut(press(kVK_Space, " ", .option))?.label == "⌥Space")
    #expect(Shortcut(press(kVK_F5, "", []))?.label == "F5")
    #expect(Shortcut(press(kVK_LeftArrow, "", [.control, .command]))?.label == "⌃⌘←")
}

@MainActor @Test func plainKeysAreNotShortcuts() {
    #expect(Shortcut(press(kVK_Space, " ", [])) == nil)
    #expect(Shortcut(press(kVK_ANSI_A, "A", .shift)) == nil)
}

@MainActor @Test func aShortcutIsFreeAgainOnceItsLetGo() {
    let keys = Shortcut(keyCode: UInt32(kVK_F19), modifiers: UInt32(controlKey | optionKey | cmdKey), key: "F19")
    var hotKey = HotKey(keys) {}
    #expect(hotKey != nil)
    #expect(HotKey(keys) {} == nil, "macOS only gives it out once")
    hotKey = nil
    hotKey = HotKey(keys) {}
    #expect(hotKey != nil)
}

@MainActor @Test func choicesAreRemembered() {
    let defaults = UserDefaults.temporary()
    let first = Preferences(defaults: defaults)
    #expect(!first.isSetUp && first.corner == .bottomLeft && first.shortcut == nil && first.hidesDock)
    first.corner = .topRight
    first.hidesDock = false
    #expect(first.rollsOutFromCorner)
    first.rollsOutFromCorner = false
    first.shortcut = Shortcut(keyCode: 49, modifiers: UInt32(optionKey), key: "Space")
    let second = Preferences(defaults: defaults)
    #expect(second.corner == .topRight && !second.hidesDock && !second.rollsOutFromCorner && second.shortcut == first.shortcut)
}

@MainActor @Test func reduceMotionHasTheLastWord() {
    let defaults = UserDefaults.temporary()
    var reducesMotion = false
    let preferences = Preferences(defaults: defaults) { reducesMotion }
    #expect(preferences.animates)
    preferences.wantsAnimations = true  // saved, which used to win over Reduce Motion
    reducesMotion = true
    #expect(!preferences.animates && !Preferences(defaults: defaults) { true }.animates)
    reducesMotion = false
    #expect(preferences.animates)
    preferences.wantsAnimations = false
    #expect(!preferences.animates && !Preferences(defaults: defaults) { false }.animates)
}

@MainActor @Test func knowsWhyItIsQuitting() {
    func request(_ reason: NSAppleEventDescriptor?) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEQuitApplication, targetDescriptor: .currentProcess(),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let reason { event.setAttribute(reason, forKeyword: AEKeyword(kAEQuitReason)) }
        return event
    }
    #expect(AppDelegate.endsSession(request(NSAppleEventDescriptor(typeCode: OSType(kAEReallyLogOut)))))
    #expect(AppDelegate.endsSession(request(NSAppleEventDescriptor(enumCode: OSType(kAERestart)))))
    #expect(!AppDelegate.endsSession(request(NSAppleEventDescriptor(typeCode: OSType(kAEQuitAll)))))
    #expect(!AppDelegate.endsSession(request(nil)))
    #expect(!AppDelegate.endsSession(nil))
}

@MainActor private func settingsWindow(_ own: UserDefaults, _ preferences: Preferences? = nil, tallest: CGFloat? = nil) -> SettingsWindow {
    let windows = WindowFitter(defaults: own), preferences = preferences ?? Preferences(defaults: own)
    return SettingsWindow(SettingsView(preferences: preferences, updater: Updater(), dock: DockSettings(own: own), windows: windows,
                                       guide: PermissionGuide(windows: windows) { false }, tallest: tallest))
}

@MainActor @Test func theSettingsFitOnASmallScreen() async throws {
    let own = UserDefaults(suiteName: "small-settings-test")!, area = CGRect(x: 0, y: 0, width: 1440, height: 876)
    defer { own.removePersistentDomain(forName: "small-settings-test") }
    let preferences = Preferences(defaults: own)
    preferences.isSetUp = true
    func window(_ tallest: CGFloat) -> SettingsWindow {
        let window = settingsWindow(own, preferences, tallest: tallest)
        window.center(in: area)
        return window
    }
    let roomy = window(5000), whole = roomy.contentLayoutRect.height
    #expect(whole > 700 && whole < 1000, "no taller than what's in it")
    #expect(window(600).contentLayoutRect.height == 600)
    #expect(window(whole).contentLayoutRect.height == whole)

    preferences.isSetUp = false  // which has far less in it
    try await Task.sleep(for: .milliseconds(200))
    #expect(roomy.contentLayoutRect.height < whole - 200, "it shrinks along")
}

@MainActor @Test func theSettingsOpenInTheMiddle() {
    let own = UserDefaults(suiteName: "settings-test")!
    defer { own.removePersistentDomain(forName: "settings-test") }
    let window = settingsWindow(own), area = CGRect(x: 100, y: 50, width: 1600, height: 900)
    window.center(in: area)
    #expect(window.frame.width >= 400 && window.frame.height > 300, "it has its real size by then")
    #expect(abs(window.frame.midX - area.midX) <= 1 && abs(window.frame.midY - area.midY) <= 1)
}
