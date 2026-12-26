import * as fs from 'node:fs';
import { DownbieBackupBundle } from '../models/types';
import { SettingsStore } from './settingsStore';
import { UGEBookmarkStore } from './ugeBookmarkStore';
import { HistoryStore } from './historyStore';

export function exportSettingsBackup(
  filePath: string,
  settingsStore: SettingsStore,
  bookmarkStore: UGEBookmarkStore,
  historyStore: HistoryStore
): void {
  const ugeState = bookmarkStore.getState();
  const bundle: DownbieBackupBundle = {
    schemaVersion: 1,
    exportedAt: new Date().toISOString(),
    settings: settingsStore.getAll(),
    ugeDefaultHomepageURL: ugeState.defaultHomepageURL,
    ugeBookmarks: ugeState.bookmarks,
    historyRecords: historyStore.getAll(),
  };
  fs.writeFileSync(filePath, JSON.stringify(bundle, null, 2), 'utf-8');
}

export function importSettingsBackup(
  filePath: string,
  settingsStore: SettingsStore,
  bookmarkStore: UGEBookmarkStore,
  historyStore: HistoryStore
): string {
  const raw = fs.readFileSync(filePath, 'utf-8');
  const bundle = JSON.parse(raw) as DownbieBackupBundle;

  if (bundle.settings) {
    settingsStore.update(bundle.settings);
  }
  const bookmarks = Array.isArray(bundle.ugeBookmarks) ? bundle.ugeBookmarks : [];
  const homepage = bundle.ugeDefaultHomepageURL || '';
  bookmarkStore.restore(bookmarks, homepage);

  const history = Array.isArray(bundle.historyRecords) ? bundle.historyRecords : [];
  historyStore.mergeRecords(history);

  return `已成功匯入個人設定、${bookmarks.length} 個 UGE 書籤與 ${history.length} 筆歷史紀錄`;
}
