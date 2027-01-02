import AppKit
import SwiftUI

@main
struct DonutDockApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            if case .available(let release) = delegate.updater.state {
                Button("Update to \(release.version)") {
                    delegate.showSettings()  // to see how it's getting on
                    Task { await delegate.updater.install(release) }
                }
                Divider()
            }
            if delegate.windows.needsPermission {
                Button("Allow Window Resizing…") { delegate.guide.start() }
                Divider()
            }
            Button("Open the Donut") { delegate.openDonut() }.disabled(!delegate.preferences.isSetUp)
            Divider()
            Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
            Button("Check for Updates…") {
                delegate.showSettings()  // where the answer shows up
                Task { await delegate.updater.check() }
            }
            Divider()
            Button("Quit DonutDock") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(nsImage: .menuBarDonut)
                .accessibilityLabel("DonutDock")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let preferences = Preferences()
    let updater = Updater()
    let dock = DockSettings()
    private let usage = Usage()
    let windows = WindowFitter()
    private(set) lazy var guide = PermissionGuide(windows: windows) { [preferences] in preferences.animates }
    private lazy var donut = Donut(usage: usage, badges: badges, actions: { [preferences] in preferences.quickActions }) { [preferences] in preferences.animates }
    /// Our own icon has one too when there's an update, like System Settings does.
    private lazy var badges = Badges { [updater] in
        var badges = Badges.openApps()
        if case .available = updater.state { badges[DockItem.donutDock.id] = "1" }
        return badges
    }
    private lazy var trigger = CornerTrigger { [weak self] in self?.donut.pointerRested(in: $0, of: $1) }
    private var pointer: PointerWatcher?
    private var hotKey: HotKey?
    private lazy var settingsWindow = SettingsWindow(SettingsView(preferences: preferences, updater: updater, dock: dock, windows: windows, guide: guide))
    private var quitSignal: (any DispatchSourceSignal)?
    /// Set when the app is only going away for a moment, so the Dock shouldn't pop up in between.
    private var comesRightBack = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if Demo.startIfAsked() { return }
        #endif
        if makesWay() { return }
        donut.showSettings = { [weak self] in self?.showSettings() }
        donut.rollsOutFromCorner = { [preferences] in preferences.rollsOutFromCorner }
        donut.needsPermission = { [windows] in windows.needsPermission }
        donut.guideToPermission = { [guide] in guide.start() }
        updater.willRestart = { [weak self] release in
            guard let self else { return }
            comesRightBack = true
            if let place = settingsWindow.place { Handover(version: release.version, settings: place).leave() }
        }
        if let handover = Handover.take() {
            updater.welcome()
            settingsWindow.show(at: handover.settings)
        }
        updater.start()
        pointer = PointerWatcher { [weak self] point in
            self?.trigger.pointerMoved(to: point)
            self?.donut.pointerMoved(to: point)
        } clicked: { [weak self] in
            self?.donut.close()
        }
        watchApps()

        // `kill` and the like should bring the Dock back too. Quitting may have to wait for windows to make room, and if it
        // did that right here, on the main queue, nothing else on that queue would ever get its turn.
        signal(SIGTERM, SIG_IGN)
        quitSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        quitSignal?.setEventHandler { RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        quitSignal?.resume()

        preferences.changed = { [weak self] in self?.apply() }
        apply()
        donut.warmUp()
        _ = SystemFunctions.canPressKeys  // for the log, in case someone says that Spotlight won't open
        if !preferences.isSetUp { showSettings() }
    }

    /// Two copies would fight over the Dock. If there's one already, it shows its window and this one leaves.
    private func makesWay() -> Bool {
        let me = NSRunningApplication.current
        let other = NSRunningApplication.runningApplications(withBundleIdentifier: me.bundleIdentifier ?? "").first {
            // Right after an update, the copy that just quit may still be on the list.
            $0 != me && ($0.launchDate ?? .distantPast) < (me.launchDate ?? .now) && kill($0.processIdentifier, 0) == 0
        }
        guard let url = other?.bundleURL else { return false }
        comesRightBack = true  // the Dock is the other one's business
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
        return true
    }

    /// Makes the Mac match the preferences.
    private func apply() {
        guard preferences.isSetUp else { return }
        var wanted = preferences.hidesDock ? DockSettings.hidden : [:]
        if dock.systemAction(in: preferences.corner) != nil {
            wanted.merge(DockSettings.claim(preferences.corner)) { $1 }
        }
        let fillsScreen = preferences.hidesDock && preferences.fillsScreen && !dock.hidesItself
        if preferences.hidesDock { windows.measureDock() }
        if !fillsScreen { windows.turnOff() }
        dock.apply(wanted)
        settleDock()
        if fillsScreen { windows.turnOn() }
        trigger.corner = preferences.corner
        hotKey = nil  // or macOS would say the shortcut is taken
        hotKey = preferences.shortcut.flatMap { HotKey($0) { [weak self] in self?.shortcutPressed() } }
    }

    private func settleDock() {
        if preferences.isSetUp, preferences.hidesDock { dock.settle(near: preferences.corner) }
    }

    private func watchApps() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.activationPolicy == .regular ? app?.bundleIdentifier : nil
            MainActor.assumeIsolated {
                if let id { self?.usage.record(id) }
                if let app { self?.windows.appActivated(app) }
                self?.donut.close()
            }
        }
        // Windows in other spaces can't be reached until the user goes there, and this also says when the Dock has gone.
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.donut.close() }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))  // the other apps hear about it at the same time
                self?.windows.fit()
            }
        }
        center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: changed)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] in
            changed($0)
            MainActor.assumeIsolated { self?.settleDock() }
        }
        UserDefaults.dock.addObserver(self, forKeyPath: "autohide", context: nil)  // Option-Command-D, or System Settings
        UserDefaults.windowManager.addObserver(self, forKeyPath: UserDefaults.stageManager, context: nil)
        // macOS sends this when the list of apps under Accessibility changes, slightly before the change takes effect.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                self?.windows.checkPermission()
            }
        }
    }

    /// The user has shown or hidden the Dock, or turned Stage Manager on or off.
    nonisolated override func observeValue(forKeyPath _: String?, of _: Any?, change _: [NSKeyValueChangeKey: Any]?, context _: UnsafeMutableRawPointer?) {
        Task { @MainActor in settleDock() }
    }

    // MARK: The donut

    /// Opens the donut on the screen the pointer is on, ready for the arrow keys.
    func openDonut() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        if let screen { donut.open(in: preferences.corner, of: screen, keyboard: true) }
    }

    private func shortcutPressed() {
        if donut.isOpen { donut.close() } else { openDonut() }
    }

    // MARK: Settings

    func showSettings() { settingsWindow.show() }

    /// Opening the app again is the way in when the menu bar has no room for the icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: Quitting

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let endsSession = Self.endsSession(NSAppleEventManager.shared().currentAppleEvent)
        // When logging out, and coming back at login, leave the Dock hidden rather than have it flash up every time.
        if endsSession, LoginItem.isOn { comesRightBack = true }
        // The other apps are gone by then, and macOS won't wait for this one.
        guard !comesRightBack, !endsSession, let done = windows.turnOff() else { return .terminateNow }
        Task {
            await done.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Whether a request to quit comes from logging out, restarting or shutting down.
    static func endsSession(_ request: NSAppleEventDescriptor?) -> Bool {
        let key = AEKeyword(kAEQuitReason)
        let reason = (request?.attributeDescriptor(forKeyword: key) ?? request?.paramDescriptor(forKeyword: key))?.enumCodeValue
        return [kAELogOut, kAEReallyLogOut, kAERestart, kAEShowRestartDialog, kAEShutDown, kAEShowShutdownDialog].contains { OSType($0) == reason }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !comesRightBack { dock.apply([:]) }
    }
}

extension NSImage {
    static let menuBarDonut: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            // A ring with one quarter cut loose.
            let center = NSPoint(x: rect.midX + 0.5, y: rect.midY + 0.5)
            func arc(_ start: CGFloat, _ end: CGFloat, from center: NSPoint) {
                let path = NSBezierPath()
                path.appendArc(withCenter: center, radius: 5, startAngle: start, endAngle: end)
                path.lineWidth = 4
                path.stroke()
            }
            NSColor.black.setStroke()
            arc(-90, 180, from: center)
            arc(180, 270, from: NSPoint(x: center.x - 1.5, y: center.y - 1.5))
            return true
        }
        image.isTemplate = true
        return image
    }()
}
