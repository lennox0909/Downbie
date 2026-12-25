import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var manager: DownloadManager
    @Bindable var settings: AppSettings
    @Bindable var mcpServer = LocalMCPServer.shared
    @Bindable var ramDisk = RAMDiskManager.shared

    @State private var backupMessage: String?
    @State private var backupIsError = false

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("一般", systemImage: "gearshape")
                }

            mediaTab
                .tabItem {
                    Label("畫質與後製", systemImage: "film.stack")
                }

            performanceTab
                .tabItem {
                    Label("效能與記憶體", systemImage: "memorychip")
                }

            toolsTab
                .tabItem {
                    Label("核心工具", systemImage: "wrench.and.screwdriver")
                }

            mcpTab
                .tabItem {
                    Label("AI 代理 (MCP)", systemImage: "cpu")
                }
        }
        .frame(width: 600, height: 470)
    }

    private var generalTab: some View {
        Form {
            Section("儲存位置") {
                HStack {
                    TextField("下載資料夾", text: $settings.outputDirectoryPath)
                        .textFieldStyle(.roundedBorder)
                    Button("選擇…") {
                        chooseOutputDirectory()
                    }
                }
            }

            Section("佇列與介面") {
                Stepper(
                    "最大同時下載數：\(settings.maxConcurrentDownloads) 支",
                    value: $settings.maxConcurrentDownloads,
                    in: 1...10
                )
                .onChange(of: settings.maxConcurrentDownloads) { _, _ in
                    manager.triggerQueueProcessing()
                }
                Toggle("在頂部選單列顯示 Downbie", isOn: $settings.showInMenuBar)
                Toggle("下載完成時顯示系統通知", isOn: $settings.notifyOnComplete)
                Toggle("開啟 UGE 瀏覽器時預設為靜音模式", isOn: $settings.ugeDefaultMuted)
            }

            Section("個人設定備份與還原") {
                HStack(spacing: 10) {
                    Button {
                        exportSettingsBackup()
                    } label: {
                        Label("匯出個人設定…", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        importSettingsBackup()
                    } label: {
                        Label("匯入個人設定…", systemImage: "square.and.arrow.down")
                    }
                }

                Text("會一併保存所有偏好設定、UGE 書籤、預設首頁與下載歷史紀錄為 JSON 檔。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let backupMessage {
                    Text(backupMessage)
                        .font(.caption)
                        .foregroundStyle(backupIsError ? .red : .green)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var mediaTab: some View {
        Form {
            Section("預設下載畫質") {
                Picker("畫質預設", selection: $settings.defaultQuality) {
                    ForEach(QualityPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }

                Picker("純音訊輸出格式", selection: $settings.defaultAudioFormat) {
                    ForEach(AudioFormat.allCases) { fmt in
                        Text(fmt.displayName).tag(fmt)
                    }
                }
            }

            Section("FFmpeg 後製處理") {
                Picker("影片容器與編碼", selection: $settings.defaultPostprocess) {
                    ForEach(PostprocessMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                Toggle("下載完成後自動交由 Permute 開啟", isOn: $settings.handoffToPermute)
                    .disabled(DownloadManager.findPermuteAppURL() == nil)
                if DownloadManager.findPermuteAppURL() == nil {
                    Text("尚未在本機偵測到 Permute（安裝後即可自動啟用串接）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("字幕") {
                Picker("字幕下載方式", selection: $settings.defaultSubtitleMode) {
                    ForEach(SubtitleMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }

                TextField("優先語言（逗號分隔）", text: $settings.subtitleLanguages)
            }

            Section("自動化後製腳本（Shell Script）") {
                Toggle("下載完成後執行自訂腳本", isOn: $settings.enablePostprocessScript)

                if settings.enablePostprocessScript {
                    HStack {
                        TextField("腳本路徑（.sh / .zsh）", text: $settings.postprocessScriptPath)
                            .textFieldStyle(.roundedBorder)
                        Button("選擇…") {
                            choosePostprocessScript()
                        }
                    }

                    Text("會傳入環境變數 DOWNBIE_FILE、DOWNBIE_URL，並支援 stdout 印出 Downbie_progress(0.75, \"處理中\") 回報即時進度。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var performanceTab: some View {
        Form {
            Section("RAM Disk 記憶體暫存區（大幅減少硬碟讀寫）") {
                Toggle("啟用 RAM Disk 暫存下載（分片與合併皆在記憶體完成）", isOn: $settings.enableRAMDisk)
                    .onChange(of: settings.enableRAMDisk) { _, enabled in
                        Task {
                            if enabled {
                                await ramDisk.mount(sizeGB: settings.ramDiskSizeGB)
                            } else {
                                await ramDisk.unmount()
                            }
                        }
                    }

                Picker("RAM Disk 容量（本機實體記憶體：\(ramDisk.systemPhysicalMemoryGB) GB）", selection: $settings.ramDiskSizeGB) {
                    Text("2 GB").tag(2)
                    Text("4 GB（推薦）").tag(4)
                    Text("8 GB").tag(8)
                    Text("16 GB").tag(16)
                }

                HStack(spacing: 8) {
                    Circle()
                        .fill(ramDisk.isMounted ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)

                    if ramDisk.isMounted {
                        Text("已掛載 /Volumes/\(ramDisk.volumeName)（可用 \(ramDisk.formattedBytes(ramDisk.freeBytes)) / 共 \(ramDisk.formattedBytes(ramDisk.totalBytes))）")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚未掛載（啟用後會於下載時自動建立，關閉 App 時自動卸載釋放）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let msg = ramDisk.statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.tint)
                }

                HStack {
                    Button {
                        Task {
                            await ramDisk.unmount()
                            settings.enableRAMDisk = true
                            await ramDisk.mount(sizeGB: settings.ramDiskSizeGB)
                        }
                    } label: {
                        if ramDisk.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(ramDisk.isMounted ? "套用新容量並重建" : "立即建立並掛載")
                        }
                    }
                    .disabled(ramDisk.isBusy)

                    Button("卸載並釋放記憶體") {
                        Task {
                            await ramDisk.unmount()
                        }
                    }
                    .disabled(!ramDisk.isMounted || ramDisk.isBusy)

                    Spacer()

                    Button("重新整理狀態") {
                        ramDisk.refreshStatus()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }

            Section("記憶體緩衝與磁碟 I/O 最佳化") {
                Picker("下載寫入緩衝區（--buffer-size）", selection: $settings.downloadBufferSizeMB) {
                    Text("1 MB（低記憶體）").tag(1)
                    Text("4 MB").tag(4)
                    Text("16 MB（推薦，大幅減少零碎寫入）").tag(16)
                    Text("64 MB（高記憶體大塊寫入）").tag(64)
                }

                Stepper(
                    "串流分片併發下載數（HLS/DASH -N）：\(settings.concurrentFragments)",
                    value: $settings.concurrentFragments,
                    in: 1...16
                )

                Toggle("單檔多連線分段加速（aria2c）", isOn: $settings.enableAria2Acceleration)
                    .disabled(!manager.toolStatus.aria2c.isAvailable)

                if manager.toolStatus.aria2c.isAvailable {
                    Picker("單檔同時連線數（aria2c -x/-s）", selection: $settings.aria2Connections) {
                        Text("4 連線").tag(4)
                        Text("8 連線").tag(8)
                        Text("16 連線（最高速，推薦）").tag(16)
                    }
                    .disabled(!settings.enableAria2Acceleration)
                } else {
                    Text("尚未安裝 aria2c，請執行 brew install aria2 後重新偵測工具即可啟用單檔多連線加速。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("減少檔案時間戳記中繼資料寫入（--no-mtime）", isOn: $settings.minimizeDiskMetadataWrites)

                Text("較大的緩衝區與 RAM Disk 可避免 HLS/DASH 下載時產生大量零碎的 SSD 讀寫，只有最後封裝完成的影片才會一次循序寫入目標資料夾。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear {
            ramDisk.refreshStatus()
        }
    }

    private var toolsTab: some View {
        Form {
            Section("偵測狀態") {
                toolRow(info: manager.toolStatus.ytDlp)
                toolRow(info: manager.toolStatus.ffmpeg)
                toolRow(info: manager.toolStatus.aria2c)

                HStack {
                    Button {
                        Task { await manager.refreshTools() }
                    } label: {
                        if manager.isRefreshingTools {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("重新偵測工具")
                        }
                    }
                    .disabled(manager.isRefreshingTools)

                    Spacer()

                    if !manager.toolStatus.ytDlp.isAvailable {
                        Button("複製 brew install yt-dlp") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("brew install yt-dlp", forType: .string)
                        }
                    }
                }
            }

            Section("自訂執行檔路徑（留空則自動偵測）") {
                TextField("yt-dlp 路徑（例：/opt/homebrew/bin/yt-dlp）", text: $settings.customYtDlpPath)
                TextField("ffmpeg 路徑（例：/opt/homebrew/bin/ffmpeg）", text: $settings.customFFmpegPath)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var mcpTab: some View {
        Form {
            Section("本地端 MCP 伺服器（Agent Access）") {
                Toggle("啟用本地端 MCP 伺服器（預設關閉）", isOn: $settings.enableMCPServer)
                    .onChange(of: settings.enableMCPServer) { _, enabled in
                        if enabled {
                            mcpServer.start(port: UInt16(clamping: settings.mcpPort))
                        } else {
                            mcpServer.stop()
                        }
                    }

                HStack {
                    TextField("本機連接埠 (127.0.0.1)", value: $settings.mcpPort, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(mcpServer.isRunning ? Color.green : Color.secondary)
                            .frame(width: 8, height: 8)
                        Text(mcpServer.isRunning ? "運作中：\(mcpServer.endpointURLString)" : "未啟動")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }

                if let error = mcpServer.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                HStack {
                    Button("套用並重啟伺服器") {
                        settings.enableMCPServer = true
                        mcpServer.start(port: UInt16(clamping: settings.mcpPort))
                    }

                    Spacer()

                    Button("複製 MCP 設定 JSON") {
                        let snippet = """
                        {
                          "mcpServers": {
                            "downbie": {
                              "url": "http://127.0.0.1:\(settings.mcpPort)/mcp"
                            }
                          }
                        }
                        """
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(snippet, forType: .string)
                    }
                }
            }

            Section("已開放給 AI 代理的工具") {
                Text("• downbie_check_url：查詢網站是否支援、解析片長與最高畫質\n• downbie_add_download：排程新增影片或音訊下載任務\n• downbie_list_downloads：查詢目前下載佇列與進度\n• downbie_list_history：查詢已完成下載的歷史紀錄")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private func toolRow(info: ToolInfo) -> some View {
        HStack {
            Image(systemName: info.isAvailable ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(info.isAvailable ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.name)
                    .font(.body.weight(.medium))
                Text(info.path ?? "未安裝")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let version = info.version {
                Text(version)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.outputDirectoryURL

        if panel.runModal() == .OK, let selected = panel.url {
            settings.outputDirectoryPath = selected.path
        }
    }

    private func choosePostprocessScript() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let selected = panel.url {
            settings.postprocessScriptPath = selected.path
        }
    }

    private func exportSettingsBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Downbie-Settings.json"
        panel.title = "匯出 Downbie 個人設定"

        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try SettingsBackupService.exportBackup(to: destination)
            backupIsError = false
            backupMessage = "已儲存設定檔至 \(destination.lastPathComponent)"
        } catch {
            backupIsError = true
            backupMessage = "匯出失敗：\(error.localizedDescription)"
        }
    }

    private func importSettingsBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "匯入 Downbie 個人設定"

        guard panel.runModal() == .OK, let source = panel.url else { return }
        do {
            let summary = try SettingsBackupService.importBackup(from: source)
            backupIsError = false
            backupMessage = summary
        } catch {
            backupIsError = true
            backupMessage = "匯入失敗：\(error.localizedDescription)"
        }
    }
}
