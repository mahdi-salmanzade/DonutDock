import AppKit

/// The badges on the Dock's icons, such as the number of unread messages.
@Observable
final class Badges {
    /// The ones to show, by the ID of the app's item in the donut.
    private(set) var current: [String: String] = [:]
    /// Apps whose badge the user doesn't want to see. The Dock leaves out those turned off in System Settings, under
    /// Notifications, but macOS doesn't tell anyone else about that.
    private(set) var hidden: Set<String>

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let read: () -> [String: String]
    private static let key = "hiddenBadges"

    init(defaults: UserDefaults = .standard, read: @escaping () -> [String: String] = { openApps() }) {
        self.defaults = defaults
        self.read = read
        hidden = Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    func refresh() {
        let latest = read().filter { !hidden.contains($0.key) }
        if latest != current { current = latest }
    }

    /// Adds a way to hide the badge of the app with this ID, or to have it back.
    func addAction(to menu: NSMenu, for id: String) {
        guard current[id] != nil || hidden.contains(id) else { return }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(hidden.contains(id) ? "Show Badge" : "Hide Badge") { [self] in
            hidden.formSymmetricDifference([id])
            defaults.set(hidden.sorted(), forKey: Self.key)
            refresh()
        }
    }
}

// There's no public way to read another app's badge. macOS keeps it with the other facts about each open app, and this looks
// it up there, which needs no permission. If a future macOS stops answering, there just are no badges.
extension Badges {
    static func openApps() -> [String: String] {
        var badges: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier ?? app.bundleURL?.path, let text = text(in: status(of: app.processIdentifier)) else { continue }
            badges[id] = text
        }
        return badges
    }

    /// Apps take their badge away in different ways: some leave nothing behind, some an empty text.
    nonisolated static func text(in status: Any?) -> String? {
        let text = ((status as? [String: Any])?["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    private static func status(of app: pid_t) -> Any? {
        guard let createNumber, let copyFact, let number = createNumber(nil, app)?.takeRetainedValue() else { return nil }
        return copyFact(-2, number, "StatusLabel" as CFString)?.takeRetainedValue()  // -2 is the session of the logged-in user
    }

    // Launch Services knows apps by a number of its own.
    private typealias CreateNumber = @convention(c) (CFAllocator?, pid_t) -> Unmanaged<CFTypeRef>?
    private typealias CopyFact = @convention(c) (Int32, CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private static let createNumber = dlsym(loaded, "_LSASNCreateWithPid").map { unsafeBitCast($0, to: CreateNumber.self) }
    private static let copyFact = dlsym(loaded, "_LSCopyApplicationInformationItem").map { unsafeBitCast($0, to: CopyFact.self) }
    private static let loaded = dlopen(nil, RTLD_LAZY)
}
