// Web: none — the step renders in the merchant's page there (the library's modal, or a dialog).
// Same: the PSP's script and its ACS frames, untouched; its end, its error, its timeout or the shopper leaving all continue to the redirection.
// Differs: a sheet of its own like the redirect web view's (`.formSheet`, not swipe-dismissible, Cancel to leave), reporting through ``ThreeDSMessageHandler`` — Android's `ThreeDSChallengeActivity`.

import Foundation
import UIKit
import WebKit

/// Runs a ``ThreeDSChallenge`` and reports how it ended. However it ends, the caller goes on to the
/// challenge's `nextURL`: the payment is decided at the redirection, not here.
@MainActor
final class ThreeDSChallengeViewController: UIViewController, WKNavigationDelegate,
    UIAdaptivePresentationControllerDelegate {

    /// Presents `challenge` from `presenter` (its own view controller, else the key window's
    /// top-most) and returns once it ends.
    static func run(_ challenge: ThreeDSChallenge, from presenter: (any RedirectPresenter)?) async -> ThreeDSChallengeEnding {
        guard let host = (presenter as? ThreeDSChallengeHosting)?.threeDSChallengeHost() ?? topViewController() else {
            return .error
        }
        return await withCheckedContinuation { continuation in
            let controller = ThreeDSChallengeViewController(challenge: challenge) { continuation.resume(returning: $0) }
            let navigation = UINavigationController(rootViewController: controller)
            navigation.modalPresentationStyle = .formSheet
            // As the redirect sheet: a swipe-down would tear it off with no callback and leave the
            // payment awaiting forever; Cancel is the way out.
            navigation.isModalInPresentation = true
            navigation.presentationController?.delegate = controller
            host.present(navigation, animated: true)
        }
    }

    private static func topViewController() -> UIViewController? {
        var top = WebAuthRedirectPresenter.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private let challenge: ThreeDSChallenge
    private var completion: ((ThreeDSChallengeEnding) -> Void)?
    private var webView: WKWebView?
    private var timeout: Task<Void, Never>?

    init(challenge: ThreeDSChallenge, completion: @escaping (ThreeDSChallengeEnding) -> Void) {
        self.challenge = challenge
        self.completion = completion
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel, target: self, action: #selector(cancelTapped)
        )
        guard let page = Self.page(for: challenge) else {
            finish(.error)
            return
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(
            ThreeDSMessageHandler { [weak self] body in self?.onPageEvent(body) },
            name: ThreeDSPages.bridge
        )
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            // Clear of the home indicator: an ACS puts its submit button at the bottom.
            webView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        self.webView = webView

        if case let .frame(_, _, _, limit, _) = challenge {
            // Web's challenge wait: past it, on to the redirection and let the backend decide.
            timeout = Task { [weak self] in
                try? await Task.sleep(for: limit)
                guard !Task.isCancelled else { return }
                self?.finish(.error)
            }
        }
        webView.loadHTMLString(page, baseURL: FrameOrigins.hostBaseURL)
    }

    /// The page for `challenge`, or `nil` when its URL may not be posted to.
    static func page(for challenge: ThreeDSChallenge) -> String? {
        switch challenge {
        case let .lyra(scriptURL, publicKey, operationURL, _):
            return LyraChallenge.page(scriptURL: scriptURL, publicKey: publicKey, operationURL: operationURL)
        case let .frame(url, fields, _, _, _):
            guard FrameOrigins.isPostable(url) else { return nil }
            return framePage(url: url, fields: fields)
        }
    }

    /// A full-screen iframe, the challenge form posted into it, and every message that frame itself
    /// posts forwarded as `{"type":"message","origin":…,"data":…}` — web's `waitForFrameMessage`.
    static func framePage(url: String, fields: [String: JSONValue]) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html, body { margin: 0; height: 100%; } iframe { display: block; border: 0; width: 100%; height: 100%; }</style>
        </head><body>
        <iframe name="purse3dsChallenge" id="purse3dsChallenge"></iframe>
        <script>
        (function () {
          var frame = document.getElementById('purse3dsChallenge');
          window.addEventListener('message', function (e) {
            if (e.source !== frame.contentWindow) return;
            var data = typeof e.data === 'string' ? e.data : JSON.stringify(e.data);
            window.webkit.messageHandlers.\(ThreeDSPages.bridge).postMessage(JSON.stringify({ type: 'message', origin: String(e.origin), data: data }));
          });
        \(ThreeDSPages.postForm(url: url, fields: fields, frameName: "purse3dsChallenge"))
        })();
        </script>
        </body></html>
        """
    }

    private func onPageEvent(_ body: String) {
        guard let object = Fingerprint.parseObject(body) else { return }
        switch object["type"]?.stringValue {
        case "done":
            finish(.completed)
        case "error":
            finish(.error)
        case "message":
            guard case let .frame(_, _, end, _, _) = challenge else { return }
            let message = FrameMessage(origin: object["origin"]?.stringValue ?? "", data: object["data"]?.stringValue ?? "")
            if end.ends(message) { finish(.completed) }
        default:
            return
        }
    }

    @objc private func cancelTapped() { finish(.abandoned) }

    /// If the system dismisses the sheet anyway, report it rather than leave the caller suspended.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        report(.abandoned)
    }

    private func finish(_ ending: ThreeDSChallengeEnding) {
        guard completion != nil else { return }
        if presentingViewController != nil {
            dismiss(animated: true) { [weak self] in self?.report(ending) }
        } else {
            report(ending)
        }
    }

    private func report(_ ending: ThreeDSChallengeEnding) {
        guard let completion else { return }
        self.completion = nil
        timeout?.cancel()
        timeout = nil
        if let webView {
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.configuration.userContentController.removeScriptMessageHandler(forName: ThreeDSPages.bridge)
        }
        completion(ending)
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

/// A ``RedirectPresenter`` that can also host the card PSP's 3-D Secure step: where to present it from.
@MainActor
protocol ThreeDSChallengeHosting {
    func threeDSChallengeHost() -> UIViewController?
}
