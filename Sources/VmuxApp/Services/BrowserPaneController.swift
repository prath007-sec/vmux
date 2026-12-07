import AppKit
import Foundation
import Observation
import WebKit

struct BrowserConsoleEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let level: String
    let message: String
    let timestamp: Date

    init(id: UUID = UUID(), level: String, message: String, timestamp: Date = Date()) {
        self.id = id
        self.level = level
        self.message = message
        self.timestamp = timestamp
    }
}

struct BrowserNetworkEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let method: String
    let url: String
    let status: Int
    let durationMs: Int

    init(id: UUID = UUID(), method: String, url: String, status: Int, durationMs: Int) {
        self.id = id
        self.method = method
        self.url = url
        self.status = status
        self.durationMs = durationMs
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var owner: BrowserPaneController?

    init(owner: BrowserPaneController) {
        self.owner = owner
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let kind = (body["kind"] as? String) ?? ""
        if kind == "console" {
            let level = (body["level"] as? String) ?? "log"
            let text = (body["message"] as? String) ?? ""
            Task { @MainActor [weak owner] in
                owner?.recordConsole(level: level, message: text)
            }
        } else if kind == "network" {
            let method = (body["method"] as? String) ?? "GET"
            let url = (body["url"] as? String) ?? ""
            let status = (body["status"] as? Int) ?? 0
            let duration = (body["durationMs"] as? Int) ?? 0
            Task { @MainActor [weak owner] in
                owner?.recordNetwork(method: method, url: url, status: status, durationMs: duration)
            }
        }
    }
}

@MainActor
@Observable
final class BrowserPaneController: NSObject, WKNavigationDelegate, WKUIDelegate {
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
    var showDevDrawer: Bool = false
    var consoleLogs: [BrowserConsoleEntry] = []
    var networkLogs: [BrowserNetworkEntry] = []

    var onMetadataChange: ((String, String) -> Void)?
    var onFocusRequest: (() -> Void)?
    /// Called when the page asks for a new window (a link with a target, `window.open`).
    var onOpenInNewTab: ((String) -> Void)?

    /// The profile whose cookies and storage this pane uses; nil is the shared default.
    let profile: String?

    struct DialogAnswer: Equatable {
        var accept: Bool
        var text: String?
    }

    struct DialogRecord: Equatable {
        var kind: String
        var message: String
        var answer: String
    }

    /// Answers queued by automation for the next dialogs the page raises, in order.
    var queuedDialogAnswers: [DialogAnswer] = []
    private(set) var lastDialog: DialogRecord?

    private var messageProxy: WeakScriptMessageHandler?

    init(surfaceID: UUID, paneID: UUID, initialURL: String = "https://www.google.com", profile: String? = nil) {
        self.surfaceID = surfaceID
        self.paneID = paneID
        self.profile = BrowserProfile.isDefault(profile) ? nil : profile
        self.currentURL = initialURL
        self.urlDraft = initialURL

        let config = WKWebViewConfiguration()
        if let profile = self.profile {
            config.websiteDataStore = WKWebsiteDataStore(forIdentifier: BrowserProfile.identifier(for: profile))
        }
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let ucc = WKUserContentController()
        let observerScript = WKUserScript(
            source: Self.observerJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        ucc.addUserScript(observerScript)
        config.userContentController = ucc

        self.webView = VmuxWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        super.init()

        let proxy = WeakScriptMessageHandler(owner: self)
        self.messageProxy = proxy
        config.userContentController.add(proxy, name: "vmuxObserver")

        if let customWeb = webView as? VmuxWebView {
            customWeb.onMouseFocus = { [weak self] in
                self?.onFocusRequest?()
            }
        }

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        navigate(to: initialURL)
    }

    func recordConsole(level: String, message: String) {
        consoleLogs.append(BrowserConsoleEntry(level: level, message: message))
        if consoleLogs.count > 250 {
            consoleLogs.removeFirst(consoleLogs.count - 250)
        }
    }

    func recordNetwork(method: String, url: String, status: Int, durationMs: Int) {
        networkLogs.append(BrowserNetworkEntry(method: method, url: url, status: status, durationMs: durationMs))
        if networkLogs.count > 250 {
            networkLogs.removeFirst(networkLogs.count - 250)
        }
    }

    func clearTelemetry() {
        consoleLogs.removeAll()
        networkLogs.removeAll()
    }

    func focusAddressBar() {
        addressBarFocusTrigger &+= 1
    }

    func navigate(to rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let normalized: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") || trimmed.hasPrefix("about:") || trimmed.hasPrefix("file://") || trimmed.hasPrefix("data:") {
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
        // Marked now, not when WebKit reports the start, so `wait --load` right after an
        // `open` cannot be satisfied by the page that is about to be replaced.
        isLoading = true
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

    // MARK: - agent-browser DOM Automation

    func domSnapshot() async throws -> String {
        try await evaluateJavaScript(BrowserScripts.snapshot)
    }

    func clickElement(_ target: String) async throws -> String {
        try await evaluateJavaScript(BrowserScripts.click(target))
    }

    func fillElement(_ target: String, value: String) async throws -> String {
        try await evaluateJavaScript(BrowserScripts.fill(target, value: value))
    }

    /// Polls until the condition holds or the time runs out.
    /// - Returns: true if it held; false on timeout.
    func wait(for condition: BrowserScripts.WaitCondition, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let script = BrowserScripts.check(condition)
        while true {
            // A page that is mid-navigation can reject scripts; that just means "not yet".
            let loaded = condition == .load ? !isLoading : true
            if loaded, let result = try? await webView.evaluateJavaScript(script), (result as? Bool) == true {
                return true
            }
            if Date() >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: - WKUIDelegate: new windows and dialogs

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url else { return nil }
        if let onOpenInNewTab {
            onOpenInNewTab(url.absoluteString)
        } else {
            webView.load(navigationAction.request)
        }
        return nil
    }

    /// Answers a dialog from the automation queue if one is waiting; otherwise asks the user.
    private func resolveDialog(
        kind: String,
        message: String,
        defaultText: String?,
        completion: @escaping (DialogAnswer) -> Void
    ) {
        func finish(_ answer: DialogAnswer) {
            lastDialog = DialogRecord(kind: kind, message: String(message.prefix(500)), answer: answer.accept ? "accepted" : "dismissed")
            completion(answer)
        }
        if !queuedDialogAnswers.isEmpty {
            finish(queuedDialogAnswers.removeFirst())
            return
        }
        guard let window = webView.window else {
            // Not on screen, so nobody can answer: alerts are acknowledged, questions declined.
            finish(DialogAnswer(accept: kind == "alert", text: nil))
            return
        }
        let alert = NSAlert()
        alert.messageText = webView.url?.host ?? "This page says"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        var field: NSTextField?
        if kind != "alert" {
            alert.addButton(withTitle: "Cancel")
        }
        if kind == "prompt" {
            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            input.stringValue = defaultText ?? ""
            alert.accessoryView = input
            field = input
        }
        alert.beginSheetModal(for: window) { response in
            let accepted = response == .alertFirstButtonReturn
            finish(DialogAnswer(accept: accepted, text: accepted ? field?.stringValue : nil))
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        resolveDialog(kind: "alert", message: message, defaultText: nil) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        resolveDialog(kind: "confirm", message: message, defaultText: nil) { completionHandler($0.accept) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        resolveDialog(kind: "prompt", message: prompt, defaultText: defaultText) { answer in
            completionHandler(answer.accept ? (answer.text ?? defaultText ?? "") : nil)
        }
    }

    func capturePNG(to path: String) async throws {
        let config = WKSnapshotConfiguration()
        let image = try await webView.takeSnapshot(configuration: config)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "VmuxBrowser", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode browser snapshot PNG"])
        }
        try png.write(to: URL(fileURLWithPath: path))
    }

    private static func jsSingleQuoteEscape(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }

    private static let observerJavaScript: String = """
    (function() {
        if (window.__vmuxObserverInstalled) return;
        window.__vmuxObserverInstalled = true;
        function post(obj) {
            try { window.webkit.messageHandlers.vmuxObserver.postMessage(obj); } catch (_) {}
        }
        function formatArgs(args) {
            return Array.from(args).map(function(a) {
                if (typeof a === 'string') return a;
                try { return JSON.stringify(a); } catch (_) { return String(a); }
            }).join(' ').slice(0, 500);
        }
        ['log', 'warn', 'error'].forEach(function(lvl) {
            const orig = console[lvl];
            console[lvl] = function() {
                post({ kind: 'console', level: lvl, message: formatArgs(arguments) });
                if (orig) return orig.apply(console, arguments);
            };
        });
        window.addEventListener('error', function(e) {
            post({ kind: 'console', level: 'error', message: (e.message || 'Uncaught error') });
        });
        window.addEventListener('unhandledrejection', function(e) {
            post({ kind: 'console', level: 'error', message: 'UnhandledRejection: ' + String(e.reason) });
        });
        const origFetch = window.fetch;
        if (origFetch) {
            window.fetch = function(input, init) {
                const start = Date.now();
                const method = (init && init.method) ? String(init.method).toUpperCase() : 'GET';
                const url = (typeof input === 'string') ? input : (input && input.url ? input.url : '');
                return origFetch.apply(this, arguments).then(function(resp) {
                    post({ kind: 'network', method: method, url: url.slice(0, 300), status: resp.status || 0, durationMs: Date.now() - start });
                    return resp;
                }).catch(function(err) {
                    post({ kind: 'network', method: method, url: url.slice(0, 300), status: 0, durationMs: Date.now() - start });
                    throw err;
                });
            };
        }
    })();
    """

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
        recordConsole(level: "error", message: error.localizedDescription)
        syncState()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        recordConsole(level: "error", message: error.localizedDescription)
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
