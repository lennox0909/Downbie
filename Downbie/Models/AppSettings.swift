import Foundation
import Observation

enum LogLevel: String, CaseIterable, Identifiable, Codable, Sendable {
    case verbose = "verbose"
    case debug = "debug"
    case warning = "warning"
    case error = "error"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .verbose: return "詳細"
        case .debug: return "除錯"
        case .warning: return "警告"
        case .error: return "錯誤"
        }
    }

    var severity: Int {
        switch self {
        case .verbose: return 0
        case .debug: return 1
        case .warning: return 2
        case .error: return 3
        }
    }

    var fileTag: String {
        rawValue.uppercased()
    }
}

@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    var outputDirectoryPath: String {
        didSet { defaults.set(outputDirectoryPath, forKey: Keys.outputDirectoryPath) }
    }

    var customYtDlpPath: String {
        didSet { defaults.set(customYtDlpPath, forKey: Keys.customYtDlpPath) }
    }

    var customFFmpegPath: String {
        didSet { defaults.set(customFFmpegPath, forKey: Keys.customFFmpegPath) }
    }

    var maxConcurrentDownloads: Int {
        didSet { defaults.set(maxConcurrentDownloads, forKey: Keys.maxConcurrentDownloads) }
    }

    var defaultQuality: QualityPreset {
        didSet { defaults.set(defaultQuality.rawValue, forKey: Keys.defaultQuality) }
    }

    var defaultAudioFormat: AudioFormat {
        didSet { defaults.set(defaultAudioFormat.rawValue, forKey: Keys.defaultAudioFormat) }
    }

    var defaultSubtitleMode: SubtitleMode {
        didSet { defaults.set(defaultSubtitleMode.rawValue, forKey: Keys.defaultSubtitleMode) }
    }

    var subtitleLanguages: String {
        didSet { defaults.set(subtitleLanguages, forKey: Keys.subtitleLanguages) }
    }

    var defaultPostprocess: PostprocessMode {
        didSet { defaults.set(defaultPostprocess.rawValue, forKey: Keys.defaultPostprocess) }
    }

    var showInMenuBar: Bool {
        didSet { defaults.set(showInMenuBar, forKey: Keys.showInMenuBar) }
    }

    var enablePostprocessScript: Bool {
        didSet { defaults.set(enablePostprocessScript, forKey: Keys.enablePostprocessScript) }
    }

    var postprocessScriptPath: String {
        didSet { defaults.set(postprocessScriptPath, forKey: Keys.postprocessScriptPath) }
    }

    var enableMCPServer: Bool {
        didSet { defaults.set(enableMCPServer, forKey: Keys.enableMCPServer) }
    }

    var mcpPort: Int {
        didSet { defaults.set(mcpPort, forKey: Keys.mcpPort) }
    }

    var notifyOnComplete: Bool {
        didSet { defaults.set(notifyOnComplete, forKey: Keys.notifyOnComplete) }
    }

    var handoffToPermute: Bool {
        didSet { defaults.set(handoffToPermute, forKey: Keys.handoffToPermute) }
    }

    // Memory & Disk I/O optimization
    var downloadBufferSizeMB: Int {
        didSet { defaults.set(downloadBufferSizeMB, forKey: Keys.downloadBufferSizeMB) }
    }

    var concurrentFragments: Int {
        didSet { defaults.set(concurrentFragments, forKey: Keys.concurrentFragments) }
    }

    var minimizeDiskMetadataWrites: Bool {
        didSet { defaults.set(minimizeDiskMetadataWrites, forKey: Keys.minimizeDiskMetadataWrites) }
    }

    var enableAria2Acceleration: Bool {
        didSet { defaults.set(enableAria2Acceleration, forKey: Keys.enableAria2Acceleration) }
    }

    var aria2Connections: Int {
        didSet { defaults.set(aria2Connections, forKey: Keys.aria2Connections) }
    }

    var ugeDefaultMuted: Bool {
        didSet { defaults.set(ugeDefaultMuted, forKey: Keys.ugeDefaultMuted) }
    }

    var allowMultipleUGEWindows: Bool {
        didSet { defaults.set(allowMultipleUGEWindows, forKey: Keys.allowMultipleUGEWindows) }
    }

    var maxUGEWindows: Int {
        didSet { defaults.set(maxUGEWindows, forKey: Keys.maxUGEWindows) }
    }

    var enableUGEAdBlocker: Bool {
        didSet { defaults.set(enableUGEAdBlocker, forKey: Keys.enableUGEAdBlocker) }
    }

    var enableUGEPopupBlocker: Bool {
        didSet { defaults.set(enableUGEPopupBlocker, forKey: Keys.enableUGEPopupBlocker) }
    }

    var askFilenameBeforeDownload: Bool {
        didSet { defaults.set(askFilenameBeforeDownload, forKey: Keys.askFilenameBeforeDownload) }
    }

    var enableYtDlpTool: Bool {
        didSet { defaults.set(enableYtDlpTool, forKey: Keys.enableYtDlpTool) }
    }

    var enableFFmpegTool: Bool {
        didSet { defaults.set(enableFFmpegTool, forKey: Keys.enableFFmpegTool) }
    }

    var enableAria2cTool: Bool {
        didSet { defaults.set(enableAria2cTool, forKey: Keys.enableAria2cTool) }
    }

    var enableLogging: Bool {
        didSet {
            defaults.set(enableLogging, forKey: Keys.enableLogging)
            LogManager.shared.configure(enabled: enableLogging, level: logLevel, crashLogsEnabled: enableCrashLogs)
        }
    }

    var logLevel: LogLevel {
        didSet {
            defaults.set(logLevel.rawValue, forKey: Keys.logLevel)
            LogManager.shared.configure(enabled: enableLogging, level: logLevel, crashLogsEnabled: enableCrashLogs)
        }
    }

    var enableCrashLogs: Bool {
        didSet {
            defaults.set(enableCrashLogs, forKey: Keys.enableCrashLogs)
            LogManager.shared.configure(enabled: enableLogging, level: logLevel, crashLogsEnabled: enableCrashLogs)
        }
    }

    var outputDirectoryURL: URL {
        URL(fileURLWithPath: (outputDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    func makeCurrentOptions() -> DownloadOptions {
        let trimmedScript = postprocessScriptPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeScript = (enablePostprocessScript && !trimmedScript.isEmpty)
            ? (trimmedScript as NSString).expandingTildeInPath
            : nil

        return DownloadOptions(
            quality: defaultQuality,
            audioFormat: defaultAudioFormat,
            subtitleMode: defaultSubtitleMode,
            subtitleLanguages: subtitleLanguages,
            postprocess: defaultPostprocess,
            outputDirectory: outputDirectoryURL,
            postprocessScriptPath: activeScript,
            bufferSizeMB: downloadBufferSizeMB,
            concurrentFragments: concurrentFragments,
            minimizeDiskMetadataWrites: minimizeDiskMetadataWrites,
            enableAria2Acceleration: enableAria2Acceleration,
            aria2Connections: aria2Connections
        )
    }

    private enum Keys {
        static let outputDirectoryPath = "downbie.outputDirectoryPath"
        static let customYtDlpPath = "downbie.customYtDlpPath"
        static let customFFmpegPath = "downbie.customFFmpegPath"
        static let maxConcurrentDownloads = "downbie.maxConcurrentDownloads"
        static let defaultQuality = "downbie.defaultQuality"
        static let defaultAudioFormat = "downbie.defaultAudioFormat"
        static let defaultSubtitleMode = "downbie.defaultSubtitleMode"
        static let subtitleLanguages = "downbie.subtitleLanguages"
        static let defaultPostprocess = "downbie.defaultPostprocess"
        static let showInMenuBar = "downbie.showInMenuBar"
        static let enablePostprocessScript = "downbie.enablePostprocessScript"
        static let postprocessScriptPath = "downbie.postprocessScriptPath"
        static let enableMCPServer = "downbie.enableMCPServer"
        static let mcpPort = "downbie.mcpPort"
        static let notifyOnComplete = "downbie.notifyOnComplete"
        static let handoffToPermute = "downbie.handoffToPermute"
        static let downloadBufferSizeMB = "downbie.downloadBufferSizeMB"
        static let concurrentFragments = "downbie.concurrentFragments"
        static let minimizeDiskMetadataWrites = "downbie.minimizeDiskMetadataWrites"
        static let enableAria2Acceleration = "downbie.enableAria2Acceleration"
        static let aria2Connections = "downbie.aria2Connections"
        static let ugeDefaultMuted = "downbie.ugeDefaultMuted"
        static let allowMultipleUGEWindows = "downbie.allowMultipleUGEWindows"
        static let maxUGEWindows = "downbie.maxUGEWindows"
        static let enableUGEAdBlocker = "downbie.enableUGEAdBlocker"
        static let enableUGEPopupBlocker = "downbie.enableUGEPopupBlocker"
        static let askFilenameBeforeDownload = "downbie.askFilenameBeforeDownload"
        static let enableYtDlpTool = "downbie.enableYtDlpTool"
        static let enableFFmpegTool = "downbie.enableFFmpegTool"
        static let enableAria2cTool = "downbie.enableAria2cTool"
        static let enableLogging = "downbie.enableLogging"
        static let logLevel = "downbie.logLevel"
        static let enableCrashLogs = "downbie.enableCrashLogs"
    }

    private init() {
        let defaultDownloads = FileManager.default
            .urls(for: .downloadsDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Downbie", isDirectory: true)
            .path ?? "~/Downloads/Downbie"

        self.outputDirectoryPath = defaults.string(forKey: Keys.outputDirectoryPath) ?? defaultDownloads
        self.customYtDlpPath = defaults.string(forKey: Keys.customYtDlpPath) ?? ""
        self.customFFmpegPath = defaults.string(forKey: Keys.customFFmpegPath) ?? ""

        let savedConcurrency = defaults.integer(forKey: Keys.maxConcurrentDownloads)
        self.maxConcurrentDownloads = savedConcurrency > 0 ? savedConcurrency : 3

        self.defaultQuality = defaults.string(forKey: Keys.defaultQuality)
            .flatMap(QualityPreset.init(rawValue:)) ?? .best

        self.defaultAudioFormat = defaults.string(forKey: Keys.defaultAudioFormat)
            .flatMap(AudioFormat.init(rawValue:)) ?? .mp3

        self.defaultSubtitleMode = defaults.string(forKey: Keys.defaultSubtitleMode)
            .flatMap(SubtitleMode.init(rawValue:)) ?? .none

        self.subtitleLanguages = defaults.string(forKey: Keys.subtitleLanguages) ?? "zh-Hant,zh-TW,zh,en"

        self.defaultPostprocess = defaults.string(forKey: Keys.defaultPostprocess)
            .flatMap(PostprocessMode.init(rawValue:)) ?? .remuxMP4

        if defaults.object(forKey: Keys.showInMenuBar) == nil {
            self.showInMenuBar = true
        } else {
            self.showInMenuBar = defaults.bool(forKey: Keys.showInMenuBar)
        }

        self.enablePostprocessScript = defaults.bool(forKey: Keys.enablePostprocessScript)
        self.postprocessScriptPath = defaults.string(forKey: Keys.postprocessScriptPath) ?? ""

        self.enableMCPServer = defaults.bool(forKey: Keys.enableMCPServer)
        let savedPort = defaults.integer(forKey: Keys.mcpPort)
        self.mcpPort = (1024...65535).contains(savedPort) ? savedPort : 41920

        if defaults.object(forKey: Keys.notifyOnComplete) == nil {
            self.notifyOnComplete = true
        } else {
            self.notifyOnComplete = defaults.bool(forKey: Keys.notifyOnComplete)
        }
        self.handoffToPermute = defaults.bool(forKey: Keys.handoffToPermute)

        let savedBufferMB = defaults.integer(forKey: Keys.downloadBufferSizeMB)
        self.downloadBufferSizeMB = savedBufferMB > 0 ? savedBufferMB : 16

        let savedFragments = defaults.integer(forKey: Keys.concurrentFragments)
        self.concurrentFragments = (1...16).contains(savedFragments) ? savedFragments : 4

        if defaults.object(forKey: Keys.minimizeDiskMetadataWrites) == nil {
            self.minimizeDiskMetadataWrites = true
        } else {
            self.minimizeDiskMetadataWrites = defaults.bool(forKey: Keys.minimizeDiskMetadataWrites)
        }

        if defaults.object(forKey: Keys.enableAria2Acceleration) == nil {
            self.enableAria2Acceleration = true
        } else {
            self.enableAria2Acceleration = defaults.bool(forKey: Keys.enableAria2Acceleration)
        }

        let savedAria2Conn = defaults.integer(forKey: Keys.aria2Connections)
        self.aria2Connections = (1...16).contains(savedAria2Conn) ? savedAria2Conn : 16

        self.ugeDefaultMuted = defaults.bool(forKey: Keys.ugeDefaultMuted)

        if defaults.object(forKey: Keys.allowMultipleUGEWindows) == nil {
            self.allowMultipleUGEWindows = true
        } else {
            self.allowMultipleUGEWindows = defaults.bool(forKey: Keys.allowMultipleUGEWindows)
        }

        let savedMaxUGE = defaults.integer(forKey: Keys.maxUGEWindows)
        self.maxUGEWindows = (1...10).contains(savedMaxUGE) ? savedMaxUGE : 2

        if defaults.object(forKey: Keys.enableUGEAdBlocker) == nil {
            self.enableUGEAdBlocker = true
        } else {
            self.enableUGEAdBlocker = defaults.bool(forKey: Keys.enableUGEAdBlocker)
        }

        if defaults.object(forKey: Keys.enableUGEPopupBlocker) == nil {
            self.enableUGEPopupBlocker = true
        } else {
            self.enableUGEPopupBlocker = defaults.bool(forKey: Keys.enableUGEPopupBlocker)
        }

        if defaults.object(forKey: Keys.askFilenameBeforeDownload) == nil {
            self.askFilenameBeforeDownload = true
        } else {
            self.askFilenameBeforeDownload = defaults.bool(forKey: Keys.askFilenameBeforeDownload)
        }

        if defaults.object(forKey: Keys.enableYtDlpTool) == nil {
            self.enableYtDlpTool = true
        } else {
            self.enableYtDlpTool = defaults.bool(forKey: Keys.enableYtDlpTool)
        }

        if defaults.object(forKey: Keys.enableFFmpegTool) == nil {
            self.enableFFmpegTool = true
        } else {
            self.enableFFmpegTool = defaults.bool(forKey: Keys.enableFFmpegTool)
        }

        if defaults.object(forKey: Keys.enableAria2cTool) == nil {
            self.enableAria2cTool = true
        } else {
            self.enableAria2cTool = defaults.bool(forKey: Keys.enableAria2cTool)
        }

        if defaults.object(forKey: Keys.enableLogging) == nil {
            self.enableLogging = true
        } else {
            self.enableLogging = defaults.bool(forKey: Keys.enableLogging)
        }

        self.logLevel = defaults.string(forKey: Keys.logLevel)
            .flatMap(LogLevel.init(rawValue:)) ?? .debug

        if defaults.object(forKey: Keys.enableCrashLogs) == nil {
            self.enableCrashLogs = true
        } else {
            self.enableCrashLogs = defaults.bool(forKey: Keys.enableCrashLogs)
        }
    }
}
