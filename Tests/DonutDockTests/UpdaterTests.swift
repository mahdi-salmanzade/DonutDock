import Foundation
import Testing
@testable import DonutDock

private func release(_ version: String) throws -> Release {
    try Release.decode(Data("""
    {"tag_name": "v\(version)", "html_url": "https://github.com/x/y/releases/tag/v\(version)", "draft": false, "assets": [
      {"name": "notes.txt", "browser_download_url": "https://github.com/notes.txt"},
      {"name": "DonutDock-\(version).zip", "browser_download_url": "https://github.com/DonutDock.zip"}]}
    """.utf8))
}

@Test func readsRelease() throws {
    let release = try release("1.2.0")
    #expect(release.version == "1.2.0")
    #expect(release.zip?.lastPathComponent == "DonutDock.zip")
}

@Test func onlyOffersNewerVersions() throws {
    #expect(try release("1.10.0").isNewer(than: "1.9.3"))
    #expect(try !release("1.2.0").isNewer(than: "1.2.0"))
    #expect(try !release("1.1.9").isNewer(than: "1.2.0"))
}

@Test(arguments: [("15.0", true), ("26", true), ("26.4", true), ("26.4.1", true), ("26.4.2", false), ("26.10", false), ("27.0", false)])
func knowsWhichUpdatesOpenOnThisMac(minimum: String, opens: Bool) {
    let mac = OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 1)
    #expect(Release.canOpen(needing: minimum, on: mac) == opens)
}

@Test func refusesAppsWeDidNotSign() throws {
    // Signed by Apple, but not ours.
    #expect(throws: UpdateError.self) { try release("1.2.0").verify(URL(filePath: "/System/Applications/Calculator.app")) }
}
