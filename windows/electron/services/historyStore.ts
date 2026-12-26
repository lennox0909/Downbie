import { app } from 'electron';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { randomUUID } from 'node:crypto';
import { DownloadItem, HistoryRecord } from '../models/types';
import { getQualityShortLabel } from '../utils/format';

export class HistoryStore {
  private records: HistoryRecord[] = [];
  private filePath: string;

  constructor(userDataDir?: string) {
    const dir = userDataDir ?? app.getPath('userData');
    this.filePath = path.join(dir, 'history.json');
    this.load();
  }

  getAll(): HistoryRecord[] {
    return this.records.map((r) => ({
      ...r,
      fileExists: r.outputFilePath ? fs.existsSync(r.outputFilePath) : false,
    }));
  }

  recordCompletion(item: DownloadItem): HistoryRecord {
    const hostLabel = item.extractorName || safeHost(item.sourceURL);
    const record: HistoryRecord = {
      id: randomUUID(),
      sourceURL: item.sourceURL,
      pageURL: item.pageURL ?? item.options.refererURL ?? item.sourceURL,
      mediaURL: item.mediaURL ?? item.sourceURL,
      title: item.title,
      uploader: item.uploader,
      hostLabel,
      durationSeconds: item.durationSeconds,
      thumbnailURL: item.thumbnailURL,
      outputFilePath: item.outputFilePath,
      qualityLabel: getQualityShortLabel(item.options.quality),
      completedAt: new Date().toISOString(),
    };

    this.records = this.records.filter((r) => r.sourceURL !== item.sourceURL);
    this.records.unshift(record);
    if (this.records.length > 500) {
      this.records = this.records.slice(0, 500);
    }
    this.save();
    return record;
  }

  contains(url: string): boolean {
    return this.records.some((r) => r.sourceURL === url);
  }

  remove(id: string): void {
    this.records = this.records.filter((r) => r.id !== id);
    this.save();
  }

  clearAll(): void {
    this.records = [];
    this.save();
  }

  mergeRecords(incoming: HistoryRecord[]): void {
    const byURL = new Map<string, HistoryRecord>();
    for (const r of this.records) {
      byURL.set(r.sourceURL, r);
    }
    for (const rec of incoming) {
      const existing = byURL.get(rec.sourceURL);
      if (!existing || new Date(rec.completedAt).getTime() > new Date(existing.completedAt).getTime()) {
        byURL.set(rec.sourceURL, rec);
      }
    }
    this.records = Array.from(byURL.values())
      .sort((a, b) => new Date(b.completedAt).getTime() - new Date(a.completedAt).getTime())
      .slice(0, 500);
    this.save();
  }

  private load(): void {
    try {
      if (!fs.existsSync(this.filePath)) return;
      const raw = fs.readFileSync(this.filePath, 'utf-8');
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed)) {
        this.records = parsed;
      }
    } catch {
      this.records = [];
    }
  }

  private save(): void {
    try {
      fs.mkdirSync(path.dirname(this.filePath), { recursive: true });
      fs.writeFileSync(this.filePath, JSON.stringify(this.records, null, 2), 'utf-8');
    } catch {
      // Non-fatal persistence error
    }
  }
}

function safeHost(rawUrl: string): string {
  try {
    return new URL(rawUrl).hostname.replace(/^www\./, '') || 'Web';
  } catch {
    return 'Web';
  }
}
