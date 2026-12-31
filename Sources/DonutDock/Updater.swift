import AppKit
import Observation
import Security

/// Looks for a newer version in the project's GitHub releases and installs it when the user asks.
@Observable
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate, installing
        case available(Release)
        case failed(String)
    }

    private(set) var state = State.idle
    /// Called just before the app closes to come back as the new version.
    @ObservationIgnored var willRestart: () -> Void = {}

    nonisolated static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    nonisolated static let latestURL = URL(string: "https://api.github.com/repos/mahdi-salmanzade/DonutDock/releases/latest")!
    nonisolated static let downloadPage = URL(string: "https://github.com/mahdi-salmanzade/DonutDock/releases/latest")!

    /// Checks now, and then once a day.
    func start() {
        Task { [weak self] in
            while let self {
                await check(quietly: true)
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    /// `quietly` is for the daily check: it only speaks up when there's an update.
    func check(quietly: Bool = false) async {
        if state == .checking || state == .installing { return }
        let previous = state
        if !quietly { state = .checking }
        do {
            let release = try await Release.latest()
            // The user may have started an update meanwhile.
            guard state != .installing else { return }
            if release.isNewer(than: Self.version) {
                state = .available(release)
            } else {
                state = quietly ? .idle : .upToDate
            }
        } catch {
            guard state != .installing else { return }
            state = quietly ? previous : .failed(String(localized: "Couldn’t check for updates. \(error.localizedDescription)"))
        }
    }

    func install(_ release: Release) async {
        guard state != .installing else { return }
        state = .installing
        do {
            try await release.install(over: Bundle.main.bundleURL)
            try Self.reopenAfterQuitting()
            willRestart()
            NSApp.terminate(nil)
        } catch {
            state = .failed(String(localized: "Couldn’t install the update. \(error.localizedDescription)"))
        }
    }

    private static func reopenAfterQuitting() throws {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; open \"$1\"",
                           String(getpid()), Bundle.main.bundlePath]
        try shell.run()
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
    @concurrent func install(over app: URL) async throws {
        guard let zip else { throw UpdateError("No download is available for this release.") }
        let files = FileManager.default
        // Running straight from Downloads, macOS may use a hidden read-only copy that can't be replaced.
        guard !app.path.contains("/AppTranslocation/"), files.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw UpdateError("Move DonutDock to the Applications folder and try again, or download the update manually.")
        }
        // A scratch folder on the same disk as the app, so the final swap is a rename.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }

        let (download, response) = try await URLSession.shared.download(from: zip)
        defer { try? files.removeItem(at: download) }
        try Self.checkStatus(response)

        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", download.path, folder.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError("The downloaded file is damaged.") }

        let new = folder.appending(path: "DonutDock.app")
        try verify(new)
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
