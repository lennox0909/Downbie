import Foundation
import Observation

struct UGEBookmarkFolder: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    let createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名資料夾" : trimmed
    }
}

struct UGEBookmark: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    var urlString: String
    var folderID: UUID?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        urlString: String,
        folderID: UUID? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.folderID = folderID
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
    var folders: [UGEBookmarkFolder] = []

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

    private static var foldersFileURL: URL {
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Downbie", isDirectory: true)
            .appendingPathComponent("uge_bookmark_folders.json")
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

    func bookmarks(in folderID: UUID?) -> [UGEBookmark] {
        bookmarks.filter { $0.folderID == folderID }
    }

    func folderName(for folderID: UUID?) -> String? {
        guard let folderID else { return nil }
        return folders.first(where: { $0.id == folderID })?.displayName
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

    func addBookmark(title: String, urlString: String, folderID: UUID? = nil) {
        var trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }
        if !trimmedURL.contains("://") {
            trimmedURL = "https://" + trimmedURL
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? (URL(string: trimmedURL)?.host ?? trimmedURL) : cleanTitle
        if let idx = bookmarks.firstIndex(where: { normalized($0.urlString) == normalized(trimmedURL) }) {
            bookmarks[idx].title = finalTitle
            bookmarks[idx].urlString = trimmedURL
            bookmarks[idx].folderID = folderID
        } else {
            bookmarks.append(UGEBookmark(title: finalTitle, urlString: trimmedURL, folderID: folderID))
        }
        save()
    }

    func updateBookmark(_ bookmark: UGEBookmark, title: String, urlString: String, folderID: UUID?) {
        guard let idx = bookmarks.firstIndex(where: { $0.id == bookmark.id }) else { return }
        var trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty && !trimmedURL.contains("://") {
            trimmedURL = "https://" + trimmedURL
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        bookmarks[idx].title = cleanTitle.isEmpty ? (URL(string: trimmedURL)?.host ?? trimmedURL) : cleanTitle
        if !trimmedURL.isEmpty {
            bookmarks[idx].urlString = trimmedURL
        }
        bookmarks[idx].folderID = folderID
        save()
    }

    func moveBookmark(_ bookmark: UGEBookmark, to folderID: UUID?) {
        guard let idx = bookmarks.firstIndex(where: { $0.id == bookmark.id }) else { return }
        bookmarks[idx].folderID = folderID
        save()
    }

    func remove(_ bookmark: UGEBookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        save()
    }

    @discardableResult
    func addFolder(name: String) -> UGEBookmarkFolder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let folder = UGEBookmarkFolder(name: trimmed)
        folders.append(folder)
        saveFolders()
        return folder
    }

    func renameFolder(_ folder: UGEBookmarkFolder, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[idx].name = trimmed
        saveFolders()
    }

    func removeFolder(_ folder: UGEBookmarkFolder) {
        // Move bookmarks back to root instead of silently deleting them
        var moved = false
        for i in bookmarks.indices where bookmarks[i].folderID == folder.id {
            bookmarks[i].folderID = nil
            moved = true
        }
        folders.removeAll { $0.id == folder.id }
        saveFolders()
        if moved {
            save()
        }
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
        let foldersURL = Self.foldersFileURL
        if let fData = try? Data(contentsOf: foldersURL),
           let decodedFolders = try? JSONDecoder().decode([UGEBookmarkFolder].self, from: fData) {
            self.folders = decodedFolders
        }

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

    private func saveFolders() {
        let fileURL = Self.foldersFileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(folders)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Non-fatal persistence error
        }
    }
}
