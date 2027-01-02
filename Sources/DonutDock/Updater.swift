import AppKit
import Observation
import Security
import Synchronization

/// Looks for a newer version in the project's GitHub releases and installs it when the user asks.
@Observable
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate
        case available(Release)
        /// And how much of the work is done, from 0 to 1.
        case updating(Release, Double)
        /// What went wrong, and the release that couldn't be installed if it got that far.
        case failed(String, Release?)
        /// This is the new version, and the user has just come here from the old one.
        case updated
    }

    private(set) var state = State.idle
    /// Called just before the app closes to come back as the new version.
    @ObservationIgnored var willRestart: (Release) -> Void = { _ in }

    nonisolated static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    nonisolated static let latestURL = URL(string: "https://api.github.com/repos/mahdi-salmanzade/DonutDock/releases/latest")!
    nonisolated static let downloadPage = URL(string: "https://github.com/mahdi-salmanzade/DonutDock/releases/latest")!
    nonisolated static let notes = URL(string: "https://github.com/mahdi-salmanzade/DonutDock/releases/tag/v\(version)")!

    /// What the new version says of itself. `Text` can't make these two: it fills in the version but not the address of a link, and
    /// then a click opens "%@".
    nonisolated static func welcomeText(in bundle: Bundle = .main) -> AttributedString {
        AttributedString(localized: "Updated to DonutDock \(version). [What’s new](\(notes.absoluteString))", bundle: bundle)
    }

    @ObservationIgnored private let latest: @MainActor () async throws -> Release
    @ObservationIgnored private let replaceApp: @MainActor (Release, @escaping @Sendable (Double) -> Void) async throws -> Void
    @ObservationIgnored private let restart: () throws -> Void

    convenience init() {
        self.init { try await Release.latest() } replaceApp: { try await $0.install(over: Bundle.main.bundleURL, progress: $1) } restart: { try Self.reopenAfterQuitting() }
    }

    init(latest: @escaping @MainActor () async throws -> Release,
         replaceApp: @escaping @MainActor (Release, @escaping @Sendable (Double) -> Void) async throws -> Void,
         restart: @escaping () throws -> Void) {
        self.latest = latest
        self.replaceApp = replaceApp
        self.restart = restart
    }

    /// Checks now, and then once a day. Right after logging in there may be no network yet, so then it tries again sooner.
    func start() {
        Task { [weak self] in
            while let self {
                let worked = await check(quietly: true)
                try? await Task.sleep(for: .seconds(worked ? 24 * 60 * 60 : 10 * 60))
            }
        }
    }

    /// `quietly` is for the daily check: it only speaks up when there's an update.
    @discardableResult func check(quietly: Bool = false) async -> Bool {
        if state == .checking || isUpdating { return true }
        let quietly = quietly || hasOffer  // that's the answer already, unless there's an even newer one
        if !quietly { state = .checking }
        async let blink: Void? = quietly ? nil : try? Task.sleep(for: .milliseconds(600))  // any shorter and the text just flickers
        do {
            let release = try await latest()
            await blink
            // The user may have started an update meanwhile.
            if isUpdating { return true }
            if release.isNewer(than: Self.version) {
                state = .available(release)
            } else if !quietly {
                state = .upToDate
            } else if hasOffer {
                state = .idle  // it has been withdrawn
            }
            return true
        } catch {
            await blink
            if !quietly, !isUpdating { state = .failed(String(localized: "Couldn’t check for updates. \(error.localizedDescription)"), nil) }
            return false
        }
    }

    func install(_ release: Release) async {
        if isUpdating { return }
        state = .updating(release, 0)
        do {
            try await replaceApp(release) { part in Task { @MainActor in self.advance(to: part) } }
            advance(to: 1)
            try? await Task.sleep(for: .milliseconds(450))  // for the button to fill up
            try restart()
            willRestart(release)
            NSApp.terminate(nil)
        } catch {
            state = .failed(String(localized: "Couldn’t install the update. \(error.localizedDescription)"), release)
        }
    }

    /// Once more, whatever it was that failed.
    func tryAgain() async {
        guard case .failed(_, let release) = state else { return }
        if let release { await install(release) } else { await check() }
    }

    /// The old version has just been replaced by this one.
    func welcome() { state = .updated }

    /// The user has seen the answer, so it isn't there anymore the next time the settings open.
    func forgetAnswer() {
        switch state {
        case .failed(_, let release?): state = .available(release)
        case .failed, .upToDate, .updated: state = .idle
        case .idle, .checking, .available, .updating: break
        }
    }

    private var hasOffer: Bool { if case .available = state { true } else { false } }
    private var isUpdating: Bool { if case .updating = state { true } else { false } }

    private func advance(to part: Double) {
        // These come from elsewhere, so they may be late.
        if case .updating(let release, let sofar) = state, part > sofar { state = .updating(release, part) }
    }

    private static func reopenAfterQuitting() throws {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        // If it didn't open, the user would have neither a donut nor a Dock. So it gets more than one chance.
        shell.arguments = ["-c", "while kill -0 $0 2>/dev/null; do sleep 0.05; done; for i in 1 2 3; do open \"$1\" && exit; sleep 1; done",
                           String(getpid()), Bundle.main.bundlePath]
        try shell.run()
    }
}

/// A note from the old version to the new one, so that the settings are back where the user had them.
struct Handover: Codable, Equatable {
    /// The version it's for.
    let version: String
    /// Where the settings were.
    let settings: SettingsWindow.Place

    private static let key = "handover"

    func leave(in defaults: UserDefaults = .standard) { defaults.set(try? JSONEncoder().encode(self), forKey: Self.key) }

    /// It only counts once, and only for the version it was written for.
    static func take(from defaults: UserDefaults = .standard, as version: String = Updater.version) -> Handover? {
        defer { defaults.removeObject(forKey: key) }
        let note = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Handover.self, from: $0) }
        return note?.version == version ? note : nil
    }
}

nonisolated struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ message: LocalizedStringResource) { errorDescription = String(localized: message) }
}

nonisolated struct Release: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let name: String
        let browserDownloadUrl: URL
    }

    let tagName: String
    let htmlUrl: URL
    let assets: [Asset]

    var version: String { tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName }
    var zip: URL? { assets.first { $0.name == "DonutDock-\(version).zip" }?.browserDownloadUrl }

    func offer(in bundle: Bundle = .main) -> AttributedString {
        AttributedString(localized: "DonutDock \(version) is available. [What’s new](\(htmlUrl.absoluteString))", bundle: bundle)
    }

    func isNewer(than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    /// The newest full release; GitHub leaves out drafts and pre-releases.
    static func latest() async throws -> Release {
        let request = URLRequest(url: Updater.latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        try checkStatus(response)
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> Release {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Release.self, from: data)
    }

    /// Downloads this release, checks it's really ours, and swaps it in for `app`. If anything fails, `app` is untouched.
    /// `progress` hears how much of that is done, from 0 to 1.
    @concurrent func install(over app: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let zip else { throw UpdateError("No download is available for this release.") }
        let files = FileManager.default
        // Running straight from Downloads, macOS may use a hidden read-only copy that can't be replaced.
        guard !app.path.contains("/AppTranslocation/"), files.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw UpdateError("Move DonutDock to the Applications folder and try again, or download the update manually.")
        }
        // A scratch folder on the same disk as the app, so the final swap is a rename.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }

        let (download, response) = try await URLSession.shared.download(from: zip, delegate: DownloadWatcher { progress($0 * 0.85) })
        defer { try? files.removeItem(at: download) }
        try Self.checkStatus(response)

        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", download.path, folder.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError("The downloaded file is damaged.") }

        progress(0.9)
        let new = folder.appending(path: "DonutDock.app")
        try verify(new)
        progress(0.95)
        _ = try files.replaceItemAt(app, withItemAt: new, options: .usingNewMetadataOnly)
    }

    /// Only accepts an intact app with our bundle ID and Developer ID, the version the release claims to be, and no need for
    /// a newer macOS. With an app that won't open in its place, the user would have neither a donut nor a Dock.
    func verify(_ app: URL) throws {
        let ours = """
        identifier "app.donutdock.DonutDock" and anchor apple generic \
        and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] \
        and certificate leaf[subject.OU] = "J8DSYKUQHH"
        """
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(ours as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else {
            throw UpdateError("Couldn’t verify the developer’s signature on this update.")
        }
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleShortVersionString"] as? String == version else {
            throw UpdateError("The downloaded app isn’t version \(version).")
        }
        if let minimum = info?["LSMinimumSystemVersion"] as? String, !Self.canOpen(needing: minimum) {
            throw UpdateError("DonutDock \(version) requires macOS \(minimum) or later.")
        }
    }

    static func canOpen(needing minimum: String, on mac: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        minimum.compare("\(mac.majorVersion).\(mac.minorVersion).\(mac.patchVersion)", options: .numeric) != .orderedDescending
    }

    private static func checkStatus(_ response: URLResponse) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw UpdateError("GitHub returned an unexpected response. Try again later.")
        }
    }
}

/// Tells how much of a download has arrived.
private nonisolated final class DownloadWatcher: NSObject, URLSessionTaskDelegate {
    private let progress: @Sendable (Double) -> Void
    private let observation = Mutex<NSKeyValueObservation?>(nil)

    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation.withLock { [progress] in
            $0 = task.progress.observe(\.fractionCompleted) { part, _ in progress(part.fractionCompleted) }
        }
    }
}
