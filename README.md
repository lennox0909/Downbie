# Downbie for Windows 11

Windows 11 版本的 Downbie 影音下載工具，基於 **Electron + TypeScript + React** 建構，整合 `yt-dlp`、`ffmpeg` 與 `aria2c`，提供跨平台的影音下載與管理體驗。

## 主要功能

- **多平台影音下載**：透過 `yt-dlp` 支援 YouTube、Bilibili、Vimeo、X (Twitter)、TikTok、Instagram、Twitch 等 1,000+ 網站。
- **高畫質與音訊選項**：支援 4K / 1080p / 720p 影片下載，以及純音訊提取（MP3 / M4A / FLAC）。
- **字幕支援**：自動下載多語系字幕（獨立 `.srt` 或內嵌字幕）。
- **UGE 內建媒體嗅探瀏覽器**：內建瀏覽器可即時嗅探網頁中的 HLS (`.m3u8`)、DASH (`.mpd`)、MP4 等串流媒體。
- **硬體加速轉碼**：Windows 平台支援 NVENC / QSV / AMF 硬體加速 H.264 MP4 轉碼。
- **多連線加速**：透過 `aria2c` 單檔多連線分段下載，提升大檔案下載速度。
- **自訂後製腳本**：支援 `.bat`、`.cmd`、`.ps1` 腳本，可在下載完成後自動執行後製處理。
- **本地端 MCP 伺服器**：提供 JSON-RPC 2.0 MCP 介面，供 AI 代理（如 Claude）呼叫下載相關功能。
- **Windows 安裝檔**：透過 NSIS 產生 x64 安裝程式，支援自訂安裝路徑與桌面捷徑。

## 環境需求

- Windows 10 / Windows 11 (64 位元)
- Node.js (開發環境)
- yt-dlp、ffmpeg、aria2c（核心下載工具，需自行安裝並設定路徑）

## 專案結構

```text
windows/
├── electron-builder.yml      # Electron 打包與安裝檔設定
├── installer.iss             # Inno Setup 安裝腳本
├── package.json              # 專案依賴與腳本
├── tsconfig.json             # TypeScript 設定
├── tsconfig.node.json        # Node.js TypeScript 設定
├── vite.config.ts            # Vite 建置設定
├── dist/                     # 前端建置輸出
├── dist-electron/            # Electron 主進程建置輸出
├── build/                    # 建置資源（圖示等）
├── electron/
│   ├── main.ts               # Electron 主進程入口
│   ├── preload.ts            # 預載腳本
│   ├── ugePreload.ts         # UGE 瀏覽器預載腳本
│   ├── models/types.ts       # TypeScript 型別定義
│   ├── services/
│   │   ├── downloadEngine.ts     # 下載核心引擎 (yt-dlp / ffmpeg / aria2c)
│   │   ├── downloadManager.ts    # 下載佇列管理
│   │   ├── historyStore.ts       # 下載歷史紀錄儲存
│   │   ├── localMCPServer.ts     # 本地端 MCP 伺服器
│   │   ├── settingsBackupService.ts # 設定備份與還原
│   │   ├── settingsStore.ts      # 使用者設定儲存
│   │   ├── toolLocator.ts        # 工具路徑偵測 (yt-dlp / ffmpeg / aria2c)
│   │   ├── ugeBookmarkStore.ts   # UGE 書籤儲存
│   │   ├── ugeCookieExporter.ts  # Cookie 匯出
│   │   └── videoSearchService.ts # 影片搜尋服務
│   └── utils/
│       └── format.ts             # 公用格式化工具 (檔名清理、進度解析等)
├── src/
│   ├── App.tsx                 # React 應用程式入口
│   ├── main.tsx
│   ├── styles.css
│   ├── types.ts
│   ├── components/
│   │   ├── AddDownloadModal.tsx
│   │   ├── DownloadQueueView.tsx
│   │   ├── HistoryView.tsx
│   │   ├── SearchView.tsx
│   │   ├── SettingsModal.tsx
│   │   └── UGEBrowserView.tsx
│   └── index.html
└── tests/
    └── format.test.mjs
```

## 建置與安裝檔產出

### 安裝依賴

```bash
cd windows
npm install
```

### 開發模式

```bash
npm run dev
```

### 建置生產版本

```bash
npm run build
```

### 產出 Windows x64 安裝檔 (NSIS)

```bash
npm run build:win
```

安裝檔將產出於：
```
windows/release/Downbie-1.1.0-win-x64.exe
```

## 使用 Inno Setup 自行編譯安裝檔

若需自行調整安裝精靈，可使用 [Inno Setup](https://jrsoftware.org/isinfo.php) 編譯 `windows/installer.iss`：

1. 安裝 Inno Setup 6.x (Unicode 版本)
2. 開啟 `windows/installer.iss`
3. 點擊 **Compile** (F9)

## 使用方式

1. 下載並安裝 `Downbie-1.1.0-win-x64.exe`
2. 啟動 Downbie 後，於設定頁指定 `yt-dlp`、`ffmpeg` 與 `aria2c` 的執行檔路徑
3. 貼上影音網址即可開始下載
4. 下載完成的檔案預設儲存於指定的輸出資料夾

## 差異說明 (與 macOS 主分支)

| 項目 | Windows 11 分支 | macOS 主分支 |
|------|----------------|-------------|
| 框架 | Electron + TypeScript + React | SwiftUI + Swift |
| 語言 | TypeScript | Swift |
| 打包工具 | electron-packager + Inno Setup (NSIS) | Xcode + DMG |
| 硬體加速 | NVENC / QSV / AMF | Apple Silicon VideoToolbox |
| 後製腳本 | .bat / .cmd / .ps1 | .sh / .zsh |
| 安裝檔格式 | .exe (NSIS) | .dmg |

## Rust / WinUI 3 原型

`feature/rust-core` 分支在獨立 `rust/` 目錄建立原生 Windows 原型，現有 Electron 版本仍保留。目前範圍、未移植功能與建置需求請見：

- `rust/README.md`
- `rust/PORTING.md`

該原型尚需在具備 MSVC 與 Windows SDK 的環境中完成編譯及實機驗證，不等於功能完整的正式版本。

## 授權

MIT License
