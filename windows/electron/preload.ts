import { contextBridge, ipcRenderer } from 'electron';
import {
  AppSettings,
  DownloadItem,
  DownloadOptions,
  HistoryRecord,
  SearchPlatform,
  SearchResultItem,
  ToolEnvironmentStatus,
} from './models/types';
import { UGEBookmarkState } from './services/ugeBookmarkStore';

export interface DownbieBridge {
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

const api: DownbieBridge = {
  getItems: () => ipcRenderer.invoke('downbie:getItems'),
  getStats: () => ipcRenderer.invoke('downbie:getStats'),
  enqueueText: (text, options) => ipcRenderer.invoke('downbie:enqueueText', text, options),
  enqueueFromClipboard: () => ipcRenderer.invoke('downbie:enqueueFromClipboard'),
  cancelDownload: (id) => ipcRenderer.invoke('downbie:cancelDownload', id),
  retryDownload: (id) => ipcRenderer.invoke('downbie:retryDownload', id),
  removeDownload: (id) => ipcRenderer.invoke('downbie:removeDownload', id),
  clearFinished: () => ipcRenderer.invoke('downbie:clearFinished'),

  getSettings: () => ipcRenderer.invoke('downbie:getSettings'),
  updateSettings: (patch) => ipcRenderer.invoke('downbie:updateSettings', patch),
  getToolStatus: () => ipcRenderer.invoke('downbie:getToolStatus'),
  refreshTools: () => ipcRenderer.invoke('downbie:refreshTools'),
  selectDirectory: (defaultPath) => ipcRenderer.invoke('downbie:selectDirectory', defaultPath),
  selectFile: (filters) => ipcRenderer.invoke('downbie:selectFile', filters),

  getHistory: () => ipcRenderer.invoke('downbie:getHistory'),
  removeHistory: (id) => ipcRenderer.invoke('downbie:removeHistory', id),
  clearHistory: () => ipcRenderer.invoke('downbie:clearHistory'),

  searchVideos: (query, platform) => ipcRenderer.invoke('downbie:searchVideos', query, platform),
  openFile: (filePath) => ipcRenderer.invoke('downbie:openFile', filePath),
  showInFolder: (filePath) => ipcRenderer.invoke('downbie:showInFolder', filePath),
  openExternal: (url) => ipcRenderer.invoke('downbie:openExternal', url),
  copyText: (text) => ipcRenderer.invoke('downbie:copyText', text),

  getMCPStatus: () => ipcRenderer.invoke('downbie:getMCPStatus'),
  exportBackup: () => ipcRenderer.invoke('downbie:exportBackup'),
  importBackup: () => ipcRenderer.invoke('downbie:importBackup'),

  openUGEWindow: (initialURL) => ipcRenderer.invoke('downbie:openUGEWindow', initialURL),
  getUGEBookmarks: () => ipcRenderer.invoke('downbie:getUGEBookmarks'),
  addUGEBookmark: (title, url) => ipcRenderer.invoke('downbie:addUGEBookmark', title, url),
  removeUGEBookmark: (id) => ipcRenderer.invoke('downbie:removeUGEBookmark', id),
  setUGEDefaultHomepage: (url) => ipcRenderer.invoke('downbie:setUGEDefaultHomepage', url),
  exportUGECookies: (targetURL) => ipcRenderer.invoke('downbie:exportUGECookies', targetURL),
  getUGEPreloadPath: () => ipcRenderer.invoke('downbie:getUGEPreloadPath'),

  onStateChanged: (callback) => {
    const listener = () => callback();
    ipcRenderer.on('downbie:stateChanged', listener);
    return () => ipcRenderer.removeListener('downbie:stateChanged', listener);
  },
  onNotice: (callback) => {
    const listener = (_: unknown, message: string) => callback(message);
    ipcRenderer.on('downbie:notice', listener);
    return () => ipcRenderer.removeListener('downbie:notice', listener);
  },
  onOpenAddModal: (callback) => {
    const listener = () => callback();
    ipcRenderer.on('downbie:openAddModal', listener);
    return () => ipcRenderer.removeListener('downbie:openAddModal', listener);
  },
  onOpenSettingsModal: (callback) => {
    const listener = () => callback();
    ipcRenderer.on('downbie:openSettingsModal', listener);
    return () => ipcRenderer.removeListener('downbie:openSettingsModal', listener);
  },
};

contextBridge.exposeInMainWorld('downbieAPI', api);
