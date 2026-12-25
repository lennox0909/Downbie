import AppKit
import Foundation
import Observation
import UserNotifications

@MainActor
@Observable
final class DownloadManager {
    static let shared = DownloadManager()

    let settings = AppSettings.shared
    let history = HistoryStore.shared
    private let engine = DownloadEngine()

    var items: [DownloadItem] = []
    var toolStatus = ToolEnvironmentStatus()
    var isRefreshingTools = false
    var statusNotice: String?

    private var runningIDs: Set<UUID> = []
    private var isTerminating = false

    private static var queueFileURL: URL {
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Downbie", isDirectory: true)
            .appendingPathComponent("queue.json")
    }

    var activeCount: Int {
        items.filter { $0.status.isActive }.count
    }

    var completedCount: Int {
        items.filter { $0.status == .completed }.count
    }

    var overallProgress: Double {
        let active = items.filter { $0.status.isActive }
        guard !active.isEmpty else { return 0 }
        let sum = active.reduce(0.0) { $0 + $1.progress }
        return sum / Double(active.count)
    }

    private init() {
        let resumedCount = restoreQueue()
        Task {
            await refreshTools()
            if resumedCount > 0 {
                showNotice("已自動續傳 \(resumedCount) 個未完成的下載任務")
                processQueue()
            }
        }
    }

    func prepareForTermination() {
        isTerminating = true
        saveQueue()
        engine.terminateAllSync()
    }

    private func saveQueue() {
        let snapshots = items.map { $0.makeSnapshot() }
        let fileURL = Self.queueFileURL
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshots)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Non-fatal persistence error
        }
    }

    @discardableResult
    private func restoreQueue() -> Int {
        let fileURL = Self.queueFileURL
        guard let data = try? Data(contentsOf: fileURL),
              let snapshots = try? JSONDecoder().decode([DownloadItemSnapshot].self, from: data) else {
            return 0
        }

        var resumedCount = 0
        var restored: [DownloadItem] = []
        for snapshot in snapshots {
            let item = DownloadItem(snapshot: snapshot)
            if item.status.isActive {
                item.status = .queued
                item.speedText = ""
                item.etaText = ""
                resumedCount += 1
            }
            restored.append(item)
        }
        self.items = restored
        return resumedCount
    }

    func refreshTools() async {
        isRefreshingTools = true
        let status = await ToolLocator.inspectEnvironment(
            customYtDlp: settings.customYtDlpPath,
            customFFmpeg: settings.customFFmpegPath
        )
        self.toolStatus = status
        self.isRefreshingTools = false
    }

    @discardableResult
    func enqueue(text: String, customOptions: DownloadOptions? = nil) -> Int {
        let urls = Self.extractURLs(from: text)
        return enqueue(urls: urls, customOptions: customOptions)
    }

    @discardableResult
    func enqueueFromPasteboard() -> Int {
        let pb = NSPasteboard.general
        var candidates: [URL] = []

        if let urlString = pb.string(forType: .URL), let url = URL(string: urlString) {
            candidates.append(url)
        }
        if let text = pb.string(forType: .string) {
            candidates.append(contentsOf: Self.extractURLs(from: text))
        }

        let unique = Self.deduplicate(candidates)
        if unique.isEmpty {
            showNotice("剪貼簿中沒有偵測到有效網址")
            return 0
        }
        return enqueue(urls: unique)
    }

    @discardableResult
    func enqueue(urls: [URL], customOptions: DownloadOptions? = nil) -> Int {
        var parsedEntries: [(url: URL, title: String?)] = []
        var seen = Set<String>()

        for rawURL in urls {
            guard let parsed = Self.parseIncomingURL(rawURL) else { continue }
            if seen.insert(parsed.url.absoluteString).inserted {
                parsedEntries.append(parsed)
            }
        }
        guard !parsedEntries.isEmpty else { return 0 }

        var duplicateCount = 0
        for entry in parsedEntries {
            if history.contains(url: entry.url) {
                duplicateCount += 1
            }
            var options = customOptions ?? settings.makeCurrentOptions()
            if (options.suggestedTitle == nil || options.suggestedTitle?.isEmpty == true),
               let title = entry.title, !title.isEmpty {
                options.suggestedTitle = title
            }
            let item = DownloadItem(sourceURL: entry.url, options: options)
            items.insert(item, at: 0)
        }

        saveQueue()
        if duplicateCount > 0 {
            showNotice("已加入 \(parsedEntries.count) 個任務（其中 \(duplicateCount) 個曾下載過）")
        } else {
            showNotice("已加入 \(parsedEntries.count) 個下載任務")
        }
        processQueue()
        return parsedEntries.count
    }

    func cancel(_ item: DownloadItem) {
        item.status = .cancelled
        item.speedText = ""
        item.etaText = ""
        runningIDs.remove(item.id)
        saveQueue()
        Task {
            await engine.cancel(id: item.id)
        }
        processQueue()
    }

    func retry(_ item: DownloadItem) {
        item.status = .queued
        item.progress = 0
        item.speedText = ""
        item.etaText = ""
        item.detailMessage = ""
        saveQueue()
        processQueue()
    }

    func remove(_ item: DownloadItem) {
        if item.status.isActive {
            cancel(item)
        }
        items.removeAll { $0.id == item.id }
        saveQueue()
    }

    func clearFinished() {
        items.removeAll { !$0.status.isActive }
        saveQueue()
    }

    func revealInFinder(_ item: DownloadItem) {
        if let fileURL = item.outputFileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(item.options.outputDirectory)
        }
    }

    func openOutputFile(_ item: DownloadItem) {
        guard let fileURL = item.outputFileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            revealInFinder(item)
            return
        }
        NSWorkspace.shared.open(fileURL)
    }

    func openDownloadFolder() {
        let dir = settings.outputDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func triggerQueueProcessing() {
        processQueue()
    }

    private func processQueue() {
        let limit = max(1, settings.maxConcurrentDownloads)
        while runningIDs.count < limit {
            guard let next = items.last(where: { $0.status == .queued && !runningIDs.contains($0.id) }) else {
                break
            }
            start(next)
        }
    }

    private func start(_ item: DownloadItem) {
        runningIDs.insert(item.id)

        Task {
            if !toolStatus.isReadyForDownload {
                await refreshTools()
            }

            guard let ytDlpPath = toolStatus.ytDlp.path else {
                item.status = .failed(DownloadEngineError.missingYtDlp.localizedDescription)
                runningIDs.remove(item.id)
                processQueue()
                return
            }

            let ffmpegPath = toolStatus.ffmpeg.path
            let aria2cPath = toolStatus.aria2c.path
            let itemID = item.id
            let sourceURL = item.sourceURL
            var options = item.options

            // Ensure RAM Disk is mounted if user enabled RAM Disk temp storage
            if settings.enableRAMDisk {
                if let tempDir = RAMDiskManager.shared.activeTempDirectoryIfAvailable() {
                    options.tempDirectory = tempDir
                } else if await RAMDiskManager.shared.mount(sizeGB: settings.ramDiskSizeGB) {
                    options.tempDirectory = RAMDiskManager.shared.activeTempDirectoryIfAvailable()
                }
                item.options.tempDirectory = options.tempDirectory
            }

            do {
                let outputURL = try await engine.executeDownload(
                    id: itemID,
                    url: sourceURL,
                    options: options,
                    ytDlpPath: ytDlpPath,
                    ffmpegPath: ffmpegPath,
                    aria2cPath: aria2cPath
                ) { [weak item] event in
                    Task { @MainActor in
                        guard let item else { return }
                        switch event {
                        case .stageChanged(let status):
                            if item.status != .cancelled && !self.isTerminating && item.status != status {
                                item.status = status
                                self.saveQueue()
                            }
                        case .metadataLoaded(let metadata):
                            if let title = metadata.title, !title.isEmpty {
                                item.title = title
                            }
                            item.uploader = metadata.uploader
                            item.durationSeconds = metadata.duration
                            item.thumbnailURL = metadata.thumbnailURL
                            item.extractorName = metadata.extractor
                            if item.options.refererURL == nil, let webpageURL = metadata.webpageURL {
                                item.pageURL = webpageURL
                            }
                            if let mediaURL = metadata.mediaURL {
                                item.mediaURL = mediaURL
                            }
                            self.saveQueue()
                        case .progress(let fraction, let speed, let eta):
                            item.progress = fraction
                            item.speedText = speed
                            item.etaText = eta
                        case .detail(let message):
                            item.detailMessage = message
                        case .outputFile(let fileURL):
                            item.outputFileURL = fileURL
                            self.saveQueue()
                        }
                    }
                }

                if item.status != .cancelled && !isTerminating {
                    item.outputFileURL = outputURL ?? item.outputFileURL
                    item.progress = 1.0
                    item.speedText = ""
                    item.etaText = ""
                    item.status = .completed
                    history.recordCompletion(of: item)
                    saveQueue()
                    handleCompletionIntegrations(for: item)
                }
            } catch DownloadEngineError.cancelled {
                if !isTerminating {
                    item.status = .cancelled
                    saveQueue()
                }
            } catch {
                if item.status != .cancelled && !isTerminating {
                    item.status = .failed(error.localizedDescription)
                    saveQueue()
                }
            }

            runningIDs.remove(itemID)
            if !isTerminating {
                processQueue()
            }
        }
    }

    private func showNotice(_ message: String) {
        statusNotice = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if statusNotice == message {
                statusNotice = nil
            }
        }
    }

    static func extractURLs(from text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = detector.matches(in: text, options: [], range: range)
        return matches.compactMap { $0.url }.filter { url in
            guard let scheme = url.scheme?.lowercased() else { return false }
            return scheme == "http" || scheme == "https" || scheme == "downbie"
        }
    }

    static func findPermuteAppURL() -> URL? {
        let candidates = [
            "/Applications/Permute 3.app",
            "/Applications/Permute.app"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.charliemonroe.Permute-3")
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.charliemonroe.Permute")
    }

    private func handleCompletionIntegrations(for item: DownloadItem) {
        if settings.notifyOnComplete {
            sendCompletionNotification(title: item.title)
        }

        if settings.handoffToPermute,
           let fileURL = item.outputFileURL,
           FileManager.default.fileExists(atPath: fileURL.path),
           let permuteURL = Self.findPermuteAppURL() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.open([fileURL], withApplicationAt: permuteURL, configuration: config)
        }
    }

    private func sendCompletionNotification(title: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Downbie 下載完成"
            content.body = title
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }

    static func parseIncomingURL(_ url: URL) -> (url: URL, title: String?)? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "http" || scheme == "https" {
            return (url, nil)
        }
        // Support downbie://download?url=https://...&title=...
        if scheme == "downbie" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let raw = components?.queryItems?.first(where: { $0.name == "url" })?.value,
               let target = URL(string: raw) {
                let title = components?.queryItems?.first(where: { $0.name == "title" })?.value
                return (target, title)
            }
        }
        return nil
    }

    static func normalizeIncomingURL(_ url: URL) -> URL? {
        parseIncomingURL(url)?.url
    }

    private static func deduplicate(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.absoluteString).inserted }
    }
}
