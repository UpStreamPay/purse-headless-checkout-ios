// Web: packages/partner-ui/src/plugins/utils/index.ts (`getBrowserData`)
// Same: the exact ten property names the Payment API accepts under `partner_data.browser`.
// Differs: native equivalents for what `window.navigator` would answer.

import Foundation
import UIKit
import WebKit

/// The `partner_data.browser` block a 3-D Secure step wants, for challenge sizing and locale.
public enum BrowserData {

    /// `@MainActor` for `UIScreen`. Every caller is an `async` plugin hook, so `await` costs nothing.
    @MainActor
    public static func make(locale: String?) -> [String: JSONValue] {
        let pixels = UIScreen.main.nativeBounds
        return [
            // No page URL on native; Android sends `android-app://{packageName}`.
            "referrer": .string("ios-app://\(Bundle.main.bundleIdentifier ?? "unknown")"),
            "user_agent": .string(userAgent),
            "accept_header": .string("text/html"),
            "color_depth": .number("32"),
            // Web hardcodes `true`; this means Java *applets*, which no native redirect runs.
            "java_enabled": .bool(false),
            "javascript_enabled": .bool(true),
            "locale": .string(locale?.nonBlank ?? Locale.preferredLanguages.first ?? "unknown"),
            "screen_height": .number(String(Int(pixels.height))),
            "screen_width": .number(String(Int(pixels.width))),
            // JavaScript's `getTimezoneOffset()` convention: **UTC − local**, in minutes, so a zone
            // ahead of UTC is negative (Paris in summer: -120).
            "utc_time_zone": .number(String(-TimeZone.current.secondsFromGMT() / 60)),
        ]
    }

    /// `WKWebView`'s default user agent — the browser the redirect and 3-D Secure pages run in —
    /// as Android sends its WebView's: the one a web view answered, once ``loadUserAgent()`` read
    /// it, else ``webViewUserAgent(idiom:systemVersion:)``. A constant is not enough: worldpay
    /// rejects `"MOBILE"` (`bodyDoesNotMatchSchema`) and refuses the payment.
    @MainActor
    static var userAgent: String { readUserAgent ?? webViewUserAgent() }

    @MainActor private static var readUserAgent: String?
    @MainActor private static var reading: Task<Void, Never>?

    /// Reads `navigator.userAgent` from a web view, once per process: the checkout starts it at
    /// creation. It cannot be built from the OS version alone: from iOS 26 WebKit freezes the OS
    /// token (`18_7` on iOS 26.5). Asynchronous only — a web view answers once its web content
    /// process has started. A failed read leaves the built one, and is tried again next time.
    @MainActor
    static func loadUserAgent() async {
        guard readUserAgent == nil else { return }
        let task = reading ?? Task { @MainActor in
            let answer = try? await WKWebView(frame: .zero).evaluateJavaScript("navigator.userAgent")
            if let read = (answer as? String)?.nonBlank { readUserAgent = read }
            reading = nil
        }
        reading = task
        await task.value
    }

    /// The user agent `WKWebView` sends by default, built from the OS version — what
    /// ``userAgent`` falls back on until a web view has answered.
    ///
    /// An iPad's web view asks for desktop pages by default, so it presents itself as a Mac.
    @MainActor
    static func webViewUserAgent(
        idiom: UIUserInterfaceIdiom = UIDevice.current.userInterfaceIdiom,
        systemVersion: String = UIDevice.current.systemVersion
    ) -> String {
        if idiom == .pad {
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)"
        }
        let version = systemVersion.replacingOccurrences(of: ".", with: "_")
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(version) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
    }
}
