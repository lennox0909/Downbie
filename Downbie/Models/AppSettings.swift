import Foundation
import Observation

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
    var enableRAMDisk: Bool {
        didSet { defaults.set(enableRAMDisk, forKey: Keys.enableRAMDisk) }
    }

    var ramDiskSizeGB: Int {
        didSet { defaults.set(ramDiskSizeGB, forKey: Keys.ramDiskSizeGB) }
    }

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

    var outputDirectoryURL: URL {
        URL(fileURLWithPath: (outputDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    func makeCurrentOptions() -> DownloadOptions {
        let trimmedScript = postprocessScriptPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeScript = (enablePostprocessScript && !trimmedScript.isEmpty)
            ? (trimmedScript as NSString).expandingTildeInPath
            : nil
        let ramTempDir = enableRAMDisk ? RAMDiskManager.shared.activeTempDirectoryIfAvailable() : nil

        return DownloadOptions(
            quality: defaultQuality,
            audioFormat: defaultAudioFormat,
            subtitleMode: defaultSubtitleMode,
            subtitleLanguages: subtitleLanguages,
            postprocess: defaultPostprocess,
            outputDirectory: outputDirectoryURL,
            postprocessScriptPath: activeScript,
            tempDirectory: ramTempDir,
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
        static let enableRAMDisk = "downbie.enableRAMDisk"
        static let ramDiskSizeGB = "downbie.ramDiskSizeGB"
        static let downloadBufferSizeMB = "downbie.downloadBufferSizeMB"
        static let concurrentFragments = "downbie.concurrentFragments"
        static let minimizeDiskMetadataWrites = "downbie.minimizeDiskMetadataWrites"
        static let enableAria2Acceleration = "downbie.enableAria2Acceleration"
        static let aria2Connections = "downbie.aria2Connections"
        static let ugeDefaultMuted = "downbie.ugeDefaultMuted"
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

        self.enableRAMDisk = defaults.bool(forKey: Keys.enableRAMDisk)

        let savedRAMGB = defaults.integer(forKey: Keys.ramDiskSizeGB)
        self.ramDiskSizeGB = savedRAMGB > 0 ? savedRAMGB : 4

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
    }
}
