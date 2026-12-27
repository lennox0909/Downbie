import Foundation

enum CoreTool: String, CaseIterable, Identifiable, Sendable {
    case ytDlp = "yt-dlp"
    case ffmpeg = "ffmpeg"
    case aria2c = "aria2c"

    var id: String { rawValue }

    var displayName: String { rawValue }

    var brewFormula: String {
        switch self {
        case .ytDlp: return "yt-dlp"
        case .ffmpeg: return "ffmpeg"
        case .aria2c: return "aria2"
        }
    }

    var descriptionText: String {
        switch self {
        case .ytDlp: return "影片、音訊與多語言字幕解析下載核心"
        case .ffmpeg: return "影像合併、無損封裝 MP4 與 VideoToolbox 轉碼引擎"
        case .aria2c: return "單檔多連線分段加速下載工具"
        }
    }
}

enum ToolOperationState: Equatable, Sendable {
    case idle
    case working(String)
    case succeeded(String)
    case failed(String)

    var isWorking: Bool {
        if case .working = self { return true }
        return false
    }

    var message: String? {
        switch self {
        case .idle: return nil
        case .working(let text), .succeeded(let text), .failed(let text): return text
        }
    }
}

struct ToolInfo: Equatable, Sendable {
    let name: String
    let path: String?
    let version: String?

    var isAvailable: Bool {
        path != nil
    }
}

struct ToolEnvironmentStatus: Equatable, Sendable {
    var ytDlp: ToolInfo = ToolInfo(name: "yt-dlp", path: nil, version: nil)
    var ffmpeg: ToolInfo = ToolInfo(name: "ffmpeg", path: nil, version: nil)
    var aria2c: ToolInfo = ToolInfo(name: "aria2c", path: nil, version: nil)

    var isReadyForDownload: Bool {
        ytDlp.isAvailable
    }

    func info(for tool: CoreTool) -> ToolInfo {
        switch tool {
        case .ytDlp: return ytDlp
        case .ffmpeg: return ffmpeg
        case .aria2c: return aria2c
        }
    }
}

enum ToolLocator {
    static var managedBinDirectory: URL {
        let appSupport = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Downbie", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
    }

    private static var searchDirectories: [String] {
        [
            managedBinDirectory.path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            NSString(string: "~/.local/bin").expandingTildeInPath,
            NSString(string: "~/bin").expandingTildeInPath
        ]
    }

    static func locate(binary name: String, customPath: String = "") -> String? {
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = NSString(string: trimmed).expandingTildeInPath
            if FileManager.default.isExecutableFile(atPath: expanded) {
                return expanded
            }
        }

        for dir in searchDirectories {
            let candidate = (dir as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":").map(String.init) {
                let candidate = (dir as NSString).appendingPathComponent(name)
                if FileManager.default.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }

        return nil
    }

    static func inspectEnvironment(customYtDlp: String, customFFmpeg: String) async -> ToolEnvironmentStatus {
        let ytDlpPath = locate(binary: "yt-dlp", customPath: customYtDlp)
        let ffmpegPath = locate(binary: "ffmpeg", customPath: customFFmpeg)
        let aria2cPath = locate(binary: "aria2c")

        async let ytVersion = ytDlpPath != nil ? readFirstLineOutput(executable: ytDlpPath!, arguments: ["--version"]) : nil
        async let ffVersion = ffmpegPath != nil ? readFirstLineOutput(executable: ffmpegPath!, arguments: ["-version"]) : nil
        async let ariaVersion = aria2cPath != nil ? readFirstLineOutput(executable: aria2cPath!, arguments: ["--version"]) : nil

        let cleanedFFVersion = await ffVersion.map { line -> String in
            let parts = line.split(separator: " ")
            if parts.count >= 3, parts[0] == "ffmpeg", parts[1] == "version" {
                return String(parts[2])
            }
            return line
        }

        let cleanedAriaVersion = await ariaVersion.map { line -> String in
            // Handles both "aria2 version 1.37.0" and localized "aria2 版本 1.37.0"
            if let match = line.range(of: #"\d+\.\d+(?:\.\d+)?"#, options: .regularExpression) {
                return String(line[match])
            }
            return line
        }

        return ToolEnvironmentStatus(
            ytDlp: ToolInfo(name: "yt-dlp", path: ytDlpPath, version: await ytVersion),
            ffmpeg: ToolInfo(name: "ffmpeg", path: ffmpegPath, version: cleanedFFVersion),
            aria2c: ToolInfo(name: "aria2c", path: aria2cPath, version: cleanedAriaVersion)
        )
    }

    struct InstallResult: Sendable {
        let success: Bool
        let message: String
    }

    /// Automatically downloads/installs (if missing) or updates (if installed) a core tool.
    static func installOrUpdate(tool: CoreTool, currentPath: String?) async -> InstallResult {
        // 1. If managed standalone yt-dlp exists and no brew install is preferred, update via `yt-dlp -U`
        let managedYtDlp = managedBinDirectory.appendingPathComponent("yt-dlp").path
        if tool == .ytDlp, let currentPath, currentPath == managedYtDlp {
            let res = await runProcess(executable: managedYtDlp, arguments: ["-U"])
            if res.exitCode == 0 {
                let lower = res.output.lowercased()
                if lower.contains("up to date") || lower.contains("up-to-date") {
                    return InstallResult(success: true, message: "已是最新版本")
                }
                return InstallResult(success: true, message: "已更新為最新版本")
            }
        }

        // 2. Prefer Homebrew for install/upgrade across all core tools
        if let brewPath = locate(binary: "brew") {
            let isInstalled = (currentPath != nil)
            let subcommand = isInstalled ? "upgrade" : "install"
            let res = await runProcess(
                executable: brewPath,
                arguments: [subcommand, tool.brewFormula],
                extraEnv: ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_INSTALL_CLEANUP": "1"]
            )
            let combined = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = combined.lowercased()

            if res.exitCode == 0 {
                if lower.contains("already installed") || lower.contains("up-to-date") || lower.contains("already up to date") {
                    return InstallResult(success: true, message: "已是最新版本")
                }
                return InstallResult(success: true, message: isInstalled ? "已更新完成" : "已安裝完成")
            }

            // Homebrew returns exit code 0 or non-zero in some versions when already installed/not installed via brew
            if isInstalled && lower.contains("not installed") {
                let installRes = await runProcess(
                    executable: brewPath,
                    arguments: ["install", tool.brewFormula],
                    extraEnv: ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_INSTALL_CLEANUP": "1"]
                )
                if installRes.exitCode == 0 {
                    return InstallResult(success: true, message: "已安裝完成")
                }
            }

            if tool == .ytDlp && !isInstalled {
                return await downloadStandaloneYtDlp()
            }

            let lastLine = combined
                .split(whereSeparator: \.isNewline)
                .last
                .map(String.init) ?? "錯誤代碼 \(res.exitCode)"
            return InstallResult(success: false, message: "\(isInstalled ? "更新" : "安裝")失敗：\(lastLine)")
        }

        // 3. No Homebrew: standalone fallback for yt-dlp
        if tool == .ytDlp {
            return await downloadStandaloneYtDlp()
        }

        return InstallResult(success: false, message: "尚未安裝 Homebrew，無法自動下載或更新 \(tool.displayName)")
    }

    private static func downloadStandaloneYtDlp() async -> InstallResult {
        guard let url = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos") else {
            return InstallResult(success: false, message: "下載網址無效")
        }

        do {
            try FileManager.default.createDirectory(at: managedBinDirectory, withIntermediateDirectories: true)
            let (tempURL, response) = try await URLSession.shared.download(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return InstallResult(success: false, message: "下載失敗（HTTP \(http.statusCode)）")
            }

            let destination = managedBinDirectory.appendingPathComponent("yt-dlp")
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: tempURL, to: destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
            return InstallResult(success: true, message: "已下載並安裝 yt-dlp")
        } catch {
            return InstallResult(success: false, message: "下載失敗：\(error.localizedDescription)")
        }
    }

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let output: String
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        extraEnv: [String: String] = [:]
    ) async -> ProcessOutput {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
                for (key, value) in extraEnv {
                    env[key] = value
                }
                process.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try process.run()
                    process.waitUntilExit()
                    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    let combined = [outStr, errStr]
                        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                        .joined(separator: "\n")
                    continuation.resume(returning: ProcessOutput(exitCode: process.terminationStatus, output: combined))
                } catch {
                    continuation.resume(returning: ProcessOutput(exitCode: -1, output: error.localizedDescription))
                }
            }
        }
    }

    private static func readFirstLineOutput(executable: String, arguments: [String]) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()

                do {
                    try process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let text = String(data: data, encoding: .utf8)?
                        .split(whereSeparator: \.isNewline)
                        .first
                        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    continuation.resume(returning: text)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
