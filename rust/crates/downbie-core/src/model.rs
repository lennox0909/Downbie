use std::path::PathBuf;

use chrono::Utc;
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum QualityPreset {
    #[default]
    #[serde(rename = "best")]
    Best,
    #[serde(rename = "2160")]
    UHD4K,
    #[serde(rename = "1080")]
    FullHd,
    #[serde(rename = "720")]
    Hd720,
    #[serde(rename = "audio")]
    Audio,
}

impl QualityPreset {
    pub const ALL: [Self; 5] = [
        Self::Best,
        Self::UHD4K,
        Self::FullHd,
        Self::Hd720,
        Self::Audio,
    ];

    pub const LABELS: [&'static str; 5] = ["最高畫質", "4K", "1080p", "720p", "純音訊"];

    pub fn from_index(index: usize) -> Self {
        Self::ALL.get(index).copied().unwrap_or_default()
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Best => "best",
            Self::UHD4K => "2160",
            Self::FullHd => "1080",
            Self::Hd720 => "720",
            Self::Audio => "audio",
        }
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum AudioFormat {
    #[default]
    Mp3,
    M4a,
    Flac,
}

impl AudioFormat {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Mp3 => "mp3",
            Self::M4a => "m4a",
            Self::Flac => "flac",
        }
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum SubtitleMode {
    #[default]
    #[serde(rename = "none")]
    None,
    #[serde(rename = "separateSRT")]
    SeparateSrt,
    #[serde(rename = "embed")]
    Embed,
}

impl SubtitleMode {
    pub const ALL: [Self; 3] = [Self::None, Self::SeparateSrt, Self::Embed];
    pub const LABELS: [&'static str; 3] = ["不下載字幕", "獨立 SRT", "內嵌字幕"];

    pub fn from_index(index: usize) -> Self {
        Self::ALL.get(index).copied().unwrap_or_default()
    }

    pub fn index(self) -> usize {
        Self::ALL
            .iter()
            .position(|candidate| *candidate == self)
            .unwrap_or(0)
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum PostprocessMode {
    #[default]
    #[serde(rename = "remuxMP4")]
    RemuxMp4,
    #[serde(rename = "hwMP4")]
    HwMp4,
    #[serde(rename = "original")]
    Original,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DownloadStatusKind {
    #[default]
    Queued,
    FetchingMetadata,
    Downloading,
    Postprocessing,
    Completed,
    Failed,
    Cancelled,
}

impl DownloadStatusKind {
    pub fn is_active(self) -> bool {
        matches!(
            self,
            Self::Queued | Self::FetchingMetadata | Self::Downloading | Self::Postprocessing
        )
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Queued => "等待中",
            Self::FetchingMetadata => "取得中繼資料",
            Self::Downloading => "下載中",
            Self::Postprocessing => "後製處理",
            Self::Completed => "已完成",
            Self::Failed => "失敗",
            Self::Cancelled => "已取消",
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct DownloadStatus {
    pub kind: DownloadStatusKind,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

impl DownloadStatus {
    pub fn new(kind: DownloadStatusKind) -> Self {
        Self { kind, error: None }
    }

    pub fn failed(message: impl Into<String>) -> Self {
        Self {
            kind: DownloadStatusKind::Failed,
            error: Some(message.into()),
        }
    }
}

fn default_subtitle_languages() -> String {
    "zh-TW,zh,en".to_string()
}

fn default_buffer_size() -> u32 {
    16
}

fn default_fragments() -> u32 {
    4
}

fn default_true() -> bool {
    true
}

fn default_aria2_connections() -> u32 {
    16
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct DownloadOptions {
    pub quality: QualityPreset,
    pub audio_format: AudioFormat,
    pub subtitle_mode: SubtitleMode,
    pub subtitle_languages: String,
    pub postprocess: PostprocessMode,
    pub output_directory: PathBuf,
    #[serde(rename = "refererURL", alias = "refererUrl")]
    pub referer_url: Option<String>,
    pub user_agent: Option<String>,
    pub cookies_file_path: Option<PathBuf>,
    pub suggested_title: Option<String>,
    pub custom_filename_locked: bool,
    pub postprocess_script_path: Option<PathBuf>,
    pub temp_directory: Option<PathBuf>,
    #[serde(rename = "bufferSizeMB", alias = "bufferSizeMb")]
    pub buffer_size_mb: u32,
    pub concurrent_fragments: u32,
    pub minimize_disk_metadata_writes: bool,
    pub enable_aria2_acceleration: bool,
    pub aria2_connections: u32,
}

impl Default for DownloadOptions {
    fn default() -> Self {
        Self {
            quality: QualityPreset::default(),
            audio_format: AudioFormat::default(),
            subtitle_mode: SubtitleMode::default(),
            subtitle_languages: default_subtitle_languages(),
            postprocess: PostprocessMode::default(),
            output_directory: PathBuf::new(),
            referer_url: None,
            user_agent: None,
            cookies_file_path: None,
            suggested_title: None,
            custom_filename_locked: false,
            postprocess_script_path: None,
            temp_directory: None,
            buffer_size_mb: default_buffer_size(),
            concurrent_fragments: default_fragments(),
            minimize_disk_metadata_writes: default_true(),
            enable_aria2_acceleration: false,
            aria2_connections: default_aria2_connections(),
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct VideoMetadata {
    pub title: Option<String>,
    pub uploader: Option<String>,
    pub duration: Option<f64>,
    #[serde(rename = "thumbnailURL", alias = "thumbnailUrl")]
    pub thumbnail_url: Option<String>,
    pub extractor: Option<String>,
    #[serde(rename = "webpageURL", alias = "webpageUrl")]
    pub webpage_url: Option<String>,
    #[serde(rename = "mediaURL", alias = "mediaUrl")]
    pub media_url: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum DownloadEvent {
    StageChanged(DownloadStatus),
    MetadataLoaded(VideoMetadata),
    Progress {
        fraction: f64,
        speed: String,
        eta: String,
    },
    Detail(String),
    OutputFile(PathBuf),
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct DownloadItem {
    pub id: String,
    #[serde(rename = "sourceURL", alias = "sourceUrl")]
    pub source_url: String,
    #[serde(rename = "pageURL", alias = "pageUrl")]
    pub page_url: Option<String>,
    #[serde(rename = "mediaURL", alias = "mediaUrl")]
    pub media_url: Option<String>,
    pub created_at: String,
    pub options: DownloadOptions,
    pub title: String,
    pub uploader: Option<String>,
    pub duration_seconds: Option<f64>,
    #[serde(rename = "thumbnailURL", alias = "thumbnailUrl")]
    pub thumbnail_url: Option<String>,
    pub extractor_name: Option<String>,
    pub status: DownloadStatus,
    pub progress: f64,
    pub speed_text: String,
    pub eta_text: String,
    pub detail_message: String,
    pub output_file_path: Option<PathBuf>,
}

impl Default for DownloadItem {
    fn default() -> Self {
        Self {
            id: String::new(),
            source_url: String::new(),
            page_url: None,
            media_url: None,
            created_at: String::new(),
            options: DownloadOptions::default(),
            title: String::new(),
            uploader: None,
            duration_seconds: None,
            thumbnail_url: None,
            extractor_name: None,
            status: DownloadStatus::default(),
            progress: 0.0,
            speed_text: String::new(),
            eta_text: String::new(),
            detail_message: String::new(),
            output_file_path: None,
        }
    }
}

impl DownloadItem {
    pub fn new(source_url: impl Into<String>, options: DownloadOptions) -> Self {
        let source_url = source_url.into();
        let title = options
            .suggested_title
            .as_deref()
            .map(str::trim)
            .filter(|title| !title.is_empty())
            .unwrap_or(&source_url)
            .to_string();
        Self {
            id: Uuid::new_v4().to_string(),
            page_url: Some(
                options
                    .referer_url
                    .clone()
                    .unwrap_or_else(|| source_url.clone()),
            ),
            media_url: Some(source_url.clone()),
            created_at: Utc::now().to_rfc3339(),
            source_url,
            options,
            title,
            ..Self::default()
        }
    }

    pub fn is_active(&self) -> bool {
        self.status.kind.is_active()
    }

    pub fn apply_event(&mut self, event: DownloadEvent) {
        if matches!(
            self.status.kind,
            DownloadStatusKind::Completed
                | DownloadStatusKind::Failed
                | DownloadStatusKind::Cancelled
        ) {
            return;
        }

        match event {
            DownloadEvent::StageChanged(status) => self.status = status,
            DownloadEvent::MetadataLoaded(metadata) => {
                if let Some(title) = metadata.title {
                    self.title = title;
                }
                if metadata.uploader.is_some() {
                    self.uploader = metadata.uploader;
                }
                if metadata.duration.is_some() {
                    self.duration_seconds = metadata.duration;
                }
                if metadata.thumbnail_url.is_some() {
                    self.thumbnail_url = metadata.thumbnail_url;
                }
                if metadata.extractor.is_some() {
                    self.extractor_name = metadata.extractor;
                }
                if metadata.webpage_url.is_some() {
                    self.page_url = metadata.webpage_url;
                }
                if metadata.media_url.is_some() {
                    self.media_url = metadata.media_url;
                }
            }
            DownloadEvent::Progress {
                fraction,
                speed,
                eta,
            } => {
                self.progress = fraction.clamp(0.0, 1.0);
                self.speed_text = speed;
                self.eta_text = eta;
            }
            DownloadEvent::Detail(message) => self.detail_message = message,
            DownloadEvent::OutputFile(path) => self.output_file_path = Some(path),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deserialize_electron_style_item_and_default_new_fields() {
        let json = r#"{
            "id": "task-1",
            "sourceURL": "https://example.com/video",
            "createdAt": "2026-01-01T00:00:00Z",
            "options": {
                "quality": "1080",
                "audioFormat": "mp3",
                "subtitleMode": "separateSRT",
                "subtitleLanguages": "zh-TW,en",
                "postprocess": "remuxMP4",
                "outputDirectory": "D:\\Downloads",
                "bufferSizeMB": 32
            },
            "title": "Example",
            "status": { "kind": "downloading" },
            "progress": 0.25,
            "speedText": "1MiB/s",
            "etaText": "10s",
            "detailMessage": ""
        }"#;

        let mut item: DownloadItem = serde_json::from_str(json).unwrap();
        assert_eq!(item.source_url, "https://example.com/video");
        assert_eq!(item.options.quality, QualityPreset::FullHd);
        assert_eq!(item.options.subtitle_mode, SubtitleMode::SeparateSrt);
        assert_eq!(item.status.kind, DownloadStatusKind::Downloading);
        assert_eq!(item.options.buffer_size_mb, 32);
        assert!(item.options.minimize_disk_metadata_writes);

        item.options.referer_url = Some("https://example.com/".to_string());
        let encoded = serde_json::to_value(&item).unwrap();
        assert_eq!(encoded["sourceURL"], "https://example.com/video");
        assert_eq!(encoded["options"]["refererURL"], "https://example.com/");
        assert_eq!(encoded["options"]["bufferSizeMB"], 32);
        assert!(encoded["options"].get("bufferSizeMb").is_none());
        assert!(encoded.get("sourceUrl").is_none());
    }

    #[test]
    fn cancelled_item_ignores_late_events() {
        let mut item = DownloadItem::new("https://example.com/video", DownloadOptions::default());
        item.status = DownloadStatus::new(DownloadStatusKind::Cancelled);
        item.apply_event(DownloadEvent::Progress {
            fraction: 0.8,
            speed: "1MiB/s".to_string(),
            eta: "5s".to_string(),
        });
        assert_eq!(item.progress, 0.0);
        assert_eq!(item.status.kind, DownloadStatusKind::Cancelled);
    }
}
