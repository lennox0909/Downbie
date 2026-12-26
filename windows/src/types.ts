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
  refererURL?: string;
  userAgent?: string;
  cookiesFilePath?: string;
  suggestedTitle?: string;
  postprocessScriptPath?: string;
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

export interface UGEBookmarkState {
  defaultHomepageURL: string;
  bookmarks: UGEBookmark[];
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

export interface DownbieAPI {
  getItems: () => Promise<DownloadItem[]>;
  getStats: () => Promise<{ activeCount: number; completedCount: number; overallProgress: number }>;
  enqueueText: (text: string, options?: Partial<DownloadOptions>) => Promise<number>;
  enqueueFromClipboard: () => Promise<number>;
  cancelDownload: (id: string) => Promise<void>;
  retryDownload: (id: string) => Promise<void>;
  removeDownload: (id: string) => Promise<void>;
  clearFinished: () => Promise<void>;
  getSettings: () => Promise<AppSettings>;
  updateSettings: (patch: Partial<AppSettings>) => Promise<AppSettings>;
  getToolStatus: () => Promise<ToolEnvironmentStatus>;
  refreshTools: () => Promise<ToolEnvironmentStatus>;
  selectDirectory: (defaultPath?: string) => Promise<string | null>;
  selectFile: (filters?: Array<{ name: string; extensions: string[] }>) => Promise<string | null>;
  getHistory: () => Promise<HistoryRecord[]>;
  removeHistory: (id: string) => Promise<HistoryRecord[]>;
  clearHistory: () => Promise<void>;
  searchVideos: (query: string, platform: SearchPlatform) => Promise<SearchResultItem[]>;
  openFile: (filePath: string) => Promise<void>;
  showInFolder: (filePath: string) => Promise<void>;
  openExternal: (url: string) => Promise<void>;
  copyText: (text: string) => Promise<void>;
  getMCPStatus: () => Promise<{ isRunning: boolean; port: number; endpoint: string; lastError?: string }>;
  exportBackup: () => Promise<{ ok: boolean; filePath?: string; error?: string }>;
  importBackup: () => Promise<{ ok: boolean; message?: string; error?: string }>;
  openUGEWindow: (initialURL?: string) => Promise<void>;
  getUGEBookmarks: () => Promise<UGEBookmarkState>;
  addUGEBookmark: (title: string, url: string) => Promise<UGEBookmarkState>;
  removeUGEBookmark: (id: string) => Promise<UGEBookmarkState>;
  setUGEDefaultHomepage: (url: string) => Promise<UGEBookmarkState>;
  exportUGECookies: (targetURL?: string) => Promise<string | undefined>;
  getUGEPreloadPath: () => Promise<string>;
  onStateChanged: (callback: () => void) => () => void;
  onNotice: (callback: (message: string) => void) => () => void;
  onOpenAddModal: (callback: () => void) => () => void;
  onOpenSettingsModal: (callback: () => void) => () => void;
}

export interface WebviewElement extends HTMLElement {
  src: string;
  preload: string;
  partition: string;
  useragent: string;
  loadURL: (url: string) => void;
  reload: () => void;
  goBack: () => void;
  goForward: () => void;
  getURL: () => string;
  getTitle: () => string;
  setAudioMuted: (muted: boolean) => void;
}

declare global {
  interface Window {
    downbieAPI: DownbieAPI;
  }
}
