# Downbie Rust / WinUI 3 Preview

此目錄是 `feature/rust-core` 分支上的原生 Windows 重寫原型，**不是目前 Electron Windows 版的完整替代品**。目前程式碼尚需在具備 MSVC 的環境中完成編譯與測試驗證。

## 已撰寫的第一階段範圍

- Rust `downbie-core`：模型、檔名清理、網址解析、yt-dlp 參數、進度解析、程序取消與 JSON 佇列。
- WinUI 3（`windows-reactor`）：網址輸入、畫質／字幕、工具路徑、多任務佇列、即時進度、取消／重試／移除。
- metadata 與下載階段皆使用串流程序管理；Windows 取消時會嘗試以 `taskkill /T /F` 終止程序樹。
- UI 關閉時會取消 workers，並以共享時間預算等待完成；核心的取消與輸出 draining 也有時間上限，避免無限卡死。
- 佇列使用共享讀取鎖、獨占寫入鎖、同目錄唯一暫存檔與原子替換；另以 App 生命週期的單一實例鎖避免多視窗互相覆蓋更新。
- 載入或保存失敗時 UI 會進入保護狀態，停止派工並取消執行中任務；必要網址、輸出目錄與重複 ID 會在載入前驗證。
- 填寫 aria2c 路徑會為新任務啟用加速；4K／1080p／720p 是嚴格畫質上限，不會 fallback 到更高畫質。
- 下載仍呼叫外部 `yt-dlp`、`ffmpeg` 與 `aria2c`，不是重新實作這些工具。
- 預設使用 self-contained Windows App Runtime；第一次建置需要網路、`curl.exe` 與 `tar.exe`。

## 尚未移植

- UGE 內建瀏覽器與媒體嗅探
- Local MCP Server
- 硬體加速轉碼
- 自訂後製腳本
- 歷史紀錄、設定備份、系統匣與瀏覽器擴充功能整合
- 工具路徑與 UI 偏好的持久化（目前只有下載佇列會保存）
- 正式安裝檔與程式碼簽章

## 前置需求

- Rust 1.95 或更新版本
- `x86_64-pc-windows-msvc` target
- Visual Studio／Build Tools 的 **使用 C++ 的桌面開發**工作負載（包含 MSVC `link.exe`）
- Windows 10／11 SDK 與對應的 Windows SDK libraries

僅安裝 Rust 而未安裝 MSVC／Windows SDK 時，連 dependencies 的 build scripts 都無法連結，這是環境問題，不是 Cargo manifest 問題。

## 建置命令

```powershell
cd rust
cargo test -p downbie-core
cargo check -p downbie-winui --no-default-features
cargo run -p downbie-winui
```

`--no-default-features` 只用於快速編譯檢查，執行時需要相容的 Windows App Runtime。一般 `cargo run` 會透過 `windows-reactor-setup` 佈署 self-contained runtime。

## 佈署注意

- `windows-reactor` 0.101 目前標示為 preview，公開 API 可能變動，並目標特定的 Windows App Runtime 版本。
- Self-contained 建置會在 Cargo profile 輸出目錄建立 runtime 檔案；發佈時必須保留 EXE、DLL 與 runtime 子目錄的相對結構，不能只複製 `Downbie.exe`。
- 佇列預設位於 `%LOCALAPPDATA%\DownbieRust\queue.json`，保存時會建立 `.json.bak` 備份，並使用 `queue.lock` 協調讀寫；`queue.instance.lock` 則防止重複啟動實例。
- JSON 欄位已明確對應 Electron 的 `sourceURL`、`refererURL`、`pageURL`、`mediaURL`、`thumbnailURL`、`bufferSizeMB` 等命名，並接受駝峰別名；完整相容性仍需實測。
- 原子替換不等於完整的電源失效交易保證。Windows 目前尚未實作 write-through replacement 與 volume／directory metadata flush，極端斷電時仍可能遺失最近的目錄中繼資料，列為後續強化項目。
- 目前開發主機沒有 MSVC `link.exe` 與 Windows SDK libraries，因此只有 `cargo fmt`、manifest 檢查與靜態審查完成；`cargo test`、WinUI 編譯和實機下載尚未驗證。
- 此原型保留在獨立 `rust/` 目錄，不會修改或取代現有 `windows/` Electron 專案。
