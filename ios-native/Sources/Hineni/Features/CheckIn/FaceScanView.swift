#if canImport(UIKit) && canImport(WebKit)
import AppLanguage
import HineniCore
import SwiftUI
import WebKit

/// What the camera page shows after a scan.
struct ScanReply {
    let ok: Bool
    let message: String
}

/// The face camera shared with the website and Android apps: the page in FacePage, built by
/// `npm run build:face` in flc-hineni. It works offline. It turns a face into numbers on this
/// device; `onScan` sends those and returns what to show, or nil when the caller replaces this view.
struct FaceScanView: View {
    enum Mode: String { case enrol, check }

    let mode: Mode
    var repeats = false
    let onScan: @MainActor (FaceScan) async -> ScanReply?
    @Environment(\.colorScheme) private var colorScheme

    static let height: CGFloat = 470

    var body: some View {
        if #available(iOS 16.4, *) {
            FacePage(options: "mode=\(mode.rawValue)&repeat=\(repeats ? 1 : 0)&theme=\(colorScheme == .dark ? "dark" : "light")&lang=\(LanguageSettings.shared.language.rawValue)", onScan: onScan)
        } else {
            BannerAlert(kind: .warning, title: "Update Your iPhone", message: "Face scanning needs iOS 16.4 or later. Update in Settings, or use another check-in method.")
        }
    }
}

private struct FacePage: UIViewRepresentable {
    static let scheme = "face"
    let options: String
    let onScan: @MainActor (FaceScan) async -> ScanReply?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(BundledFiles(), forURLScheme: Self.scheme)
        configuration.userContentController.add(context.coordinator, name: "face")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.uiDelegate = context.coordinator
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false // Lets a drag scroll the screen around it.
        context.coordinator.onScan = onScan
        if let url = URL(string: "\(Self.scheme)://localhost/index.html#\(options)") { view.load(URLRequest(url: url)) }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onScan = onScan
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.loadHTMLString("", baseURL: nil) // Turns the camera off.
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
        var onScan: @MainActor (FaceScan) async -> ScanReply? = { _ in nil }
        private var restarts = 0

        /// iOS stops the page when memory runs short, which would leave a dead camera view.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard restarts < 2 else { return }
            restarts += 1
            webView.reload()
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? String, let view = message.webView else { return }
            Task { @MainActor [weak view, onScan] in
                var reply = "null"
                if let scan = FaceScan(json: body), let answer = await onScan(scan),
                   let data = try? JSONSerialization.data(withJSONObject: ["ok": answer.ok, "message": tr(answer.message)]) {
                    reply = String(decoding: data, as: UTF8.self)
                }
                view?.evaluateJavaScript("window.faceReply(\(reply))", completionHandler: nil)
            }
        }

        /// iOS still asks the person for the camera; this only skips the second, per-page question.
        func webView(
            _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
        ) {
            decisionHandler(origin.`protocol` == FacePage.scheme && type == .camera ? .grant : .deny)
        }
    }
}

/// Serves the FacePage folder and nothing else. Reads in the background: the files are several
/// megabytes, and reading them on the main thread held the whole app up.
@MainActor
private final class BundledFiles: NSObject, WKURLSchemeHandler {
    private var open: Set<ObjectIdentifier> = []

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, !url.path.contains(".."),
              let file = Bundle.module.url(forResource: "FacePage", withExtension: nil)?.appendingPathComponent(url.path) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let id = ObjectIdentifier(task)
        open.insert(id)
        Task {
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: file) }.value
            // Answering a task the page has given up on crashes the app.
            guard open.remove(id) != nil else { return }
            guard let data, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": Self.type(of: file.pathExtension), "Content-Length": String(data.count),
            ]) else {
                task.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        open.remove(ObjectIdentifier(task))
    }

    private static func type(of pathExtension: String) -> String {
        switch pathExtension {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "wasm": return "application/wasm"
        default: return "application/octet-stream"
        }
    }
}
#endif
