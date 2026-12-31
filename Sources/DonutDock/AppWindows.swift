import AppKit
import ApplicationServices

/// A window of another app, for the list in its menu.
nonisolated struct AppWindow: @unchecked Sendable {  // what the Accessibility API hands out may be used from any thread
    let title: String
    /// What the app puts in front of it: ✓ for the one in use, ◆ if it's minimized, • if it has unsaved changes.
    let mark: String?
    let app: NSRunningApplication
    /// Its item in the app's Window menu, or else the window itself.
    let element: AXUIElement

    /// The windows of an app that `WindowAccess` includes. None if it takes too long to answer.
    @concurrent static func all(of app: NSRunningApplication) async -> [AppWindow] {
        let main = AXUIElementCreateApplication(app.processIdentifier)
        guard let bar = main.value(kAXMenuBarAttribute) else { return [] }
        // The Dock gets its list from the app's Window menu, which has the windows in other spaces too. That menu is near the end;
        // the Apple menu comes first.
        let deadline = ContinuousClock.now + .milliseconds(400)
        for menu in (bar as! AXUIElement).children.dropFirst().reversed() {
            guard ContinuousClock.now < deadline else { return [] }
            // Items are known by what they do, whatever language they're in.
            let items = Dictionary(grouping: menu.children.first?.children ?? []) { $0.value(kAXIdentifierAttribute) as? String }
            if let windows = items["makeKeyAndOrderFront:"] {
                return windows.compactMap { AppWindow($0, of: app, mark: $0.value(kAXMenuItemMarkCharAttribute) as? String) }
            }
            if items["performMiniaturize:"] != nil { break }  // this is the Window menu, and it doesn't list any
        }
        // Some apps have a menu of their own making. They only tell about the windows in this space.
        return (main.value(kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap {
            let isMinimized = $0.value(kAXMinimizedAttribute) as? Bool == true  // it says it's a dialog then
            guard isMinimized || $0.value(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { return nil }
            return AppWindow($0, of: app, mark: isMinimized ? "◆" : $0.value(kAXMainAttribute) as? Bool == true ? "✓" : nil)
        }
    }

    /// Brings it to the front, even if it's minimized or in another space.
    @concurrent func show() async {
        if AXUIElementPerformAction(element, kAXPressAction as CFString) == .actionUnsupported {  // so it's the window itself
            AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        }
        app.activate()  // brings only this window along, not the app's others
    }
}

nonisolated extension AppWindow {
    /// Nil if it has no name to list it by.
    init?(_ element: AXUIElement, of app: NSRunningApplication, mark: String?) {
        guard let title = element.value(kAXTitleAttribute) as? String, !title.isEmpty else { return nil }
        self.init(title: title, mark: mark, app: app, element: element)
    }
}

extension NSMenu {
    /// Lists `windows` the way the Dock does. `done` closes the donut.
    func addItems(for windows: [AppWindow], done: @escaping () -> Void) {
        for window in windows {
            let item = addItem(verbatim: window.title.shortened(to: 60)) {
                done()
                Task { await window.show() }
            }
            guard let mark = window.mark, !mark.isEmpty else { continue }
            item.state = .on
            if mark != "✓" { item.onStateImage = .menuMark(mark) }
        }
    }
}

nonisolated extension String {
    /// Leaves out the middle, because what tells two windows apart is often at the end.
    func shortened(to length: Int) -> String {
        count > length ? prefix(length / 2) + "…" + suffix((length - 1) / 2) : self
    }
}

private extension NSImage {
    static func menuMark(_ mark: String) -> NSImage {
        let text = NSAttributedString(string: mark, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        let image = NSImage(size: text.size(), flipped: false) { rect in
            text.draw(in: rect)
            return true
        }
        image.isTemplate = true
        return image
    }
}
