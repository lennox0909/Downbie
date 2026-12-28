import Darwin
import Foundation

struct VideoMetadata: Sendable {
    let title: String?
    let uploader: String?
    let duration: Double?
    let thumbnailURL: URL?
    let extractor: String?
    let webpageURL: URL?
    let mediaURL: URL?
}

enum DownloadEvent: Sendable {
    case stageChanged(DownloadStatus)
    case metadataLoaded(VideoMetadata)
    case progress(fraction: Double, speed: String, eta: String)
    case detail(String)
    case outputFile(URL)
}

enum DownloadEngineError: LocalizedError, Sendable {
    case missingYtDlp
    case processFailed(Int32, String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingYtDlp:
            return "找不到 yt-dlp，請先執行 brew install yt-dlp 或在設定中指定路徑。"
        case .processFailed(let code, let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "下載程序結束異常（代碼 \(code)）"
            }
            return trimmed
        case .cancelled:
            return "已取消"
        }
    }
}

actor DownloadEngine {
    private let processRegistry = ProcessRegistry()
    private var cancelledIDs: Set<UUID> = []
    private var renamedTitles: [UUID: String] = [:]

    func cancel(id: UUID) {
        cancelledIDs.insert(id)
        renamedTitles.removeValue(forKey: id)
        processRegistry.terminate(id: id)
    }

    func setRenamedTitle(_ title: String, for id: UUID) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        renamedTitles[id] = trimmed
    }

    nonisolated func terminateAllSync() {
        processRegistry.terminateAll()
    }

    func executeDownload(
        id: UUID,
        url: URL,
        options: DownloadOptions,
        ytDlpPath: String,
        ffmpegPath: String?,
        aria2cPath: String? = nil,
        onEvent: @escaping @Sendable (DownloadEvent) -> Void
    ) async throws -> URL? {
        cancelledIDs.remove(id)

        try FileManager.default.createDirectory(
            at: options.outputDirectory,
            withIntermediateDirectories: true
        )

        // 0. Direct subtitle (.srt) download path (e.g., YouTube /api/timedtext or .vtt/.srt from UGE)
        if options.subtitleOnly == true || Self.isYouTubeTimedTextURL(url) {
            return try await downloadSubtitleAsSRT(
                id: id,
                url: url,
                options: options,
                ytDlpPath: ytDlpPath,
                ffmpegPath: ffmpegPath,
                onEvent: onEvent
            )
        }

        // 1. Fetch metadata quickly for title / thumbnail / duration
        onEvent(.stageChanged(.fetchingMetadata))
        let metadata = await fetchMetadata(id: id, url: url, options: options, ytDlpPath: ytDlpPath)
        let resolvedTitle = Self.resolvePreferredTitle(
            metadataTitle: metadata?.title,
            extractor: metadata?.extractor,
            sourceURL: url,
            suggestedTitle: options.suggestedTitle,
            lockSuggestedTitle: options.customFilenameLocked == true
        )
        if let metadata {
            let effectiveMetadata = VideoMetadata(
                title: resolvedTitle ?? metadata.title,
                uploader: metadata.uploader,
                duration: metadata.duration,
                thumbnailURL: metadata.thumbnailURL,
                extractor: metadata.extractor,
                webpageURL: metadata.webpageURL,
                mediaURL: metadata.mediaURL
            )
            onEvent(.metadataLoaded(effectiveMetadata))
        } else if let resolvedTitle {
            onEvent(.metadataLoaded(VideoMetadata(
                title: resolvedTitle,
                uploader: nil,
                duration: nil,
                thumbnailURL: nil,
                extractor: nil,
                webpageURL: nil,
                mediaURL: nil
            )))
        }

        if cancelledIDs.contains(id) {
            throw DownloadEngineError.cancelled
        }

        // 2. Run yt-dlp download
        onEvent(.stageChanged(.downloading))
        let capturedFileURL = LockedBox<URL?>(nil)

        let lineHandler: @Sendable (String) -> Void = { line in
            if line.hasPrefix("DOWNBIE|") {
                let parts = line.components(separatedBy: "|")
                if parts.count >= 5 {
                    let percentString = parts[1]
                        .replacingOccurrences(of: "%", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    let speed = parts[2].trimmingCharacters(in: .whitespaces)
                    let eta = parts[3].trimmingCharacters(in: .whitespaces)
                    let status = parts[4].trimmingCharacters(in: .whitespaces)

                    var resolvedFraction: Double? = nil
                    if let pct = Double(percentString) {
                        resolvedFraction = min(max(pct / 100.0, 0), 1)
                    } else if parts.count >= 7,
                              let fragIdx = Double(parts[5].trimmingCharacters(in: .whitespaces)),
                              let fragCount = Double(parts[6].trimmingCharacters(in: .whitespaces)),
                              fragCount > 0 {
                        resolvedFraction = min(max(fragIdx / fragCount, 0), 1)
                    }

                    if status == "downloading" {
                        onEvent(.stageChanged(.downloading))
                    } else if status == "finished" {
                        onEvent(.progress(fraction: 1.0, speed: "", eta: ""))
                        onEvent(.stageChanged(.postprocessing))
                    }

                    if let fraction = resolvedFraction {
                        let cleanSpeed = (speed == "Unknown B/s" || speed == "NA" || speed == "N/A") ? "" : speed
                        let cleanEta = (eta == "Unknown" || eta == "NA" || eta == "N/A") ? "" : eta
                        onEvent(.progress(fraction: fraction, speed: cleanSpeed, eta: cleanEta))
                    }
                }
            } else if let ariaProgress = Self.parseAria2Progress(line) {
                onEvent(.stageChanged(.downloading))
                onEvent(.progress(
                    fraction: ariaProgress.fraction,
                    speed: ariaProgress.speed,
                    eta: ariaProgress.eta
                ))
            } else if line.hasPrefix("DOWNBIE_FILE|") {
                let path = String(line.dropFirst("DOWNBIE_FILE|".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty {
                    let fileURL = URL(fileURLWithPath: path)
                    capturedFileURL.set(fileURL)
                    onEvent(.outputFile(fileURL))
                }
            } else if line.contains("[Merger]") || line.contains("[VideoRemuxer]") || line.contains("[ExtractAudio]") || line.contains("[EmbedSubtitle]") {
                onEvent(.stageChanged(.postprocessing))
                onEvent(.detail(line))
            }
        }

        let args = buildYtDlpArguments(
            url: url,
            options: options,
            ffmpegPath: ffmpegPath,
            aria2cPath: aria2cPath,
            preferredFilenameTitle: resolvedTitle,
            includeSubtitles: true
        )
        LogManager.shared.verbose("Running yt-dlp: \(args.joined(separator: " "))", category: "Engine")

        var result = try await runProcessStreaming(
            id: id,
            executable: ytDlpPath,
            arguments: args,
            onLine: lineHandler
        )

        if cancelledIDs.contains(id) {
            throw DownloadEngineError.cancelled
        }

        // If subtitle download was rate-limited (e.g. YouTube HTTP 429) or failed,
        // retry downloading the video itself without subtitles instead of aborting.
        if result.exitCode != 0,
           options.subtitleMode != .none,
           Self.isSubtitleDownloadError(result.lastErrorLine) {
            LogManager.shared.warning("Subtitle download failed (\(result.lastErrorLine)); retrying video without subtitles for \(url.absoluteString)", category: "Engine")
            onEvent(.stageChanged(.downloading))
            onEvent(.detail("字幕下載失敗（可能遭網站限流 429），已改為繼續下載影片…"))
            let fallbackArgs = buildYtDlpArguments(
                url: url,
                options: options,
                ffmpegPath: ffmpegPath,
                aria2cPath: aria2cPath,
                preferredFilenameTitle: resolvedTitle,
                includeSubtitles: false
            )
            result = try await runProcessStreaming(
                id: id,
                executable: ytDlpPath,
                arguments: fallbackArgs,
                onLine: lineHandler
            )
            if cancelledIDs.contains(id) {
                throw DownloadEngineError.cancelled
            }
        }

        if result.exitCode != 0 {
            LogManager.shared.error("yt-dlp failed (exit \(result.exitCode)) for \(url.absoluteString): \(result.lastErrorLine)", category: "Engine")
            if Self.isUnsupportedURLError(result.lastErrorLine) {
                if Self.isThreadsURL(url) {
                    throw DownloadEngineError.processFailed(
                        result.exitCode,
                        "yt-dlp 目前不支援直接解析 Threads 網址，請點選「以 UGE 開啟」讓內建瀏覽器嗅探影片串流。"
                    )
                }
                throw DownloadEngineError.processFailed(
                    result.exitCode,
                    "yt-dlp 不支援直接解析此網址（Unsupported URL），請點選「以 UGE 開啟」讓內建瀏覽器嗅探影片串流。"
                )
            }
            throw DownloadEngineError.processFailed(result.exitCode, result.lastErrorLine)
        }

        // 3. Apply live filename rename if the user edited the title while downloading
        var finalFileURL = capturedFileURL.get()
        if let customTitle = renamedTitles.removeValue(forKey: id),
           let currentURL = finalFileURL,
           FileManager.default.fileExists(atPath: currentURL.path) {
            let renamedURL = Self.renameFileOnDisk(currentURL, toBaseName: customTitle)
            if renamedURL != currentURL {
                finalFileURL = renamedURL
                onEvent(.outputFile(renamedURL))
                LogManager.shared.debug("Applied live rename: \(currentURL.lastPathComponent) -> \(renamedURL.lastPathComponent)", category: "Engine")
            }
        }

        // 4. Optional Apple Silicon VideoToolbox H.264 MP4 transcoding
        if options.quality != .audioOnly,
           options.postprocess == .videoToolboxMP4,
           let ffmpegPath,
           let inputURL = finalFileURL,
           FileManager.default.fileExists(atPath: inputURL.path) {
            onEvent(.stageChanged(.postprocessing))
            onEvent(.detail("正在使用 VideoToolbox 硬體加速轉檔為相容 MP4…"))

            let transcodedURL = try await transcodeWithVideoToolbox(
                id: id,
                inputURL: inputURL,
                ffmpegPath: ffmpegPath
            )
            finalFileURL = transcodedURL
            onEvent(.outputFile(transcodedURL))
        }

        // 4. Optional custom postprocessing shell script with Downbie_progress protocol
        if let scriptPath = options.postprocessScriptPath,
           !scriptPath.isEmpty,
           let outputFile = finalFileURL,
           FileManager.default.fileExists(atPath: outputFile.path) {
            onEvent(.stageChanged(.postprocessing))
            onEvent(.detail("執行自訂後製腳本…"))

            try await runCustomPostprocessScript(
                id: id,
                scriptPath: scriptPath,
                outputFile: outputFile,
                sourceURL: url,
                onEvent: onEvent
            )
        }

        return finalFileURL
    }

    nonisolated static func isYouTubeTimedTextURL(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        return (host.contains("youtube.com") || host.contains("youtube-nocookie.com"))
            && path.contains("/api/timedtext")
    }

    struct YouTubeTimedTextInfo: Sendable {
        let videoID: String?
        let lang: String?
        let tlang: String?
        let isASR: Bool

        var targetLang: String? {
            if let tlang, !tlang.isEmpty { return tlang }
            if let lang, !lang.isEmpty { return lang }
            return nil
        }
    }

    nonisolated static func parseYouTubeTimedTextInfo(_ url: URL) -> YouTubeTimedTextInfo? {
        guard isYouTubeTimedTextURL(url),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let items = components.queryItems ?? []
        func value(for name: String) -> String? {
            items.first(where: { $0.name.lowercased() == name })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let videoID = value(for: "v")
        let lang = value(for: "lang")
        let tlang = value(for: "tlang")
        let isASR = value(for: "kind")?.lowercased() == "asr"
        return YouTubeTimedTextInfo(videoID: videoID, lang: lang, tlang: tlang, isASR: isASR)
    }

    nonisolated static func resolveYouTubeWatchURL(from timedTextURL: URL, refererURL: URL?) -> URL? {
        if let info = parseYouTubeTimedTextInfo(timedTextURL),
           let videoID = info.videoID,
           !videoID.isEmpty,
           let watchURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)") {
            return watchURL
        }
        if let refererURL,
           let host = refererURL.host?.lowercased(),
           host.contains("youtube.com") || host.contains("youtube-nocookie.com") || host == "youtu.be" {
            return refererURL
        }
        return nil
    }

    private func downloadSubtitleAsSRT(
        id: UUID,
        url: URL,
        options: DownloadOptions,
        ytDlpPath: String,
        ffmpegPath: String?,
        onEvent: @escaping @Sendable (DownloadEvent) -> Void
    ) async throws -> URL {
        onEvent(.stageChanged(.fetchingMetadata))

        let ytInfo = Self.parseYouTubeTimedTextInfo(url)
        let hasPOToken = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .contains(where: { $0.name.lowercased() == "pot" && !($0.value ?? "").isEmpty }) ?? false

        let baseTitle = options.suggestedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (baseTitle?.isEmpty == false) ? baseTitle! : "subtitle"
        onEvent(.metadataLoaded(VideoMetadata(
            title: title,
            uploader: nil,
            duration: nil,
            thumbnailURL: nil,
            extractor: "Subtitle",
            webpageURL: options.refererURL ?? url,
            mediaURL: url
        )))

        if cancelledIDs.contains(id) {
            throw DownloadEngineError.cancelled
        }

        onEvent(.stageChanged(.downloading))
        onEvent(.detail("正在下載字幕並儲存為 .srt…"))

        // 1. For YouTube /api/timedtext without a PO token, fetch directly via Android Innertube first
        //    (avoids empty 200 OK responses and HTTP 429 rate limits on modified fmt=srt URLs).
        if let ytInfo,
           !hasPOToken,
           let videoID = Self.extractYouTubeVideoID(from: url, refererURL: options.refererURL) {
            if let rawXML = try await fetchYouTubeSubtitleViaAndroidInnertube(
                id: id,
                videoID: videoID,
                info: ytInfo,
                onEvent: onEvent
            ) {
                let srtContent = Self.convertToSRTIfNeeded(rawXML)
                if !srtContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return try saveSubtitleSRT(
                        srtContent,
                        id: id,
                        defaultTitle: title,
                        outputDirectory: options.outputDirectory,
                        onEvent: onEvent
                    )
                }
            }
        }

        // 2. Direct HTTP fetch (used for non-YouTube .vtt/.srt URLs, or YouTube URLs that already include pot=)
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        if let userAgent = options.userAgent, !userAgent.isEmpty {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        if let referer = options.refererURL?.absoluteString, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if let cookiesPath = options.cookiesFilePath,
           let cookieHeader = Self.buildCookieHeader(fromNetscapeFile: cookiesPath, for: url),
           !cookieHeader.isEmpty {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        var directRawText: String? = nil
        var directError: Error? = nil

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if cancelledIDs.contains(id) {
                throw DownloadEngineError.cancelled
            }

            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                directError = DownloadEngineError.processFailed(
                    Int32(http.statusCode),
                    "字幕下載失敗（HTTP \(http.statusCode)）"
                )
            } else if let text = String(data: data, encoding: .utf8),
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                directRawText = text
            } else {
                directError = DownloadEngineError.processFailed(
                    -1,
                    "字幕內容為空（可能連結已過期，請重新整理網頁後再試）"
                )
            }
        } catch is CancellationError {
            throw DownloadEngineError.cancelled
        } catch let error as DownloadEngineError {
            if case .cancelled = error { throw error }
            directError = error
        } catch {
            directError = error
        }

        if let rawText = directRawText {
            let srtContent = Self.convertToSRTIfNeeded(rawText)
            if !srtContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return try saveSubtitleSRT(
                    srtContent,
                    id: id,
                    defaultTitle: title,
                    outputDirectory: options.outputDirectory,
                    onEvent: onEvent
                )
            }
        }

        // 3. If a YouTube URL with pot= failed direct fetch, also try Android Innertube before yt-dlp
        if let ytInfo,
           hasPOToken,
           let videoID = Self.extractYouTubeVideoID(from: url, refererURL: options.refererURL) {
            if let rawXML = try await fetchYouTubeSubtitleViaAndroidInnertube(
                id: id,
                videoID: videoID,
                info: ytInfo,
                onEvent: onEvent
            ) {
                let srtContent = Self.convertToSRTIfNeeded(rawXML)
                if !srtContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return try saveSubtitleSRT(
                        srtContent,
                        id: id,
                        defaultTitle: title,
                        outputDirectory: options.outputDirectory,
                        onEvent: onEvent
                    )
                }
            }
        }

        // 4. Final fallback to yt-dlp (e.g. age-restricted or cookie-authenticated YouTube videos)
        if let ytInfo,
           let watchURL = Self.resolveYouTubeWatchURL(from: url, refererURL: options.refererURL) {
            LogManager.shared.debug(
                "Falling back to yt-dlp for YouTube subtitle \(watchURL.absoluteString) (lang=\(ytInfo.targetLang ?? "auto"), asr=\(ytInfo.isASR))",
                category: "Engine"
            )
            return try await downloadYouTubeSubtitleWithYtDlp(
                id: id,
                watchURL: watchURL,
                info: ytInfo,
                defaultTitle: title,
                options: options,
                ytDlpPath: ytDlpPath,
                ffmpegPath: ffmpegPath,
                onEvent: onEvent
            )
        }

        throw directError ?? DownloadEngineError.processFailed(
            -1,
            "字幕內容為空（可能連結已過期，請重新整理網頁後再試）"
        )
    }

    nonisolated static func extractYouTubeVideoID(from timedTextURL: URL, refererURL: URL?) -> String? {
        if let info = parseYouTubeTimedTextInfo(timedTextURL),
           let videoID = info.videoID,
           !videoID.isEmpty {
            return videoID
        }
        if let refererURL,
           let components = URLComponents(url: refererURL, resolvingAgainstBaseURL: false) {
            if let v = components.queryItems?.first(where: { $0.name.lowercased() == "v" })?.value,
               !v.isEmpty {
                return v
            }
            let host = (refererURL.host ?? "").lowercased()
            let parts = refererURL.pathComponents.filter { $0 != "/" }
            if host == "youtu.be", let first = parts.first, !first.isEmpty {
                return first
            }
            if parts.count >= 2 && (parts[0] == "embed" || parts[0] == "shorts" || parts[0] == "live") {
                return parts[1]
            }
        }
        return nil
    }

    private func fetchYouTubeSubtitleViaAndroidInnertube(
        id: UUID,
        videoID: String,
        info: YouTubeTimedTextInfo,
        onEvent: @escaping @Sendable (DownloadEvent) -> Void
    ) async throws -> String? {
        onEvent(.detail("正在透過 YouTube API 擷取字幕軌道…"))

        let androidUA = "com.google.android.youtube/20.10.38 (Linux; U; Android 14)"
        guard let watchURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)") else {
            return nil
        }

        // Step 1: Fetch watch page to extract INNERTUBE_API_KEY
        var watchReq = URLRequest(url: watchURL)
        watchReq.timeoutInterval = 20
        watchReq.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        let htmlData: Data
        do {
            let (data, response) = try await URLSession.shared.data(for: watchReq)
            if cancelledIDs.contains(id) { throw DownloadEngineError.cancelled }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            htmlData = data
        } catch is CancellationError {
            throw DownloadEngineError.cancelled
        } catch let error as DownloadEngineError {
            throw error
        } catch {
            LogManager.shared.debug("Innertube watch page fetch failed: \(error.localizedDescription)", category: "Engine")
            return nil
        }

        guard let html = String(data: htmlData, encoding: .utf8),
              let apiKeyRange = html.range(of: #""INNERTUBE_API_KEY":"([^"]+)""#, options: .regularExpression) else {
            LogManager.shared.debug("INNERTUBE_API_KEY not found in YouTube watch page", category: "Engine")
            return nil
        }
        let matched = String(html[apiKeyRange])
        let apiKey = matched
            .replacingOccurrences(of: "\"INNERTUBE_API_KEY\":\"", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        guard !apiKey.isEmpty,
              let playerURL = URL(string: "https://www.youtube.com/youtubei/v1/player?key=\(apiKey)") else {
            return nil
        }

        // Step 2: Query Android Innertube /player endpoint for fresh captionTracks
        var playerReq = URLRequest(url: playerURL)
        playerReq.httpMethod = "POST"
        playerReq.timeoutInterval = 20
        playerReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        playerReq.setValue(androidUA, forHTTPHeaderField: "User-Agent")

        let payload: [String: Any] = [
            "context": [
                "client": [
                    "clientName": "ANDROID",
                    "clientVersion": "20.10.38"
                ]
            ],
            "videoId": videoID
        ]
        playerReq.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        let playerData: Data
        do {
            let (data, response) = try await URLSession.shared.data(for: playerReq)
            if cancelledIDs.contains(id) { throw DownloadEngineError.cancelled }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            playerData = data
        } catch is CancellationError {
            throw DownloadEngineError.cancelled
        } catch let error as DownloadEngineError {
            throw error
        } catch {
            LogManager.shared.debug("Innertube player request failed: \(error.localizedDescription)", category: "Engine")
            return nil
        }

        guard let json = try? JSONSerialization.jsonObject(with: playerData) as? [String: Any],
              let captions = json["captions"] as? [String: Any],
              let tracklist = captions["playerCaptionsTracklistRenderer"] as? [String: Any],
              let tracks = tracklist["captionTracks"] as? [[String: Any]],
              !tracks.isEmpty else {
            LogManager.shared.debug("Innertube player response contained no captionTracks for \(videoID)", category: "Engine")
            return nil
        }

        // Step 3: Select the best matching caption track
        let desiredLang = info.targetLang?.lowercased()
        let desiredBaseLang = desiredLang?.split(separator: "-").first.map(String.init)

        func trackLang(_ t: [String: Any]) -> String {
            (t["languageCode"] as? String ?? "").lowercased()
        }
        func trackIsASR(_ t: [String: Any]) -> Bool {
            (t["kind"] as? String ?? "").lowercased() == "asr"
        }

        let selectedTrack: [String: Any]? = {
            if let desiredLang, !desiredLang.isEmpty {
                if let exactKind = tracks.first(where: { trackLang($0) == desiredLang && trackIsASR($0) == info.isASR }) {
                    return exactKind
                }
                if let exactLang = tracks.first(where: { trackLang($0) == desiredLang }) {
                    return exactLang
                }
                if let desiredBaseLang, !desiredBaseLang.isEmpty {
                    if let prefixKind = tracks.first(where: {
                        trackLang($0).split(separator: "-").first.map(String.init) == desiredBaseLang && trackIsASR($0) == info.isASR
                    }) {
                        return prefixKind
                    }
                    if let prefixLang = tracks.first(where: {
                        trackLang($0).split(separator: "-").first.map(String.init) == desiredBaseLang
                    }) {
                        return prefixLang
                    }
                }
            }
            // If tlang wasn't found directly in captionTracks, fall back to the original source lang track
            if let origLang = info.lang?.lowercased(), !origLang.isEmpty {
                if let origMatch = tracks.first(where: { trackLang($0) == origLang }) {
                    return origMatch
                }
            }
            return tracks.first
        }()

        guard let track = selectedTrack,
              let baseUrlString = track["baseUrl"] as? String,
              let baseURL = URL(string: baseUrlString) else {
            return nil
        }

        // Step 4: Fetch baseUrl AS-IS (do NOT alter fmt= parameter, which triggers HTTP 429)
        var candidateURLs: [URL] = []
        if let tlang = info.tlang, !tlang.isEmpty,
           trackLang(track) != tlang.lowercased(),
           var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) {
            var q = comps.queryItems ?? []
            q.removeAll { $0.name.lowercased() == "tlang" }
            q.append(URLQueryItem(name: "tlang", value: tlang))
            comps.queryItems = q
            if let translatedURL = comps.url {
                candidateURLs.append(translatedURL)
            }
        }
        candidateURLs.append(baseURL)

        for candidate in candidateURLs {
            var subReq = URLRequest(url: candidate)
            subReq.timeoutInterval = 20
            subReq.setValue(androidUA, forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: subReq)
                if cancelledIDs.contains(id) { throw DownloadEngineError.cancelled }
                if let http = response as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let body = String(data: data, encoding: .utf8),
                   !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    LogManager.shared.debug("Fetched YouTube subtitle via Android Innertube (\(data.count) bytes)", category: "Engine")
                    return body
                }
            } catch is CancellationError {
                throw DownloadEngineError.cancelled
            } catch let error as DownloadEngineError {
                throw error
            } catch {
                LogManager.shared.debug("Innertube track fetch failed: \(error.localizedDescription)", category: "Engine")
            }
        }

        return nil
    }

    private func saveSubtitleSRT(
        _ srtContent: String,
        id: UUID,
        defaultTitle: String,
        outputDirectory: URL,
        onEvent: @escaping @Sendable (DownloadEvent) -> Void
    ) throws -> URL {
        let renamedTitle = renamedTitles.removeValue(forKey: id)
        let finalBaseName = Self.sanitizeFilename(renamedTitle ?? defaultTitle)
        let safeBase = finalBaseName.isEmpty ? "subtitle" : finalBaseName

        let fm = FileManager.default
        var destination = outputDirectory.appendingPathComponent("\(safeBase).srt")
        var suffix = 2
        while fm.fileExists(atPath: destination.path) {
            destination = outputDirectory.appendingPathComponent("\(safeBase) (\(suffix)).srt")
            suffix += 1
        }

        try srtContent.write(to: destination, atomically: true, encoding: .utf8)
        onEvent(.progress(fraction: 1.0, speed: "", eta: ""))
        onEvent(.outputFile(destination))
        LogManager.shared.debug("Saved subtitle SRT: \(destination.path)", category: "Engine")
        return destination
    }

    private func downloadYouTubeSubtitleWithYtDlp(
        id: UUID,
        watchURL: URL,
        info: YouTubeTimedTextInfo,
        defaultTitle: String,
        options: DownloadOptions,
        ytDlpPath: String,
        ffmpegPath: String?,
        onEvent: @escaping @Sendable (DownloadEvent) -> Void
    ) async throws -> URL {
        onEvent(.stageChanged(.downloading))
        onEvent(.detail("直接下載字幕無內容，改用 yt-dlp 擷取 YouTube 字幕…"))

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("downbie-sub-\(id.uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let targetLang = info.targetLang ?? options.subtitleLanguages
        let hasCookies = {
            if let cookiesPath = options.cookiesFilePath,
               !cookiesPath.isEmpty,
               fm.fileExists(atPath: cookiesPath) {
                return true
            }
            return false
        }()

        func buildArgs(useCookies: Bool) -> [String] {
            var args: [String] = [
                "--skip-download",
                "--no-playlist",
                "--no-colors",
                "--newline",
                "--sub-format", "srt/vtt/best",
                "--convert-subs", "srt",
                "-P", tempDir.path,
                "-o", "subtitle.%(ext)s"
            ]

            if info.isASR || (info.tlang?.isEmpty == false) {
                args.append("--write-auto-subs")
            } else {
                args.append(contentsOf: ["--write-subs", "--write-auto-subs"])
            }

            if !targetLang.isEmpty {
                args.append(contentsOf: ["--sub-langs", targetLang])
            }

            if let ffmpegPath {
                let ffmpegDir = (ffmpegPath as NSString).deletingLastPathComponent
                args.append(contentsOf: ["--ffmpeg-location", ffmpegDir])
            }

            if useCookies, let cookiesPath = options.cookiesFilePath {
                args.append(contentsOf: ["--cookies", cookiesPath])
            }

            args.append(watchURL.absoluteString)
            return args
        }

        func findDownloadedSubtitle(in directory: URL) -> URL? {
            guard let files = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                return nil
            }
            let nonEmpty = files.filter { file in
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return size > 0
            }
            if let srt = nonEmpty.first(where: { $0.pathExtension.lowercased() == "srt" }) {
                return srt
            }
            if let vtt = nonEmpty.first(where: { $0.pathExtension.lowercased() == "vtt" }) {
                return vtt
            }
            return nil
        }

        func clearTempDir() {
            if let files = try? fm.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil) {
                for file in files {
                    try? fm.removeItem(at: file)
                }
            }
        }

        let firstArgs = buildArgs(useCookies: hasCookies)
        LogManager.shared.verbose("Running yt-dlp subtitle fallback: \(firstArgs.joined(separator: " "))", category: "Engine")
        var result = try await runProcessStreaming(
            id: id,
            executable: ytDlpPath,
            arguments: firstArgs,
            onLine: { _ in }
        )

        if cancelledIDs.contains(id) {
            throw DownloadEngineError.cancelled
        }

        var downloadedFile = findDownloadedSubtitle(in: tempDir)

        // Retry once without cookies if cookies caused a PO token / client restriction failure
        if downloadedFile == nil && hasCookies {
            LogManager.shared.warning(
                "yt-dlp subtitle fallback with cookies produced no subtitle (exit \(result.exitCode)); retrying without cookies",
                category: "Engine"
            )
            onEvent(.detail("重試以無 Cookie 模式擷取 YouTube 字幕…"))
            clearTempDir()
            let retryArgs = buildArgs(useCookies: false)
            result = try await runProcessStreaming(
                id: id,
                executable: ytDlpPath,
                arguments: retryArgs,
                onLine: { _ in }
            )
            if cancelledIDs.contains(id) {
                throw DownloadEngineError.cancelled
            }
            downloadedFile = findDownloadedSubtitle(in: tempDir)
        }

        guard let subtitleFile = downloadedFile,
              let rawText = try? String(contentsOf: subtitleFile, encoding: .utf8),
              !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if result.exitCode != 0, !result.lastErrorLine.isEmpty {
                throw DownloadEngineError.processFailed(
                    result.exitCode,
                    "YouTube 字幕下載失敗：\(result.lastErrorLine)"
                )
            }
            throw DownloadEngineError.processFailed(
                -1,
                "找不到可下載的 YouTube 字幕（語言：\(targetLang.isEmpty ? "自動" : targetLang)）"
            )
        }

        let srtContent = Self.convertToSRTIfNeeded(rawText)
        return try saveSubtitleSRT(
            srtContent,
            id: id,
            defaultTitle: defaultTitle,
            outputDirectory: options.outputDirectory,
            onEvent: onEvent
        )
    }

    nonisolated static func convertToSRTIfNeeded(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. YouTube timedtext XML (srv3 <timedtext format="3"> or legacy <transcript>)
        if trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<timedtext") || trimmed.hasPrefix("<transcript") {
            if let converted = convertYouTubeXMLToSRT(trimmed), !converted.isEmpty {
                return converted
            }
        }

        // 2. YouTube json3 format ({"events": [...]})
        if trimmed.hasPrefix("{"),
           let converted = convertYouTubeJSON3ToSRT(trimmed),
           !converted.isEmpty {
            return converted
        }

        // 3. WEBVTT format
        if trimmed.hasPrefix("WEBVTT") {
            let lines = trimmed.components(separatedBy: .newlines)
            var out: [String] = []
            var cueIndex = 1
            var pendingCueLines: [String] = []

            func flushCue() {
                guard !pendingCueLines.isEmpty else { return }
                if pendingCueLines.contains(where: { $0.contains("-->") }) {
                    out.append("\(cueIndex)")
                    cueIndex += 1
                    for line in pendingCueLines {
                        if line.contains("-->") {
                            out.append(line.replacingOccurrences(of: ".", with: ","))
                        } else {
                            out.append(line)
                        }
                    }
                    out.append("")
                }
                pendingCueLines.removeAll()
            }

            for line in lines.dropFirst() {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.isEmpty {
                    flushCue()
                } else if t.hasPrefix("NOTE") || t.hasPrefix("Kind:") || t.hasPrefix("Language:") {
                    continue
                } else {
                    pendingCueLines.append(line)
                }
            }
            flushCue()
            return out.isEmpty ? trimmed : out.joined(separator: "\n")
        }
        return raw
    }

    private struct SubtitleCue {
        let startMs: Int
        let endMs: Int
        let text: String
    }

    nonisolated private static func formatSRTTimestamp(ms: Int) -> String {
        let clamped = max(0, ms)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, seconds, millis)
    }

    nonisolated private static func renderCuesToSRT(_ cues: [SubtitleCue]) -> String? {
        guard !cues.isEmpty else { return nil }
        var lines: [String] = []
        lines.reserveCapacity(cues.count * 4)

        for i in cues.indices {
            let cue = cues[i]
            var endMs = max(cue.endMs, cue.startMs + 500)
            // Clamp overlapping rolling ASR caption end times to the next cue's start time
            if i + 1 < cues.count {
                let nextStart = cues[i + 1].startMs
                if nextStart > cue.startMs && endMs > nextStart {
                    endMs = nextStart
                }
            }
            lines.append("\(i + 1)")
            lines.append("\(formatSRTTimestamp(ms: cue.startMs)) --> \(formatSRTTimestamp(ms: endMs))")
            lines.append(cue.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    nonisolated private static func convertYouTubeXMLToSRT(_ xmlString: String) -> String? {
        guard let data = xmlString.data(using: .utf8) else { return nil }
        let delegate = YouTubeSubtitleXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return renderCuesToSRT(delegate.cues)
    }

    nonisolated private static func convertYouTubeJSON3ToSRT(_ jsonString: String) -> String? {
        guard let data = jsonString.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = obj["events"] as? [[String: Any]] else {
            return nil
        }

        var cues: [SubtitleCue] = []
        for event in events {
            guard let tStartMs = event["tStartMs"] as? Int,
                  let segs = event["segs"] as? [[String: Any]] else {
                continue
            }
            let rawText = segs.compactMap { $0["utf8"] as? String }.joined()
            let cleaned = rawText
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let dDurationMs = (event["dDurationMs"] as? Int) ?? 2000
            cues.append(SubtitleCue(startMs: tStartMs, endMs: tStartMs + dDurationMs, text: cleaned))
        }
        return renderCuesToSRT(cues)
    }

    private final class YouTubeSubtitleXMLParserDelegate: NSObject, XMLParserDelegate {
        var cues: [SubtitleCue] = []
        private var inCue = false
        private var currentStartMs = 0
        private var currentDurationMs = 2000
        private var currentText = ""

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            if elementName == "p" {
                if let tStr = attributeDict["t"], let tMs = Int(tStr) {
                    inCue = true
                    currentStartMs = tMs
                    currentDurationMs = attributeDict["d"].flatMap(Int.init) ?? 2000
                    currentText = ""
                }
            } else if elementName == "text" {
                if let startStr = attributeDict["start"], let startSec = Double(startStr) {
                    inCue = true
                    currentStartMs = Int((startSec * 1000.0).rounded())
                    if let durStr = attributeDict["dur"], let durSec = Double(durStr) {
                        currentDurationMs = Int((durSec * 1000.0).rounded())
                    } else {
                        currentDurationMs = 2000
                    }
                    currentText = ""
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inCue {
                currentText.append(string)
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            if (elementName == "p" || elementName == "text") && inCue {
                inCue = false
                let cleaned = currentText
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: "\n")
                if !cleaned.isEmpty {
                    cues.append(SubtitleCue(
                        startMs: currentStartMs,
                        endMs: currentStartMs + currentDurationMs,
                        text: cleaned
                    ))
                }
                currentText = ""
            }
        }
    }

    nonisolated static func buildCookieHeader(fromNetscapeFile path: String, for url: URL) -> String? {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8),
              let host = url.host?.lowercased() else {
            return nil
        }
        var pairs: [String] = []
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 7 else { continue }
            let domain = cols[0].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            if host == domain || host.hasSuffix("." + domain) {
                pairs.append("\(cols[5])=\(cols[6])")
            }
        }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    private func buildYtDlpArguments(
        url: URL,
        options: DownloadOptions,
        ffmpegPath: String?,
        aria2cPath: String?,
        preferredFilenameTitle: String?,
        includeSubtitles: Bool = true
    ) -> [String] {
        let outputTemplate: String
        if let preferredFilenameTitle {
            let sanitized = Self.sanitizeFilename(preferredFilenameTitle)
            if !sanitized.isEmpty {
                // Escape '%' so yt-dlp doesn't treat literal percent signs in titles as template placeholders
                let escaped = sanitized.replacingOccurrences(of: "%", with: "%%")
                outputTemplate = "\(escaped).%(ext)s"
            } else {
                outputTemplate = "%(title).180B.%(ext)s"
            }
        } else {
            outputTemplate = "%(title).180B.%(ext)s"
        }

        let bufferMB = max(1, options.bufferSizeMB ?? 16)
        let fragments = max(1, min(16, options.concurrentFragments ?? 4))

        var args: [String] = [
            "--continue",
            "--part",
            "--buffer-size", "\(bufferMB)M",
            "-N", "\(fragments)",
            "--progress",
            "--progress-delta", "0.2",
            "--newline",
            "--no-colors",
            "--no-playlist",
            "--progress-template", "download:DOWNBIE|%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s|%(progress.status)s|%(progress.fragment_index)s|%(progress.fragment_count)s",
            "--print", "after_move:DOWNBIE_FILE|%(filepath)s",
            "-P", options.outputDirectory.path,
            "-o", outputTemplate
        ]

        if options.minimizeDiskMetadataWrites ?? true {
            args.append("--no-mtime")
        }

        // Single-file multi-connection acceleration via aria2c for HTTP/HTTPS streams
        // (HLS/DASH remain on yt-dlp's native multi-fragment downloader with -N)
        if options.enableAria2Acceleration == true,
           let aria2cPath, !aria2cPath.isEmpty {
            let conn = max(1, min(16, options.aria2Connections ?? 16))
            let cacheMB = max(16, min(128, bufferMB * 2))
            args.append(contentsOf: [
                "--downloader", "http,https:\(aria2cPath)",
                "--downloader-args", "aria2c:-x \(conn) -s \(conn) -k 1M --disk-cache=\(cacheMB)M --file-allocation=none --summary-interval=1 --console-log-level=warn"
            ])
        }

        if let ffmpegPath {
            let ffmpegDir = (ffmpegPath as NSString).deletingLastPathComponent
            args.append(contentsOf: ["--ffmpeg-location", ffmpegDir])
        }

        if let referer = options.refererURL?.absoluteString, !referer.isEmpty {
            args.append(contentsOf: ["--referer", referer])
        }
        if let userAgent = options.userAgent, !userAgent.isEmpty {
            args.append(contentsOf: ["--user-agent", userAgent])
        }
        if let cookiesPath = options.cookiesFilePath, !cookiesPath.isEmpty,
           FileManager.default.fileExists(atPath: cookiesPath) {
            args.append(contentsOf: ["--cookies", cookiesPath])
        }

        // Quality & format selection
        switch options.quality {
        case .best:
            args.append(contentsOf: ["-f", "bv*+ba/b"])
        case .uhd4K:
            args.append(contentsOf: ["-f", "bv*[height<=2160]+ba/b[height<=2160]/bv*+ba/b"])
        case .fullHD:
            args.append(contentsOf: ["-f", "bv*[height<=1080]+ba/b[height<=1080]/bv*+ba/b"])
        case .hd720:
            args.append(contentsOf: ["-f", "bv*[height<=720]+ba/b[height<=720]/bv*+ba/b"])
        case .audioOnly:
            args.append(contentsOf: [
                "-x",
                "--audio-format", options.audioFormat.rawValue,
                "--audio-quality", "0"
            ])
        }

        // Postprocessing container
        if options.quality != .audioOnly {
            switch options.postprocess {
            case .remuxMP4:
                args.append(contentsOf: ["--merge-output-format", "mp4", "--remux-video", "mp4"])
            case .videoToolboxMP4:
                args.append(contentsOf: ["--merge-output-format", "mp4"])
            case .original:
                break
            }
        }

        // Subtitles
        if includeSubtitles {
            switch options.subtitleMode {
            case .none:
                break
            case .separateSRT:
                args.append(contentsOf: [
                    "--write-subs",
                    "--write-auto-subs",
                    "--sub-langs", options.subtitleLanguages,
                    "--sleep-subtitles", "2",
                    "--convert-subs", "srt"
                ])
            case .embed:
                args.append(contentsOf: [
                    "--write-subs",
                    "--write-auto-subs",
                    "--sub-langs", options.subtitleLanguages,
                    "--sleep-subtitles", "2",
                    "--convert-subs", "srt",
                    "--embed-subs"
                ])
            }
        }

        args.append(url.absoluteString)
        return args
    }

    nonisolated static func isSubtitleDownloadError(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("unable to download video subtitles")
            || lower.contains("failed to download subtitle")
            || (lower.contains("subtitle") && lower.contains("429"))
    }

    nonisolated static func isUnsupportedURLError(_ message: String) -> Bool {
        message.lowercased().contains("unsupported url")
    }

    nonisolated static func isThreadsURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "threads.com"
            || host.hasSuffix(".threads.com")
            || host == "threads.net"
            || host.hasSuffix(".threads.net")
    }

    private func fetchMetadata(
        id: UUID,
        url: URL,
        options: DownloadOptions,
        ytDlpPath: String
    ) async -> VideoMetadata? {
        var args = [
            "--dump-single-json",
            "--no-download",
            "--no-playlist",
            "--no-warnings",
            "--skip-download"
        ]
        if let referer = options.refererURL?.absoluteString, !referer.isEmpty {
            args.append(contentsOf: ["--referer", referer])
        }
        if let userAgent = options.userAgent, !userAgent.isEmpty {
            args.append(contentsOf: ["--user-agent", userAgent])
        }
        if let cookiesPath = options.cookiesFilePath, !cookiesPath.isEmpty,
           FileManager.default.fileExists(atPath: cookiesPath) {
            args.append(contentsOf: ["--cookies", cookiesPath])
        }
        args.append(url.absoluteString)

        let output = await runProcessCapture(id: id, executable: ytDlpPath, arguments: args)
        guard let data = output?.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let title = json["title"] as? String
        let uploader = (json["uploader"] as? String) ?? (json["channel"] as? String)
        let duration = json["duration"] as? Double
        let thumbnail = (json["thumbnail"] as? String).flatMap(URL.init(string:))
        let extractor = (json["extractor_key"] as? String) ?? (json["extractor"] as? String)
        let webpageURL = (json["webpage_url"] as? String).flatMap(URL.init(string:))
        let directMediaURL = ((json["manifest_url"] as? String) ?? (json["url"] as? String)).flatMap(URL.init(string:))

        return VideoMetadata(
            title: title,
            uploader: uploader,
            duration: duration,
            thumbnailURL: thumbnail,
            extractor: extractor,
            webpageURL: webpageURL,
            mediaURL: directMediaURL
        )
    }

    private func transcodeWithVideoToolbox(
        id: UUID,
        inputURL: URL,
        ffmpegPath: String
    ) async throws -> URL {
        let directory = inputURL.deletingLastPathComponent()
        let baseName = inputURL.deletingPathExtension().lastPathComponent
        let tempOutput = directory.appendingPathComponent("\(baseName)_compatible.mp4")

        let args = [
            "-y",
            "-i", inputURL.path,
            "-c:v", "h264_videotoolbox",
            "-q:v", "65",
            "-pix_fmt", "yuv420p",
            "-c:a", "aac",
            "-b:a", "192k",
            "-movflags", "+faststart",
            tempOutput.path
        ]

        let result = try await runProcessStreaming(
            id: id,
            executable: ffmpegPath,
            arguments: args,
            onLine: { _ in }
        )

        if cancelledIDs.contains(id) {
            try? FileManager.default.removeItem(at: tempOutput)
            throw DownloadEngineError.cancelled
        }

        guard result.exitCode == 0 else {
            try? FileManager.default.removeItem(at: tempOutput)
            throw DownloadEngineError.processFailed(result.exitCode, "FFmpeg VideoToolbox 轉檔失敗：\(result.lastErrorLine)")
        }

        let finalURL = directory.appendingPathComponent("\(baseName).mp4")
        if inputURL.path == finalURL.path {
            _ = try FileManager.default.replaceItemAt(finalURL, withItemAt: tempOutput)
            return finalURL
        } else {
            try? FileManager.default.removeItem(at: finalURL)
            try FileManager.default.moveItem(at: tempOutput, to: finalURL)
            try? FileManager.default.removeItem(at: inputURL)
            return finalURL
        }
    }

    private func runCustomPostprocessScript(
        id: UUID,
        scriptPath: String,
        outputFile: URL,
        sourceURL: URL,
        onEvent: @escaping @Sendable (DownloadEvent) -> Void
    ) async throws {
        guard FileManager.default.fileExists(atPath: scriptPath) else {
            throw DownloadEngineError.processFailed(-1, "找不到自訂後製腳本：\(scriptPath)")
        }

        let extraEnv: [String: String] = [
            "DOWNBIE_FILE": outputFile.path,
            "DOWNBIE_URL": sourceURL.absoluteString,
            "DOWNBIE_DIR": outputFile.deletingLastPathComponent().path
        ]

        let result = try await runProcessStreaming(
            id: id,
            executable: "/bin/zsh",
            arguments: [scriptPath, outputFile.path],
            extraEnvironment: extraEnv
        ) { line in
            if let parsed = Self.parseDownbieProgress(line) {
                onEvent(.progress(fraction: parsed.fraction, speed: "", eta: ""))
                if let message = parsed.message, !message.isEmpty {
                    onEvent(.detail(message))
                }
            } else {
                onEvent(.detail(line))
            }
        }

        if cancelledIDs.contains(id) {
            throw DownloadEngineError.cancelled
        }

        if result.exitCode != 0 {
            throw DownloadEngineError.processFailed(result.exitCode, "自訂後製腳本執行失敗：\(result.lastErrorLine)")
        }
    }

    /// Parses `Downbie_progress(0.75, "Uploading...")` or `Downbie_progress(0.75)`
    nonisolated static func parseDownbieProgress(_ line: String) -> (fraction: Double, message: String?)? {
        let pattern = #"Downbie_progress\(\s*([0-9]*\.?[0-9]+)\s*(?:,\s*"([^"]*)")?\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
              let numRange = Range(match.range(at: 1), in: line),
              let value = Double(line[numRange]) else {
            return nil
        }

        let clamped = min(max(value, 0.0), 1.0)
        var message: String? = nil
        if match.numberOfRanges >= 3, let msgRange = Range(match.range(at: 2), in: line) {
            message = String(line[msgRange])
        }
        return (clamped, message)
    }

    /// Parses aria2c progress lines like `[#a1b2c3 12MiB/100MiB(12%) CN:16 DL:18MiB ETA:4s]`
    nonisolated static func parseAria2Progress(_ line: String) -> (fraction: Double, speed: String, eta: String)? {
        guard line.contains("[#"), line.contains("%)") else { return nil }

        let pctPattern = #"\((\d{1,3})%\)"#
        guard let pctRegex = try? NSRegularExpression(pattern: pctPattern),
              let pctMatch = pctRegex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
              let pctRange = Range(pctMatch.range(at: 1), in: line),
              let pctVal = Double(line[pctRange]) else {
            return nil
        }

        var speed = ""
        if let speedRegex = try? NSRegularExpression(pattern: #"DL:([^\s\]]+)"#),
           let speedMatch = speedRegex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
           let speedRange = Range(speedMatch.range(at: 1), in: line) {
            speed = String(line[speedRange]) + "/s"
        }

        var eta = ""
        if let etaRegex = try? NSRegularExpression(pattern: #"ETA:([^\s\]]+)"#),
           let etaMatch = etaRegex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)),
           let etaRange = Range(etaMatch.range(at: 1), in: line) {
            eta = String(line[etaRange])
        }

        return (min(max(pctVal / 100.0, 0), 1), speed, eta)
    }

    /// Chooses a clean media title:
    /// - If yt-dlp fell back to its Generic extractor (or returned a URL-stem / placeholder like `_TPL_`, `index`, `master`),
    ///   prefer the webpage/media `suggestedTitle` captured by UGE or the browser extension.
    /// - Otherwise (dedicated extractors like YouTube/Bilibili/Vimeo), use yt-dlp's extracted title.
    nonisolated static func resolvePreferredTitle(
        metadataTitle: String?,
        extractor: String?,
        sourceURL: URL,
        suggestedTitle: String?,
        lockSuggestedTitle: Bool = false
    ) -> String? {
        let cleanedMeta = metadataTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanedSuggested = suggestedTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if lockSuggestedTitle && !cleanedSuggested.isEmpty {
            return cleanedSuggested
        }
        let isGenericExtractor = (extractor ?? "").lowercased() == "generic"
        let urlStem = sourceURL.deletingPathExtension().lastPathComponent.lowercased()
        let metaMatchesURLStem = !urlStem.isEmpty && cleanedMeta.lowercased() == urlStem

        if !cleanedSuggested.isEmpty && (isGenericExtractor || cleanedMeta.isEmpty || isGenericStreamTitle(cleanedMeta) || metaMatchesURLStem) {
            return cleanedSuggested
        }
        if !cleanedMeta.isEmpty && !isGenericStreamTitle(cleanedMeta) {
            return cleanedMeta
        }
        if !cleanedSuggested.isEmpty {
            return cleanedSuggested
        }
        return cleanedMeta.isEmpty ? nil : cleanedMeta
    }

    nonisolated static func isGenericStreamTitle(_ title: String) -> Bool {
        let lower = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let genericNames: Set<String> = [
            "index", "master", "playlist", "chunklist", "manifest",
            "video", "audio", "stream", "media", "output", "play",
            "player", "embed", "watch", "hls", "dash", "main",
            "_tpl_", "tpl", "file", "clip", "source", "raw", "default", "untitled",
            "720p", "1080p", "2160p", "4k", "hd", "sd"
        ]
        if genericNames.contains(lower) {
            return true
        }
        // Check stripped extension (e.g. "index.m3u8" or "_TPL_.mp4")
        let base = (lower as NSString).deletingPathExtension
        if genericNames.contains(base) {
            return true
        }
        return false
    }

    nonisolated static func renameFileOnDisk(_ sourceURL: URL, toBaseName rawName: String) -> URL {
        let sanitized = sanitizeFilename(rawName)
        guard !sanitized.isEmpty else { return sourceURL }

        let dir = sourceURL.deletingLastPathComponent()
        let ext = sourceURL.pathExtension
        let targetName = ext.isEmpty ? sanitized : "\(sanitized).\(ext)"
        let targetURL = dir.appendingPathComponent(targetName)

        if targetURL.path == sourceURL.path {
            return sourceURL
        }

        let fm = FileManager.default
        var candidateURL = targetURL
        var suffix = 2
        while fm.fileExists(atPath: candidateURL.path) {
            let numbered = ext.isEmpty ? "\(sanitized) (\(suffix))" : "\(sanitized) (\(suffix)).\(ext)"
            candidateURL = dir.appendingPathComponent(numbered)
            suffix += 1
        }

        do {
            try fm.moveItem(at: sourceURL, to: candidateURL)
            return candidateURL
        } catch {
            LogManager.shared.error("Failed to rename \(sourceURL.lastPathComponent): \(error.localizedDescription)", category: "Engine")
            return sourceURL
        }
    }

    nonisolated static func sanitizeFilename(_ raw: String, maxUTF8Bytes: Int = 200) -> String {
        let fullWidthMap: [Character: String] = [
            "/": "／",
            ":": "：",
            "\\": "＼",
            "*": "＊",
            "?": "？",
            "\"": "＂",
            "<": "＜",
            ">": "＞",
            "|": "｜"
        ]

        var mapped = ""
        mapped.reserveCapacity(raw.count)
        for ch in raw {
            if let replacement = fullWidthMap[ch] {
                mapped.append(replacement)
            } else if ch.unicodeScalars.allSatisfy({ CharacterSet.controlCharacters.contains($0) }) {
                mapped.append(" ")
            } else {
                mapped.append(ch)
            }
        }

        let collapsed = mapped
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))

        // Enforce UTF-8 byte limit on whole Character boundaries so APFS/HFS+ (255-byte max) never fails
        guard collapsed.utf8.count > maxUTF8Bytes else {
            return collapsed
        }

        var truncated = ""
        var byteCount = 0
        for ch in collapsed {
            let chBytes = String(ch).utf8.count
            if byteCount + chBytes > maxUTF8Bytes {
                break
            }
            truncated.append(ch)
            byteCount += chBytes
        }
        return truncated.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    private func runProcessCapture(id: UUID, executable: String, arguments: [String]) async -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = Pipe()

        processRegistry.register(process, for: id)
        defer { processRegistry.remove(id: id) }

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try process.run()
                    let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    let text = process.terminationStatus == 0 ? String(data: data, encoding: .utf8) : nil
                    continuation.resume(returning: text)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private struct StreamResult: Sendable {
        let exitCode: Int32
        let lastErrorLine: String
    }

    private func runProcessStreaming(
        id: UUID,
        executable: String,
        arguments: [String],
        extraEnvironment: [String: String] = [:],
        onLine: @escaping @Sendable (String) -> Void
    ) async throws -> StreamResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "")
        env["PYTHONUNBUFFERED"] = "1"
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        processRegistry.register(process, for: id)
        defer { processRegistry.remove(id: id) }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let errorCollector = ErrorLineCollector()
                let stdoutBuffer = LineBuffer()
                let stderrBuffer = LineBuffer()

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    for line in stdoutBuffer.append(data) {
                        onLine(line)
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    guard !data.isEmpty else { return }
                    for line in stderrBuffer.append(data) {
                        errorCollector.record(line)
                        onLine(line)
                    }
                }

                do {
                    try process.run()
                    process.waitUntilExit()
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    for line in stdoutBuffer.append(remainingOut) {
                        onLine(line)
                    }
                    if let tail = stdoutBuffer.flush() {
                        onLine(tail)
                    }

                    let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    for line in stderrBuffer.append(remainingErr) {
                        errorCollector.record(line)
                        onLine(line)
                    }
                    if let tail = stderrBuffer.flush() {
                        errorCollector.record(tail)
                        onLine(tail)
                    }

                    continuation.resume(returning: StreamResult(
                        exitCode: process.terminationStatus,
                        lastErrorLine: errorCollector.latest()
                    ))
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

private final class ProcessRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var processes: [UUID: Process] = [:]

    func register(_ process: Process, for id: UUID) {
        lock.lock()
        processes[id] = process
        lock.unlock()
    }

    func remove(id: UUID) {
        lock.lock()
        processes.removeValue(forKey: id)
        lock.unlock()
    }

    func terminate(id: UUID) {
        lock.lock()
        let proc = processes.removeValue(forKey: id)
        lock.unlock()
        if let proc {
            Self.terminateProcessTree(proc)
        }
    }

    func terminateAll() {
        lock.lock()
        let all = Array(processes.values)
        processes.removeAll()
        lock.unlock()
        for proc in all {
            Self.terminateProcessTree(proc)
        }
    }

    private static func terminateProcessTree(_ process: Process) {
        guard process.isRunning else { return }
        let rootPID = process.processIdentifier
        let allPIDs = collectDescendantPIDs(of: rootPID) + [rootPID]

        // 1. Graceful SIGTERM first so yt-dlp can flush .part files
        for pid in allPIDs {
            kill(pid, SIGTERM)
        }

        // 2. Wait up to 0.5s for graceful shutdown
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline {
            let anyAlive = allPIDs.contains { kill($0, 0) == 0 }
            if !anyAlive { return }
            Thread.sleep(forTimeInterval: 0.05)
        }

        // 3. Escalate to SIGKILL for any stubborn process
        let remainingPIDs = collectDescendantPIDs(of: rootPID) + allPIDs
        for pid in Set(remainingPIDs) {
            if kill(pid, 0) == 0 {
                kill(pid, SIGKILL)
            }
        }
    }

    private static func collectDescendantPIDs(of parentPID: pid_t) -> [pid_t] {
        var result: [pid_t] = []
        var queue: [pid_t] = [parentPID]

        while let current = queue.first {
            queue.removeFirst()
            let byteCount = proc_listchildpids(current, nil, 0)
            guard byteCount > 0 else { continue }

            let count = Int(byteCount) / MemoryLayout<pid_t>.stride
            var children = [pid_t](repeating: 0, count: count)
            let actualBytes = proc_listchildpids(current, &children, byteCount)
            let actualCount = max(0, Int(actualBytes) / MemoryLayout<pid_t>.stride)

            for child in children.prefix(actualCount) where child > 0 {
                result.append(child)
                queue.append(child)
            }
        }
        return result
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""

    func append(_ data: Data) -> [String] {
        guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return [] }
        lock.lock()
        defer { lock.unlock() }

        buffer += chunk.replacingOccurrences(of: "\r", with: "\n")
        var lines: [String] = []
        while let newlineIndex = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<newlineIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer.removeSubrange(...newlineIndex)
            if !line.isEmpty {
                lines.append(line)
            }
        }
        return lines
    }

    func flush() -> String? {
        lock.lock()
        defer { lock.unlock() }
        let remaining = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return remaining.isEmpty ? nil : remaining
    }
}

private final class ErrorLineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lastLine: String = ""

    func record(_ line: String) {
        lock.lock()
        if line.contains("ERROR:") || !lastLine.contains("ERROR:") {
            lastLine = line
        }
        lock.unlock()
    }

    func latest() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lastLine
    }
}
