import SwiftUI

struct SearchView: View {
    @Bindable var manager: DownloadManager
    let onSwitchToDownloads: () -> Void

    @State private var query = ""
    @State private var platform: SearchPlatform = .youtube
    @State private var results: [SearchResultItem] = []
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()

            if isSearching {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在搜尋 \(platform.displayName)…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(32)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                    Text("輸入關鍵字搜尋影片")
                        .font(.title3.weight(.semibold))
                    Text("支援直接搜尋 YouTube 與 Bilibili，找到影片後一鍵加入下載佇列")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(results) { item in
                    searchResultRow(item)
                }
                .listStyle(.inset)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Picker("平台", selection: $platform) {
                ForEach(SearchPlatform.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
            .labelsHidden()
            .frame(width: 110)

            TextField("搜尋影片關鍵字…", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    performSearch()
                }

            Button {
                performSearch()
            } label: {
                Label("搜尋", systemImage: "magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func searchResultRow(_ item: SearchResultItem) -> some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 108, height: 62)
                    .overlay {
                        if let thumbURL = item.thumbnailURL {
                            AsyncImage(url: thumbURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().aspectRatio(contentMode: .fill)
                                default:
                                    Image(systemName: "play.rectangle")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Image(systemName: "play.rectangle")
                                .foregroundStyle(.secondary)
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

            VStack(alignment: .leading, spacing: 5) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    if let channel = item.channel, !channel.isEmpty {
                        Text(channel)
                    }
                    if let views = item.formattedViews {
                        Text("·")
                        Text(views)
                    }
                    if manager.history.contains(url: item.url) {
                        Text("已下載過")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.18), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                var options = manager.settings.makeCurrentOptions()
                options.suggestedTitle = item.title
                manager.enqueue(urls: [item.url], customOptions: options)
                onSwitchToDownloads()
            } label: {
                Label("下載", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.vertical, 6)
    }

    private func performSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        Task {
            if !manager.toolStatus.isReadyForDownload {
                await manager.refreshTools()
            }
            guard let ytDlpPath = manager.toolStatus.ytDlp.path else {
                errorMessage = DownloadEngineError.missingYtDlp.localizedDescription
                return
            }

            isSearching = true
            errorMessage = nil
            do {
                results = try await VideoSearchService.search(
                    query: trimmed,
                    platform: platform,
                    ytDlpPath: ytDlpPath
                )
                if results.isEmpty {
                    errorMessage = "找不到符合「\(trimmed)」的影片"
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isSearching = false
        }
    }
}
