import Foundation
import Observation
import WebKit

@MainActor
@Observable
final class UGEBrowserViewModel: NSObject {
    let bookmarkStore = UGEBookmarkStore.shared

    var urlInput: String
    var currentURL: URL?
    var pageTitle: String = "使用者引導提取（UGE）"
    var isLoading: Bool = false
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isMuted: Bool

    var userAgentMode: UGEUserAgentMode = .macOSSafari {
        didSet { applyUserAgent(reload: true) }
    }
    var customUserAgent: String = ""

    var sniffedItems: [SniffedMedia] = []
    private var seenURLs: Set<String> = []
    private let initialTargetURL: String?

    var onOpenNewWindow: ((URL) -> Void)?

    let webView: WKWebView

    init(initialURL: String? = nil) {
        let trimmedInitial = initialURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialTargetURL = (trimmedInitial?.isEmpty == false) ? trimmedInitial : nil
        self.urlInput = self.initialTargetURL ?? UGEBookmarkStore.shared.defaultHomepageURL
        let defaultMuted = AppSettings.shared.ugeDefaultMuted
        self.isMuted = defaultMuted

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()

        let userScript = WKUserScript(
            source: UGEMediaSnifferScript.javascript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(userScript)

        let muteScript = WKUserScript(
            source: UGEMediaSnifferScript.muteControllerScript(initiallyMuted: defaultMuted),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(muteScript)

        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        config.userContentController.add(self, name: UGEMediaSnifferScript.handlerName)
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self
        self.webView.allowsBackForwardNavigationGestures = true
        applyUserAgent(reload: false)
    }

    var activeURLString: String {
        webView.url?.absoluteString ?? currentURL?.absoluteString ?? urlInput
    }

    var isCurrentPageBookmarked: Bool {
        bookmarkStore.isBookmarked(activeURLString)
    }

    var isCurrentPageDefaultHomepage: Bool {
        bookmarkStore.isDefaultHomepage(activeURLString)
    }

    func navigate(to rawURL: String) {
        urlInput = rawURL
        navigateToInput()
    }

    func goHome() {
        navigate(to: bookmarkStore.defaultHomepageURL)
    }

    func toggleCurrentPageBookmark() {
        let urlStr = activeURLString
        guard urlStr.hasPrefix("http://") || urlStr.hasPrefix("https://") else { return }
        bookmarkStore.toggleBookmark(title: webView.title ?? pageTitle, urlString: urlStr)
    }

    func setCurrentPageAsDefaultHomepage() {
        let urlStr = activeURLString
        guard urlStr.hasPrefix("http://") || urlStr.hasPrefix("https://") else { return }
        bookmarkStore.setDefaultHomepage(urlStr)
    }

    var effectiveUserAgent: String {
        switch userAgentMode {
        case .macOSSafari, .iOSSafari:
            return userAgentMode.defaultUserAgent
        case .custom:
            let trimmed = customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? UGEUserAgentMode.macOSSafari.defaultUserAgent : trimmed
        }
    }

    func navigateToInput() {
        var trimmed = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if !trimmed.contains("://") {
            trimmed = "https://" + trimmed
        }
        guard let url = URL(string: trimmed) else { return }
        urlInput = url.absoluteString
        webView.load(URLRequest(url: url))
    }

    func loadInitialIfNeeded() {
        let current = webView.url?.absoluteString ?? ""
        if current.isEmpty || current == "about:blank" {
            urlInput = initialTargetURL ?? bookmarkStore.defaultHomepageURL
            navigateToInput()
        }
    }

    func teardownPlayback() {
        webView.stopLoading()
        webView.pauseAllMediaPlayback()
        webView.loadHTMLString("", baseURL: nil)
        isLoading = false
        canGoBack = false
        canGoForward = false
        currentURL = nil
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }
    func reload() { webView.reload() }
    func stopLoading() { webView.stopLoading() }

    func clearSniffed() {
        sniffedItems.removeAll()
        seenURLs.removeAll()
    }

    func toggleMute() {
        isMuted.toggle()
        applyMuteState()
    }

    func applyMuteState() {
        let flag = isMuted ? "true" : "false"
        webView.evaluateJavaScript("if (window.__downbieSetMuted) { window.__downbieSetMuted(\(flag)); }")
    }

    func rescanPage() {
        webView.evaluateJavaScript("if (window.__downbieScanMedia) { window.__downbieScanMedia(); }")
    }

    func downloadAllSniffed(using manager: DownloadManager) {
        let targets = sniffedItems.filter { $0.kind != .subtitle }
        guard !targets.isEmpty else { return }

        Task {
            let cookiesPath = await UGECookieExporter.exportCookies(
                from: webView.configuration.websiteDataStore.httpCookieStore
            )
            for media in targets {
                var options = manager.settings.makeCurrentOptions()
                options.refererURL = media.pageURL ?? currentURL
                options.userAgent = effectiveUserAgent
                options.cookiesFilePath = cookiesPath
                options.suggestedTitle = media.title ?? media.pageTitle
                manager.enqueue(urls: [media.url], customOptions: options)
            }
        }
    }

    func applyUserAgent(reload: Bool) {
        webView.customUserAgent = effectiveUserAgent
        if reload, webView.url != nil {
            webView.reload()
        }
    }

    func downloadSniffedMedia(_ media: SniffedMedia, using manager: DownloadManager) {
        Task {
            let cookiesPath = await UGECookieExporter.exportCookies(
                from: webView.configuration.websiteDataStore.httpCookieStore
            )
            var options = manager.settings.makeCurrentOptions()
            options.refererURL = media.pageURL ?? currentURL
            options.userAgent = effectiveUserAgent
            options.cookiesFilePath = cookiesPath
            options.suggestedTitle = media.title ?? media.pageTitle

            manager.enqueue(urls: [media.url], customOptions: options)
        }
    }

    func downloadCurrentPage(using manager: DownloadManager) {
        guard let pageURL = webView.url ?? currentURL else { return }
        let title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let cookiesPath = await UGECookieExporter.exportCookies(
                from: webView.configuration.websiteDataStore.httpCookieStore
            )
            var options = manager.settings.makeCurrentOptions()
            options.refererURL = pageURL
            options.userAgent = effectiveUserAgent
            options.cookiesFilePath = cookiesPath
            options.suggestedTitle = (title?.isEmpty == false) ? title : nil

            manager.enqueue(urls: [pageURL], customOptions: options)
        }
    }

    private func recordSniffedURL(_ url: URL, source: String, mime: String?, title: String? = nil) {
        guard let kind = SniffedMediaKind.detect(url: url, mimeType: mime) else { return }
        let finalURL = SniffedMediaKind.canonicalizeURL(url)
        guard seenURLs.insert(finalURL.absoluteString).inserted else { return }

        let cleanedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = SniffedMedia(
            url: finalURL,
            kind: kind,
            title: (cleanedTitle?.isEmpty == false) ? cleanedTitle : nil,
            source: source,
            pageURL: webView.url ?? currentURL,
            pageTitle: webView.title
        )
        sniffedItems.append(item)
    }

    private func syncNavigationState() {
        currentURL = webView.url
        if let abs = webView.url?.absoluteString {
            urlInput = abs
        }
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
    }
}

extension UGEBrowserViewModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        syncNavigationState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncNavigationState()
        applyMuteState()
        rescanPage()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        syncNavigationState()
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        if let url = navigationResponse.response.url {
            recordSniffedURL(url, source: "navigation", mime: navigationResponse.response.mimeType)
        }
        decisionHandler(.allow)
    }
}

extension UGEBrowserViewModel: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if let onOpenNewWindow {
                onOpenNewWindow(url)
            } else {
                webView.load(URLRequest(url: url))
            }
        }
        return nil
    }
}

extension UGEBrowserViewModel: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == UGEMediaSnifferScript.handlerName,
              let dict = message.body as? [String: Any],
              let rawURL = dict["url"] as? String,
              let url = URL(string: rawURL) else {
            return
        }
        let source = (dict["source"] as? String) ?? "dom"
        let mime = dict["mime"] as? String
        let title = dict["title"] as? String
        recordSniffedURL(url, source: source, mime: mime, title: title)
    }
}
