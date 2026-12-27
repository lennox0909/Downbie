import AppKit
import SwiftUI

struct DownloadRowView: View {
    @Environment(\.openWindow) private var openWindow

    let item: DownloadItem
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onReveal: () -> Void
    let onOpen: () -> Void
    let onRemove: () -> Void

    @State private var showingRenameSheet = false

    var body: some View {
        HStack(spacing: 14) {
            thumbnailView

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    statusBadge
                }

                HStack(spacing: 6) {
                    Text(item.hostLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let uploader = item.uploader, !uploader.isEmpty {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(uploader)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    ForEach(item.options.summaryTags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }

                progressOrErrorView
                urlDetailsView
            }

            actionButtons
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .contextMenu {
            Button("修改檔名…") {
                showingRenameSheet = true
            }
            if let pageURL = item.pageURL {
                Divider()
                Button("複製來源網頁 URL") {
                    copyToPasteboard(pageURL.absoluteString)
                }
                Button("以預設瀏覽器開啟來源網頁") {
                    NSWorkspace.shared.open(pageURL)
                }
                Button("以 UGE 瀏覽器開啟來源網頁") {
                    UGEWindowCoordinator.shared.open(url: pageURL.absoluteString, using: openWindow)
                }
            }
            if let mediaURL = item.mediaURL {
                Divider()
                Button("複製媒體 URL") {
                    copyToPasteboard(mediaURL.absoluteString)
                }
            }
        }
        .sheet(isPresented: $showingRenameSheet) {
            RenameDownloadSheet(currentTitle: item.title) { newName in
                DownloadManager.shared.renameItem(item, to: newName)
            }
        }
    }

    private var urlDetailsView: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let pageURL = item.pageURL {
                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("來源網頁：\(pageURL.absoluteString)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(pageURL.absoluteString)
                }
            }
            if let mediaURL = item.mediaURL, mediaURL.absoluteString != item.pageURL?.absoluteString {
                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("媒體連結：\(mediaURL.absoluteString)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(mediaURL.absoluteString)
                }
            }
        }
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func shouldOfferUGEOpen(for errorMessage: String) -> Bool {
        let lower = errorMessage.lowercased()
        return lower.contains("uge")
            || lower.contains("unsupported url")
            || lower.contains("threads")
    }

    private var thumbnailView: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary)
                .frame(width: 96, height: 56)
                .overlay {
                    if let thumbnailURL = item.thumbnailURL {
                        AsyncImage(url: thumbnailURL) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            default:
                                placeholderIcon
                            }
                        }
                    } else {
                        placeholderIcon
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            if let duration = item.formattedDuration {
                Text(duration)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                    .padding(4)
            }
        }
    }

    private var placeholderIcon: some View {
        Image(systemName: item.options.quality == .audioOnly ? "music.note" : "film")
            .font(.title3)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.status {
        case .completed:
            Label("已完成", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .failed:
            Label("失敗", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.red)
        case .cancelled:
            Text("已取消")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .queued:
            Text("排隊中")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .fetchingMetadata:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("解析中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .downloading:
            Text("\(Int(item.progress * 100))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.tint)
        case .postprocessing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("後製處理中")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var progressOrErrorView: some View {
        switch item.status {
        case .downloading:
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(value: item.progress)
                    .progressViewStyle(.linear)

                HStack(spacing: 12) {
                    if !item.speedText.isEmpty {
                        Label(item.speedText, systemImage: "arrow.down")
                    }
                    if !item.etaText.isEmpty {
                        Label("剩餘 \(item.etaText)", systemImage: "clock")
                    }
                    Spacer()
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }

        case .fetchingMetadata, .postprocessing:
            VStack(alignment: .leading, spacing: 3) {
                ProgressView()
                    .progressViewStyle(.linear)
                if !item.detailMessage.isEmpty {
                    Text(item.detailMessage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

        case .failed(let message):
            VStack(alignment: .leading, spacing: 4) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)

                if shouldOfferUGEOpen(for: message) {
                    let targetURL = item.pageURL ?? item.sourceURL
                    Button {
                        UGEWindowCoordinator.shared.open(url: targetURL.absoluteString, using: openWindow)
                    } label: {
                        Label("以 UGE 開啟嗅探", systemImage: "safari")
                            .font(.caption.weight(.medium))
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }
            }

        case .completed:
            if let fileURL = item.outputFileURL {
                Text(fileURL.lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

        case .queued, .cancelled:
            Text(item.sourceURL.absoluteString)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var actionButtons: some View {
        HStack(spacing: 6) {
            switch item.status {
            case .queued, .fetchingMetadata, .downloading, .postprocessing:
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .help("取消下載")

            case .completed:
                Button(action: onOpen) {
                    Image(systemName: "play.circle")
                }
                .buttonStyle(.borderless)
                .help("開啟檔案")

                Button(action: onReveal) {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中顯示")

            case .failed, .cancelled:
                Button(action: onRetry) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("重新下載")
            }

            Button {
                showingRenameSheet = true
            } label: {
                Image(systemName: "pencil")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("修改檔名")

            Button(action: onRemove) {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("從清單移除")
        }
        .font(.title3)
    }
}

private struct RenameDownloadSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currentTitle: String
    let onSave: (String) -> Void

    @State private var name: String
    @FocusState private var isFocused: Bool

    init(currentTitle: String, onSave: @escaping (String) -> Void) {
        self.currentTitle = currentTitle
        self.onSave = onSave
        self._name = State(initialValue: currentTitle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("修改影片檔名")
                .font(.headline)

            TextField("輸入新的檔名（不含副檔名）", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit {
                    saveAndDismiss()
                }

            Text("若影片正在下載中，系統會在下載與合併完成後自動套用新檔名。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("儲存") {
                    saveAndDismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 420)
        .onAppear {
            isFocused = true
        }
    }

    private func saveAndDismiss() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}
