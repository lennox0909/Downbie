import SwiftUI

struct MenuBarView: View {
    @Bindable var manager: DownloadManager
    @Bindable var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Downbie", systemImage: "arrow.down.circle.fill")
                    .font(.headline)
                Spacer()
                if manager.activeCount > 0 {
                    Text("\(manager.activeCount) 個進行中")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tint)
                }
            }

            Button {
                manager.enqueueFromPasteboard()
            } label: {
                Label("貼上網址並下載", systemImage: "doc.on.clipboard")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            HStack {
                Text("預設畫質")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("畫質", selection: $settings.defaultQuality) {
                    ForEach(QualityPreset.allCases) { preset in
                        Text(preset.shortLabel).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
            }

            Divider()

            if manager.items.isEmpty {
                Text("目前沒有下載任務")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(manager.items.prefix(5)) { item in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                if item.status == .downloading {
                                    ProgressView(value: item.progress)
                                        .progressViewStyle(.linear)
                                } else {
                                    Text(item.status.displayLabel)
                                        .font(.caption2)
                                        .foregroundStyle(item.status == .completed ? .green : .secondary)
                                }
                            }

                            if item.status == .completed {
                                Button {
                                    manager.revealInFinder(item)
                                } label: {
                                    Image(systemName: "folder")
                                }
                                .buttonStyle(.borderless)
                            } else if item.status.isActive {
                                Button {
                                    manager.cancel(item)
                                } label: {
                                    Image(systemName: "xmark.circle")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }

            Divider()

            HStack {
                Button("開啟主視窗") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }

                Button("下載資料夾") {
                    manager.openDownloadFolder()
                }

                Spacer()

                Button("結束") {
                    NSApp.terminate(nil)
                }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(14)
        .frame(width: 300)
    }
}
