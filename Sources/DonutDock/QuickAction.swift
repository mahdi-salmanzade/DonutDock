import AppKit
import OSLog

private nonisolated let log = Logger(subsystem: "app.donutdock.DonutDock", category: "actions")

/// A button in the hole of the donut, for something people do all the time.
nonisolated enum QuickAction: String, CaseIterable, Identifiable {
    case downloads, spotlight, systemSettings, apps, screenshot, missionControl, showDesktop, darkMode, airDrop, lockScreen

    /// As many as the quarter ring has room for.
    static let most = 4
    static let standard: [QuickAction] = [.downloads, .spotlight, .systemSettings]

    var id: Self { self }

    var name: String {
        switch self {
        case .downloads: String(localized: "Downloads")
        case .spotlight: String(localized: "Spotlight")
        case .systemSettings: String(localized: "System Settings")
        case .apps: String(localized: "Apps")
        case .screenshot: String(localized: "Screenshot")
        case .missionControl: String(localized: "Mission Control")
        case .showDesktop: String(localized: "Show Desktop")
        case .darkMode: String(localized: "Dark Mode")
        case .airDrop: String(localized: "AirDrop")
        case .lockScreen: String(localized: "Lock Screen")
        }
    }

    /// Its SF Symbol.
    var symbol: String {
        switch self {
        case .downloads: "arrow.down"
        case .spotlight: "magnifyingglass"
        case .systemSettings: "gearshape"
        case .apps: "square.grid.3x3"
        case .screenshot: "camera.viewfinder"
        case .missionControl: "rectangle.3.group"
        case .showDesktop: "menubar.dock.rectangle"
        case .darkMode: "circle.lefthalf.filled"
        case .airDrop: "dot.radiowaves.left.and.right"
        case .lockScreen: "lock"
        }
    }

    /// The app of macOS that does it, if there is one. The first that this Mac has.
    private var apps: [String] {
        switch self {
        case .systemSettings: ["com.apple.systempreferences"]
        case .apps: ["com.apple.apps.launcher", "com.apple.launchpad.launcher"]  // it was called Launchpad before macOS 26
        case .screenshot: ["com.apple.screenshot.launcher"]
        case .missionControl, .showDesktop: ["com.apple.exposelauncher"]
        case .airDrop: ["com.apple.finder.Open-AirDrop"]
        case .downloads, .spotlight, .darkMode, .lockScreen: []
        }
    }

    var app: URL? { apps.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first }
}

extension QuickAction {
    /// Whether the user has to allow DonutDock something first.
    var needsPermission: Bool { self == .spotlight && !SystemFunctions.canPressKeys }

    /// Downloads isn't here, as those come up around the donut.
    func run() {
        switch self {
        case .downloads: break
        case .spotlight: SystemFunctions.showSpotlight()
        case .darkMode: SystemFunctions.toggleDarkMode()
        case .lockScreen: SystemFunctions.lockScreen()
        case .systemSettings, .apps, .screenshot, .missionControl, .showDesktop, .airDrop:
            guard let app else { return log.error("There's no app for \(rawValue, privacy: .public)") }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.addsToRecentItems = false
            if self == .showDesktop { configuration.arguments = ["1"] }  // Mission Control's own way to be told
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { [rawValue] _, error in
                if let error { log.error("Couldn't open \(rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)") }
            }
        }
    }
}

/// Things macOS has no public way for. Each does nothing if a future macOS takes it away.
enum SystemFunctions {
    private static let skyLight = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"

    /// Comes with the permission to use other apps' windows.
    static var canPressKeys: Bool {
        let can = CGPreflightPostEventAccess()
        log.info("May press keys: \(can)")
        return can
    }

    /// Presses the keys that the user has for it. Spotlight only listens to those and to its own icon in the menu bar, and since
    /// macOS 27 it isn't even an app of its own anymore.
    static func showSpotlight() {
        guard let keys = spotlightKeys, let source = CGEventSource(stateID: .hidSystemState) else { return }
        // Those who have given the shortcut to another app, or have none, still get Spotlight.
        let isOn = function("CGSIsSymbolicHotKeyEnabled", in: skyLight, as: (@convention(c) (Int32) -> Bool).self)
        let turn = function("CGSSetSymbolicHotKeyEnabled", in: skyLight, as: (@convention(c) (Int32, Bool) -> Int32).self)
        let wasOff = isOn?(spotlightID) == false
        if wasOff { _ = turn?(spotlightID, true) }
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: keys.key, keyDown: isDown)
            event?.flags = keys.modifiers
            event?.post(tap: .cghidEventTap)
        }
        if wasOff {
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                _ = turn?(spotlightID, false)
            }
        }
        log.info("Pressed Spotlight's shortcut\(wasOff ? ", which is off" : "", privacy: .public)")
    }

    /// Its number among the shortcuts in System Settings.
    private static let spotlightID: Int32 = 64

    static var spotlightKeys: (key: CGKeyCode, modifiers: CGEventFlags)? {
        typealias Value = @convention(c) (Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> Int32
        var character: UInt16 = 0, key: UInt16 = 0, modifiers: UInt32 = 0
        guard let value = function("CGSGetSymbolicHotKeyValue", in: skyLight, as: Value.self),
              value(spotlightID, &character, &key, &modifiers) == 0, key != .max else { return nil }
        return (key, CGEventFlags(rawValue: UInt64(modifiers)))
    }

    private static var isDark: (() -> Bool)? { function("SLSGetAppearanceThemeLegacy", in: skyLight, as: (@convention(c) () -> Bool).self) }
    private static var setDark: ((Bool) -> Void)? { function("SLSSetAppearanceThemeLegacy", in: skyLight, as: (@convention(c) (Bool) -> Void).self) }
    static var canToggleDarkMode: Bool { isDark != nil && setDark != nil }

    static func toggleDarkMode() {
        if let isDark, let setDark { setDark(!isDark()) }
    }

    private static var lock: (() -> Int32)? {
        function("SACLockScreenImmediate", in: "/System/Library/PrivateFrameworks/login.framework/login", as: (@convention(c) () -> Int32).self)
    }
    static var canLockScreen: Bool { lock != nil }

    static func lockScreen() { _ = lock?() }

    private static func function<T>(_ name: String, in library: String, as type: T.Type) -> T? {
        guard let symbol = dlsym(dlopen(library, RTLD_LAZY), name) else {
            log.error("This macOS has no \(name, privacy: .public)")
            return nil
        }
        return unsafeBitCast(symbol, to: type)
    }
}
