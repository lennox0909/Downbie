import {
  app,
  BrowserWindow,
  clipboard,
  dialog,
  globalShortcut,
  ipcMain,
  Menu,
  nativeImage,
  shell,
  Tray,
} from 'electron';
import * as path from 'node:path';
import { AppSettings } from './models/types';
import { DownloadManager } from './services/downloadManager';
import { HistoryStore } from './services/historyStore';
import { LocalMCPServer } from './services/localMCPServer';
import { exportSettingsBackup, importSettingsBackup } from './services/settingsBackupService';
import { SettingsStore } from './services/settingsStore';
import { UGEBookmarkStore } from './services/ugeBookmarkStore';
import { exportUGECookiesToFile } from './services/ugeCookieExporter';
import { searchVideos } from './services/videoSearchService';

const isDev = !app.isPackaged;
const VITE_DEV_URL = process.env.VITE_DEV_SERVER_URL || 'http://localhost:5173';

let mainWindow: BrowserWindow | null = null;
let tray: Tray | null = null;
let isQuitting = false;

let settingsStore: SettingsStore;
let historyStore: HistoryStore;
let bookmarkStore: UGEBookmarkStore;
let downloadManager: DownloadManager;
let mcpServer: LocalMCPServer;

function getRendererURL(query?: string): string {
  if (isDev) {
    return query ? `${VITE_DEV_URL}?${query}` : VITE_DEV_URL;
  }
  return '';
}

function loadWindowContent(win: BrowserWindow, query?: string): void {
  if (isDev) {
    void win.loadURL(getRendererURL(query));
  } else {
    const indexPath = path.join(__dirname, '..', 'dist', 'index.html');
    void win.loadFile(indexPath, query ? { search: `?${query}` } : undefined);
  }
}

function getAppIconImage() {
  const candidates = [
    path.join(__dirname, '..', 'build', 'tray-icon.png'),
    path.join(process.resourcesPath || '', 'tray-icon.png'),
  ];
  for (const p of candidates) {
    const img = nativeImage.createFromPath(p);
    if (!img.isEmpty()) return img;
  }
  return nativeImage.createEmpty();
}

function createMainWindow(): void {
  mainWindow = new BrowserWindow({
    width: 920,
    height: 620,
    minWidth: 760,
    minHeight: 480,
    title: 'Downbie',
    icon: getAppIconImage(),
    backgroundColor: '#111827',
    ...(process.platform === 'win32'
      ? {
          backgroundMaterial: 'mica' as const,
          titleBarStyle: 'hidden',
          titleBarOverlay: {
            color: '#0f172a',
            symbolColor: '#e2e8f0',
            height: 36,
          },
        }
      : {}),
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
    },
  });

  loadWindowContent(mainWindow);

  mainWindow.on('close', (e) => {
    if (!isQuitting && settingsStore.getAll().minimizeToTrayOnClose && settingsStore.getAll().showInSystemTray) {
      e.preventDefault();
      mainWindow?.hide();
    }
  });

  mainWindow.on('closed', () => {
    mainWindow = null;
  });
}

function openUGEBrowserWindow(initialURL?: string): void {
  const ugeWin = new BrowserWindow({
    width: 1180,
    height: 740,
    minWidth: 880,
    minHeight: 560,
    title: '使用者引導提取（UGE）— Downbie',
    backgroundColor: '#111827',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      webviewTag: true,
    },
  });

  const query = initialURL
    ? `window=uge&url=${encodeURIComponent(initialURL)}`
    : 'window=uge';
  loadWindowContent(ugeWin, query);
}

function setupTray(): void {
  if (!settingsStore.getAll().showInSystemTray) {
    if (tray) {
      tray.destroy();
      tray = null;
    }
    return;
  }

  if (tray) return;
  const icon = getAppIconImage();
  tray = new Tray(icon);
  tray.setToolTip('Downbie — Windows 11 影音下載器');
  updateTrayMenu();

  tray.on('double-click', () => {
    if (mainWindow) {
      mainWindow.show();
      mainWindow.focus();
    } else {
      createMainWindow();
    }
  });
}

function updateTrayMenu(): void {
  if (!tray) return;
  const stats = downloadManager.getStats();
  const statusLabel =
    stats.activeCount > 0
      ? `下載中 (${stats.activeCount}) — ${Math.round(stats.overallProgress * 100)}%`
      : '目前無進行中任務';

  tray.setToolTip(
    stats.activeCount > 0
      ? `Downbie — ${Math.round(stats.overallProgress * 100)}% (${stats.activeCount} 個任務)`
      : 'Downbie — 影音下載器'
  );

  const menu = Menu.buildFromTemplate([
    { label: statusLabel, enabled: false },
    { type: 'separator' },
    {
      label: '貼上剪貼簿網址並下載',
      click: () => {
        downloadManager.enqueueFromClipboard();
      },
    },
    {
      label: '開啟 UGE 嗅探瀏覽器',
      click: () => {
        openUGEBrowserWindow();
      },
    },
    { type: 'separator' },
    {
      label: '顯示主視窗',
      click: () => {
        if (mainWindow) {
          mainWindow.show();
          mainWindow.focus();
        } else {
          createMainWindow();
        }
      },
    },
    {
      label: '結束 Downbie',
      click: () => {
        isQuitting = true;
        app.quit();
      },
    },
  ]);
  tray.setContextMenu(menu);
}

function handleIncomingArgs(argv: string[]): void {
  const downbieUrls = argv.filter((arg) => arg.startsWith('downbie://'));
  if (downbieUrls.length > 0) {
    downloadManager.enqueueURLs(downbieUrls);
  }
}

function broadcastState(): void {
  updateTrayMenu();
  for (const win of BrowserWindow.getAllWindows()) {
    win.webContents.send('downbie:stateChanged');
  }
}

function broadcastNotice(message: string): void {
  for (const win of BrowserWindow.getAllWindows()) {
    win.webContents.send('downbie:notice', message);
  }
}

function registerIPCHandlers(): void {
  ipcMain.handle('downbie:getItems', () => downloadManager.getItems());
  ipcMain.handle('downbie:getStats', () => downloadManager.getStats());
  ipcMain.handle('downbie:enqueueText', (_, text: string, options) =>
    downloadManager.enqueueText(text, options)
  );
  ipcMain.handle('downbie:enqueueFromClipboard', () => downloadManager.enqueueFromClipboard());
  ipcMain.handle('downbie:cancelDownload', (_, id: string) => downloadManager.cancel(id));
  ipcMain.handle('downbie:retryDownload', (_, id: string) => downloadManager.retry(id));
  ipcMain.handle('downbie:removeDownload', (_, id: string) => downloadManager.remove(id));
  ipcMain.handle('downbie:clearFinished', () => downloadManager.clearFinished());

  ipcMain.handle('downbie:getSettings', () => settingsStore.getAll());
  ipcMain.handle('downbie:updateSettings', (_, patch: Partial<AppSettings>) => {
    const prev = settingsStore.getAll();
    const updated = settingsStore.update(patch);

    if (prev.maxConcurrentDownloads !== updated.maxConcurrentDownloads) {
      downloadManager.processQueue();
    }
    if (
      prev.customYtDlpPath !== updated.customYtDlpPath ||
      prev.customFFmpegPath !== updated.customFFmpegPath ||
      prev.customAria2cPath !== updated.customAria2cPath
    ) {
      void downloadManager.refreshTools();
    }
    if (prev.enableMCPServer !== updated.enableMCPServer || prev.mcpPort !== updated.mcpPort) {
      if (updated.enableMCPServer) {
        mcpServer.start(updated.mcpPort);
      } else {
        mcpServer.stop();
      }
    }
    if (prev.showInSystemTray !== updated.showInSystemTray) {
      setupTray();
    }
    broadcastState();
    return updated;
  });

  ipcMain.handle('downbie:getToolStatus', () => downloadManager.getToolStatus());
  ipcMain.handle('downbie:refreshTools', () => downloadManager.refreshTools());

  ipcMain.handle('downbie:selectDirectory', async (_, defaultPath?: string) => {
    const res = await dialog.showOpenDialog({
      defaultPath,
      properties: ['openDirectory', 'createDirectory'],
    });
    return res.canceled ? null : res.filePaths[0] ?? null;
  });

  ipcMain.handle('downbie:selectFile', async (_, filters) => {
    const res = await dialog.showOpenDialog({
      properties: ['openFile'],
      filters,
    });
    return res.canceled ? null : res.filePaths[0] ?? null;
  });

  ipcMain.handle('downbie:getHistory', () => historyStore.getAll());
  ipcMain.handle('downbie:removeHistory', (_, id: string) => {
    historyStore.remove(id);
    return historyStore.getAll();
  });
  ipcMain.handle('downbie:clearHistory', () => historyStore.clearAll());

  ipcMain.handle('downbie:searchVideos', async (_, query: string, platform: 'ytsearch12' | 'bilisearch12') => {
    let status = downloadManager.getToolStatus();
    if (!status.isReadyForDownload) {
      status = await downloadManager.refreshTools();
    }
    if (!status.ytDlp.path) {
      throw new Error('找不到 yt-dlp，請先安裝或於設定中指定路徑。');
    }
    return searchVideos(query, platform, status.ytDlp.path);
  });

  ipcMain.handle('downbie:openFile', async (_, filePath: string) => {
    await shell.openPath(filePath);
  });
  ipcMain.handle('downbie:showInFolder', (_, filePath: string) => {
    shell.showItemInFolder(filePath);
  });
  ipcMain.handle('downbie:openExternal', async (_, url: string) => {
    await shell.openExternal(url);
  });
  ipcMain.handle('downbie:copyText', (_, text: string) => {
    clipboard.writeText(text);
  });

  ipcMain.handle('downbie:getMCPStatus', () => mcpServer.getStatus());

  ipcMain.handle('downbie:exportBackup', async () => {
    const res = await dialog.showSaveDialog({
      title: '匯出 Downbie 個人設定與歷史備份',
      defaultPath: `Downbie-Backup-${new Date().toISOString().slice(0, 10)}.json`,
      filters: [{ name: 'JSON', extensions: ['json'] }],
    });
    if (res.canceled || !res.filePath) return { ok: false };
    try {
      exportSettingsBackup(res.filePath, settingsStore, bookmarkStore, historyStore);
      return { ok: true, filePath: res.filePath };
    } catch (err) {
      return { ok: false, error: err instanceof Error ? err.message : '匯出失敗' };
    }
  });

  ipcMain.handle('downbie:importBackup', async () => {
    const res = await dialog.showOpenDialog({
      title: '匯入 Downbie 備份檔',
      properties: ['openFile'],
      filters: [{ name: 'JSON', extensions: ['json'] }],
    });
    if (res.canceled || !res.filePaths[0]) return { ok: false };
    try {
      const msg = importSettingsBackup(res.filePaths[0], settingsStore, bookmarkStore, historyStore);
      const s = settingsStore.getAll();
      if (s.enableMCPServer) mcpServer.start(s.mcpPort);
      else mcpServer.stop();
      void downloadManager.refreshTools();
      broadcastState();
      return { ok: true, message: msg };
    } catch (err) {
      return { ok: false, error: err instanceof Error ? err.message : '匯入失敗' };
    }
  });

  ipcMain.handle('downbie:openUGEWindow', (_, initialURL?: string) => {
    openUGEBrowserWindow(initialURL);
  });
  ipcMain.handle('downbie:getUGEBookmarks', () => bookmarkStore.getState());
  ipcMain.handle('downbie:addUGEBookmark', (_, title: string, url: string) =>
    bookmarkStore.addBookmark(title, url)
  );
  ipcMain.handle('downbie:removeUGEBookmark', (_, id: string) => bookmarkStore.removeBookmark(id));
  ipcMain.handle('downbie:setUGEDefaultHomepage', (_, url: string) =>
    bookmarkStore.setDefaultHomepage(url)
  );
  ipcMain.handle('downbie:exportUGECookies', (_, targetURL?: string) =>
    exportUGECookiesToFile(targetURL)
  );
  ipcMain.handle('downbie:getUGEPreloadPath', () => {
    const p = path.join(__dirname, 'ugePreload.js').replace(/\\/g, '/');
    return p.startsWith('/') ? `file://${p}` : `file:///${p}`;
  });
}

const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on('second-instance', (_, argv) => {
    handleIncomingArgs(argv);
    if (mainWindow) {
      if (mainWindow.isMinimized()) mainWindow.restore();
      mainWindow.show();
      mainWindow.focus();
    }
  });

  if (process.defaultApp && process.argv.length >= 2) {
    app.setAsDefaultProtocolClient('downbie', process.execPath, [path.resolve(process.argv[1])]);
  } else {
    app.setAsDefaultProtocolClient('downbie');
  }

  app.on('open-url', (event, url) => {
    event.preventDefault();
    downloadManager.enqueueURLs([url]);
  });

  void app.whenReady().then(() => {
    settingsStore = new SettingsStore();
    historyStore = new HistoryStore();
    bookmarkStore = new UGEBookmarkStore();
    downloadManager = new DownloadManager(settingsStore, historyStore, {
      onStateChanged: broadcastState,
      onNotice: broadcastNotice,
    });
    mcpServer = new LocalMCPServer(downloadManager, settingsStore, historyStore, broadcastState);

    if (settingsStore.getAll().enableMCPServer) {
      mcpServer.start(settingsStore.getAll().mcpPort);
    }

    registerIPCHandlers();
    createMainWindow();
    setupTray();
    handleIncomingArgs(process.argv);

    globalShortcut.register('CommandOrControl+Shift+V', () => {
      downloadManager.enqueueFromClipboard();
    });
  });

  app.on('before-quit', () => {
    isQuitting = true;
    mcpServer?.stop();
    downloadManager?.prepareForTermination();
    globalShortcut.unregisterAll();
  });

  app.on('window-all-closed', () => {
    if (process.platform !== 'darwin' && !settingsStore?.getAll().minimizeToTrayOnClose) {
      app.quit();
    }
  });
}
