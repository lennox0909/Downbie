import Foundation
import Observation

enum DownloadStatus: Equatable, Codable, Sendable {
    case queued
    case fetchingMetadata
    case downloading
    case postprocessing
    case completed
    case failed(String)
    case cancelled

    var isActive: Bool {
        switch self {
        case .queued, .fetchingMetadata, .downloading, .postprocessing:
            return true
        case .completed, .failed, .cancelled:
            return false
        }
    }

    var displayLabel: String {
        switch self {
        case .queued: return "排隊中"
        case .fetchingMetadata: return "解析影片資訊…"
        case .downloading: return "下載中"
        case .postprocessing: return "FFmpeg 後製處理中…"
        case .completed: return "已完成"
        case .failed: return "失敗"
        case .cancelled: return "已取消"
        }
    }
}

struct DownloadItemSnapshot: Codable, Sendable {
    let id: UUID
    let sourceURL: URL
    let pageURL: URL?
    let mediaURL: URL?
    let createdAt: Date
    let options: DownloadOptions
    let title: String
    let uploader: String?
    let durationSeconds: Double?
    let thumbnailURL: URL?
    let extractorName: String?
    let status: DownloadStatus
    let progress: Double
    let outputFileURL: URL?
}

@MainActor
@Observable
final class DownloadItem: Identifiable {
    let id: UUID
    let sourceURL: URL
    var pageURL: URL?
    var mediaURL: URL?
    let createdAt: Date
    var options: DownloadOptions

    var title: String
    var uploader: String?
    var durationSeconds: Double?
    var thumbnailURL: URL?
    var extractorName: String?

    var status: DownloadStatus = .queued
    var progress: Double = 0
    var speedText: String = ""
    var etaText: String = ""
    var detailMessage: String = ""
    var outputFileURL: URL?

    init(
        id: UUID = UUID(),
        sourceURL: URL,
        options: DownloadOptions,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.pageURL = options.refererURL ?? sourceURL
        self.mediaURL = sourceURL
        self.options = options
        self.createdAt = createdAt
        if let suggested = options.suggestedTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !suggested.isEmpty {
            self.title = suggested
        } else {
            self.title = sourceURL.absoluteString
        }
    }

    init(snapshot: DownloadItemSnapshot) {
        self.id = snapshot.id
        self.sourceURL = snapshot.sourceURL
        self.pageURL = snapshot.pageURL ?? snapshot.options.refererURL ?? snapshot.sourceURL
        self.mediaURL = snapshot.mediaURL ?? snapshot.sourceURL
        self.createdAt = snapshot.createdAt
        self.options = snapshot.options
        self.title = snapshot.title
        self.uploader = snapshot.uploader
        self.durationSeconds = snapshot.durationSeconds
        self.thumbnailURL = snapshot.thumbnailURL
        self.extractorName = snapshot.extractorName
        self.status = snapshot.status
        self.progress = snapshot.progress
        self.outputFileURL = snapshot.outputFileURL
    }

    func makeSnapshot() -> DownloadItemSnapshot {
        DownloadItemSnapshot(
            id: id,
            sourceURL: sourceURL,
            pageURL: pageURL,
            mediaURL: mediaURL,
            createdAt: createdAt,
            options: options,
            title: title,
            uploader: uploader,
            durationSeconds: durationSeconds,
            thumbnailURL: thumbnailURL,
            extractorName: extractorName,
            status: status,
            progress: progress,
            outputFileURL: outputFileURL
        )
    }

    var hostLabel: String {
        if let extractorName, !extractorName.isEmpty {
            return extractorName
        }
        return sourceURL.host?.replacingOccurrences(of: "www.", with: "") ?? "Web"
    }

    var formattedDuration: String? {
        guard let durationSeconds, durationSeconds > 0 else { return nil }
        let total = Int(durationSeconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%d:%02d", minutes, seconds)
        }
    }
}
