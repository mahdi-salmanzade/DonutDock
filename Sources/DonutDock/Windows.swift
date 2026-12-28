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

    /// The Dock grows and shrinks a little as apps come and go, and terminals only do whole lines, so windows don't all line up exactly.
    private static let slack: CGFloat = 12

    /// Where a window that stopped at the Dock goes now that it can reach the edge of its screen. Nil for any other window.
    /// As in the Accessibility API, y points down here.
    func filled(_ window: CGRect, on screens: [CGRect]) -> CGRect? {
        guard let screen = Self.screen(of: window, screens), case let gap = gap(window, screen), abs(gap - size) <= Self.slack else { return nil }
        return extend(window, by: gap)
    }

    /// The way back: where a window at the edge of the screen goes to make room for the Dock. The main screen comes first in `screens`.
    func cleared(_ window: CGRect, on screens: [CGRect]) -> CGRect? {
        guard let screen = Self.screen(of: window, screens), screen == home(among: screens),
              case let gap = gap(window, screen), abs(gap) <= Self.slack else { return nil }
        return extend(window, by: gap - size)
    }

    /// The screen the Dock comes back on. At the side, that's the one furthest out.
    private func home(among screens: [CGRect]) -> CGRect? {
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

    private func gap(_ window: CGRect, _ screen: CGRect) -> CGFloat {
        switch edge {
        case .left: window.minX - screen.minX
        case .right: screen.maxX - window.maxX
        case .bottom: screen.maxY - window.maxY
        }
    }

    private func extend(_ window: CGRect, by distance: CGFloat) -> CGRect {
        var window = window
        if edge == .left { window.origin.x -= distance }
        if edge == .bottom { window.size.height += distance } else { window.size.width += distance }
        return window
    }
}

/// Lets windows use the space the Dock leaves behind, and has them make room again when it comes back.
@Observable
final class WindowFitter {
    /// macOS only lets an app resize other apps' windows if the user allows it, under Accessibility in System Settings.
    private(set) var isAllowed = AXIsProcessTrusted()
    private(set) var isOn = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let mover = WindowMover()
    @ObservationIgnored private var newWindows: NewWindows?
    @ObservationIgnored private var following: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Notes how much space the Dock takes up, which can't be told anymore once it's hidden.
    func measureDock() {
        let space = NSScreen.screens.lazy.compactMap { DockSpace(screen: $0.frame, visible: $0.visibleFrame) }.first
        if let space { defaults.set(try? JSONEncoder().encode(space), forKey: "dockSpace") }
    }

    /// Nil if the user has moved the Dock to another edge since, so windows needn't make room for it here.
    private var space: DockSpace? {
        let space = defaults.data(forKey: "dockSpace").flatMap { try? JSONDecoder().decode(DockSpace.self, from: $0) }
        return space?.edge.rawValue == UserDefaults.dock.string(forKey: "orientation") ?? "bottom" ? space : nil
    }

    /// Call `fit` once the Dock is gone.
    func turnOn() {
        guard !isOn else { return }
        isOn = true
        if !isAllowed, !defaults.bool(forKey: "hasAskedForAccessibility") { askForPermission() }
        fit()
    }

    /// The task is done when the windows are.
    @discardableResult func turnOff() -> Task<Void, Never>? {
        guard isOn else { return nil }
        isOn = false
        following?.cancel()
        newWindows = nil
        guard isAllowed, let space else { return nil }
        return Task { await mover.clear(space, apps: Self.apps, screens: Self.screens) }
    }

    /// Has macOS explain what this is for and offer to open the right page of System Settings.
    func askForPermission() {
        defaults.set(true, forKey: "hasAskedForAccessibility")
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Call this whenever the user may have just been to System Settings.
    func checkPermission() {
        let isAllowed = AXIsProcessTrusted()
        guard isAllowed != self.isAllowed else { return }
        self.isAllowed = isAllowed
        fit()
    }

    /// Stretches the windows of `apps` that stop where the Dock was, or everyone's. As long as the Dock is still there,
    /// macOS won't let them.
    func fit(_ apps: [pid_t]? = nil) {
        guard isOn, isAllowed, let space, !NSScreen.screens.contains(where: { DockSpace(screen: $0.frame, visible: $0.visibleFrame) != nil }) else { return }
        Task { await mover.fill(space, apps: apps ?? Self.apps, screens: Self.screens) }
    }

    /// Apps remember the size of their windows from when the Dock was there, so new ones need the same.
    func appActivated(_ app: NSRunningApplication) {
        checkPermission()
        guard isOn, isAllowed, app.activationPolicy == .regular else { return }
        let id = app.processIdentifier
        newWindows = nil
        following?.cancel()
        following = Task { [weak self] in
            // An app that's only just starting may not be ready to answer, so there's a second try.
            for delay in [0, 1] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled else { return }
                if newWindows == nil {
                    let new = await NewWindows(of: id) { [weak self] in
                        // They often get their real size only just after they appear.
                        Task {
                            try? await Task.sleep(for: .milliseconds(200))
                            self?.fit([id])
                        }
                    }
                    if Task.isCancelled { return }
                    newWindows = new
                }
                fit([id])
            }
        }
    }

    private static var apps: [pid_t] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier)
    }

    /// The main one first, with y pointing down from its top, as in the Accessibility API.
    private static var screens: [CGRect] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map { CGRect(x: $0.frame.minX, y: top - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
    }
}

/// Does the resizing. It has to wait for each app to answer, so it stays off the main thread.
actor WindowMover {
    /// How often each window may still be stretched. Never again once it worked: if the user makes it shorter after that,
    /// that's how they want it.
    private var triesLeft: [AXUIElement: Int] = [:]

    init() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)  // for all apps, so one that hangs can't hold us up
    }

    func fill(_ space: DockSpace, apps: [pid_t], screens: [CGRect]) {
        for window in apps.flatMap({ windows(of: $0) }) {
            let tries = triesLeft[window, default: 3]
            guard tries > 0, let frame = window.frame, let new = space.filled(frame, on: screens) else { continue }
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
            guard let frame = window.frame, let new = space.cleared(frame, on: screens) else { continue }
            window.move(from: frame, to: new)
        }
        triesLeft = [:]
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

private nonisolated extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success ? value : nil
    }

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
