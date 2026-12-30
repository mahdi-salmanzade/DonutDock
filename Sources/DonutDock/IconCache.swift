import AppKit

/// Keeps the icons from one time the donut opens to the next. Loading them all takes several frames' time, and would hold up the
/// animation right when it starts.
struct IconCache {
    /// An app or folder as it was when its icon was loaded. An update, a new icon or another color for a folder changes the date.
    private struct Version: Hashable {
        let path: String
        let seconds: Int
        let nanoseconds: Int

        init?(of item: DockItem) {
            var info = stat()
            guard item.kind != .trash, item.url.isFileURL, stat(item.url.path, &info) == 0 else { return nil }
            path = item.url.path
            (seconds, nanoseconds) = (info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec)
        }
    }

    private var images: [Version: NSImage] = [:]
    private var look: [String?] = []

    /// macOS draws icons to match these.
    private static var currentLook: [String?] {
        ["AppleInterfaceStyle", "AppleIconAppearanceTheme", "AppleIconAppearanceTintColor", "AppleIconAppearanceCustomTintColor", "AppleAccentColor", "AppleHighlightColor"]
            .map { UserDefaults.standard.object(forKey: $0).map { "\($0)" } }
    }

    /// Forgets the icons of everything else.
    mutating func icons(of items: [String: DockItem]) -> [String: NSImage] {
        let latest = Self.currentLook
        if latest != look { (images, look) = ([:], latest) }
        var kept: [Version: NSImage] = [:]
        let icons = items.mapValues { item in
            guard let version = Version(of: item) else { return item.icon }
            let icon = images[version] ?? item.icon
            kept[version] = icon
            return icon
        }
        images = kept
        return icons
    }
}
