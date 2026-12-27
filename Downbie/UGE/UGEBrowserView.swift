import AppKit
import SwiftUI
import WebKit

@MainActor
final class UGEWindowCoordinator {
    static let shared = UGEWindowCoordinator()

    private final class WeakBox {
        weak var value: UGEBrowserViewModel?
        init(_ value: UGEBrowserViewModel) { self.value = value }
    }

    private var activeBoxes: [WeakBox] = []

    private init() {}

    var activeCount: Int {
        prune()
        return activeBoxes.count
    }

    func register(_ viewModel: UGEBrowserViewModel) {
        prune()
        if !activeBoxes.contains(where: { $0.value === viewModel }) {
            activeBoxes.append(WeakBox(viewModel))
        }
    }

    func unregister(_ viewModel: UGEBrowserViewModel) {
        activeBoxes.removeAll { $0.value == nil || $0.value === viewModel }
    }

    func open(url: String? = nil, using openWindow: OpenWindowAction) {
        prune()
        let settings = AppSettings.shared
        let limit = settings.allowMultipleUGEWindows ? max(1, settings.maxUGEWindows) : 1

        if activeBoxes.count < limit {
            openWindow(id: "uge-browser", value: UGEWindowRequest(initialURL: url))
            return
        }

        // At limit: reuse the most recent active UGE window and bring it to front
        if let existing = activeBoxes.last?.value {
            if let window = existing.webView.window {
                window.makeKeyAndOrderFront(nil)
            }
            NSApp.activate(ignoringOtherApps: true)
            if let url, !url.isEmpty {
                existing.navigate(to: url)
            }
            LogManager.shared.debug(
                "UGE window limit reached (\(limit)); reusing existing window",
                category: "UGE"
            )
            return
        }

        openWindow(id: "uge-browser", value: UGEWindowRequest(initialURL: url))
    }

    private func prune() {
        activeBoxes.removeAll { $0.value == nil }
    }
}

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
    @State private var editingBookmark: UGEBookmark?
    @State private var showingAddBookmark = false
    @State private var addBookmarkFolderID: UUID?
    @State private var showingFolderEditor = false
    @State private var editingFolder: UGEBookmarkFolder?
    @State private var showingBookmarkManager = false

    init(manager: DownloadManager, initialURL: String? = nil) {
        self.manager = manager
        self._viewModel = State(initialValue: UGEBrowserViewModel(initialURL: initialURL))
    }

    var body: some View {
        VStack(spacing: 0) {
            browserToolbar
            if !viewModel.bookmarkStore.bookmarks.isEmpty || !viewModel.bookmarkStore.folders.isEmpty {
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
            UGEWindowCoordinator.shared.register(viewModel)
            viewModel.onOpenNewWindow = { url in
                UGEWindowCoordinator.shared.open(url: url.absoluteString, using: openWindow)
            }
            viewModel.loadInitialIfNeeded()
        }
        .onDisappear {
            UGEWindowCoordinator.shared.unregister(viewModel)
            viewModel.teardownPlayback()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            guard let closingWindow = notification.object as? NSWindow,
                  closingWindow === viewModel.webView.window else {
                return
            }
            UGEWindowCoordinator.shared.unregister(viewModel)
            viewModel.teardownPlayback()
        }
        .sheet(isPresented: $showingAddBookmark) {
            UGEBookmarkEditorSheet(
                store: viewModel.bookmarkStore,
                bookmark: nil,
                initialTitle: viewModel.webView.title ?? viewModel.pageTitle,
                initialURL: viewModel.activeURLString,
                initialFolderID: addBookmarkFolderID
            )
        }
        .sheet(item: $editingBookmark) { bookmark in
            UGEBookmarkEditorSheet(
                store: viewModel.bookmarkStore,
                bookmark: bookmark,
                initialTitle: bookmark.title,
                initialURL: bookmark.urlString,
                initialFolderID: bookmark.folderID
            )
        }
        .sheet(isPresented: $showingFolderEditor) {
            UGEFolderEditorSheet(store: viewModel.bookmarkStore, folder: editingFolder)
        }
        .sheet(isPresented: $showingBookmarkManager) {
            UGEBookmarkManagerSheet(
                store: viewModel.bookmarkStore,
                onNavigate: { url in viewModel.navigate(to: url) },
                onOpenNewWindow: { url in UGEWindowCoordinator.shared.open(url: url, using: openWindow) }
            )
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
                pasteAndGo()
            } label: {
                Image(systemName: "arrow.right.doc.on.clipboard")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("貼上剪貼簿網址並立即前往（Paste & Go）")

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
                    addBookmarkFolderID = nil
                    showingAddBookmark = true
                } label: {
                    Label("加入目前網頁至書籤…", systemImage: "bookmark.fill")
                }

                Button {
                    editingFolder = nil
                    showingFolderEditor = true
                } label: {
                    Label("新增書籤資料夾…", systemImage: "folder.badge.plus")
                }

                Button {
                    showingBookmarkManager = true
                } label: {
                    Label("管理書籤與資料夾…", systemImage: "slider.horizontal.3")
                }

                Divider()

                Button {
                    viewModel.setCurrentPageAsDefaultHomepage()
                } label: {
                    Label(
                        viewModel.isCurrentPageDefaultHomepage ? "目前網頁已是預設首頁" : "設目前網頁為預設載入網頁",
                        systemImage: viewModel.isCurrentPageDefaultHomepage ? "checkmark.circle.fill" : "house.fill"
                    )
                }

                Divider()

                if viewModel.bookmarkStore.bookmarks.isEmpty && viewModel.bookmarkStore.folders.isEmpty {
                    Text("尚無書籤")
                } else {
                    ForEach(viewModel.bookmarkStore.folders) { folder in
                        let items = viewModel.bookmarkStore.bookmarks(in: folder.id)
                        Menu {
                            if items.isEmpty {
                                Text("（資料夾是空的）")
                            } else {
                                ForEach(items) { bookmark in
                                    Button(bookmark.displayTitle) {
                                        viewModel.navigate(to: bookmark.urlString)
                                    }
                                }
                            }
                        } label: {
                            Label(folder.displayName, systemImage: "folder")
                        }
                    }

                    ForEach(viewModel.bookmarkStore.bookmarks(in: nil)) { bookmark in
                        Menu(bookmark.displayTitle) {
                            Button("開啟網頁") {
                                viewModel.navigate(to: bookmark.urlString)
                            }
                            Button("編輯書籤…") {
                                editingBookmark = bookmark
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
                UGEWindowCoordinator.shared.open(using: openWindow)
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
                ForEach(viewModel.bookmarkStore.folders) { folder in
                    let items = viewModel.bookmarkStore.bookmarks(in: folder.id)
                    Menu {
                        if items.isEmpty {
                            Text("（資料夾是空的）")
                        } else {
                            ForEach(items) { bookmark in
                                Menu(bookmark.displayTitle) {
                                    Button("開啟網頁") {
                                        viewModel.navigate(to: bookmark.urlString)
                                    }
                                    Button("在新 UGE 視窗開啟") {
                                        UGEWindowCoordinator.shared.open(url: bookmark.urlString, using: openWindow)
                                    }
                                    Button("編輯書籤…") {
                                        editingBookmark = bookmark
                                    }
                                    Button("設為預設載入網頁") {
                                        viewModel.bookmarkStore.setDefaultHomepage(bookmark.urlString)
                                    }
                                    Divider()
                                    Button("刪除書籤", role: .destructive) {
                                        viewModel.bookmarkStore.remove(bookmark)
                                    }
                                } primaryAction: {
                                    viewModel.navigate(to: bookmark.urlString)
                                }
                            }
                        }
                        Divider()
                        Button("加入目前網頁至此資料夾…") {
                            addBookmarkFolderID = folder.id
                            showingAddBookmark = true
                        }
                        Button("重新命名資料夾…") {
                            editingFolder = folder
                            showingFolderEditor = true
                        }
                        Button("刪除資料夾（保留書籤）", role: .destructive) {
                            viewModel.bookmarkStore.removeFolder(folder)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder.fill")
                                .font(.caption2)
                                .foregroundStyle(.tint)
                            Text(folder.displayName)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary.opacity(0.7), in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .contextMenu {
                        Button("加入目前網頁至此資料夾…") {
                            addBookmarkFolderID = folder.id
                            showingAddBookmark = true
                        }
                        Button("重新命名資料夾…") {
                            editingFolder = folder
                            showingFolderEditor = true
                        }
                        Divider()
                        Button("刪除資料夾（保留書籤）", role: .destructive) {
                            viewModel.bookmarkStore.removeFolder(folder)
                        }
                    }
                }

                ForEach(viewModel.bookmarkStore.bookmarks(in: nil)) { bookmark in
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
                            UGEWindowCoordinator.shared.open(url: bookmark.urlString, using: openWindow)
                        }
                        Button("編輯書籤…") {
                            editingBookmark = bookmark
                        }
                        if !viewModel.bookmarkStore.folders.isEmpty {
                            Menu("移動至資料夾") {
                                ForEach(viewModel.bookmarkStore.folders) { folder in
                                    Button(folder.displayName) {
                                        viewModel.bookmarkStore.moveBookmark(bookmark, to: folder.id)
                                    }
                                }
                            }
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

    private func pasteAndGo() {
        let pb = NSPasteboard.general
        if let urlString = pb.string(forType: .URL)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !urlString.isEmpty {
            viewModel.navigate(to: urlString)
            return
        }
        guard let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return
        }
        if let firstURL = DownloadManager.extractURLs(from: text).first {
            viewModel.navigate(to: firstURL.absoluteString)
        } else {
            viewModel.navigate(to: text)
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

private struct UGEBookmarkEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: UGEBookmarkStore
    let bookmark: UGEBookmark?

    @State private var title: String
    @State private var urlString: String
    @State private var selectedFolderID: UUID?

    init(
        store: UGEBookmarkStore,
        bookmark: UGEBookmark?,
        initialTitle: String,
        initialURL: String,
        initialFolderID: UUID?
    ) {
        self.store = store
        self.bookmark = bookmark
        self._title = State(initialValue: initialTitle)
        self._urlString = State(initialValue: initialURL)
        self._selectedFolderID = State(initialValue: initialFolderID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(bookmark == nil ? "新增書籤" : "編輯書籤")
                .font(.headline)

            Form {
                TextField("名稱", text: $title)
                TextField("網址", text: $urlString)
                Picker("資料夾", selection: $selectedFolderID) {
                    Text("書籤列（未分類）").tag(UUID?.none)
                    ForEach(store.folders) { folder in
                        Text(folder.displayName).tag(Optional(folder.id))
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(bookmark == nil ? "加入" : "儲存") {
                    if let bookmark {
                        store.updateBookmark(bookmark, title: title, urlString: urlString, folderID: selectedFolderID)
                    } else {
                        store.addBookmark(title: title, urlString: urlString, folderID: selectedFolderID)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}

private struct UGEFolderEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let store: UGEBookmarkStore
    let folder: UGEBookmarkFolder?

    @State private var name: String

    init(store: UGEBookmarkStore, folder: UGEBookmarkFolder?) {
        self.store = store
        self.folder = folder
        self._name = State(initialValue: folder?.name ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(folder == nil ? "新增書籤資料夾" : "重新命名資料夾")
                .font(.headline)

            TextField("資料夾名稱", text: $name)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(folder == nil ? "建立" : "儲存") {
                    if let folder {
                        store.renameFolder(folder, to: name)
                    } else {
                        store.addFolder(name: name)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 360)
    }
}

private struct UGEBookmarkManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: UGEBookmarkStore
    let onNavigate: (String) -> Void
    let onOpenNewWindow: (String) -> Void

    @State private var selectedFolderID: UUID?
    @State private var editingBookmark: UGEBookmark?
    @State private var showingNewBookmark = false
    @State private var editingFolder: UGEBookmarkFolder?
    @State private var showingFolderSheet = false

    private var visibleBookmarks: [UGEBookmark] {
        store.bookmarks(in: selectedFolderID)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("管理 UGE 書籤")
                    .font(.headline)
                Spacer()
                Button {
                    editingFolder = nil
                    showingFolderSheet = true
                } label: {
                    Label("新增資料夾", systemImage: "folder.badge.plus")
                }
                Button {
                    showingNewBookmark = true
                } label: {
                    Label("新增書籤", systemImage: "plus")
                }
                Button("完成") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(.bar)

            Divider()

            HSplitView {
                List(selection: $selectedFolderID) {
                    Label("未分類（\(store.bookmarks(in: nil).count)）", systemImage: "tray")
                        .tag(UUID?.none)

                    Section("資料夾") {
                        ForEach(store.folders) { folder in
                            HStack {
                                Label("\(folder.displayName)（\(store.bookmarks(in: folder.id).count)）", systemImage: "folder")
                                Spacer()
                            }
                            .tag(Optional(folder.id))
                            .contextMenu {
                                Button("重新命名…") {
                                    editingFolder = folder
                                    showingFolderSheet = true
                                }
                                Divider()
                                Button("刪除資料夾（保留書籤）", role: .destructive) {
                                    if selectedFolderID == folder.id {
                                        selectedFolderID = nil
                                    }
                                    store.removeFolder(folder)
                                }
                            }
                        }
                    }
                }
                .frame(minWidth: 180, maxWidth: 230)

                List {
                    if visibleBookmarks.isEmpty {
                        Text("此分類目前沒有書籤")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleBookmarks) { bookmark in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bookmark.displayTitle)
                                        .font(.body.weight(.medium))
                                        .lineLimit(1)
                                    Text(bookmark.urlString)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Button {
                                    onNavigate(bookmark.urlString)
                                    dismiss()
                                } label: {
                                    Image(systemName: "arrow.up.right.square")
                                }
                                .buttonStyle(.borderless)
                                .help("開啟網頁")

                                Button {
                                    editingBookmark = bookmark
                                } label: {
                                    Image(systemName: "pencil")
                                }
                                .buttonStyle(.borderless)
                                .help("編輯書籤")

                                Button(role: .destructive) {
                                    store.remove(bookmark)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("刪除書籤")
                            }
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button("開啟網頁") {
                                    onNavigate(bookmark.urlString)
                                    dismiss()
                                }
                                Button("在新 UGE 視窗開啟") {
                                    onOpenNewWindow(bookmark.urlString)
                                    dismiss()
                                }
                                Button("編輯書籤…") {
                                    editingBookmark = bookmark
                                }
                                Divider()
                                Button("刪除書籤", role: .destructive) {
                                    store.remove(bookmark)
                                }
                            }
                        }
                    }
                }
                .frame(minWidth: 360)
            }
        }
        .frame(width: 640, height: 420)
        .sheet(isPresented: $showingNewBookmark) {
            UGEBookmarkEditorSheet(
                store: store,
                bookmark: nil,
                initialTitle: "",
                initialURL: "",
                initialFolderID: selectedFolderID
            )
        }
        .sheet(item: $editingBookmark) { bookmark in
            UGEBookmarkEditorSheet(
                store: store,
                bookmark: bookmark,
                initialTitle: bookmark.title,
                initialURL: bookmark.urlString,
                initialFolderID: bookmark.folderID
            )
        }
        .sheet(isPresented: $showingFolderSheet) {
            UGEFolderEditorSheet(store: store, folder: editingFolder)
        }
    }
}
