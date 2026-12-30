import AppKit
import Testing
@testable import DonutDock

private let day = Date(timeIntervalSince1970: 1_700_000_000)

private func entry(_ name: String, _ kind: String = "", days: Double = 0) -> Folder.Entry {
    Folder.Entry(url: URL(filePath: "/\(name)"), name: name, kind: kind, date: day + days * 86400)
}

private func folder(_ count: Int) -> Folder {
    Folder(item: .downloads, files: (0..<count).map { DockItem(inside: URL(filePath: "/\($0)"), name: "\($0)") })
}

@Test(arguments: [
    (Folder.Order.dateAdded, ["b10", "b9", "a"]), (.dateModified, ["b10", "b9", "a"]), (.dateCreated, ["b10", "b9", "a"]),
    (.name, ["a", "b9", "b10"]), (.kind, ["b9", "a", "b10"]),
])
func foldersAreSortedLikeInTheDock(order: Folder.Order, expected: [String]) {
    let entries = [entry("a", "Text"), entry("b9", "Image", days: 1), entry("b10", "Text", days: 2)]
    #expect(Folder.Entry.sorted(entries, by: order).map(\.name) == expected)
    #expect(Folder.Entry.sorted(entries.reversed(), by: order).map(\.name) == expected)
}

@Test(arguments: [Folder.Order.dateAdded, .dateModified, .dateCreated])
func filesOfTheSameMomentGoByName(order: Folder.Order) {
    #expect(Folder.Entry.sorted([entry("2"), entry("10"), entry("1")], by: order).map(\.name) == ["1", "2", "10"])
}

@Test func readsWhatsInAFolder() async throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "DonutDockTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    for (index, name) in ["old.txt", "new.txt", ".hidden", "newest.txt"].enumerated() {
        let file = url.appending(path: name)
        try Data([1]).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: day + Double(index) * 60], ofItemAtPath: file.path)
    }
    let item = DockItem(id: "test", name: "Test", url: url, kind: .folder(.dateModified))
    let files = try await Folder.read(item).files
    #expect(files.map(\.url.lastPathComponent) == ["newest.txt", "new.txt", "old.txt"])
    #expect(files.allSatisfy { $0.kind == .file })

    await #expect(throws: (any Error).self) {
        try await Folder.read(DockItem(id: "gone", name: "Gone", url: url.appending(path: "gone"), kind: .folder(.name)))
    }
}

@Test func theLastPlaceIsForTheFinder() {
    #expect(folder(30).shown(from: 0, places: 10).map(\.name) == (0..<9).map(String.init) + ["Open in Finder"])
    #expect(folder(3).shown(from: 0, places: 10).map(\.name) == ["0", "1", "2", "Open in Finder"])
    #expect(folder(0).shown(from: 0, places: 10).map(\.name) == ["Open in Finder"])
}

@Test func scrollingStopsAtTheOldestFile() {
    let folder = folder(30)
    #expect(folder.furthest(places: 10) == 21)
    #expect(folder.shown(from: 21, places: 10).map(\.name).suffix(2) == ["29", "Open in Finder"])
    #expect(folder.shown(from: 99, places: 10) == folder.shown(from: 21, places: 10), "the full donut has room for more, so it may start earlier")
    #expect(DonutDockTests.folder(3).furthest(places: 10) == 0)
}

@Test func knowsWhichPartsOfTheDockAreFolders() {
    func kind(_ type: String, _ arrangement: Int?) -> DockItem.Kind? {
        var data: [String: Any] = ["file-data": ["_CFURLString": URL(filePath: "/Users/Shared", directoryHint: .isDirectory).absoluteString]]
        data["arrangement"] = arrangement
        return DockItem(tile: ["tile-type": type, "tile-data": data])?.kind
    }
    #expect(kind("directory-tile", 1) == .folder(.name))
    #expect(kind("directory-tile", 2) == .folder(.dateAdded))
    #expect(kind("directory-tile", 5) == .folder(.kind))
    #expect(kind("directory-tile", nil) == .folder(.dateAdded))
    #expect(kind("file-tile", 2) == .file)
}

// MARK: Quick actions

@MainActor @Test func quickActionsAreRemembered() {
    let defaults = UserDefaults.temporary()
    let first = Preferences(defaults: defaults)
    #expect(first.quickActions == [.downloads, .spotlight, .systemSettings])
    first.toggle(.lockScreen)
    first.toggle(.apps)
    #expect(first.quickActions == [.downloads, .spotlight, .systemSettings, .lockScreen], "there's only room for four")
    first.toggle(.spotlight)
    first.toggle(.apps)
    #expect(first.quickActions == [.downloads, .systemSettings, .apps, .lockScreen], "in the order of the settings")
    #expect(Preferences(defaults: defaults).quickActions == first.quickActions)
    first.quickActions.forEach(first.toggle)
    #expect(Preferences(defaults: defaults).quickActions == [], "having none is a choice too")
    defaults.set(["spotlight", "from the future"], forKey: "quickActions")
    #expect(Preferences(defaults: defaults).quickActions == [.spotlight])
}

@MainActor @Test(arguments: QuickAction.allCases) func thisMacCanDoIt(action: QuickAction) {
    #expect(NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) != nil)
    switch action {
    case .downloads: #expect(FileManager.default.fileExists(atPath: DockItem.downloads.url.path))
    case .spotlight: #expect(SystemFunctions.spotlightKeys != nil)
    case .darkMode, .lockScreen: #expect(SystemFunctions.canToggleDarkMode && SystemFunctions.canLockScreen)
    default: #expect(action.app != nil)
    }
}

@Test func knowsWhetherItMayLookInside() {
    #expect(FolderAccess(answer: 0) == .allowed)
    #expect(FolderAccess(answer: 1) == .refused)
    #expect(FolderAccess(answer: 2) == .notAsked)
    #expect(FolderAccess(answer: nil) == .notAsked, "this macOS can't tell")
}

@MainActor @Test func filesCanBeCopied() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "Copied \(UUID()).txt")
    try Data("donut".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let file = DockItem(inside: url, name: url.lastPathComponent), pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    pasteboard.setString("something else", forType: .string)

    file.copy(to: pasteboard)
    let copied = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    #expect(copied?.map(\.standardizedFileURL) == [url.standardizedFileURL])
    #expect(pasteboard.string(forType: .string) != "something else")

    let menu = NSMenu()
    file.addActions(to: menu) {}
    #expect(menu.items.map(\.title) == ["Open", "Copy", "Show in Finder"])
}

@Test func onlyFilesCanBeCopied() {
    #expect(!folder(3).finder.canBeCopied)
    #expect(!DockItem.downloads.canBeCopied)
    #expect(folder(3).files.allSatisfy { $0.canBeCopied })
}

@MainActor @Test func iconsAreKeptUntilTheyChange() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "Icon \(UUID())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    let item = DockItem(id: "a", name: "A", url: url, kind: .folder(.name))
    var cache = IconCache()
    let first = cache.icons(of: ["a": item])["a"]
    #expect(first != nil && cache.icons(of: ["a": item])["a"] === first)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: url.path)
    #expect(cache.icons(of: ["a": item])["a"] !== first, "it may have another icon now")
}
