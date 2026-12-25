import SwiftUI
import WebKit

struct UGEWebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView {
        webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    static func dismantleNSView(_ nsView: WKWebView, coordinator: ()) {
        nsView.stopLoading()
        nsView.pauseAllMediaPlayback()
        nsView.loadHTMLString("", baseURL: nil)
    }
}

struct UGEBrowserView: View {
    @Bindable var manager: DownloadManager
    @Environment(\.openWindow) private var openWindow
    @State private var viewModel: UGEBrowserViewModel
    @State private var showSnifferSidebar = true

    init(manager: DownloadManager, initialURL: String? = nil) {
        self.manager = manager
        self._viewModel = State(initialValue: UGEBrowserViewModel(initialURL: initialURL))
    }

    var body: some View {
        VStack(spacing: 0) {
            browserToolbar
            if !viewModel.bookmarkStore.bookmarks.isEmpty {
                Divider()
                bookmarksBar
            }
            Divider()

            HSplitView {
                UGEWebViewRepresentable(webView: viewModel.webView)
                    .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)

                if showSnifferSidebar {
                    snifferSidebar
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
                }
            }
        }
        .frame(minWidth: 880, minHeight: 580)
        .navigationTitle(viewModel.pageTitle)
        .onAppear {
            viewModel.onOpenNewWindow = { url in
                openWindow(id: "uge-browser", value: UGEWindowRequest(initialURL: url.absoluteString))
            }
            viewModel.loadInitialIfNeeded()
        }
        .onDisappear {
            viewModel.teardownPlayback()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            guard let closingWindow = notification.object as? NSWindow,
                  closingWindow === viewModel.webView.window else {
                return
            }
            viewModel.teardownPlayback()
        }
    }

    private var browserToolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button { viewModel.goBack() } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(!viewModel.canGoBack)

                Button { viewModel.goForward() } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(!viewModel.canGoForward)

                Button {
                    if viewModel.isLoading {
                        viewModel.stopLoading()
                    } else {
                        viewModel.reload()
                    }
                } label: {
                    Image(systemName: viewModel.isLoading ? "xmark" : "arrow.clockwise")
                }

                Button { viewModel.goHome() } label: {
                    Image(systemName: "house")
                }
                .help("前往預設載入網頁（\(viewModel.bookmarkStore.defaultHomepageURL)）")
            }
            .buttonStyle(.borderless)

            TextField("輸入網址（登入後播放影片即可自動嗅探串流）", text: $viewModel.urlInput)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    viewModel.navigateToInput()
                }

            Button {
                viewModel.toggleMute()
            } label: {
                Image(systemName: viewModel.isMuted ? "speaker.slash.fill" : "speaker.wave.2")
                    .foregroundStyle(viewModel.isMuted ? Color.orange : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(viewModel.isMuted ? "目前為靜音模式（點擊取消靜音）" : "點擊切換為靜音模式")

            Button {
                viewModel.toggleCurrentPageBookmark()
            } label: {
                Image(systemName: viewModel.isCurrentPageBookmarked ? "star.fill" : "star")
                    .foregroundStyle(viewModel.isCurrentPageBookmarked ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(viewModel.isCurrentPageBookmarked ? "從書籤移除目前網頁" : "將目前網頁加入書籤")

            Menu {
                Button {
                    viewModel.setCurrentPageAsDefaultHomepage()
                } label: {
                    Label(
                        viewModel.isCurrentPageDefaultHomepage ? "目前網頁已是預設首頁" : "設目前網頁為預設載入網頁",
                        systemImage: viewModel.isCurrentPageDefaultHomepage ? "checkmark.circle.fill" : "house.fill"
                    )
                }

                Divider()

                if viewModel.bookmarkStore.bookmarks.isEmpty {
                    Text("尚無書籤")
                } else {
                    ForEach(viewModel.bookmarkStore.bookmarks) { bookmark in
                        Menu(bookmark.displayTitle) {
                            Button("開啟網頁") {
                                viewModel.navigate(to: bookmark.urlString)
                            }
                            Button("設為預設載入網頁") {
                                viewModel.bookmarkStore.setDefaultHomepage(bookmark.urlString)
                            }
                            Divider()
                            Button("刪除書籤", role: .destructive) {
                                viewModel.bookmarkStore.remove(bookmark)
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "book")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("書籤與預設首頁管理")

            Picker("UA", selection: $viewModel.userAgentMode) {
                ForEach(UGEUserAgentMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 165)
            .help("切換 User-Agent（iOS 模式常可取得較單純的 HLS .m3u8 串流）")

            Button {
                viewModel.downloadCurrentPage(using: manager)
            } label: {
                Label("下載此頁", systemImage: "arrow.down.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .help("帶入目前瀏覽器登入 Cookie 與 User-Agent 下載此頁面")

            Button {
                showSnifferSidebar.toggle()
            } label: {
                Label("\(viewModel.sniffedItems.count)", systemImage: "waveform.path.ecg")
            }
            .buttonStyle(.bordered)
            .help("顯示／隱藏媒體嗅探側邊欄")

            Button {
                openWindow(id: "uge-browser", value: UGEWindowRequest())
            } label: {
                Image(systemName: "plus.square.on.square")
            }
            .buttonStyle(.bordered)
            .help("另外開啟新的 UGE 瀏覽器視窗 (⌘B)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var bookmarksBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(viewModel.bookmarkStore.bookmarks) { bookmark in
                    let isHome = viewModel.bookmarkStore.isDefaultHomepage(bookmark.urlString)
                    Button {
                        viewModel.navigate(to: bookmark.urlString)
                    } label: {
                        HStack(spacing: 4) {
                            if isHome {
                                Image(systemName: "house.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.tint)
                            }
                            Text(bookmark.displayTitle)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary.opacity(0.7), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(isHome ? "\(bookmark.urlString)（預設首頁）" : bookmark.urlString)
                    .contextMenu {
                        Button("開啟網頁") {
                            viewModel.navigate(to: bookmark.urlString)
                        }
                        Button("在新 UGE 視窗開啟") {
                            openWindow(id: "uge-browser", value: UGEWindowRequest(initialURL: bookmark.urlString))
                        }
                        Button("設為預設載入網頁") {
                            viewModel.bookmarkStore.setDefaultHomepage(bookmark.urlString)
                        }
                        Divider()
                        Button("刪除書籤", role: .destructive) {
                            viewModel.bookmarkStore.remove(bookmark)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }

    private var snifferSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label("嗅探到的媒體 (\(viewModel.sniffedItems.count))", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.rescanPage()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("重新掃描頁面媒體")

                Button("清除") {
                    viewModel.clearSniffed()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(viewModel.sniffedItems.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.bar)

            if viewModel.sniffedItems.count > 1 {
                Divider()
                HStack {
                    Button {
                        viewModel.downloadAllSniffed(using: manager)
                    } label: {
                        Label("全部下載 (\(viewModel.sniffedItems.filter { $0.kind != .subtitle }.count) 支)", systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
            }

            Divider()

            if viewModel.sniffedItems.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass.circle")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                    Text("尚未偵測到影音串流")
                        .font(.subheadline.weight(.medium))
                    Text("請在左側瀏覽器登入網站並開始播放影片，Downbie 會自動攔截背景的 HLS (.m3u8)、DASH (.mpd)、MP4 與字幕連結。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(viewModel.sniffedItems) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(item.badgeText)
                                .font(.caption2.bold().monospaced())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(badgeColor(for: item.kind).opacity(0.18), in: Capsule())
                                .foregroundStyle(badgeColor(for: item.kind))

                            Text(item.displayFilename)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer()

                            Button {
                                viewModel.downloadSniffedMedia(item, using: manager)
                            } label: {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .help("帶入 Cookie 下載此串流")
                        }

                        Text(item.url.absoluteString)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.inset)
            }
        }
    }

    private func badgeColor(for kind: SniffedMediaKind) -> Color {
        switch kind {
        case .embed: return .red
        case .hls: return .blue
        case .dash: return .purple
        case .video: return .green
        case .audio: return .orange
        case .subtitle: return .secondary
        }
    }
}
