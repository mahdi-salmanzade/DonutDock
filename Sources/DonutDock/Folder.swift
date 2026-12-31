import AppKit
import QuickLookThumbnailing

/// A folder with what's in it, which the donut shows in place of the apps.
nonisolated struct Folder: Equatable {
    /// How the Dock sorts a folder, by the numbers it uses in its settings.
    enum Order: Int { case name = 1, dateAdded, dateModified, dateCreated, kind }

    let item: DockItem
    let files: [DockItem]

    /// Reads it as the Dock would, so a folder sorted by date starts with the latest. The first time it's one that macOS guards, such
    /// as Downloads, macOS asks the user, and this waits for the answer. Throws if that's no.
    @concurrent static func read(_ item: DockItem) async throws -> Folder {
        let order = if case .folder(let order) = item.kind { order } else { Order.dateAdded }
        let keys: Set<URLResourceKey> = [.localizedNameKey, .localizedTypeDescriptionKey, order.date].compactMap(\.self).reduce(into: []) { $0.insert($1) }
        let urls = try FileManager.default.contentsOfDirectory(at: item.url, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        let entries = urls.map { url -> Entry in
            let values = try? url.resourceValues(forKeys: keys)
            return Entry(url: url, name: values?.localizedName ?? url.lastPathComponent, kind: values?.localizedTypeDescription ?? "",
                         date: order.date.flatMap { values?.allValues[$0] as? Date } ?? .distantPast)
        }
        return Folder(item: item, files: Entry.sorted(entries, by: order).map { DockItem(inside: $0.url, name: $0.name) })
    }

    struct Entry: Equatable {
        let url: URL
        let name: String
        var kind = ""
        var date = Date.distantPast

        static func sorted(_ entries: [Entry], by order: Order) -> [Entry] {
            entries.sorted { a, b in
                if order.date != nil, a.date != b.date { return a.date > b.date }  // the latest first
                if order == .kind, a.kind != b.kind { return a.kind.localizedStandardCompare(b.kind) == .orderedAscending }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    static let finderID = "inside"

    /// The last place is always for the way to the Finder.
    var finder: DockItem { DockItem(id: Self.finderID, name: String(localized: "Open in Finder"), url: item.url, kind: .file) }

    /// How far it can be scrolled if there are `places` for its files and the way to the Finder.
    func furthest(places: Int) -> Int { max(0, files.count - (places - 1)) }

    /// What's in those places.
    func shown(from first: Int, places: Int) -> [DockItem] {
        files.dropFirst(min(first, furthest(places: places))).prefix(max(0, places - 1)) + [finder]
    }
}

nonisolated extension Folder.Order {
    /// Nil if it isn't a date it goes by.
    var date: URLResourceKey? {
        switch self {
        case .dateAdded: .addedToDirectoryDateKey
        case .dateModified: .contentModificationDateKey
        case .dateCreated: .creationDateKey
        case .name, .kind: nil
        }
    }
}

nonisolated extension DockItem {
    /// Something in an open folder. It may be in the Dock as well, so it needs an identifier of its own.
    init(inside url: URL, name: String) {
        self.init(id: "inside \(url.path)", name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, url: url, kind: .file)
    }

    static var downloads: DockItem {
        DockItem(id: "downloads", name: String(localized: "Downloads"), url: .downloadsDirectory, kind: .folder(.dateAdded))
    }
}

/// Whether macOS lets DonutDock look inside a folder that it guards.
nonisolated enum FolderAccess: Equatable {
    case allowed, refused
    /// macOS asks the user the first time DonutDock looks inside.
    case notAsked

    /// Finding out doesn't make macOS ask. There's no public way to do that. If a future macOS takes the private one away, this is
    /// always `notAsked`.
    static var toDownloads: FolderAccess {
        typealias Check = @convention(c) (CFString, CFDictionary?) -> Int32
        let symbol = dlsym(dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY), "TCCAccessPreflight")
        return FolderAccess(answer: symbol.map { unsafeBitCast($0, to: Check.self)("kTCCServiceSystemPolicyDownloadsFolder" as CFString, nil) })
    }

    init(answer: Int32?) {
        self = switch answer {
        case 0: .allowed
        case 1: .refused
        default: .notAsked
        }
    }
}

extension DockItem {
    /// A picture of what's in the file, as in the Finder. Nil if there's nothing better than its icon.
    func thumbnail(size: CGFloat, scale: CGFloat) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: scale, representationTypes: .thumbnail)
        request.iconMode = true  // with the rounded corners and the shadow
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}
