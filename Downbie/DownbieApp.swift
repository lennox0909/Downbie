import AppKit
import Darwin
import Foundation
import SwiftUI

final class LogManager: @unchecked Sendable {
    static let shared = LogManager()

    static var logsDirectoryURL: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Logs/Downbie", isDirectory: true)
    }

    static var crashLogsDirectoryURL: URL {
        logsDirectoryURL.appendingPathComponent("Crashes", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "com.leno.Downbie.LogManager", qos: .utility)
    private let configLock = NSLock()
    private var enabled: Bool = true
    private var minimumLevel: LogLevel = .debug
    private var crashLogsEnabled: Bool = true
    private var handlersInstalled = false

    private let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()

    private let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()

    private init() {
        try? FileManager.default.createDirectory(at: Self.logsDirectoryURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.crashLogsDirectoryURL, withIntermediateDirectories: true)
        pruneOldLogs()
    }

    func configure(enabled: Bool, level: LogLevel, crashLogsEnabled: Bool) {
        configLock.lock()
        self.enabled = enabled
        self.minimumLevel = level
        self.crashLogsEnabled = crashLogsEnabled
        configLock.unlock()

        if crashLogsEnabled {
            installCrashHandlers()
        }
    }

    func verbose(_ message: String, category: String = "App") {
        log(.verbose, category: category, message)
    }

    func debug(_ message: String, category: String = "App") {
        log(.debug, category: category, message)
    }

    func warning(_ message: String, category: String = "App") {
        log(.warning, category: category, message)
    }

    func error(_ message: String, category: String = "App") {
        log(.error, category: category, message)
    }

    func log(_ level: LogLevel, category: String = "App", _ message: String) {
        configLock.lock()
        let isEnabled = self.enabled
        let minSeverity = self.minimumLevel.severity
        configLock.unlock()

        guard isEnabled, level.severity >= minSeverity else { return }

        let now = Date()
        queue.async { [weak self] in
            guard let self else { return }
            let timestamp = self.dateFormatter.string(from: now)
            let line = "[\(timestamp)] [\(level.fileTag)] [\(category)] \(message)\n"
            let fileURL = Self.logsDirectoryURL.appendingPathComponent("downbie-\(self.dayFormatter.string(from: now)).log")

            try? FileManager.default.createDirectory(at: Self.logsDirectoryURL, withIntermediateDirectories: true)
            if let data = line.data(using: .utf8) {
                if FileManager.default.fileExists(atPath: fileURL.path),
                   let handle = try? FileHandle(forWritingTo: fileURL) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                } else {
                    try? data.write(to: fileURL, options: .atomic)
                }
            }
        }
    }

    func currentLogFileURL() -> URL {
        Self.logsDirectoryURL.appendingPathComponent("downbie-\(dayFormatter.string(from: Date())).log")
    }

    func openLogsFolder() {
        try? FileManager.default.createDirectory(at: Self.logsDirectoryURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.logsDirectoryURL)
    }

    func openCrashLogsFolder() {
        try? FileManager.default.createDirectory(at: Self.crashLogsDirectoryURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.crashLogsDirectoryURL)
    }

    func crashLogCount() -> Int {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: Self.crashLogsDirectoryURL,
            includingPropertiesForKeys: nil
        )) ?? []
        return contents.filter { $0.pathExtension.lowercased() == "log" }.count
    }

    func clearAllLogs() {
        queue.sync {
            let fm = FileManager.default
            for dir in [Self.logsDirectoryURL, Self.crashLogsDirectoryURL] {
                if let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for item in items where item.pathExtension.lowercased() == "log" {
                        try? fm.removeItem(at: item)
                    }
                }
            }
        }
    }

    private func pruneOldLogs(keepDays: Int = 7) {
        queue.async {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(
                at: Self.logsDirectoryURL,
                includingPropertiesForKeys: [.contentModificationDateKey]
            ) else { return }

            let cutoff = Date().addingTimeInterval(TimeInterval(-keepDays * 86_400))
            for file in files where file.pathExtension.lowercased() == "log" {
                if let modDate = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   modDate < cutoff {
                    try? fm.removeItem(at: file)
                }
            }
        }
    }

    func installCrashHandlers() {
        configLock.lock()
        guard !handlersInstalled else {
            configLock.unlock()
            return
        }
        handlersInstalled = true
        configLock.unlock()

        try? FileManager.default.createDirectory(at: Self.crashLogsDirectoryURL, withIntermediateDirectories: true)
        let dirPath = Self.crashLogsDirectoryURL.path
        DownbieCrashStorage.crashDirectoryCString = strdup(dirPath)

        NSSetUncaughtExceptionHandler { exception in
            LogManager.shared.writeExceptionCrashLog(exception)
        }

        let handledSignals: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE]
        for sig in handledSignals {
            signal(sig) { code in
                DownbieCrashStorage.writeSignalCrashLog(code)
                signal(code, SIG_DFL)
                raise(code)
            }
        }
    }

    private func writeExceptionCrashLog(_ exception: NSException) {
        configLock.lock()
        let allowed = self.crashLogsEnabled
        configLock.unlock()
        guard allowed else { return }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let timestamp = dateFormatter.string(from: Date())
        let stack = exception.callStackSymbols.joined(separator: "\n")

        let report = """
        === Downbie Uncaught NSException Crash Report ===
        Time: \(timestamp)
        App Version: \(version) (\(build))
        macOS: \(os)
        Exception: \(exception.name.rawValue)
        Reason: \(exception.reason ?? "N/A")
        UserInfo: \(String(describing: exception.userInfo))

        Call Stack:
        \(stack)
        """

        let fileName = "crash-exception-\(Int(Date().timeIntervalSince1970)).log"
        let fileURL = Self.crashLogsDirectoryURL.appendingPathComponent(fileName)
        try? FileManager.default.createDirectory(at: Self.crashLogsDirectoryURL, withIntermediateDirectories: true)
        try? report.write(to: fileURL, atomically: true, encoding: .utf8)
    }
}

private enum DownbieCrashStorage {
    nonisolated(unsafe) static var crashDirectoryCString: UnsafeMutablePointer<CChar>?

    private static func appendBytes(_ dst: inout [CChar], index: inout Int, src: UnsafePointer<CChar>, maxLen: Int) {
        var i = 0
        while i < maxLen && src[i] != 0 && index < dst.count - 1 {
            dst[index] = src[i]
            index += 1
            i += 1
        }
    }

    private static func appendLiteral(_ dst: inout [CChar], index: inout Int, _ text: StaticString) {
        text.withUTF8Buffer { buf in
            for byte in buf where index < dst.count - 1 {
                dst[index] = CChar(bitPattern: byte)
                index += 1
            }
        }
    }

    private static func appendInt(_ dst: inout [CChar], index: inout Int, _ value: Int64) {
        var v = value
        if v < 0 {
            if index < dst.count - 1 {
                dst[index] = 45 // '-'
                index += 1
            }
            v = -v
        }
        var digits = [CChar](repeating: 0, count: 24)
        var dCount = 0
        if v == 0 {
            digits[0] = 48 // '0'
            dCount = 1
        } else {
            while v > 0 && dCount < digits.count {
                digits[dCount] = CChar(48 + (v % 10))
                v /= 10
                dCount += 1
            }
        }
        while dCount > 0 && index < dst.count - 1 {
            dCount -= 1
            dst[index] = digits[dCount]
            index += 1
        }
    }

    static func writeSignalCrashLog(_ signalCode: Int32) {
        guard let dir = crashDirectoryCString else { return }
        var pathBuffer = [CChar](repeating: 0, count: 1024)
        let epoch = Int64(time(nil))

        var pIdx = 0
        appendBytes(&pathBuffer, index: &pIdx, src: dir, maxLen: 900)
        appendLiteral(&pathBuffer, index: &pIdx, "/crash-signal-")
        appendInt(&pathBuffer, index: &pIdx, epoch)
        appendLiteral(&pathBuffer, index: &pIdx, ".log")
        pathBuffer[pIdx] = 0

        let fd = open(&pathBuffer, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { return }

        var bodyBuffer = [CChar](repeating: 0, count: 512)
        let name: StaticString = {
            switch signalCode {
            case SIGABRT: return "SIGABRT"
            case SIGSEGV: return "SIGSEGV"
            case SIGBUS: return "SIGBUS"
            case SIGILL: return "SIGILL"
            case SIGTRAP: return "SIGTRAP"
            case SIGFPE: return "SIGFPE"
            default: return "UNKNOWN"
            }
        }()

        var bIdx = 0
        appendLiteral(&bodyBuffer, index: &bIdx, "=== Downbie Fatal Signal Crash Report ===\nEpoch: ")
        appendInt(&bodyBuffer, index: &bIdx, epoch)
        appendLiteral(&bodyBuffer, index: &bIdx, "\nSignal: ")
        appendInt(&bodyBuffer, index: &bIdx, Int64(signalCode))
        appendLiteral(&bodyBuffer, index: &bIdx, " (")
        appendLiteral(&bodyBuffer, index: &bIdx, name)
        appendLiteral(&bodyBuffer, index: &bIdx, ")\n")

        if bIdx > 0 {
            _ = write(fd, &bodyBuffer, bIdx)
        }
        close(fd)
    }
}

struct UGEWindowRequest: Hashable, Codable, Sendable {
    let id: UUID
    let initialURL: String?

    init(id: UUID = UUID(), initialURL: String? = nil) {
        self.id = id
        self.initialURL = initialURL
    }
}

final class DownbieAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let iconImage = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = iconImage
        }

        let settings = AppSettings.shared
        let logManager = LogManager.shared
        logManager.configure(
            enabled: settings.enableLogging,
            level: settings.logLevel,
            crashLogsEnabled: settings.enableCrashLogs
        )
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        logManager.debug("Downbie launched (v\(version) build \(build), \(ProcessInfo.processInfo.operatingSystemVersionString))", category: "Lifecycle")

        if settings.enableMCPServer {
            LocalMCPServer.shared.start(port: UInt16(clamping: settings.mcpPort))
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            DownloadManager.shared.enqueue(urls: urls)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        LogManager.shared.debug("Downbie terminating cleanly", category: "Lifecycle")
        LocalMCPServer.shared.stop()
        DownloadManager.shared.prepareForTermination()
    }
}

@main
struct DownbieApp: App {
    @NSApplicationDelegateAdaptor(DownbieAppDelegate.self) private var appDelegate

    @State private var manager = DownloadManager.shared
    @State private var settings = AppSettings.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Downbie", id: "main") {
            ContentView(manager: manager, settings: settings)
        }
        .defaultSize(width: 820, height: 540)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新增下載網址…") {
                    NotificationCenter.default.post(name: .downbieOpenAddSheet, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("貼上網址並下載") {
                    manager.enqueueFromPasteboard()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Divider()

                Button("開啟新 UGE 瀏覽器視窗") {
                    UGEWindowCoordinator.shared.open(using: openWindow)
                }
                .keyboardShortcut("b", modifiers: .command)
            }
        }

        WindowGroup("使用者引導提取（UGE）", id: "uge-browser", for: UGEWindowRequest.self) { $request in
            UGEBrowserView(manager: manager, initialURL: request?.initialURL)
        }
        .defaultSize(width: 1080, height: 680)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        MenuBarExtra(isInserted: $settings.showInMenuBar) {
            MenuBarView(manager: manager, settings: settings)
        } label: {
            if manager.activeCount > 0 {
                Label("\(Int(manager.overallProgress * 100))%", systemImage: "arrow.down.circle.fill")
            } else {
                Label("Downbie", systemImage: "arrow.down.circle")
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(manager: manager, settings: settings)
        }
    }
}
