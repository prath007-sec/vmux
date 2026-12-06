import AppKit
import Foundation
import Observation
import WebKit

@MainActor
@Observable
final class BrowserPaneController: NSObject, WKNavigationDelegate {
    let surfaceID: UUID
    var paneID: UUID
    let webView: WKWebView

    var currentURL: String
    var urlDraft: String
    var pageTitle: String = "Browser"
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var isLoading: Bool = false
    var addressBarFocusTrigger: Int = 0

    var onMetadataChange: ((String, String) -> Void)?
    var onFocusRequest: (() -> Void)?

    init(surfaceID: UUID, paneID: UUID, initialURL: String = "https://www.google.com") {
        self.surfaceID = surfaceID
        self.paneID = paneID
        self.currentURL = initialURL
        self.urlDraft = initialURL

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        self.webView = VmuxWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        super.init()

        if let customWeb = webView as? VmuxWebView {
            customWeb.onMouseFocus = { [weak self] in
                self?.onFocusRequest?()
            }
        }

        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        navigate(to: initialURL)
    }

    func focusAddressBar() {
        addressBarFocusTrigger &+= 1
    }

    func navigate(to rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let normalized: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("about:") || trimmed.hasPrefix("file://") {
            normalized = trimmed
        } else if trimmed.hasPrefix("localhost") || trimmed.hasPrefix("127.0.0.1") || trimmed.hasPrefix(":") {
            normalized = trimmed.hasPrefix(":") ? "http://localhost\(trimmed)" : "http://\(trimmed)"
        } else if trimmed.contains(".") && !trimmed.contains(" ") {
            normalized = "https://\(trimmed)"
        } else {
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
            normalized = "https://www.google.com/search?q=\(encoded)"
        }

        guard let url = URL(string: normalized) else { return }
        currentURL = normalized
        urlDraft = normalized
        webView.load(URLRequest(url: url))
    }

    func reload() {
        webView.reload()
    }

    func goBack() {
        webView.goBack()
    }

    func goForward() {
        webView.goForward()
    }

    func evaluateJavaScript(_ script: String) async throws -> String {
        let result = try await webView.evaluateJavaScript(script)
        if let result {
            return String(describing: result)
        }
        return "null"
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        syncState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        syncState()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        syncState()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        syncState()
    }

    private func syncState() {
        if let url = webView.url?.absoluteString, !url.isEmpty {
            currentURL = url
            urlDraft = url
        }
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        onMetadataChange?(currentURL, pageTitle)
    }
}

final class VmuxWebView: WKWebView {
    var onMouseFocus: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseFocus?()
        super.mouseDown(with: event)
    }
}
