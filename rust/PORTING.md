# Rust / WinUI 3 移植藍圖

## 架構原則

- `downbie-core` 不依賴 WinUI，負責模型、程序與檔案工作，可獨立單元測試。
- `downbie-winui` 只負責 UI 狀態、使用者事件，以及把背景事件送回 UI thread。
- 外部 `yt-dlp`、`ffmpeg`、`aria2c` 仍是下載與轉碼工具；Rust 不負責重新實作媒體協定。
- 現有 `windows/` Electron 專案保持不變，便於逐功能比較與回退。

## 階段 1：核心垂直切片（本分支目前程式碼）

- [x] 下載模型與 Electron 風格 camelCase JSON
- [x] 檔名清理、網址解析、進度解析
- [x] yt-dlp metadata／下載參數
- [x] stdout／stderr 串流與程序樹取消、關閉時 join workers
- [x] JSON 佇列鎖定、原子保存、備份與中斷還原
- [x] WinUI 3 表單、佇列、進度、取消／重試／移除
- [ ] MSVC 環境編譯、單元測試與實機驗證

## 階段 2：補齊基本下載管理

- 工具自動偵測與版本顯示
- 設定持久化、輸出目錄選擇器
- 歷史紀錄與重複下載提示
- 下載中即時重新命名
- 批次匯入、剪貼簿與 `downbie://` 協定註冊
- 既有 Electron `queue.json` 相容性測試
- Windows write-through replacement 與 directory／volume metadata flush（斷電耐久性）

## 階段 3：後製與效能

- FFmpeg remux 驗證
- NVENC／QSV／AMF 硬體轉碼與 libx264 fallback
- aria2c 啟用開關、連線數與快取設定
- 自訂 `.bat`／`.cmd`／`.ps1` 後製腳本
- `Downbie_progress(...)` 進度協定

## 階段 4：UGE 與周邊整合

- WebView2 瀏覽器與多視窗
- DOM／network 媒體嗅探
- Cookie／Referer／User-Agent 匯出
- 書籤、首頁與靜音設定
- 系統匣、通知與開機行為

## 階段 5：MCP 與發佈

- Local JSON-RPC 2.0 MCP Server
- `downbie_check_url`、`downbie_add_download`、`downbie_list_downloads`、`downbie_list_history`
- x64 self-contained 封裝
- Inno Setup 安裝檔、可攜式 ZIP
- 程式碼簽章與 SmartScreen 測試

## 每階段驗收

1. `cargo fmt --all -- --check`
2. `cargo test -p downbie-core`
3. `cargo clippy -p downbie-core -- -D warnings`
4. `cargo check -p downbie-winui --no-default-features`
5. 準備 MSVC／Windows SDK 後執行 `cargo run -p downbie-winui`
6. 以本機短影片測試開始、取消、重試、斷網、重新啟動續傳與多任務併發
7. 與現有 Electron 版比較功能、記憶體、啟動時間及封裝大小
