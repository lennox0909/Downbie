import { app, clipboard, Notification } from 'electron';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { randomUUID } from 'node:crypto';
import { DownloadItem, DownloadOptions, ToolEnvironmentStatus } from '../models/types';
import { extractURLs, parseIncomingURL } from '../utils/format';
import { DownloadEngine } from './downloadEngine';
import { HistoryStore } from './historyStore';
import { SettingsStore } from './settingsStore';
import { inspectToolEnvironment } from './toolLocator';

export class DownloadManager {
  private items: DownloadItem[] = [];
  private runningIds = new Set<string>();
  private toolStatus: ToolEnvironmentStatus = {
    ytDlp: { name: 'yt-dlp', isAvailable: false },
    ffmpeg: { name: 'ffmpeg', isAvailable: false },
    aria2c: { name: 'aria2c', isAvailable: false },
    isReadyForDownload: false,
  };
  private isTerminating = false;
  private queueFilePath: string;
  private engine = new DownloadEngine();
  private onStateChanged?: () => void;
  private onNotice?: (message: string) => void;

  constructor(
    private settingsStore: SettingsStore,
    private historyStore: HistoryStore,
    callbacks?: {
      onStateChanged?: () => void;
      onNotice?: (message: string) => void;
    },
    userDataDir?: string
  ) {
    const dir = userDataDir ?? app.getPath('userData');
    this.queueFilePath = path.join(dir, 'queue.json');
    this.onStateChanged = callbacks?.onStateChanged;
    this.onNotice = callbacks?.onNotice;

    const resumed = this.restoreQueue();
    void this.refreshTools().then(() => {
      if (resumed > 0) {
        this.emitNotice(`已自動續傳 ${resumed} 個未完成的下載任務`);
        this.processQueue();
      }
    });
  }

  getItems(): DownloadItem[] {
    return this.items;
  }

  getToolStatus(): ToolEnvironmentStatus {
    return this.toolStatus;
  }

  getStats(): { activeCount: number; completedCount: number; overallProgress: number } {
    const active = this.items.filter((i) => this.isStatusActive(i.status.kind));
    const completed = this.items.filter((i) => i.status.kind === 'completed').length;
    const overallProgress =
      active.length > 0 ? active.reduce((acc, i) => acc + i.progress, 0) / active.length : 0;
    return {
      activeCount: active.length,
      completedCount: completed,
      overallProgress,
    };
  }

  async refreshTools(): Promise<ToolEnvironmentStatus> {
    const s = this.settingsStore.getAll();
    this.toolStatus = await inspectToolEnvironment(
      s.customYtDlpPath,
      s.customFFmpegPath,
      s.customAria2cPath
    );
    this.emitState();
    return this.toolStatus;
  }

  enqueueText(text: string, customOptions?: Partial<DownloadOptions>): number {
    const urls = extractURLs(text);
    return this.enqueueURLs(urls, customOptions);
  }

  enqueueFromClipboard(): number {
    const text = clipboard.readText() || '';
    const urls = extractURLs(text);
    if (urls.length === 0) {
      this.emitNotice('剪貼簿中沒有偵測到有效網址');
      return 0;
    }
    return this.enqueueURLs(urls);
  }

  enqueueURLs(rawUrls: string[], customOptions?: Partial<DownloadOptions>): number {
    const entries: Array<{ url: string; title?: string }> = [];
    const seen = new Set<string>();

    for (const raw of rawUrls) {
      const parsed = parseIncomingURL(raw);
      if (parsed && !seen.has(parsed.url)) {
        seen.add(parsed.url);
        entries.push(parsed);
      }
    }

    if (entries.length === 0) return 0;

    let duplicateCount = 0;
    const baseOptions = this.settingsStore.makeCurrentOptions();

    for (const entry of entries) {
      if (this.historyStore.contains(entry.url)) {
        duplicateCount++;
      }
      const options: DownloadOptions = {
        ...baseOptions,
        ...customOptions,
        outputDirectory: customOptions?.outputDirectory || baseOptions.outputDirectory,
      };
      if (!options.suggestedTitle && entry.title) {
        options.suggestedTitle = entry.title;
      }

      const item: DownloadItem = {
        id: randomUUID(),
        sourceURL: entry.url,
        pageURL: options.refererURL ?? entry.url,
        mediaURL: entry.url,
        createdAt: new Date().toISOString(),
        options,
        title: options.suggestedTitle?.trim() || entry.url,
        status: { kind: 'queued' },
        progress: 0,
        speedText: '',
        etaText: '',
        detailMessage: '',
      };

      this.items.unshift(item);
    }

    this.saveQueue();
    this.emitNotice(
      duplicateCount > 0
        ? `已加入 ${entries.length} 個任務（其中 ${duplicateCount} 個曾下載過）`
        : `已加入 ${entries.length} 個下載任務`
    );
    this.emitState();
    this.processQueue();
    return entries.length;
  }

  cancel(id: string): void {
    const item = this.items.find((i) => i.id === id);
    if (!item) return;
    item.status = { kind: 'cancelled' };
    item.speedText = '';
    item.etaText = '';
    this.runningIds.delete(id);
    this.engine.cancel(id);
    this.saveQueue();
    this.emitState();
    this.processQueue();
  }

  retry(id: string): void {
    const item = this.items.find((i) => i.id === id);
    if (!item) return;
    item.status = { kind: 'queued' };
    item.progress = 0;
    item.speedText = '';
    item.etaText = '';
    item.detailMessage = '';
    this.saveQueue();
    this.emitState();
    this.processQueue();
  }

  remove(id: string): void {
    this.cancel(id);
    this.items = this.items.filter((i) => i.id !== id);
    this.saveQueue();
    this.emitState();
  }

  clearFinished(): void {
    this.items = this.items.filter((i) => this.isStatusActive(i.status.kind));
    this.saveQueue();
    this.emitState();
  }

  processQueue(): void {
    if (this.isTerminating) return;
    const maxConcurrent = Math.max(1, Math.min(10, this.settingsStore.getAll().maxConcurrentDownloads));

    while (this.runningIds.size < maxConcurrent) {
      const next = this.items.find(
        (i) => i.status.kind === 'queued' && !this.runningIds.has(i.id)
      );
      if (!next) break;
      void this.startItem(next);
    }
  }

  prepareForTermination(): void {
    this.isTerminating = true;
    this.saveQueue();
    this.engine.terminateAllSync();
  }

  private async startItem(item: DownloadItem): Promise<void> {
    this.runningIds.add(item.id);
    if (!this.toolStatus.isReadyForDownload) {
      await this.refreshTools();
    }

    const ytDlpPath = this.toolStatus.ytDlp.path;
    if (!ytDlpPath) {
      item.status = {
        kind: 'failed',
        error: '找不到 yt-dlp，請先安裝或於設定中指定 yt-dlp.exe 路徑。',
      };
      this.runningIds.delete(item.id);
      this.saveQueue();
      this.emitState();
      this.processQueue();
      return;
    }

    try {
      const outputFile = await this.engine.executeDownload(
        item.id,
        item.sourceURL,
        item.options,
        ytDlpPath,
        this.toolStatus.ffmpeg.path,
        this.toolStatus.aria2c.path,
        (event) => {
          switch (event.type) {
            case 'stageChanged':
              if (item.status.kind !== 'cancelled') {
                item.status = event.status;
              }
              break;
            case 'metadataLoaded':
              if (event.metadata.title) item.title = event.metadata.title;
              if (event.metadata.uploader) item.uploader = event.metadata.uploader;
              if (event.metadata.duration !== undefined) item.durationSeconds = event.metadata.duration;
              if (event.metadata.thumbnailURL) item.thumbnailURL = event.metadata.thumbnailURL;
              if (event.metadata.extractor) item.extractorName = event.metadata.extractor;
              if (event.metadata.webpageURL) item.pageURL = event.metadata.webpageURL;
              if (event.metadata.mediaURL) item.mediaURL = event.metadata.mediaURL;
              break;
            case 'progress':
              item.progress = event.fraction;
              item.speedText = event.speed;
              item.etaText = event.eta;
              break;
            case 'detail':
              item.detailMessage = event.message;
              break;
            case 'outputFile':
              item.outputFilePath = event.filePath;
              break;
          }
          this.emitState();
        }
      );

      if (item.status.kind !== 'cancelled') {
        item.status = { kind: 'completed' };
        item.progress = 1;
        item.speedText = '';
        item.etaText = '';
        if (outputFile) {
          item.outputFilePath = outputFile;
        }
        this.historyStore.recordCompletion(item);
        this.sendCompletionNotification(item);
      }
    } catch (err) {
      if (item.status.kind !== 'cancelled') {
        item.status = {
          kind: 'failed',
          error: err instanceof Error ? err.message : '下載失敗',
        };
      }
    } finally {
      this.runningIds.delete(item.id);
      this.saveQueue();
      this.emitState();
      this.processQueue();
    }
  }

  private sendCompletionNotification(item: DownloadItem): void {
    if (!this.settingsStore.getAll().notifyOnComplete) return;
    try {
      if (Notification.isSupported()) {
        new Notification({
          title: 'Downbie 下載完成',
          body: item.title,
        }).show();
      }
    } catch {
      // ignore notification errors
    }
  }

  private isStatusActive(kind: DownloadItem['status']['kind']): boolean {
    return kind === 'queued' || kind === 'fetchingMetadata' || kind === 'downloading' || kind === 'postprocessing';
  }

  private saveQueue(): void {
    try {
      fs.mkdirSync(path.dirname(this.queueFilePath), { recursive: true });
      fs.writeFileSync(this.queueFilePath, JSON.stringify(this.items, null, 2), 'utf-8');
    } catch {
      // non-fatal
    }
  }

  private restoreQueue(): number {
    try {
      if (!fs.existsSync(this.queueFilePath)) return 0;
      const raw = fs.readFileSync(this.queueFilePath, 'utf-8');
      const parsed = JSON.parse(raw) as DownloadItem[];
      if (!Array.isArray(parsed)) return 0;

      let resumed = 0;
      this.items = parsed.map((item) => {
        if (this.isStatusActive(item.status.kind)) {
          resumed++;
          return {
            ...item,
            status: { kind: 'queued' },
            speedText: '',
            etaText: '',
          };
        }
        return item;
      });
      return resumed;
    } catch {
      return 0;
    }
  }

  private emitState(): void {
    this.onStateChanged?.();
  }

  private emitNotice(msg: string): void {
    this.onNotice?.(msg);
  }
}
