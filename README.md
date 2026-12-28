# Downbie

一款專為 macOS 打造的原生 SwiftUI 影音下載工具，結合 `yt-dlp`、`ffmpeg`（含 Apple Silicon VideoToolbox 硬體加速）、內建 WebKit 媒體嗅探瀏覽器（UGE）與本地端 MCP Server，提供極簡流暢的影音下載與後製體驗。

## 主要功能

- **支援 1,000+ 影音平台**：整合 `yt-dlp`，支援 YouTube、Bilibili、Vimeo、X (Twitter)、TikTok、Instagram、Twitch 等主流與小眾網站。
- **極簡操作體驗**：
  - 支援直接拖放網址至主視窗或 Dock 圖示。
  - 支援 `⌘V` / `⇧⌘V` 快速貼上剪貼簿網址、`⌘N` 批次輸入多筆網址與覆寫選項。
  - 支援頂部**選單列模式（MenuBarExtra）**，隨時快速貼上與檢視進度。
  - 主視窗工具列提供分頁切換（下載佇列／內建搜尋／歷史紀錄）與一鍵「**設定**」按鈕（等同 `⌘,`）。
  - 支援自訂 URL Scheme：`downbie://download?url=<encoded_url>&title=<encoded_title>`。
  - **Chrome / Edge / Arc 瀏覽器擴充功能（Manifest V3）**：點擊工具列圖示或右鍵選單即可一鍵將網頁或連結送入 Downbie 下載。
- **高畫質、字幕與現代編碼**：
  - 最高支援 **4K / 原始最高畫質**、1080p、720p，以及 **純音訊提取（MP3 / M4A / FLAC）**。
  - 支援自動下載多語系字幕（獨立 `.srt` 或內嵌軟字幕），並支援直接從 UGE 嗅探與下載 YouTube 手動／自動產生（ASR）字幕，自動轉換為標準 `.srt`。
  - 支援 **智慧無損封裝 MP4（Remux）** 與 **Apple Silicon VideoToolbox 硬體加速轉碼（H.264 + AAC）**。
- **使用者引導提取（UGE 內建瀏覽器，`⌘B`）**：
  - 內建原生 `WKWebView` 瀏覽器，支援**多視窗獨立瀏覽**（工具列新視窗按鈕、或網頁中右鍵「Open Link in New Window」／`target="_blank"` 直接開出新 UGE 視窗），且啟動 App 時不自動彈出。
  - 內建**書籤列與預設載入首頁**管理，可一鍵加入書籤、指定預設開啟網頁與右鍵新視窗開啟。
  - 支援**預設靜音模式與即時靜音切換**（涵蓋主頁與內嵌 `<iframe>`），邊嗅探影片不干擾聲音。
  - 即時嗅探背景網路封包與 DOM 中的 **HLS (`.m3u8`)、DASH (`.mpd`)、MP4、音訊、字幕與嵌入式影音 `<iframe>`**（YouTube / Vimeo / Bilibili 等）。
  - 支援切換 **macOS Safari / iOS Safari（優先 HLS）/ 自訂 User-Agent**，並自動匯出登入 Cookie 與 `Referer` 進行下載。
  - 自動擷取影片或網頁標題作為下載檔名，並支援「全部下載」。
- **效能最佳化、低硬碟讀寫與多併發加速**：
  - **單檔多連線分段加速（`aria2c`）**：對 HTTP/HTTPS 單一檔案自動啟用最多 16 條連線分段加速並搭配記憶體磁碟快取（`--disk-cache`）。
  - **大型下載緩衝區與分片併發**：可自訂寫入緩衝區（`1 / 4 / 16 / 64 MB`）、HLS/DASH 分片併發數（`1–16`）與減少時間戳記寫入（`--no-mtime`）。
  - **同時下載數量上限（1–10 支）**：主視窗上方與設定頁皆可即時調整，調高上限立即補位啟動排隊任務。
- **佇列持久化、斷點續傳與來源追蹤**：
  - 自動將下載佇列與歷史紀錄保存於 `~/Library/Application Support/Downbie/`。
  - 結束 App 時安全終止 `yt-dlp` / `ffmpeg` 子程序樹並保留 `.part` 暫存檔，重新開啟時自動接續下載（`--continue`）。
  - 下載佇列與歷史紀錄皆會同時保存並顯示**來源網頁 URL** 與**實際媒體 URL**，支援右鍵一鍵複製或以預設瀏覽器／UGE 重新開啟來源網頁。
- **個人設定匯出與還原（JSON 備份）**：
  - 可於「設定 → 一般」一鍵將所有偏好設定、UGE 書籤、預設首頁與下載歷史匯出成 `.json` 檔案，並隨時匯入還原至其他 Mac。
- **內建影片搜尋與歷史紀錄**：
  - 直接在 App 內搜尋 YouTube / Bilibili 影片並一鍵下載。
  - 歷史紀錄支援篩選、開啟檔案、在 Finder 中顯示與防重複下載提示。
- **自動化後製腳本、Permute 串接與系統通知**：
  - 下載完成後可發送 macOS 系統通知，並支援自動將檔案交由 **Permute** 開啟轉檔。
  - 下載完成後可自動觸發自訂 `.sh` / `.zsh` 腳本（傳入 `DOWNBIE_FILE`、`DOWNBIE_URL`、`DOWNBIE_DIR` 環境變數）。
  - 支援於 `stdout` 輸出 `Downbie_progress(0.75, "處理中...")` 即時回報進度至原生進度條。
- **本地端 MCP 伺服器（Agent Access）**：
  - 內建基於 `Network.framework` 的本機 JSON-RPC 2.0 MCP Server（預設關閉，僅監聽 `127.0.0.1`）。
  - 開放 `downbie_check_url`、`downbie_add_download`、`downbie_list_downloads`、`downbie_list_history` 四項工具供 Claude 等 AI 代理呼叫。

## 環境需求

- macOS 15.0 或更新版本
- Xcode 16.0+（Swift 6）
- [Homebrew](https://brew.sh/) 安裝核心工具：

```bash
brew install yt-dlp ffmpeg aria2 xcodegen
```

## 建置與執行

```bash
git clone https://github.com/lennox0909/Downbie.git
cd Downbie
xcodegen generate
open Downbie.xcodeproj
```

開啟 Xcode 後直接按下 **`⌘R`** 即可編譯並啟動 Downbie。

## 安裝瀏覽器擴充功能（Chrome / Edge / Arc / Brave）

1. 在瀏覽器開啟 `chrome://extensions`（或 `edge://extensions`）。
2. 開啟右上角的「**開發人員模式**」。
3. 點擊「**載入未封裝項目**」，選擇本專案中的 `BrowserExtension/` 資料夾即可。
4. 在任何影音網頁點擊工具列 Downbie 圖示，或在連結上按右鍵選擇「使用 Downbie 下載」，即可一鍵送入 Downbie。

## 專案結構

```text
Downbie/
├── project.yml                  # XcodeGen 專案設定
├── Downbie/
│   ├── DownbieApp.swift         # App 進入點、MenuBarExtra、UGE 視窗與生命週期
│   ├── Models/
│   │   ├── AppSettings.swift    # 使用者偏好設定
│   │   ├── DownloadItem.swift   # 下載任務狀態與持久化快照
│   │   ├── DownloadOptions.swift# 畫質、音訊、字幕與後製選項
│   │   └── HistoryStore.swift   # 歷史紀錄儲存與防重複檢查
│   ├── Services/
│   │   ├── ToolLocator.swift    # 自動偵測 yt-dlp / ffmpeg / aria2c 路徑與版本
│   │   ├── DownloadEngine.swift # yt-dlp / ffmpeg / aria2c / VideoToolbox / 後製腳本引擎
│   │   ├── DownloadManager.swift# 併發佇列、斷點續傳與剪貼簿解析
│   │   ├── VideoSearchService.swift # YouTube / Bilibili 搜尋與網址檢測
│   │   ├── SettingsBackupService.swift # 個人設定、書籤與歷史 JSON 匯出／匯入
│   │   └── LocalMCPServer.swift # 本地端 HTTP JSON-RPC 2.0 MCP 伺服器
│   ├── UGE/
│   │   ├── UGEBrowserView.swift # 內建瀏覽器、書籤列與媒體嗅探側邊欄
│   │   ├── UGEBrowserViewModel.swift
│   │   ├── UGEBookmarkStore.swift      # 書籤與預設首頁持久化管理
│   │   ├── UGEMediaSnifferScript.swift # fetch / XHR / DOM / iframe 嗅探腳本
│   │   ├── UGECookieExporter.swift     # Netscape Cookie 匯出器
│   │   └── SniffedMedia.swift
│   └── Views/
│       ├── ContentView.swift    # 主視窗（下載佇列 / 內建搜尋 / 歷史紀錄）
│       ├── DownloadRowView.swift
│       ├── AddDownloadSheet.swift
│       ├── SearchView.swift
│       ├── HistoryView.swift
│       ├── MenuBarView.swift
│       └── SettingsView.swift
└── README.md
```

## 本地端 MCP Server 設定範例

於 Downbie「設定 → AI 代理 (MCP)」啟用伺服器後（預設連接埠 `41920`），可在支援 HTTP MCP 的用戶端加入：

```json
{
  "mcpServers": {
    "downbie": {
      "url": "http://127.0.0.1:41920/mcp"
    }
  }
}
```

## 更新紀錄

### v1.16 — 修復 YouTube 自動產生字幕下載失敗
- **Android Innertube 字幕擷取**：修正 YouTube `/api/timedtext` 因缺少 PO Token 回傳空內容，以及附加 `&fmt=srt` 觸發 HTTP 429 限流的問題；改為優先透過 YouTube Android Innertube `/youtubei/v1/player` 取得最新字幕軌道並以原始 `baseUrl` 下載，失敗時自動備援至 `yt-dlp`（並支援無 Cookie 重試）。
- **原生字幕格式轉換**：在 `DownloadEngine` 新增 YouTube SRV3 XML（`<timedtext format="3">`）、舊版 `<transcript>` XML 與 `json3` 轉標準 `.srt` 轉換器，自動處理 HTML/XML 實體解碼與自動字幕重疊時間軸修剪。
- **UGE SPA 字幕嗅探修正**：`UGEMediaSnifferScript` 改為優先讀取 `#movie_player.getPlayerResponse()` 並核對目前網址的影片 ID，避免 YouTube 切換影片時抓到上一支影片的過期字幕軌道。
