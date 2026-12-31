import AppKit
import ApplicationServices

/// The strip along one edge of the screen that the Dock takes up.
nonisolated struct DockSpace: Codable, Equatable {
    enum Edge: String, Codable { case left, right, bottom }

    var edge: Edge
    var size: CGFloat

    init(edge: Edge, size: CGFloat) {
        self.edge = edge
        self.size = size
    }

    /// Nil if the Dock is hidden or on another screen. Both rects have y pointing up.
    init?(screen: CGRect, visible: CGRect) {
        let gaps = [(Edge.bottom, visible.minY - screen.minY), (.left, visible.minX - screen.minX), (.right, screen.maxX - visible.maxX)]
        guard let widest = gaps.max(by: { $0.1 < $1.1 }), widest.1 > 10 else { return nil }
        self.init(edge: widest.0, size: widest.1)
    }

    /// What macOS keeps free for the Dock right now. Nil if that's hidden.
    @MainActor static var current: DockSpace? {
        NSScreen.screens.lazy.compactMap { DockSpace(screen: $0.frame, visible: $0.visibleFrame) }.first
    }

    /// The edge the user has the Dock at. A hidden one is somewhere else: see `DockPlace`.
    @MainActor static var usersEdge: Edge { UserDefaults.dock.string(forKey: "orientation").flatMap(Edge.init) ?? .bottom }

    /// The Dock grows and shrinks a little as apps come and go, so windows don't all line up exactly.
    private static let slack: CGFloat = 12
    /// Terminals only do whole lines of text, so even one that's as tall as it gets may stop almost a line short.
    private static let line: CGFloat = 40

    /// Where a window that stopped at the Dock goes now that it can reach the edge of its screen. Nil for any other window.
    /// As in the Accessibility API, y points down here. The screens start below the menu bar.
    ///
    /// macOS may have been first, for windows it placed itself, as with Fill. Terminals round that down to whole lines and columns
    /// of text, so one that's just short of one of the `goals` gets the rest.
    func filled(_ window: CGRect, on screens: [CGRect], goals: [CGRect] = []) -> CGRect? {
        if let goal = goals.first(where: { Self.isJustShort(window, of: $0) }) {
            // It's where macOS put it, so only its size changes.
            return CGRect(x: window.minX, y: window.minY, width: goal.maxX - window.minX, height: goal.maxY - window.minY)
        }
        guard let screen = Self.screen(of: window, screens), let gap = gap(window, screen, about: size) else { return nil }
        return extend(window, by: gap)
    }

    /// Where macOS moves a window that it placed itself, once the Dock is gone. If there's room above it, it's meant to have some
    /// below it too, so that one is none of our business.
    func goal(of window: CGRect, on screens: [CGRect]) -> CGRect? {
        guard let screen = Self.screen(of: window, screens), abs(window.minY - screen.minY) <= 1 else { return nil }
        return filled(window, on: screens)
    }

    private static func isJustShort(_ window: CGRect, of goal: CGRect) -> Bool {
        let missing = [goal.maxX - window.maxX, goal.maxY - window.maxY]
        return abs(window.minX - goal.minX) <= 1 && abs(window.minY - goal.minY) <= 1
            && missing.allSatisfy { (-1...line).contains($0) } && missing.contains { $0 > 1 }
    }

    /// The way back: where a window at the edge of the screen goes to make room for the Dock. The main screen comes first in `screens`.
    func cleared(_ window: CGRect, on screens: [CGRect]) -> CGRect? {
        guard let screen = Self.screen(of: window, screens), screen == home(among: screens), let gap = gap(window, screen, about: 0) else { return nil }
        return extend(window, by: gap - size)
    }

    /// The screen the Dock is on. At the side, that's the one furthest out. The main screen comes first in `screens`.
    func home(among screens: [CGRect]) -> CGRect? {
        switch edge {
        case .bottom: screens.first
        case .left: screens.min { $0.minX < $1.minX }
        case .right: screens.max { $0.maxX < $1.maxX }
        }
    }

    /// The one with most of the window on it.
    private static func screen(of window: CGRect, _ screens: [CGRect]) -> CGRect? {
        func overlap(_ screen: CGRect) -> CGFloat {
            let shared = screen.intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return screens.max { overlap($0) < overlap($1) }
    }

    /// How far from the Dock's edge the window ends. Nil if that isn't about `expected`.
    private func gap(_ window: CGRect, _ screen: CGRect, about expected: CGFloat) -> CGFloat? {
        let gap = switch edge {
        case .left: window.minX - screen.minX
        case .right: screen.maxX - window.maxX
        case .bottom: screen.maxY - window.maxY
        }
        let isFullHeight = edge == .bottom && abs(window.minY - screen.minY) <= Self.slack
        return (-Self.slack...(isFullHeight ? Self.line : Self.slack)).contains(gap - expected) ? gap : nil
    }

    private func extend(_ window: CGRect, by distance: CGFloat) -> CGRect {
        var window = window
        if edge == .left { window.origin.x -= distance }
        if edge == .bottom { window.size.height += distance } else { window.size.width += distance }
        return window
    }
}

/// A window that's on screen. Anyone may see where those are.
nonisolated struct WindowOnScreen {
    let app: pid_t
    let level: NSWindow.Level
    /// With y pointing down from the top of the main screen.
    let frame: CGRect

    static var all: [WindowOnScreen] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard let level = window[kCGWindowLayer as String] as? Int, let app = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return WindowOnScreen(app: app, level: NSWindow.Level(level), frame: frame)
        }
    }
}

/// Which apps macOS lets us resize the windows of. That's up to the user, in System Settings.
enum WindowAccess {
    case none, someApps, allApps

    static var current: Self {
        guard AXIsProcessTrusted() else { return .none }
        // From macOS 27.3 on, that's also true if it's only for some apps.
        guard #available(macOS 27.3, *) else { return .allApps }
        return isAllowed(kAXTrustedCheckTargetAllApplications) ? .allApps : .someApps
    }

    /// Always look here first. If we as much as ask any other app about its windows, macOS has a question for the user.
    func includes(_ app: NSRunningApplication) -> Bool {
        switch self {
        case .none: return false
        case .allApps: return true
        case .someApps:
            guard #available(macOS 27.3, *), let id = app.bundleIdentifier else { return false }
            return Self.isAllowed(id as CFString)
        }
    }

    @available(macOS 27.3, *)
    private static func isAllowed(_ target: CFString) -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier: target] as CFDictionary)
    }

    /// Where to find it, under Privacy & Security.
    static var page: String {
        if #available(macOS 27.3, *) { return String(localized: "System & App Protection Override") }
        if #available(macOS 27, *) { return String(localized: "Device Control and Data Access") }
        return String(localized: "Accessibility")
    }
}

/// Lets windows use the space the Dock leaves behind, and has them make room again when it comes back.
@Observable
final class WindowFitter {
    private(set) var access = WindowAccess.current
    private(set) var isOn = false
    var needsPermission: Bool { isOn && access == .none }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let mover = WindowMover()
    @ObservationIgnored private var goals: [pid_t: [CGRect]] = [:]
    @ObservationIgnored private var newWindows: [pid_t: NewWindows] = [:]
    @ObservationIgnored private var following: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Notes how much space the Dock takes up and which windows stop there. Neither can be told anymore once it's hidden.
    func measureDock() {
        guard let space = DockSpace.current, space.edge == DockSpace.usersEdge else { return }
        defaults.set(try? JSONEncoder().encode(space), forKey: "dockSpace")
        let screens = Self.screens
        goals = [:]
        for window in WindowOnScreen.all where window.level == .normal {
            if let goal = space.goal(of: window.frame, on: screens) { goals[window.app, default: []].append(goal) }
        }
        Task { await mover.startOver() }
    }

    /// Nil if the user has moved the Dock to another edge since, so windows needn't make room for it here.
    private var space: DockSpace? {
        let space = defaults.data(forKey: "dockSpace").flatMap { try? JSONDecoder().decode(DockSpace.self, from: $0) }
        return space?.edge == DockSpace.usersEdge ? space : nil
    }

    /// Call `fit` once the Dock is gone.
    func turnOn() {
        guard !isOn else { return }
        isOn = true
        if access == .none, !defaults.bool(forKey: "hasAskedForAccessibility") { askForPermission() }
        fit()
    }

    /// The task is done when the windows are.
    @discardableResult func turnOff() -> Task<Void, Never>? {
        guard isOn else { return nil }
        isOn = false
        following?.cancel()
        newWindows = [:]
        guard WindowAccess.current != .none, let space else { return nil }
        let screens = Self.screens
        let apps = Self.apps(NSWorkspace.shared.runningApplications) { space.cleared($0.frame, on: screens) != nil }
        return Task { await mover.clear(space, apps: apps, screens: screens) }
    }

    /// Has macOS explain what this is for and offer to open the right page of System Settings. From 27.3 on it only does that
    /// for assistive apps, even if we ask for all applications like its documentation says. Others just get listed on that page
    /// for a while, so there's `PermissionGuide` to help the user.
    func askForPermission() {
        defaults.set(true, forKey: "hasAskedForAccessibility")
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Call this whenever the user may have just been to System Settings.
    func checkPermission() {
        let access = WindowAccess.current
        guard access != self.access else { return }
        self.access = access
        newWindows = [:]
        fit()
    }

    /// Stretches the windows of `apps` that stop where the Dock was. As long as the Dock is still there, macOS won't let them.
    func fit(_ apps: [NSRunningApplication] = NSWorkspace.shared.runningApplications) {
        guard isOn, let space else { return }
        // The user has it back, or it was restarted. macOS makes room for it then, even in windows we've stretched before.
        guard DockSpace.current == nil else { return measureDock() }
        let screens = Self.screens
        // They count only once: a window that's a little shorter after that is how the user wants it.
        var goals: [pid_t: [CGRect]] = [:]
        for app in apps { goals[app.processIdentifier] = self.goals.removeValue(forKey: app.processIdentifier) }
        let apps = Self.apps(apps) { space.filled($0.frame, on: screens, goals: goals[$0.app] ?? []) != nil }
        if !apps.isEmpty { Task { [goals] in await mover.fill(space, goals: goals, apps: apps, screens: screens) } }
    }

    /// Apps remember the size of their windows from when the Dock was there, so new ones need the same.
    func appActivated(_ app: NSRunningApplication) {
        checkPermission()
        guard isOn, app.activationPolicy == .regular, access.includes(app) else { return }
        let id = app.processIdentifier
        let running = NSWorkspace.shared.runningApplications.map(\.processIdentifier)
        newWindows = newWindows.filter { running.contains($0.key) }
        following?.cancel()
        following = Task { [weak self] in
            // An app that's only just starting may not be ready to answer, so there's a second try.
            for delay in [0, 1] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled else { return }
                if newWindows[id] == nil {
                    let new = await NewWindows(of: id) { [weak self] in
                        // They often get their real size only just after they appear, and some take a while to do that.
                        Task {
                            for delay in [0.2, 0.8] {
                                try? await Task.sleep(for: .seconds(delay))
                                self?.fit([app])
                            }
                        }
                    }
                    if Task.isCancelled { return }
                    newWindows[id] = new
                }
                fit([app])
            }
        }
    }

    /// The ones that have something to do and that we may ask to. Asking an app about its windows takes time, and from macOS 27.3 on
    /// the menu bar shows it.
    private static func apps(_ apps: [NSRunningApplication], withWindowsThat shouldChange: (WindowOnScreen) -> Bool) -> [pid_t] {
        let access = WindowAccess.current
        guard access != .none else { return [] }
        let owners = WindowOnScreen.all.filter { $0.level == .normal && shouldChange($0) }.map(\.app)
        return apps.filter { $0.activationPolicy == .regular && owners.contains($0.processIdentifier) && access.includes($0) }.map(\.processIdentifier)
    }

    /// Without their menu bars and the main one first, with y pointing down from its top, as in the Accessibility API.
    private static var screens: [CGRect] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map {
            CGRect(x: $0.frame.minX, y: top - $0.visibleFrame.maxY, width: $0.frame.width, height: $0.visibleFrame.maxY - $0.frame.minY)
        }
    }
}

/// Does the resizing. It has to wait for each app to answer, so it stays off the main thread.
actor WindowMover {
    /// How often each window may still be stretched. Never again once it worked: if the user makes it shorter after that,
    /// that's how they want it.
    private var triesLeft: [AXUIElement: Int] = [:]

    /// Call this when the Dock is there, so windows have to be stretched again once it's gone.
    func startOver() { triesLeft = [:] }

    init() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)  // for all apps, so one that hangs can't hold us up
    }

    func fill(_ space: DockSpace, goals: [pid_t: [CGRect]], apps: [pid_t], screens: [CGRect]) {
        for (app, window) in apps.flatMap({ app in windows(of: app).map { (app, $0) } }) {
            let tries = triesLeft[window, default: 3]
            guard tries > 0, let frame = window.frame, let new = space.filled(frame, on: screens, goals: goals[app] ?? []) else { continue }
            window.move(from: frame, to: new)
            if let result = window.frame, result.size == frame.size {
                // Until an app notices that the Dock is gone, its windows can't grow, and may even move down instead.
                triesLeft[window] = tries - 1
                if result.origin != frame.origin { window.move(from: result, to: frame) }
            } else {
                triesLeft[window] = 0
            }
        }
    }

    func clear(_ space: DockSpace, apps: [pid_t], screens: [CGRect]) {
        for window in apps.flatMap({ windows(of: $0) }) {
            guard let frame = window.frame, var new = space.cleared(frame, on: screens) else { continue }
            let room = new.height
            window.move(from: frame, to: new)
            // macOS rounds a terminal to the nearest whole line of text, and that may be one too many.
            for _ in 0..<3 {
                guard let result = window.frame, result.height > room + 1, result.height < frame.height else { break }
                new.size.height -= 10
                window.move(from: result, to: new)
            }
        }
        startOver()
    }

    /// The ordinary windows in the current space. Not dialogs and palettes, and not what's minimized or in full screen.
    private func windows(of app: pid_t) -> [AXUIElement] {
        let windows = AXUIElementCreateApplication(app).value(kAXWindowsAttribute) as? [AXUIElement] ?? []
        return windows.filter {
            $0.value(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
                && $0.value(kAXMinimizedAttribute) as? Bool != true && $0.value("AXFullScreen") as? Bool != true
        }
    }
}

nonisolated extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success ? value : nil
    }

    var children: [AXUIElement] { value(kAXChildrenAttribute) as? [AXUIElement] ?? [] }
}

private nonisolated extension AXUIElement {
    var frame: CGRect? {
        guard let position = value(kAXPositionAttribute), let size = value(kAXSizeAttribute) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }

    func move(from old: CGRect, to new: CGRect) {
        var new = new
        if new.origin != old.origin, let position = AXValueCreate(.cgPoint, &new.origin) {
            AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, position)
        }
        if let size = AXValueCreate(.cgSize, &new.size) { AXUIElementSetAttributeValue(self, kAXSizeAttribute as CFString, size) }
    }
}

/// Says when an app opens a window, for as long as this object is around.
private final class NewWindows {
    private let observer: AXObserver
    private let opened: () -> Void

    /// Nil if the app doesn't answer.
    init?(of app: pid_t, opened: @escaping () -> Void) async {
        var observer: AXObserver?
        let created = AXObserverCreate(app, { _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated { Unmanaged<NewWindows>.fromOpaque(context).takeUnretainedValue().opened() }
        }, &observer)
        guard created == .success, let observer else { return nil }
        self.observer = observer
        self.opened = opened
        nonisolated(unsafe) let (source, me) = (observer, Unmanaged.passUnretained(self).toOpaque())
        guard await Self.subscribe(source, to: app, context: me) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    /// The app has to agree, so this waits for it off the main thread.
    @concurrent private static func subscribe(_ observer: AXObserver, to app: pid_t, context: UnsafeMutableRawPointer) async -> Bool {
        AXObserverAddNotification(observer, AXUIElementCreateApplication(app), kAXWindowCreatedNotification as CFString, context) == .success
    }

    isolated deinit { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
}
