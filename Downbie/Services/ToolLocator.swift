import Foundation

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
}

enum ToolLocator {
    private static let searchDirectories = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        NSString(string: "~/.local/bin").expandingTildeInPath,
        NSString(string: "~/bin").expandingTildeInPath
    ]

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
            let parts = line.split(separator: " ")
            if parts.count >= 3, parts[0] == "aria2", parts[1] == "version" {
                return String(parts[2])
            }
            return line
        }

        return ToolEnvironmentStatus(
            ytDlp: ToolInfo(name: "yt-dlp", path: ytDlpPath, version: await ytVersion),
            ffmpeg: ToolInfo(name: "ffmpeg", path: ffmpegPath, version: cleanedFFVersion),
            aria2c: ToolInfo(name: "aria2c", path: aria2cPath, version: cleanedAriaVersion)
        )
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
