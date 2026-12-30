import AppKit
import Observation

/// The user's choices.
@Observable
final class Preferences {
    /// Whether the user has gone through the first window. Until then, nothing on the Mac is changed.
    var isSetUp: Bool { didSet { save(isSetUp, "isSetUp") } }
    var hidesDock: Bool { didSet { save(hidesDock, "hidesDock") } }
    /// The corner that opens the donut.
    var corner: Corner { didSet { save(corner.rawValue, "corner") } }
    /// Whether going back to that corner rolls out the full donut, like a click on the arrow.
    var rollsOutFromCorner: Bool { didSet { save(rollsOutFromCorner, "rollsOutFromCorner") } }
    /// Keys that open it too.
    var shortcut: Shortcut? { didSet { save(shortcut.flatMap { try? JSONEncoder().encode($0) }, "shortcut") } }
    /// The buttons in the hole of the donut.
    var quickActions: [QuickAction] { didSet { save(quickActions.map(\.rawValue), "quickActions") } }
    /// Whether windows get the space the Dock leaves behind.
    var fillsScreen: Bool { didSet { save(fillsScreen, "fillsScreen") } }
    var wantsAnimations: Bool { didSet { save(wantsAnimations, "animates") } }
    /// Whether things move. Reduce Motion in System Settings has the last word on that.
    var animates: Bool { wantsAnimations && !reducesMotion() }

    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let reducesMotion: () -> Bool

    init(defaults: UserDefaults = .standard, reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.defaults = defaults
        self.reducesMotion = reducesMotion
        isSetUp = defaults.bool(forKey: "isSetUp")
        hidesDock = defaults.object(forKey: "hidesDock") as? Bool ?? true
        corner = defaults.string(forKey: "corner").flatMap(Corner.init) ?? .bottomLeft
        rollsOutFromCorner = defaults.object(forKey: "rollsOutFromCorner") as? Bool ?? true
        shortcut = defaults.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        quickActions = defaults.stringArray(forKey: "quickActions")?.compactMap(QuickAction.init) ?? QuickAction.standard
        fillsScreen = defaults.object(forKey: "fillsScreen") as? Bool ?? true
        wantsAnimations = defaults.object(forKey: "animates") as? Bool ?? true
    }

    /// They keep the order they have in the settings.
    func toggle(_ action: QuickAction) {
        let isOn = !quickActions.contains(action)
        guard !isOn || quickActions.count < QuickAction.most else { return }
        quickActions = QuickAction.allCases.filter { $0 == action ? isOn : quickActions.contains($0) }
    }

    private func save(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: key)
        changed()
    }
}
