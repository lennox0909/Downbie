import { app } from 'electron';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { AppSettings, DownloadOptions } from '../models/types';

export function getDefaultOutputDirectory(): string {
  try {
    return path.join(app.getPath('downloads'), 'Downbie');
  } catch {
    return path.join(process.env.USERPROFILE || process.env.HOME || '.', 'Downloads', 'Downbie');
  }
}

export function createDefaultSettings(): AppSettings {
  return {
    outputDirectoryPath: getDefaultOutputDirectory(),
    customYtDlpPath: '',
    customFFmpegPath: '',
    customAria2cPath: '',
    maxConcurrentDownloads: 3,
    defaultQuality: 'best',
    defaultAudioFormat: 'mp3',
    defaultSubtitleMode: 'none',
    subtitleLanguages: 'zh-Hant,zh-TW,zh,en',
    defaultPostprocess: 'remuxMP4',
    showInSystemTray: true,
    minimizeToTrayOnClose: true,
    enablePostprocessScript: false,
    postprocessScriptPath: '',
    enableMCPServer: false,
    mcpPort: 41920,
    notifyOnComplete: true,
    enableCustomTempDir: false,
    customTempDirPath: '',
    downloadBufferSizeMB: 16,
    concurrentFragments: 4,
    minimizeDiskMetadataWrites: true,
    enableAria2Acceleration: true,
    aria2Connections: 16,
    ugeDefaultMuted: false,
  };
}

export class SettingsStore {
  private settings: AppSettings;
  private filePath: string;

  constructor(userDataDir?: string) {
    const dir = userDataDir ?? app.getPath('userData');
    this.filePath = path.join(dir, 'settings.json');
    this.settings = this.load();
  }

  getAll(): AppSettings {
    return { ...this.settings };
  }

  update(patch: Partial<AppSettings>): AppSettings {
    const next: AppSettings = {
      ...this.settings,
      ...patch,
    };
    next.maxConcurrentDownloads = Math.max(1, Math.min(10, Number(next.maxConcurrentDownloads) || 3));
    next.mcpPort = next.mcpPort >= 1024 && next.mcpPort <= 65535 ? next.mcpPort : 41920;
    next.downloadBufferSizeMB = Math.max(1, Math.min(128, Number(next.downloadBufferSizeMB) || 16));
    next.concurrentFragments = Math.max(1, Math.min(16, Number(next.concurrentFragments) || 4));
    next.aria2Connections = Math.max(1, Math.min(16, Number(next.aria2Connections) || 16));

    this.settings = next;
    this.save();
    return this.getAll();
  }

  makeCurrentOptions(): DownloadOptions {
    const s = this.settings;
    const trimmedScript = s.postprocessScriptPath.trim();
    const activeScript = s.enablePostprocessScript && trimmedScript ? trimmedScript : undefined;
    const trimmedTemp = s.customTempDirPath.trim();
    const activeTemp = s.enableCustomTempDir && trimmedTemp ? trimmedTemp : undefined;

    return {
      quality: s.defaultQuality,
      audioFormat: s.defaultAudioFormat,
      subtitleMode: s.defaultSubtitleMode,
      subtitleLanguages: s.subtitleLanguages,
      postprocess: s.defaultPostprocess,
      outputDirectory: s.outputDirectoryPath || getDefaultOutputDirectory(),
      postprocessScriptPath: activeScript,
      tempDirectory: activeTemp,
      bufferSizeMB: s.downloadBufferSizeMB,
      concurrentFragments: s.concurrentFragments,
      minimizeDiskMetadataWrites: s.minimizeDiskMetadataWrites,
      enableAria2Acceleration: s.enableAria2Acceleration,
      aria2Connections: s.aria2Connections,
    };
  }

  private load(): AppSettings {
    const defaults = createDefaultSettings();
    try {
      if (!fs.existsSync(this.filePath)) {
        return defaults;
      }
      const raw = fs.readFileSync(this.filePath, 'utf-8');
      const parsed = JSON.parse(raw) as Partial<AppSettings>;
      return { ...defaults, ...parsed };
    } catch {
      return defaults;
    }
  }

  private save(): void {
    try {
      fs.mkdirSync(path.dirname(this.filePath), { recursive: true });
      fs.writeFileSync(this.filePath, JSON.stringify(this.settings, null, 2), 'utf-8');
    } catch {
      // Non-fatal persistence error
    }
  }
}
