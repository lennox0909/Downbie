import Foundation

enum SearchPlatform: String, CaseIterable, Identifiable, Sendable {
    case youtube = "ytsearch12"
    case bilibili = "bilisearch12"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .youtube: return "YouTube"
        case .bilibili: return "Bilibili"
        }
    }
}

struct SearchResultItem: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let url: URL
    let channel: String?
    let durationSeconds: Double?
    let thumbnailURL: URL?
    let viewCount: Int?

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

    var formattedViews: String? {
        guard let viewCount, viewCount > 0 else { return nil }
        if viewCount >= 10_000 {
            let tenThousands = Double(viewCount) / 10_000.0
            return String(format: "%.1f 萬次觀看", tenThousands)
        }
        return "\(viewCount) 次觀看"
    }
}

struct URLInspectionResult: Sendable {
    let supported: Bool
    let title: String?
    let uploader: String?
    let extractor: String?
    let durationSeconds: Double?
    let maxHeight: Int?
    let errorMessage: String?
}

enum VideoSearchService {
    static func search(
        query: String,
        platform: SearchPlatform,
        ytDlpPath: String
    ) async throws -> [SearchResultItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let searchTarget = "\(platform.rawValue):\(trimmed)"
        let args = [
            "--flat-playlist",
            "--dump-single-json",
            "--no-warnings",
            "--skip-download",
            searchTarget
        ]

        let output = try await runCapture(executable: ytDlpPath, arguments: args)
        guard let data = output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["entries"] as? [[String: Any]] else {
            return []
        }

        return entries.compactMap { entry -> SearchResultItem? in
            let title = (entry["title"] as? String) ?? ""
            guard !title.isEmpty else { return nil }

            let rawURL = (entry["webpage_url"] as? String)
                ?? (entry["url"] as? String)
                ?? ""
            let resolvedURL: URL?
            if rawURL.hasPrefix("http://") || rawURL.hasPrefix("https://") {
                resolvedURL = URL(string: rawURL)
            } else if platform == .youtube, let id = entry["id"] as? String, !id.isEmpty {
                resolvedURL = URL(string: "https://www.youtube.com/watch?v=\(id)")
            } else {
                resolvedURL = nil
            }
            guard let url = resolvedURL else { return nil }

            let id = (entry["id"] as? String) ?? url.absoluteString
            let channel = (entry["channel"] as? String) ?? (entry["uploader"] as? String)
            let duration = entry["duration"] as? Double
            let viewCount = entry["view_count"] as? Int

            var thumbURL: URL? = nil
            if let thumbs = entry["thumbnails"] as? [[String: Any]],
               let lastThumb = thumbs.last?["url"] as? String {
                thumbURL = URL(string: lastThumb)
            } else if let directThumb = entry["thumbnail"] as? String {
                thumbURL = URL(string: directThumb)
            }

            return SearchResultItem(
                id: id,
                title: title,
                url: url,
                channel: channel,
                durationSeconds: duration,
                thumbnailURL: thumbURL,
                viewCount: viewCount
            )
        }
    }

    static func inspectURL(_ urlString: String, ytDlpPath: String) async -> URLInspectionResult {
        let args = [
            "--dump-single-json",
            "--no-download",
            "--no-playlist",
            "--no-warnings",
            "--skip-download",
            urlString
        ]

        do {
            let output = try await runCapture(executable: ytDlpPath, arguments: args)
            guard let data = output.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return URLInspectionResult(
                    supported: false,
                    title: nil,
                    uploader: nil,
                    extractor: nil,
                    durationSeconds: nil,
                    maxHeight: nil,
                    errorMessage: "無法解析該網址的影片資訊"
                )
            }

            let title = json["title"] as? String
            let uploader = (json["uploader"] as? String) ?? (json["channel"] as? String)
            let extractor = (json["extractor_key"] as? String) ?? (json["extractor"] as? String)
            let duration = json["duration"] as? Double

            var maxHeight: Int? = nil
            if let formats = json["formats"] as? [[String: Any]] {
                let heights = formats.compactMap { $0["height"] as? Int }
                maxHeight = heights.max()
            }

            return URLInspectionResult(
                supported: true,
                title: title,
                uploader: uploader,
                extractor: extractor,
                durationSeconds: duration,
                maxHeight: maxHeight,
                errorMessage: nil
            )
        } catch {
            return URLInspectionResult(
                supported: false,
                title: nil,
                uploader: nil,
                extractor: nil,
                durationSeconds: nil,
                maxHeight: nil,
                errorMessage: error.localizedDescription
            )
        }
    }

    private static func runCapture(executable: String, arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments

                var env = ProcessInfo.processInfo.environment
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()

                    if process.terminationStatus == 0 {
                        let text = String(data: outData, encoding: .utf8) ?? ""
                        continuation.resume(returning: text)
                    } else {
                        let errText = String(data: errData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "搜尋失敗"
                        continuation.resume(throwing: NSError(
                            domain: "DownbieSearch",
                            code: Int(process.terminationStatus),
                            userInfo: [NSLocalizedDescriptionKey: errText]
                        ))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
