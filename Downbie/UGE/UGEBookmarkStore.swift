import Foundation
import Observation

struct UGEBookmark: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    var urlString: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        urlString: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.createdAt = createdAt
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return URL(string: urlString)?.host?.replacingOccurrences(of: "www.", with: "") ?? urlString
    }
}

@MainActor
@Observable
final class UGEBookmarkStore {
    static let shared = UGEBookmarkStore()

    private let defaults = UserDefaults.standard
    private static let homepageKey = "downbie.uge.defaultHomepageURL"

    var bookmarks: [UGEBookmark] = []

    var defaultHomepageURL: String {
        didSet {
            defaults.set(defaultHomepageURL, forKey: Self.homepageKey)
        }
    }

    private static var bookmarksFileURL: URL {
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Downbie", isDirectory: true)
            .appendingPathComponent("uge_bookmarks.json")
    }

    private init() {
        let savedHome = defaults.string(forKey: Self.homepageKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.defaultHomepageURL = (savedHome?.isEmpty == false) ? savedHome! : "https://www.youtube.com"
        load()
    }

    func normalized(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("/") && trimmed.count > 8 {
            trimmed.removeLast()
        }
        return trimmed
    }

    func isBookmarked(_ urlString: String) -> Bool {
        let target = normalized(urlString)
        return bookmarks.contains { normalized($0.urlString) == target }
    }

    func isDefaultHomepage(_ urlString: String) -> Bool {
        normalized(urlString) == normalized(defaultHomepageURL)
    }

    func toggleBookmark(title: String, urlString: String) {
        let target = normalized(urlString)
        guard !target.isEmpty else { return }

        if let index = bookmarks.firstIndex(where: { normalized($0.urlString) == target }) {
            bookmarks.remove(at: index)
        } else {
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let bookmark = UGEBookmark(
                title: cleanTitle.isEmpty ? (URL(string: urlString)?.host ?? urlString) : cleanTitle,
                urlString: urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            bookmarks.append(bookmark)
        }
        save()
    }

    func addBookmark(title: String, urlString: String) {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, !isBookmarked(trimmedURL) else { return }
        let bookmark = UGEBookmark(title: title, urlString: trimmedURL)
        bookmarks.append(bookmark)
        save()
    }

    func remove(_ bookmark: UGEBookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        save()
    }

    func setDefaultHomepage(_ urlString: String) {
        var trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        defaultHomepageURL = trimmed
    }

    func restore(bookmarks newBookmarks: [UGEBookmark], defaultHomepage: String) {
        self.bookmarks = newBookmarks
        if !defaultHomepage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setDefaultHomepage(defaultHomepage)
        }
        save()
    }

    private func load() {
        let fileURL = Self.bookmarksFileURL
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([UGEBookmark].self, from: data) {
            self.bookmarks = decoded
            return
        }

        // Default starter bookmarks on first launch
        self.bookmarks = [
            UGEBookmark(title: "YouTube", urlString: "https://www.youtube.com"),
            UGEBookmark(title: "Bilibili", urlString: "https://www.bilibili.com")
        ]
        save()
    }

    private func save() {
        let fileURL = Self.bookmarksFileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(bookmarks)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Non-fatal persistence error
        }
    }
}
