import Foundation
import Observation

struct HistoryRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let sourceURL: URL
    let pageURL: URL?
    let mediaURL: URL?
    let title: String
    let uploader: String?
    let hostLabel: String
    let durationSeconds: Double?
    let thumbnailURL: URL?
    let outputFilePath: String?
    let qualityLabel: String
    let completedAt: Date

    init(
        id: UUID = UUID(),
        sourceURL: URL,
        pageURL: URL? = nil,
        mediaURL: URL? = nil,
        title: String,
        uploader: String?,
        hostLabel: String,
        durationSeconds: Double?,
        thumbnailURL: URL?,
        outputFilePath: String?,
        qualityLabel: String,
        completedAt: Date = Date()
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.pageURL = pageURL
        self.mediaURL = mediaURL
        self.title = title
        self.uploader = uploader
        self.hostLabel = hostLabel
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
        self.outputFilePath = outputFilePath
        self.qualityLabel = qualityLabel
        self.completedAt = completedAt
    }

    var effectivePageURL: URL {
        pageURL ?? sourceURL
    }

    var effectiveMediaURL: URL {
        mediaURL ?? sourceURL
    }

    var outputFileURL: URL? {
        guard let outputFilePath, !outputFilePath.isEmpty else { return nil }
        return URL(fileURLWithPath: outputFilePath)
    }

    var fileExists: Bool {
        guard let outputFilePath else { return false }
        return FileManager.default.fileExists(atPath: outputFilePath)
    }

    var formattedDuration: String? {
        guard let durationSeconds, durationSeconds > 0 else { return nil }
        let total = Int(durationSeconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}

@MainActor
@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    var records: [HistoryRecord] = []

    private static var historyFileURL: URL {
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Downbie", isDirectory: true)
            .appendingPathComponent("history.json")
    }

    private init() {
        load()
    }

    func recordCompletion(of item: DownloadItem) {
        let record = HistoryRecord(
            sourceURL: item.sourceURL,
            pageURL: item.pageURL ?? item.options.refererURL ?? item.sourceURL,
            mediaURL: item.mediaURL ?? item.sourceURL,
            title: item.title,
            uploader: item.uploader,
            hostLabel: item.hostLabel,
            durationSeconds: item.durationSeconds,
            thumbnailURL: item.thumbnailURL,
            outputFilePath: item.outputFileURL?.path,
            qualityLabel: item.options.quality.shortLabel
        )
        // Remove previous record for same URL to keep latest at top
        records.removeAll { $0.sourceURL.absoluteString == item.sourceURL.absoluteString }
        records.insert(record, at: 0)
        if records.count > 500 {
            records = Array(records.prefix(500))
        }
        save()
    }

    func contains(url: URL) -> Bool {
        let target = url.absoluteString
        return records.contains { $0.sourceURL.absoluteString == target }
    }

    func remove(_ record: HistoryRecord) {
        records.removeAll { $0.id == record.id }
        save()
    }

    func clearAll() {
        records.removeAll()
        save()
    }

    func mergeRecords(_ incoming: [HistoryRecord]) {
        var existingByURL = Dictionary(
            records.map { ($0.sourceURL.absoluteString, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for rec in incoming {
            let key = rec.sourceURL.absoluteString
            if let current = existingByURL[key] {
                if rec.completedAt > current.completedAt {
                    existingByURL[key] = rec
                }
            } else {
                existingByURL[key] = rec
            }
        }
        records = existingByURL.values
            .sorted { $0.completedAt > $1.completedAt }
            .prefix(500)
            .map { $0 }
        save()
    }

    private func load() {
        let fileURL = Self.historyFileURL
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([HistoryRecord].self, from: data) else {
            return
        }
        self.records = decoded
    }

    private func save() {
        let fileURL = Self.historyFileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(records)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Non-fatal persistence error
        }
    }
}
