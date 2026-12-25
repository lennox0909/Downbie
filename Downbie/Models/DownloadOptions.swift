import Foundation

enum QualityPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case best = "best"
    case uhd4K = "2160"
    case fullHD = "1080"
    case hd720 = "720"
    case audioOnly = "audio"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .best: return "最高畫質（含 4K/8K）"
        case .uhd4K: return "4K UHD (2160p)"
        case .fullHD: return "Full HD (1080p)"
        case .hd720: return "HD (720p)"
        case .audioOnly: return "僅音訊"
        }
    }

    var shortLabel: String {
        switch self {
        case .best: return "最高畫質"
        case .uhd4K: return "4K"
        case .fullHD: return "1080p"
        case .hd720: return "720p"
        case .audioOnly: return "純音訊"
        }
    }
}

enum AudioFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case mp3 = "mp3"
    case m4a = "m4a"
    case flac = "flac"

    var id: String { rawValue }

    var displayName: String {
        rawValue.uppercased()
    }
}

enum SubtitleMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "none"
    case separateSRT = "separateSRT"
    case embed = "embed"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "不下載字幕"
        case .separateSRT: return "獨立 .srt 字幕檔"
        case .embed: return "內嵌軟字幕"
        }
    }
}

enum PostprocessMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case remuxMP4 = "remuxMP4"
    case videoToolboxMP4 = "videoToolboxMP4"
    case original = "original"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .remuxMP4: return "智慧無損封裝 MP4（保留 AV1/H.264）"
        case .videoToolboxMP4: return "相容 MP4 轉碼（VideoToolbox 硬體加速）"
        case .original: return "保留原始格式"
        }
    }

    var shortLabel: String {
        switch self {
        case .remuxMP4: return "無損 MP4"
        case .videoToolboxMP4: return "硬體轉碼 MP4"
        case .original: return "原始格式"
        }
    }
}

struct DownloadOptions: Codable, Equatable, Sendable {
    var quality: QualityPreset
    var audioFormat: AudioFormat
    var subtitleMode: SubtitleMode
    var subtitleLanguages: String
    var postprocess: PostprocessMode
    var outputDirectory: URL

    // Optional request context (used by UGE browser extraction)
    var refererURL: URL? = nil
    var userAgent: String? = nil
    var cookiesFilePath: String? = nil
    var suggestedTitle: String? = nil

    // Optional custom postprocess shell script
    var postprocessScriptPath: String? = nil

    // Memory & disk I/O optimization
    var tempDirectory: URL? = nil
    var bufferSizeMB: Int? = nil
    var concurrentFragments: Int? = nil
    var minimizeDiskMetadataWrites: Bool? = nil
    var enableAria2Acceleration: Bool? = nil
    var aria2Connections: Int? = nil

    var summaryTags: [String] {
        var tags: [String] = [quality.shortLabel]
        if quality == .audioOnly {
            tags.append(audioFormat.displayName)
        } else {
            tags.append(postprocess.shortLabel)
        }
        if subtitleMode != .none {
            tags.append(subtitleMode == .embed ? "內嵌字幕" : "SRT 字幕")
        }
        if cookiesFilePath != nil {
            tags.append("UGE Cookie")
        }
        if tempDirectory != nil {
            tags.append("RAM 暫存")
        }
        if enableAria2Acceleration == true {
            tags.append("多連線加速")
        }
        if let script = postprocessScriptPath, !script.isEmpty {
            tags.append("自訂腳本")
        }
        return tags
    }
}
