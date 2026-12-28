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
    /// Keys that open it too.
    var shortcut: Shortcut? { didSet { save(shortcut.flatMap { try? JSONEncoder().encode($0) }, "shortcut") } }
    /// Whether windows get the space the Dock leaves behind.
    var fillsScreen: Bool { didSet { save(fillsScreen, "fillsScreen") } }
    /// Nil until the user decides, which leaves it to Reduce Motion in System Settings.
    private var animationChoice: Bool? { didSet { save(animationChoice, "animates") } }

    var animates: Bool {
        get { animationChoice ?? !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        set { animationChoice = newValue }
    }

    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isSetUp = defaults.bool(forKey: "isSetUp")
        hidesDock = defaults.object(forKey: "hidesDock") as? Bool ?? true
        corner = defaults.string(forKey: "corner").flatMap(Corner.init) ?? .bottomLeft
        shortcut = defaults.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        fillsScreen = defaults.object(forKey: "fillsScreen") as? Bool ?? true
        animationChoice = defaults.object(forKey: "animates") as? Bool
    }

    private func save(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: key)
        changed()
    }
}
