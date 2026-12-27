import Foundation

enum SniffedMediaKind: String, CaseIterable, Sendable {
    case embed = "EMBED"
    case hls = "HLS"
    case dash = "DASH"
    case video = "VIDEO"
    case audio = "AUDIO"
    case subtitle = "SUB"

    var badgeColorName: String {
        switch self {
        case .embed: return "red"
        case .hls: return "blue"
        case .dash: return "purple"
        case .video: return "green"
        case .audio: return "orange"
        case .subtitle: return "gray"
        }
    }

    static func detect(url: URL, mimeType: String? = nil) -> SniffedMediaKind? {
        let lowerPath = url.path.lowercased()
        let lowerFull = url.absoluteString.lowercased()
        let lowerHost = (url.host ?? "").lowercased()
        let lowerMime = (mimeType ?? "").lowercased()

        // Skip tiny segment chunks so the list stays focused on playlists and media files
        if lowerPath.hasSuffix(".ts") || lowerPath.hasSuffix(".m4s") {
            return nil
        }

        // Embedded video platforms (YouTube, Vimeo, Bilibili, Dailymotion, Twitch, etc.)
        if isEmbeddedVideoURL(host: lowerHost, path: lowerPath, full: lowerFull) {
            return .embed
        }

        if lowerPath.hasSuffix(".m3u8") || lowerFull.contains(".m3u8?") || lowerMime.contains("mpegurl") {
            return .hls
        }
        if lowerPath.hasSuffix(".mpd") || lowerFull.contains(".mpd?") || lowerMime.contains("dash+xml") {
            return .dash
        }
        if lowerPath.hasSuffix(".mp4") || lowerPath.hasSuffix(".m4v") || lowerPath.hasSuffix(".webm") || lowerPath.hasSuffix(".mov") || lowerMime.hasPrefix("video/") {
            return .video
        }
        if lowerPath.hasSuffix(".mp3") || lowerPath.hasSuffix(".m4a") || lowerPath.hasSuffix(".aac") || lowerPath.hasSuffix(".ogg") || lowerPath.hasSuffix(".flac") || lowerMime.hasPrefix("audio/") {
            return .audio
        }
        if lowerPath.hasSuffix(".vtt")
            || lowerPath.hasSuffix(".srt")
            || lowerPath.hasSuffix(".ass")
            || lowerPath.hasSuffix(".ttml")
            || lowerPath.hasSuffix(".lrc")
            || lowerMime.contains("text/vtt")
            || lowerMime.contains("application/ttml+xml")
            || lowerMime.contains("application/x-subrip") {
            return .subtitle
        }
        // YouTube manual & auto-generated (ASR) subtitles via /api/timedtext
        if (lowerHost.contains("youtube.com") || lowerHost.contains("youtube-nocookie.com"))
            && lowerPath.contains("/api/timedtext") {
            return .subtitle
        }
        return nil
    }

    static func isEmbeddedVideoURL(host: String, path: String, full: String) -> Bool {
        if (host.contains("youtube.com") || host.contains("youtube-nocookie.com")) &&
            (path.hasPrefix("/embed/") || path.hasPrefix("/shorts/") || path == "/watch") {
            return true
        }
        if host == "youtu.be" && path.count > 1 {
            return true
        }
        if host.contains("vimeo.com") && (path.hasPrefix("/video/") || full.contains("player.vimeo.com")) {
            return true
        }
        if host.contains("bilibili.com") && (host.contains("player.bilibili.com") || path.hasPrefix("/video/")) {
            return true
        }
        if host.contains("dailymotion.com") && path.contains("/embed/video/") {
            return true
        }
        if host.contains("player.twitch.tv") || host.contains("clips.twitch.tv") {
            return true
        }
        if host.contains("loom.com") && path.hasPrefix("/embed/") {
            return true
        }
        if host.contains("wistia.net") && path.contains("/embed/") {
            return true
        }
        if host.contains("streamable.com") && (path.hasPrefix("/e/") || path.hasPrefix("/o/")) {
            return true
        }
        return false
    }

    static func canonicalizeURL(_ url: URL) -> URL {
        let host = (url.host ?? "").lowercased()
        let path = url.path

        // Convert youtube-nocookie.com/embed/<id> or youtube.com/embed/<id> to canonical watch URL
        if (host.contains("youtube.com") || host.contains("youtube-nocookie.com")),
           path.hasPrefix("/embed/") {
            let videoID = String(path.dropFirst("/embed/".count))
                .split(separator: "/")
                .first
                .map(String.init) ?? ""
            if !videoID.isEmpty, let canonical = URL(string: "https://www.youtube.com/watch?v=\(videoID)") {
                return canonical
            }
        }
        return url
    }
}

struct SniffedMedia: Identifiable, Hashable, Sendable {
    let id: UUID
    let url: URL
    let kind: SniffedMediaKind
    let title: String?
    let source: String
    let pageURL: URL?
    let pageTitle: String?
    let detectedAt: Date

    init(
        id: UUID = UUID(),
        url: URL,
        kind: SniffedMediaKind,
        title: String? = nil,
        source: String,
        pageURL: URL?,
        pageTitle: String?,
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.url = url
        self.kind = kind
        self.title = title
        self.source = source
        self.pageURL = pageURL
        self.pageTitle = pageTitle
        self.detectedAt = detectedAt
    }

    var displayFilename: String {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        let last = url.lastPathComponent
        return last.isEmpty || last == "/" ? (url.host ?? url.absoluteString) : last
    }

    var badgeText: String {
        if kind == .embed {
            let host = (url.host ?? "").lowercased()
            if host.contains("youtube") || host == "youtu.be" { return "YouTube" }
            if host.contains("vimeo") { return "Vimeo" }
            if host.contains("bilibili") { return "Bilibili" }
            if host.contains("dailymotion") { return "Dailymotion" }
            if host.contains("twitch") { return "Twitch" }
            if host.contains("loom") { return "Loom" }
        }
        if kind == .subtitle {
            let lowerFull = url.absoluteString.lowercased()
            if lowerFull.contains("/api/timedtext") {
                if lowerFull.contains("tlang=") { return "自動翻譯" }
                if lowerFull.contains("kind=asr") { return "自動字幕" }
                return "YT 字幕"
            }
        }
        return kind.rawValue
    }
}

enum UGEUserAgentMode: String, CaseIterable, Identifiable, Sendable {
    case macOSSafari = "macOSSafari"
    case iOSSafari = "iOSSafari"
    case custom = "custom"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .macOSSafari: return "macOS Safari"
        case .iOSSafari: return "iOS Safari（優先 HLS）"
        case .custom: return "自訂 User-Agent"
        }
    }

    var defaultUserAgent: String {
        switch self {
        case .macOSSafari:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        case .iOSSafari:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        case .custom:
            return ""
        }
    }
}
