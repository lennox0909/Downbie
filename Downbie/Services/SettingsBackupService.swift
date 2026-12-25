import Foundation

struct AppSettingsSnapshot: Codable, Sendable {
    let outputDirectoryPath: String
    let customYtDlpPath: String
    let customFFmpegPath: String
    let maxConcurrentDownloads: Int
    let defaultQuality: QualityPreset
    let defaultAudioFormat: AudioFormat
    let defaultSubtitleMode: SubtitleMode
    let subtitleLanguages: String
    let defaultPostprocess: PostprocessMode
    let showInMenuBar: Bool
    let enablePostprocessScript: Bool
    let postprocessScriptPath: String
    let enableMCPServer: Bool
    let mcpPort: Int
    let notifyOnComplete: Bool
    let handoffToPermute: Bool
    let enableRAMDisk: Bool?
    let ramDiskSizeGB: Int?
    let downloadBufferSizeMB: Int?
    let concurrentFragments: Int?
    let minimizeDiskMetadataWrites: Bool?
    let enableAria2Acceleration: Bool?
    let aria2Connections: Int?
    let ugeDefaultMuted: Bool?
}

struct DownbieBackupBundle: Codable, Sendable {
    let schemaVersion: Int
    let exportedAt: Date
    let settings: AppSettingsSnapshot
    let ugeDefaultHomepageURL: String
    let ugeBookmarks: [UGEBookmark]
    let historyRecords: [HistoryRecord]
}

@MainActor
enum SettingsBackupService {
    static func exportBackup(to fileURL: URL) throws {
        let settings = AppSettings.shared
        let bookmarks = UGEBookmarkStore.shared
        let history = HistoryStore.shared

        let snapshot = AppSettingsSnapshot(
            outputDirectoryPath: settings.outputDirectoryPath,
            customYtDlpPath: settings.customYtDlpPath,
            customFFmpegPath: settings.customFFmpegPath,
            maxConcurrentDownloads: settings.maxConcurrentDownloads,
            defaultQuality: settings.defaultQuality,
            defaultAudioFormat: settings.defaultAudioFormat,
            defaultSubtitleMode: settings.defaultSubtitleMode,
            subtitleLanguages: settings.subtitleLanguages,
            defaultPostprocess: settings.defaultPostprocess,
            showInMenuBar: settings.showInMenuBar,
            enablePostprocessScript: settings.enablePostprocessScript,
            postprocessScriptPath: settings.postprocessScriptPath,
            enableMCPServer: settings.enableMCPServer,
            mcpPort: settings.mcpPort,
            notifyOnComplete: settings.notifyOnComplete,
            handoffToPermute: settings.handoffToPermute,
            enableRAMDisk: settings.enableRAMDisk,
            ramDiskSizeGB: settings.ramDiskSizeGB,
            downloadBufferSizeMB: settings.downloadBufferSizeMB,
            concurrentFragments: settings.concurrentFragments,
            minimizeDiskMetadataWrites: settings.minimizeDiskMetadataWrites,
            enableAria2Acceleration: settings.enableAria2Acceleration,
            aria2Connections: settings.aria2Connections,
            ugeDefaultMuted: settings.ugeDefaultMuted
        )

        let bundle = DownbieBackupBundle(
            schemaVersion: 1,
            exportedAt: Date(),
            settings: snapshot,
            ugeDefaultHomepageURL: bookmarks.defaultHomepageURL,
            ugeBookmarks: bookmarks.bookmarks,
            historyRecords: history.records
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data = try encoder.encode(bundle)
        try data.write(to: fileURL, options: .atomic)
    }

    static func importBackup(from fileURL: URL) throws -> String {
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let bundle = try decoder.decode(DownbieBackupBundle.self, from: data)
        let s = bundle.settings
        let settings = AppSettings.shared

        settings.outputDirectoryPath = s.outputDirectoryPath
        settings.customYtDlpPath = s.customYtDlpPath
        settings.customFFmpegPath = s.customFFmpegPath
        settings.maxConcurrentDownloads = max(1, min(10, s.maxConcurrentDownloads))
        settings.defaultQuality = s.defaultQuality
        settings.defaultAudioFormat = s.defaultAudioFormat
        settings.defaultSubtitleMode = s.defaultSubtitleMode
        settings.subtitleLanguages = s.subtitleLanguages
        settings.defaultPostprocess = s.defaultPostprocess
        settings.showInMenuBar = s.showInMenuBar
        settings.enablePostprocessScript = s.enablePostprocessScript
        settings.postprocessScriptPath = s.postprocessScriptPath
        settings.enableMCPServer = s.enableMCPServer
        settings.mcpPort = (1024...65535).contains(s.mcpPort) ? s.mcpPort : 41920
        settings.notifyOnComplete = s.notifyOnComplete
        settings.handoffToPermute = s.handoffToPermute
        if let enableRAMDisk = s.enableRAMDisk { settings.enableRAMDisk = enableRAMDisk }
        if let ramDiskSizeGB = s.ramDiskSizeGB, ramDiskSizeGB > 0 { settings.ramDiskSizeGB = ramDiskSizeGB }
        if let downloadBufferSizeMB = s.downloadBufferSizeMB, downloadBufferSizeMB > 0 { settings.downloadBufferSizeMB = downloadBufferSizeMB }
        if let concurrentFragments = s.concurrentFragments, (1...16).contains(concurrentFragments) { settings.concurrentFragments = concurrentFragments }
        if let minimize = s.minimizeDiskMetadataWrites { settings.minimizeDiskMetadataWrites = minimize }
        if let enableAria2 = s.enableAria2Acceleration { settings.enableAria2Acceleration = enableAria2 }
        if let aria2Conn = s.aria2Connections, (1...16).contains(aria2Conn) { settings.aria2Connections = aria2Conn }
        if let ugeMuted = s.ugeDefaultMuted { settings.ugeDefaultMuted = ugeMuted }

        UGEBookmarkStore.shared.restore(
            bookmarks: bundle.ugeBookmarks,
            defaultHomepage: bundle.ugeDefaultHomepageURL
        )

        HistoryStore.shared.mergeRecords(bundle.historyRecords)

        // Sync MCP server state with restored preferences
        if settings.enableMCPServer {
            LocalMCPServer.shared.start(port: UInt16(clamping: settings.mcpPort))
        } else {
            LocalMCPServer.shared.stop()
        }

        Task {
            await DownloadManager.shared.refreshTools()
        }

        return "已成功匯入個人設定、\(bundle.ugeBookmarks.count) 個 UGE 書籤與 \(bundle.historyRecords.count) 筆歷史紀錄"
    }
}
