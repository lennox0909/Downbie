export type QualityPreset = 'best' | '2160' | '1080' | '720' | 'audio';

export type AudioFormat = 'mp3' | 'm4a' | 'flac';

export type SubtitleMode = 'none' | 'separateSRT' | 'embed';

export type PostprocessMode = 'remuxMP4' | 'hwMP4' | 'original';

export type DownloadStatusKind =
  | 'queued'
  | 'fetchingMetadata'
  | 'downloading'
  | 'postprocessing'
  | 'completed'
  | 'failed'
  | 'cancelled';

export interface DownloadStatus {
  kind: DownloadStatusKind;
  error?: string;
}

export interface DownloadOptions {
  quality: QualityPreset;
  audioFormat: AudioFormat;
  subtitleMode: SubtitleMode;
  subtitleLanguages: string;
  postprocess: PostprocessMode;
  outputDirectory: string;

  // Optional request context (used by UGE browser extraction)
  refererURL?: string;
  userAgent?: string;
  cookiesFilePath?: string;
  suggestedTitle?: string;

  // Optional custom postprocess script (.bat / .cmd / .ps1 / .sh)
  postprocessScriptPath?: string;

  // Memory & disk I/O optimization
  tempDirectory?: string;
  bufferSizeMB?: number;
  concurrentFragments?: number;
  minimizeDiskMetadataWrites?: boolean;
  enableAria2Acceleration?: boolean;
  aria2Connections?: number;
}

export interface DownloadItem {
  id: string;
  sourceURL: string;
  pageURL?: string;
  mediaURL?: string;
  createdAt: string;
  options: DownloadOptions;

  title: string;
  uploader?: string;
  durationSeconds?: number;
  thumbnailURL?: string;
  extractorName?: string;

  status: DownloadStatus;
  progress: number;
  speedText: string;
  etaText: string;
  detailMessage: string;
  outputFilePath?: string;
}

export interface HistoryRecord {
  id: string;
  sourceURL: string;
  pageURL?: string;
  mediaURL?: string;
  title: string;
  uploader?: string;
  hostLabel: string;
  durationSeconds?: number;
  thumbnailURL?: string;
  outputFilePath?: string;
  fileExists?: boolean;
  qualityLabel: string;
  completedAt: string;
}

export interface AppSettings {
  outputDirectoryPath: string;
  customYtDlpPath: string;
  customFFmpegPath: string;
  customAria2cPath: string;
  maxConcurrentDownloads: number;
  defaultQuality: QualityPreset;
  defaultAudioFormat: AudioFormat;
  defaultSubtitleMode: SubtitleMode;
  subtitleLanguages: string;
  defaultPostprocess: PostprocessMode;
  showInSystemTray: boolean;
  minimizeToTrayOnClose: boolean;
  enablePostprocessScript: boolean;
  postprocessScriptPath: string;
  enableMCPServer: boolean;
  mcpPort: number;
  notifyOnComplete: boolean;
  enableCustomTempDir: boolean;
  customTempDirPath: string;
  downloadBufferSizeMB: number;
  concurrentFragments: number;
  minimizeDiskMetadataWrites: boolean;
  enableAria2Acceleration: boolean;
  aria2Connections: number;
  ugeDefaultMuted: boolean;
}

export interface ToolInfo {
  name: string;
  path?: string;
  version?: string;
  isAvailable: boolean;
}

export interface ToolEnvironmentStatus {
  ytDlp: ToolInfo;
  ffmpeg: ToolInfo;
  aria2c: ToolInfo;
  isReadyForDownload: boolean;
}

export interface UGEBookmark {
  id: string;
  title: string;
  url: string;
  createdAt: string;
}

export type SniffedMediaKind = 'hls' | 'dash' | 'video' | 'audio' | 'subtitle' | 'embed';

export interface SniffedMedia {
  id: string;
  url: string;
  source: string;
  mime: string;
  title?: string;
  kind: SniffedMediaKind;
  detectedAt: string;
}

export type SearchPlatform = 'ytsearch12' | 'bilisearch12';

export interface SearchResultItem {
  id: string;
  title: string;
  url: string;
  channel?: string;
  durationSeconds?: number;
  thumbnailURL?: string;
  viewCount?: number;
}

export interface URLInspectionResult {
  supported: boolean;
  title?: string;
  uploader?: string;
  extractor?: string;
  durationSeconds?: number;
  maxHeight?: number;
  errorMessage?: string;
}

export interface DownbieBackupBundle {
  schemaVersion: number;
  exportedAt: string;
  settings: Partial<AppSettings>;
  ugeDefaultHomepageURL: string;
  ugeBookmarks: UGEBookmark[];
  historyRecords: HistoryRecord[];
}
