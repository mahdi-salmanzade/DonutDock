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

/// Answers for the updater, in place of GitHub's.
@MainActor private final class FakeGitHub {
    var version: String?
    var canDownload = true
    private(set) var seen: [Double] = []
    private(set) var updater: Updater!

    init(_ version: String?) {
        self.version = version
        updater = Updater { [unowned self] in
            guard let version = self.version else { throw UpdateError("GitHub returned an unexpected response. Try again later.") }
            return try release(version)
        } replaceApp: { [unowned self] _, progress in
            for part in [0.3, 0.2, 0.6] {  // one of them is late
                progress(part)
                try await Task.sleep(for: .milliseconds(20))
                if case .updating(_, let sofar) = updater.state { seen.append(sofar) }
            }
            if !canDownload { throw UpdateError("The downloaded file is damaged.") }
        } restart: {
            throw UpdateError("It doesn’t really restart.")
        }
    }
}

@MainActor @Test func onlySpeaksUpWhenThereIsAnUpdate() async throws {
    let github = FakeGitHub(nil), updater = github.updater!
    #expect(await !updater.check(quietly: true), "so that it tries again soon")
    #expect(updater.state == .idle)
    github.version = "0"
    #expect(await updater.check(quietly: true))
    #expect(updater.state == .idle)
    github.version = "999.0"
    await updater.check(quietly: true)
    #expect(try updater.state == .available(release("999.0")))

    // That's still the answer if GitHub can't be reached for a moment, but not once the release is gone.
    github.version = nil
    await updater.check()
    #expect(try updater.state == .available(release("999.0")))
    github.version = "0"
    await updater.check(quietly: true)
    #expect(updater.state == .idle)
}

@MainActor @Test func answersWhenAsked() async throws {
    let github = FakeGitHub("0"), updater = github.updater!
    await updater.check()
    #expect(updater.state == .upToDate)
    updater.forgetAnswer()
    #expect(updater.state == .idle)

    github.version = nil
    await updater.check()
    guard case .failed(_, nil) = updater.state else { return #expect(Bool(false), "\(updater.state)") }
    github.version = "999.0"
    await updater.tryAgain()
    #expect(try updater.state == .available(release("999.0")))
}

@MainActor @Test func aFailedUpdateCanBeTriedAgain() async throws {
    let github = FakeGitHub("999.0"), updater = github.updater!, update = try release("999.0")
    github.canDownload = false
    await updater.check()
    await updater.install(update)
    #expect(github.seen == [0.3, 0.3, 0.6], "it never goes back")
    guard case .failed(let problem, update) = updater.state else { return #expect(Bool(false), "\(updater.state)") }
    #expect(problem.contains("damaged"))

    github.canDownload = true
    await updater.tryAgain()
    #expect(github.seen.count == 6)
    guard case .failed(let problem, update) = updater.state else { return #expect(Bool(false), "\(updater.state)") }
    #expect(problem.contains("restart"), "it got as far as that this time")
    updater.forgetAnswer()
    #expect(updater.state == .available(update), "the offer stands")
}

@MainActor @Test func theNewVersionSaysSoUntilTheSettingsClose() async {
    let github = FakeGitHub("0"), updater = github.updater!
    updater.welcome()
    await updater.check(quietly: true)
    #expect(updater.state == .updated)
    updater.forgetAnswer()
    #expect(updater.state == .idle)
}

@MainActor @Test func theNoteToTheNewVersionCountsOnce() {
    let defaults = UserDefaults.temporary()
    let note = Handover(version: "1.4", settings: SettingsWindow.Place(topLeft: CGPoint(x: 300, y: 900), hadKeyboard: true))
    #expect(Handover.take(from: defaults, as: "1.4") == nil)
    note.leave(in: defaults)
    #expect(Handover.take(from: defaults, as: "1.4") == note)
    #expect(Handover.take(from: defaults, as: "1.4") == nil)
    note.leave(in: defaults)
    #expect(Handover.take(from: defaults, as: "1.3.3") == nil, "the update didn't happen after all")
    #expect(Handover.take(from: defaults, as: "1.4") == nil)
}
