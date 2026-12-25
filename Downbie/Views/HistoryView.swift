import AppKit
import SwiftUI

struct HistoryView: View {
    @Environment(\.openWindow) private var openWindow
    @Bindable var manager: DownloadManager
    let onSwitchToDownloads: () -> Void

    @State private var filterText = ""

    private var filteredRecords: [HistoryRecord] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return manager.history.records }
        return manager.history.records.filter {
            $0.title.lowercased().contains(q)
                || ($0.uploader?.lowercased().contains(q) ?? false)
                || $0.hostLabel.lowercased().contains(q)
                || $0.sourceURL.absoluteString.lowercased().contains(q)
                || ($0.pageURL?.absoluteString.lowercased().contains(q) ?? false)
                || ($0.mediaURL?.absoluteString.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("篩選歷史紀錄…", text: $filterText)
                    .textFieldStyle(.roundedBorder)

                Text("共 \(filteredRecords.count) 筆")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("清除全部") {
                    manager.history.clearAll()
                }
                .disabled(manager.history.records.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            if filteredRecords.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                    Text(manager.history.records.isEmpty ? "尚無下載歷史紀錄" : "沒有符合條件的紀錄")
                        .font(.title3.weight(.semibold))
                    Text("已完成的影片會自動記錄於此，避免重複下載相同內容")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredRecords) { record in
                    historyRow(record)
                }
                .listStyle(.inset)
            }
        }
    }

    private func historyRow(_ record: HistoryRecord) -> some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary)
                .frame(width: 88, height: 50)
                .overlay {
                    if let thumb = record.thumbnailURL {
                        AsyncImage(url: thumb) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().aspectRatio(contentMode: .fill)
                            default:
                                Image(systemName: "film").foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Image(systemName: "film").foregroundStyle(.secondary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(record.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    Text(record.hostLabel)
                    if let uploader = record.uploader, !uploader.isEmpty {
                        Text("·")
                        Text(uploader)
                    }
                    Text("·")
                    Text(record.qualityLabel)
                    Text("·")
                    Text(record.completedAt.formatted(date: .abbreviated, time: .shortened))
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack(spacing: 4) {
                    Image(systemName: "globe")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("來源網頁：\(record.effectivePageURL.absoluteString)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(record.effectivePageURL.absoluteString)
                }

                if record.effectiveMediaURL.absoluteString != record.effectivePageURL.absoluteString {
                    HStack(spacing: 4) {
                        Image(systemName: "link")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text("媒體連結：\(record.effectiveMediaURL.absoluteString)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(record.effectiveMediaURL.absoluteString)
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    NSWorkspace.shared.open(record.effectivePageURL)
                } label: {
                    Image(systemName: "safari")
                }
                .buttonStyle(.borderless)
                .help("開啟來源網頁")

                if let fileURL = record.outputFileURL, record.fileExists {
                    Button {
                        NSWorkspace.shared.open(fileURL)
                    } label: {
                        Image(systemName: "play.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("開啟檔案")

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help("在 Finder 中顯示")
                }

                Button {
                    var options = manager.settings.makeCurrentOptions()
                    options.suggestedTitle = record.title
                    manager.enqueue(urls: [record.sourceURL], customOptions: options)
                    onSwitchToDownloads()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("重新下載")

                Button {
                    manager.history.remove(record)
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("移除紀錄")
            }
            .font(.title3)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("複製來源網頁 URL") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(record.effectivePageURL.absoluteString, forType: .string)
            }
            Button("以預設瀏覽器開啟來源網頁") {
                NSWorkspace.shared.open(record.effectivePageURL)
            }
            Button("以 UGE 瀏覽器開啟來源網頁") {
                openWindow(id: "uge-browser", value: UGEWindowRequest(initialURL: record.effectivePageURL.absoluteString))
            }
            Divider()
            Button("複製媒體 URL") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(record.effectiveMediaURL.absoluteString, forType: .string)
            }
        }
    }
}
