import AppKit

/// Something in the Dock.
nonisolated struct DockItem: Identifiable, Equatable {
    enum Kind: Equatable { case app, file, folder(Folder.Order), trash, donutDock }

    /// The bundle identifier for apps, otherwise the path.
    let id: String
    let name: String
    let url: URL
    let kind: Kind
    var isRunning = false
    /// Whether something sets it apart from the item before it: one of the Dock's own spacers, or a new section.
    var startsGroup = false
}

nonisolated extension DockItem {
    init?(app link: URL) {
        // Safari's place in Applications is only a link, and the icon would have an arrow on it to say so.
        let url = link.resolvingSymlinksInPath()
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        self.init(id: id, name: Self.name(of: url), url: url, kind: .app)
    }

    init?(bundleIdentifier id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        self.init(id: id, name: Self.name(of: url), url: url, kind: .app)
    }

    /// Reads an entry of the Dock's `persistent-apps` or `persistent-others`. Apps that are gone from the disk are left out.
    init?(tile: [String: Any]) {
        guard let data = tile["tile-data"] as? [String: Any],
              let link = (data["file-data"] ?? data["url"]) as? [String: Any],
              let string = link["_CFURLString"] as? String,
              let url = string.hasPrefix("/") ? URL(filePath: string) : URL(string: string) else { return nil }
        if url.pathExtension == "app" {
            let id = data["bundle-identifier"] as? String
            guard let app = DockItem(app: url) ?? id.flatMap(DockItem.init(bundleIdentifier:)) else { return nil }
            self = app
        } else {
            guard !url.isFileURL || FileManager.default.fileExists(atPath: url.path) else { return nil }
            let label = (data["file-label"] ?? data["label"]) as? String
            let order = (data["arrangement"] as? Int).flatMap(Folder.Order.init) ?? .dateAdded
            self.init(id: url.absoluteString, name: url.isFileURL ? Self.name(of: url) : label ?? string, url: url,
                      kind: tile["tile-type"] as? String == "directory-tile" ? .folder(order) : .file)
        }
    }

    static var trash: DockItem {
        DockItem(id: "trash", name: String(localized: "Trash"), url: .trashDirectory, kind: .trash)
    }

    /// We're always in the donut ourselves, as the way to the settings.
    static var donutDock: DockItem {
        DockItem(id: Bundle.main.bundleIdentifier ?? "DonutDock", name: "DonutDock", url: Bundle.main.bundleURL, kind: .donutDock, isRunning: true)
    }

    private static func name(of url: URL) -> String {
        // Finder can be set to show ".app", which would end up in the name.
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// Everything the Dock would show.
nonisolated struct DockContents: Equatable {
    /// Finder and the apps kept in the Dock, in its order.
    var pinned: [DockItem]
    /// What comes and goes: other open apps, then the folders, DonutDock and the Trash.
    var others: [DockItem]

    var apps: [DockItem] { (pinned + others).filter { $0.kind == .app } }
}

nonisolated extension DockContents {
    /// Reads the Dock's own settings, so changes made there show up here.
    @MainActor
    static func current(dock: UserDefaults = .dock) -> DockContents {
        let open = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let running = open.compactMap { app -> DockItem? in
            guard let url = app.bundleURL else { return nil }
            return DockItem(id: app.bundleIdentifier ?? url.path, name: app.localizedName ?? url.lastPathComponent, url: url, kind: .app)
        }
        return DockContents(apps: dock.array(forKey: "persistent-apps"), others: dock.array(forKey: "persistent-others"),
                            recent: dock.bool(forKey: "show-recents") ? dock.array(forKey: "recent-apps") : nil, running: running)
    }

    init(apps: [Any]?, others files: [Any]?, recent: [Any]?, running: [DockItem]) {
        let runningIDs = Set(running.map(\.id))
        var seen: Set = [DockItem.donutDock.id]  // even if the user keeps it in the Dock, it has a place already
        func fresh(_ items: [DockItem]) -> [DockItem] {
            items.filter { seen.insert($0.id).inserted }.map { item in
                var item = item
                item.isRunning = runningIDs.contains(item.id)
                return item
            }
        }
        func group(_ items: [DockItem]) -> [DockItem] {
            var items = items
            if !items.isEmpty { items[0].startsGroup = true }
            return items
        }
        let finder = DockItem(app: URL(filePath: "/System/Library/CoreServices/Finder.app"))
        pinned = fresh([finder].compactMap(\.self) + Self.items(in: apps))
        others = group(fresh(running + Self.items(in: recent))) + group(fresh(Self.items(in: files)) + [.donutDock, .trash])
    }

    private static func items(in tiles: [Any]?) -> [DockItem] {
        var items: [DockItem] = []
        var afterSpacer = false
        for case let tile as [String: Any] in tiles ?? [] {
            if (tile["tile-type"] as? String)?.hasSuffix("spacer-tile") == true {
                afterSpacer = true
            } else if var item = DockItem(tile: tile) {
                item.startsGroup = afterSpacer
                afterSpacer = false
                items.append(item)
            }
        }
        return items
    }

    /// The full donut, outermost ring first. Pinned apps go on the outside, where they keep their places,
    /// and what comes and goes sits further in.
    func rings(of size: Int) -> [[DockItem]] {
        var rings = pinned.chunks(of: size)
        if let last = rings.last, last.count + others.count <= size {
            rings[rings.count - 1] += others
        } else {
            rings += others.chunks(of: size)
        }
        return rings
    }

    /// The quarter ring, innermost arc first: the most used apps, then the open ones. Any room left in the second arc
    /// goes to the next most used, except for its last place, which is DonutDock's. Further arcs only appear when there are more
    /// open apps than fit.
    static func arcs(ranked: [DockItem], capacities: [Int]) -> [[DockItem]] {
        guard let first = capacities.first, ranked.count >= first else { return [ranked + [.donutDock]] }
        let rest = ranked.dropFirst(first)
        let open = rest.filter(\.isRunning), closed = rest.filter { !$0.isRunning }
        var arcs = [Array(ranked.prefix(first))]
        var queue = open[...]
        for (index, capacity) in capacities.enumerated().dropFirst() where index == 1 || !queue.isEmpty {
            let room = index == 1 ? capacity - 1 : capacity
            var arc = Array(queue.prefix(room))
            queue = queue.dropFirst(room)
            if index == 1 { arc += closed.prefix(room - arc.count) + [.donutDock] }
            arcs.append(arc)
        }
        return arcs
    }
}

nonisolated extension Array {
    func chunks(of size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

extension UserDefaults {
    static let dock = UserDefaults(suiteName: "com.apple.dock")!
}
