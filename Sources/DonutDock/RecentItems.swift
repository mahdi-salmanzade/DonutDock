import AppKit
import ApplicationServices

/// A file, folder or project from an app's own File > Open Recent menu.
///
/// The Dock gets them from a list that macOS keeps for every app. Never ask for such a list here, with LSSharedFileList or the like:
/// macOS takes whoever asks for the list's new owner, and deletes everything the app had in it.
nonisolated struct RecentItem: Sendable {
    /// What the app lists it as: a name, or the whole path.
    let title: String
    /// What we list it as.
    let name: String
    let app: NSRunningApplication

    /// The recent items of an app that `WindowAccess` includes. None if it takes too long to answer.
    @concurrent static func all(of app: NSRunningApplication) async -> [RecentItem] {
        let titles = entries(of: app).map(\.title)
        return zip(titles, names(for: titles)).map { RecentItem(title: $0, name: $1, app: app) }
    }

    /// Has the app open it, as if it was picked from that menu.
    @concurrent func open() async {
        // The app may have made its menu anew in the meantime. VS Code does that whenever its windows gain or lose the focus.
        if let entry = Self.entries(of: app).first(where: { $0.title == title }) {
            AXUIElementPerformAction(entry.element, kAXPressAction as CFString)
        }
        app.activate()
    }

    struct Entry {
        let title: String  // empty if it's a separator
        let action: String?
        let element: AXUIElement
    }

    private static func entries(of app: NSRunningApplication) -> [Entry] {
        guard app.bundleIdentifier != "com.apple.finder",  // has no such menu, but others that take a while to fill
              let bar = AXUIElementCreateApplication(app.processIdentifier).value(kAXMenuBarAttribute) else { return [] }
        let deadline = ContinuousClock.now + .milliseconds(400)
        // The File menu is the third one, after the Apple menu and the one with the app's name.
        for item in (bar as! AXUIElement).children.dropFirst(2).first?.children.first?.children ?? [] {
            // Open Recent comes before Close. After that there's Share, for example, and an app has to work to fill that.
            guard ContinuousClock.now < deadline, item.action != "performClose:" else { break }
            guard let menu = item.children.first else { continue }
            var entries: [Entry] = []
            for entry in menu.children {
                guard ContinuousClock.now < deadline else { return [] }
                entries.append(Entry(title: entry.value(kAXTitleAttribute) as? String ?? "", action: entry.action, element: entry))
            }
            let recent = recent(in: entries)
            if !recent.isEmpty { return Array(recent.prefix(10)) }  // the Dock lists that many, too
        }
        return []
    }

    /// The recent items in a menu. None if it isn't that kind of menu.
    static func recent(in menu: [Entry]) -> [Entry] {
        // Most apps have the standard menu. It's known by what its entries do, whatever language they're in.
        if let clear = menu.firstIndex(where: { $0.action == "clearRecentDocuments:" }) { return menu[..<clear].filter { !$0.title.isEmpty } }
        // Editors such as VS Code and Sublime Text make their own, with paths among other commands.
        return menu.filter { isPath($0.title) }
    }

    /// Instead of a path, its last part. If that's the same for several, the folder it's in comes after it.
    static func names(for titles: [String]) -> [String] {
        // The standard menu has two spaces between the dash and a folder's name.
        let parts = titles.map { isPath($0) ? $0.split(separator: "/").suffix(2).map(String.init) : [$0.replacing("—  ", with: "— ")] }
        let uses = Dictionary(grouping: parts.compactMap(\.last)) { $0 }.mapValues(\.count)
        return zip(titles, parts).map { title, parts in
            guard let last = parts.last else { return title }
            return parts.count > 1 && uses[last]! > 1 ? "\(last) — \(parts[0])" : last
        }
    }

    static func isPath(_ title: String) -> Bool { title.hasPrefix("/") || title.hasPrefix("~/") }
}

private nonisolated extension AXUIElement {
    /// What a menu item does: the name of its action.
    var action: String? { value(kAXIdentifierAttribute) as? String }
}

extension NSMenu {
    /// `done` closes the donut.
    func addItems(for recents: [RecentItem], done: @escaping () -> Void) {
        guard !recents.isEmpty else { return }
        addItem(.sectionHeader(title: String(localized: "Recent")))
        for recent in recents {
            let item = addItem(verbatim: recent.name.shortened(to: 60)) {
                done()
                Task { await recent.open() }
            }
            if RecentItem.isPath(recent.title) { item.toolTip = recent.title }
        }
    }
}
