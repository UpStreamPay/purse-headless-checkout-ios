// Web: none — the browser page is the frame's host there.
// Same: see ThreeDSRunner.
// Differs: a WKWebView per collection, never in a window and torn down when the collection ends; the page reports through a script message handler that answers only the host page's main frame (Android's origin-scoped `addWebMessageListener`).

import Foundation
import WebKit

/// The iOS ``ThreeDSRunner``: each collection gets its own off-screen `WKWebView`, loaded with
/// ``ThreeDSPages/hiddenFrame(_:)`` under ``FrameOrigins/hostOrigin``, released however it ends.
@MainActor
final class WebKitThreeDSRunner: ThreeDSRunner {

    func collectInHiddenFrame(
        _ request: HiddenFrameRequest,
        accept: @escaping @MainActor (FrameMessage) -> String?
    ) async -> HiddenFrameOutcome {
        guard FrameOrigins.isPostable(request.url) else {
            return .unavailable("refused 3-D Secure collection url")
        }
        let session = HiddenFrameSession(request: request, accept: accept)
        return await session.run()
    }
}

/// One collection: the web view, its timeout and the continuation they race to resume.
@MainActor
private final class HiddenFrameSession: NSObject, WKNavigationDelegate {
    private let request: HiddenFrameRequest
    private let accept: @MainActor (FrameMessage) -> String?
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<HiddenFrameOutcome, Never>?
    private var timeout: Task<Void, Never>?

    init(request: HiddenFrameRequest, accept: @escaping @MainActor (FrameMessage) -> String?) {
        self.request = request
        self.accept = accept
    }

    func run() async -> HiddenFrameOutcome {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            // Weakly held: the controller retains its handlers, and this session releases the view.
            configuration.userContentController.add(
                ThreeDSMessageHandler { [weak self] body in self?.onHostEvent(body) },
                name: ThreeDSPages.bridge
            )
            let webView = WKWebView(frame: .zero, configuration: configuration)
            webView.navigationDelegate = self
            self.webView = webView
            webView.loadHTMLString(ThreeDSPages.hiddenFrame(request), baseURL: FrameOrigins.hostBaseURL)
            let limit = request.timeout
            timeout = Task { [weak self] in
                try? await Task.sleep(for: limit)
                guard !Task.isCancelled else { return }
                self?.finish(.timedOut)
            }
        }
    }

    /// One event from the host page: the outcome it ends the collection with, or nothing to keep
    /// waiting — a disallowed origin, a message the PSP's extractor rejects, an unheard navigation.
    private func onHostEvent(_ body: String) {
        guard let data = body.data(using: .utf8),
              let event = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return }
        switch event["type"]?.stringValue {
        case "message":
            let message = FrameMessage(origin: event["origin"]?.stringValue ?? "", data: event["data"]?.stringValue ?? "")
            guard request.onlyFromFrame || FrameOrigins.isAllowed(message.origin, targetURL: request.url),
                  let value = accept(message)
            else { return }
            finish(.accepted(value))
        case "navigated":
            if request.listenForNavigation { finish(.navigated) }
        default:
            return
        }
    }

    private func finish(_ outcome: HiddenFrameOutcome) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        if let webView {
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.configuration.userContentController.removeScriptMessageHandler(forName: ThreeDSPages.bridge)
        }
        webView = nil
        continuation.resume(returning: outcome)
    }

    // The signature must match WKNavigationDelegate's exactly, `@MainActor @Sendable` included.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(ThreeDSMessageHandler.allows(navigationAction) ? .allow : .cancel)
    }
}

/// The pages' only way back to Swift. Answers the host page's main frame alone: an ACS or PSP page
/// in a frame reaches `window.webkit.messageHandlers` too, but its `frameInfo` gives it away.
@MainActor
final class ThreeDSMessageHandler: NSObject, WKScriptMessageHandler {
    private let onBody: @MainActor (String) -> Void

    init(onBody: @escaping @MainActor (String) -> Void) {
        self.onBody = onBody
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard Self.isFromHostPage(message.frameInfo), let body = message.body as? String else { return }
        onBody(body)
    }

    static func isFromHostPage(_ frame: WKFrameInfo) -> Bool {
        let origin = frame.securityOrigin
        return frame.isMainFrame && origin.protocol == "https" && origin.host == FrameOrigins.hostBaseURL.host
    }

    /// The host page stays in place — only its frames navigate. Its own first load is let through.
    static func allows(_ action: WKNavigationAction) -> Bool {
        guard action.targetFrame?.isMainFrame == true else { return true }
        return action.request.url?.host == FrameOrigins.hostBaseURL.host || action.request.url?.scheme == "about"
    }
}
