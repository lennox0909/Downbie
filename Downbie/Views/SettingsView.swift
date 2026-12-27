import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var manager: DownloadManager
    @Bindable var settings: AppSettings
    @Bindable var mcpServer = LocalMCPServer.shared

    @State private var backupMessage: String?
    @State private var backupIsError = false
    @State private var infoPopoverTool: CoreTool?
    @State private var crashLogCount = LogManager.shared.crashLogCount()
    @State private var logNotice: String?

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

            logsTab
                .tabItem {
                    Label("日誌", systemImage: "doc.text.magnifyingglass")
                }

            mcpTab
                .tabItem {
                    Label("AI 代理 (MCP)", systemImage: "cpu")
                }
        }
        .frame(width: 640, height: 480)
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
                Toggle("加入下載列表後先詢問影片檔名", isOn: $settings.askFilenameBeforeDownload)
                Toggle("開啟 UGE 瀏覽器時預設為靜音模式", isOn: $settings.ugeDefaultMuted)
                Toggle("允許同時開啟多個 UGE 視窗", isOn: $settings.allowMultipleUGEWindows)
                Stepper(
                    "最多同時開啟 UGE 視窗數：\(settings.maxUGEWindows) 個",
                    value: $settings.maxUGEWindows,
                    in: 1...10
                )
                .disabled(!settings.allowMultipleUGEWindows)
                Toggle("啟用 UGE 內建擋廣告（WebKit Content Blocker）", isOn: $settings.enableUGEAdBlocker)
                Toggle("防止廣告彈窗以新 UGE 視窗跳出", isOn: $settings.enableUGEPopupBlocker)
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
                    .disabled(!(settings.enableAria2cTool && manager.toolStatus.aria2c.isAvailable))

                if settings.enableAria2cTool && manager.toolStatus.aria2c.isAvailable {
                    Picker("單檔同時連線數（aria2c -x/-s）", selection: $settings.aria2Connections) {
                        Text("4 連線").tag(4)
                        Text("8 連線").tag(8)
                        Text("16 連線（最高速，推薦）").tag(16)
                    }
                    .disabled(!settings.enableAria2Acceleration)
                } else {
                    Text("請前往「核心工具」開啟 aria2c 開關以自動下載並啟用單檔多連線加速。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("減少檔案時間戳記中繼資料寫入（--no-mtime）", isOn: $settings.minimizeDiskMetadataWrites)

                Text("較大的緩衝區可避免 HLS/DASH 下載時產生大量零碎的 SSD 讀寫。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var toolsTab: some View {
        Form {
            Section {
                ForEach(CoreTool.allCases) { tool in
                    coreToolToggleRow(tool: tool)
                }
            } header: {
                HStack(spacing: 6) {
                    Text(coreToolsHeaderStatusText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Button {
                        Task { await manager.updateAllEnabledTools() }
                    } label: {
                        if manager.isRefreshingTools || manager.isUpdatingTools {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise.circle")
                                .font(.body)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(manager.isRefreshingTools || manager.isUpdatingTools)
                    .help("檢查並更新所有已啟用的核心工具")
                }
            } footer: {
                Text("開啟開關後，若尚未安裝會自動下載，已安裝則會自動檢查並更新版本（優先透過 Homebrew，無 Homebrew 時 yt-dlp 會改以官方獨立執行檔下載）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("自訂執行檔路徑（留空則自動偵測）") {
                TextField("yt-dlp 路徑（例：/opt/homebrew/bin/yt-dlp）", text: $settings.customYtDlpPath)
                TextField("ffmpeg 路徑（例：/opt/homebrew/bin/ffmpeg）", text: $settings.customFFmpegPath)
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var coreToolsHeaderStatusText: String {
        if manager.isUpdatingTools {
            return "正在下載或更新核心工具…"
        }
        if manager.isRefreshingTools {
            return "正在檢查核心工具版本…"
        }
        let enabledTools = CoreTool.allCases.filter { manager.isToolEnabled($0) }
        if enabledTools.isEmpty {
            return "目前未啟用任何核心工具"
        }
        let missingCount = enabledTools.filter { !manager.toolStatus.info(for: $0).isAvailable }.count
        if missingCount > 0 {
            return "有 \(missingCount) 個已啟用的核心工具尚未就緒"
        }
        return "所有已啟用的核心工具皆已就緒"
    }

    private func coreToolToggleRow(tool: CoreTool) -> some View {
        let info = manager.toolStatus.info(for: tool)
        let opState = manager.toolOperationStates[tool] ?? .idle
        let binding = Binding<Bool>(
            get: { manager.isToolEnabled(tool) },
            set: { manager.setToolEnabled(tool, enabled: $0) }
        )

        return HStack(spacing: 12) {
            Toggle("", isOn: binding)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info.name)
                        .font(.body.weight(.semibold))

                    if let version = info.version, !version.isEmpty {
                        Text(version)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if manager.isToolEnabled(tool) && !opState.isWorking {
                        Text("未安裝")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if opState.isWorking {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }

                if let statusMsg = opState.message {
                    Text(statusMsg)
                        .font(.caption)
                        .foregroundStyle(statusColor(for: opState))
                        .lineLimit(1)
                } else {
                    Text(tool.descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button {
                infoPopoverTool = (infoPopoverTool == tool) ? nil : tool
            } label: {
                Image(systemName: "info.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .popover(isPresented: Binding(
                get: { infoPopoverTool == tool },
                set: { if !$0 { infoPopoverTool = nil } }
            )) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tool.displayName)
                        .font(.headline)
                    Text(tool.descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Divider()
                    LabeledContent("狀態", value: info.isAvailable ? "已安裝" : "未安裝")
                        .font(.caption)
                    if let version = info.version {
                        LabeledContent("版本", value: version)
                            .font(.caption)
                    }
                    if let path = info.path {
                        Text(path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(12)
                .frame(minWidth: 240)
            }
        }
        .padding(.vertical, 2)
    }

    private func statusColor(for state: ToolOperationState) -> Color {
        switch state {
        case .idle: return .secondary
        case .working: return .accentColor
        case .succeeded: return .green
        case .failed: return .red
        }
    }

    private var logsTab: some View {
        Form {
            Section("日誌") {
                Picker(selection: $settings.logLevel) {
                    ForEach(LogLevel.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                } label: {
                    Label("Log 等級", systemImage: "cylinder.split.1x2")
                }

                HStack {
                    Text("記錄日誌")
                    Spacer()
                    Button("開啟日誌資料夾") {
                        LogManager.shared.openLogsFolder()
                    }
                    Toggle("", isOn: $settings.enableLogging)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }

            Section("當機日誌") {
                Toggle("啟用當機日誌記錄（NSException / 致命訊號）", isOn: $settings.enableCrashLogs)

                HStack {
                    LabeledContent("已儲存的當機報告", value: "\(crashLogCount) 份")
                    Spacer()
                    Button("開啟當機日誌") {
                        LogManager.shared.openCrashLogsFolder()
                    }
                    Button("重新整理") {
                        crashLogCount = LogManager.shared.crashLogCount()
                    }
                }

                Text("日誌檔案儲存於 ~/Library/Logs/Downbie，啟動時會自動清理超過 7 天的舊日誌。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("維護") {
                HStack {
                    Button("複製今日日誌路徑") {
                        let path = LogManager.shared.currentLogFileURL().path
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(path, forType: .string)
                        logNotice = "已複製：\(path)"
                    }

                    Spacer()

                    Button("清除所有日誌", role: .destructive) {
                        LogManager.shared.clearAllLogs()
                        crashLogCount = LogManager.shared.crashLogCount()
                        logNotice = "已清除所有日誌與當機報告"
                    }
                }

                if let logNotice {
                    Text(logNotice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear {
            crashLogCount = LogManager.shared.crashLogCount()
        }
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
