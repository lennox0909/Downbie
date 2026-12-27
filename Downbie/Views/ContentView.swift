import SwiftUI
import UniformTypeIdentifiers

enum MainTab: String, CaseIterable, Identifiable {
    case downloads = "下載佇列"
    case history = "歷史紀錄"

    var id: String { rawValue }
}

struct ContentView: View {
    @Bindable var manager: DownloadManager
    @Bindable var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    @State private var selectedTab: MainTab = .downloads
    @State private var isDropTargeted = false
    @State private var showingAddSheet = false

    var body: some View {
        VStack(spacing: 0) {
            if selectedTab == .downloads {
                quickControlBar
                Divider()
            }

            if !manager.toolStatus.isReadyForDownload {
                missingToolBanner
                Divider()
            }

            ZStack {
                switch selectedTab {
                case .downloads:
                    if manager.items.isEmpty {
                        emptyStateView
                    } else {
                        downloadListView
                    }
                case .history:
                    HistoryView(manager: manager) {
                        selectedTab = .downloads
                    }
                }

                if isDropTargeted {
                    dropOverlayView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            bottomStatusBar
        }
        .frame(minWidth: 720, minHeight: 460)
        .onDrop(of: [.url, .plainText, .utf8PlainText], isTargeted: $isDropTargeted) { providers in
            selectedTab = .downloads
            return handleDrop(providers: providers)
        }
        .onPasteCommand(of: [.url, .plainText]) { providers in
            selectedTab = .downloads
            _ = handleDrop(providers: providers)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    Picker("檢視模式", selection: $selectedTab) {
                        ForEach(MainTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)

                    SettingsLink {
                        Label("設定", systemImage: "gearshape")
                    }
                    .labelStyle(.titleAndIcon)
                    .help("開啟設定視窗 (⌘,)")
                }
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    manager.enqueueFromPasteboard()
                } label: {
                    Label("貼上網址", systemImage: "doc.on.clipboard")
                }
                .help("從剪貼簿貼上網址並開始下載 (⌘V)")

                Button {
                    showingAddSheet = true
                } label: {
                    Label("新增網址", systemImage: "plus")
                }
                .help("手動輸入多個網址與選項 (⌘N)")

                Button {
                    UGEWindowCoordinator.shared.open(using: openWindow)
                } label: {
                    Label("內建瀏覽器", systemImage: "safari")
                }
                .help("開啟使用者引導提取（UGE）瀏覽器視窗 (⌘B)")

                Button {
                    manager.openDownloadFolder()
                } label: {
                    Label("下載資料夾", systemImage: "folder")
                }
                .help("開啟下載儲存資料夾")

                Button {
                    manager.clearFinished()
                } label: {
                    Label("清除已完成", systemImage: "trash.slash")
                }
                .disabled(manager.items.allSatisfy { $0.status.isActive })
                .help("清除已完成、失敗或已取消的任務")
            }
        }
        .sheet(isPresented: $showingAddSheet) {
            AddDownloadSheet(settings: settings) { text, options in
                manager.enqueue(text: text, customOptions: options)
            }
        }
        .sheet(item: $manager.currentFilenamePrompt) { prompt in
            FilenamePromptSheet(
                prompt: prompt,
                remainingCount: manager.pendingFilenamePrompts.count,
                onConfirm: { customName in
                    manager.confirmFilename(promptID: prompt.id, customName: customName)
                },
                onUseAuto: {
                    manager.skipFilenamePrompt(promptID: prompt.id)
                },
                onCancel: {
                    manager.cancelFilenamePrompt(promptID: prompt.id)
                }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .downbieOpenAddSheet)) { _ in
            showingAddSheet = true
        }
    }

    private var quickControlBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("畫質")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("畫質", selection: $settings.defaultQuality) {
                    ForEach(QualityPreset.allCases) { preset in
                        Text(preset.shortLabel).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 100)
            }

            if settings.defaultQuality == .audioOnly {
                HStack(spacing: 6) {
                    Text("音訊")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("音訊", selection: $settings.defaultAudioFormat) {
                        ForEach(AudioFormat.allCases) { fmt in
                            Text(fmt.displayName).tag(fmt)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 80)
                }
            } else {
                HStack(spacing: 6) {
                    Text("後製")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("後製", selection: $settings.defaultPostprocess) {
                        ForEach(PostprocessMode.allCases) { mode in
                            Text(mode.shortLabel).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
            }

            HStack(spacing: 6) {
                Text("字幕")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("字幕", selection: $settings.defaultSubtitleMode) {
                    ForEach(SubtitleMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
            }

            HStack(spacing: 6) {
                Text("同時下載")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("同時下載", selection: $settings.maxConcurrentDownloads) {
                    ForEach(1...10, id: \.self) { count in
                        Text("\(count) 支").tag(count)
                    }
                }
                .labelsHidden()
                .frame(width: 72)
                .onChange(of: settings.maxConcurrentDownloads) { _, _ in
                    manager.triggerQueueProcessing()
                }
            }

            Spacer()

            toolStatusPills
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var toolStatusPills: some View {
        HStack(spacing: 6) {
            toolPill(name: "yt-dlp", available: manager.toolStatus.ytDlp.isAvailable)
            toolPill(name: "ffmpeg", available: manager.toolStatus.ffmpeg.isAvailable)
            toolPill(name: "aria2c", available: manager.toolStatus.aria2c.isAvailable)
        }
    }

    private func toolPill(name: String, available: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(available ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(name)
                .font(.caption2.monospaced())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.quaternary, in: Capsule())
    }

    private var missingToolBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("尚未偵測到 yt-dlp 核心工具")
                    .font(.subheadline.weight(.semibold))
                Text("請在終端機執行 `brew install yt-dlp` 安裝，或在設定中指定路徑。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("複製安裝指令") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("brew install yt-dlp", forType: .string)
            }
            .controlSize(.small)

            Button("重新偵測") {
                Task { await manager.refreshTools() }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.1))
    }

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Image(systemName: "arrow.down.circle.dotted")
                .font(.system(size: 56))
                .foregroundStyle(.tint)

            VStack(spacing: 6) {
                Text("拖放影片網址至此，或按 ⌘V 立即下載")
                    .font(.title3.weight(.semibold))

                Text("支援 YouTube、Bilibili、Vimeo、X、TikTok、Instagram 等 1,000+ 影音平台")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    manager.enqueueFromPasteboard()
                } label: {
                    Label("貼上剪貼簿網址", systemImage: "doc.on.clipboard")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    showingAddSheet = true
                } label: {
                    Label("手動輸入網址", systemImage: "plus")
                }
                .controlSize(.large)
            }
        }
        .padding(40)
    }

    private var downloadListView: some View {
        List {
            ForEach(manager.items) { item in
                DownloadRowView(
                    item: item,
                    onCancel: { manager.cancel(item) },
                    onRetry: { manager.retry(item) },
                    onReveal: { manager.revealInFinder(item) },
                    onOpen: { manager.openOutputFile(item) },
                    onRemove: { manager.remove(item) }
                )
            }
        }
        .listStyle(.inset)
    }

    private var dropOverlayView: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8]))
            )
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(.tint)
                    Text("放開即可加入下載佇列")
                        .font(.title3.weight(.semibold))
                }
            }
            .padding(16)
    }

    private var bottomStatusBar: some View {
        HStack(spacing: 12) {
            if manager.activeCount > 0 {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("進行中：\(manager.activeCount)")
                }
            } else {
                Text("待機中")
            }

            if manager.completedCount > 0 {
                Text("· 已完成：\(manager.completedCount)")
            }

            if let notice = manager.statusNotice {
                Text("· \(notice)")
                    .foregroundStyle(.tint)
            }

            Spacer()

            Button {
                manager.openDownloadFolder()
            } label: {
                Label(settings.outputDirectoryURL.lastPathComponent, systemImage: "folder")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(settings.outputDirectoryURL.path)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    var resolvedURL: URL?
                    if let url = item as? URL {
                        resolvedURL = url
                    } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                        resolvedURL = URL(string: str)
                    } else if let str = item as? String {
                        resolvedURL = URL(string: str)
                    }
                    if let resolvedURL {
                        Task { @MainActor in
                            manager.enqueue(urls: [resolvedURL])
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    var text: String?
                    if let str = item as? String {
                        text = str
                    } else if let data = item as? Data {
                        text = String(data: data, encoding: .utf8)
                    }
                    if let text {
                        Task { @MainActor in
                            manager.enqueue(text: text)
                        }
                    }
                }
            }
        }

        return accepted
    }
}

private struct FilenamePromptSheet: View {
    let prompt: PendingFilenamePrompt
    let remainingCount: Int
    let onConfirm: (String) -> Void
    let onUseAuto: () -> Void
    let onCancel: () -> Void

    @State private var filename: String
    @FocusState private var isFieldFocused: Bool

    init(
        prompt: PendingFilenamePrompt,
        remainingCount: Int,
        onConfirm: @escaping (String) -> Void,
        onUseAuto: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.prompt = prompt
        self.remainingCount = remainingCount
        self.onConfirm = onConfirm
        self.onUseAuto = onUseAuto
        self.onCancel = onCancel
        self._filename = State(initialValue: prompt.suggestedName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("確認影片檔名")
                    .font(.headline)
                Spacer()
                if remainingCount > 1 {
                    Text("尚餘 \(remainingCount) 個")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(prompt.sourceURL.absoluteString)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)

            VStack(alignment: .leading, spacing: 6) {
                TextField("輸入儲存檔名（不含副檔名）", text: $filename)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFieldFocused)
                    .onSubmit {
                        onConfirm(filename)
                    }

                Text("許多網站無法提供正確標題；若留空或點選「自動標題」，將由 yt-dlp 自動決定檔名。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("取消任務", role: .destructive) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("自動標題") {
                    onUseAuto()
                }

                Button("開始下載") {
                    onConfirm(filename)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 460)
        .onAppear {
            isFieldFocused = true
        }
    }
}

extension Notification.Name {
    static let downbieOpenAddSheet = Notification.Name("downbieOpenAddSheet")
}
