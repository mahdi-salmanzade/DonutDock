import CoreServices
import Foundation

/// Counts how often each app comes to the front, so the quarter ring can hold the ones used most.
/// Each use counts for half as much after a week. It's kept on this Mac only.
final class Usage {
    nonisolated struct Entry: Codable, Equatable {
        var score: Double
        var date: Date
    }

    private let defaults: UserDefaults
    private(set) var entries: [String: Entry]
    /// The apps that Spotlight has been asked about. It may not know them, and asking takes time.
    private var asked: Set<String> = []
    private static let key = "usage"
    private static let halfLife: TimeInterval = 7 * 24 * 60 * 60

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    func score(_ id: String, now: Date = .now) -> Double {
        guard let entry = entries[id] else { return 0 }
        return entry.score * pow(0.5, now.timeIntervalSince(entry.date) / Self.halfLife)
    }

    func mostUsed(_ count: Int) -> [String] {
        entries.keys.map { ($0, score($0)) }.sorted { $0.1 > $1.1 }.prefix(count).map(\.0)
    }

    func record(_ id: String, now: Date = .now) {
        entries[id] = Entry(score: score(id, now: now) + 1, date: now)
        // Forget apps that haven't been used for a couple of months.
        entries = entries.filter { score($0.key, now: now) > 0.005 }
        defaults.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }

    /// Gives apps we haven't seen in use a starting score from Spotlight, so the first launch already has a sensible order.
    func seed(_ apps: [DockItem]) {
        for app in apps where entries[app.id] == nil && asked.insert(app.id).inserted {
            guard let item = MDItemCreateWithURL(nil, app.url as CFURL),
                  let count = MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? Int,
                  let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else { continue }
            entries[app.id] = Entry(score: log2(1 + Double(count)), date: date)
        }
    }
}
