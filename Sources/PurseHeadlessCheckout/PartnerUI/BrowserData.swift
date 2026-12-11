// Web: packages/partner-ui/src/plugins/utils/index.ts (`getBrowserData`)
// Same: the exact ten property names the Payment API accepts under `partner_data.browser`.
// Differs: native equivalents for what `window.navigator` would answer.

import Foundation
import UIKit

/// The `partner_data.browser` block a 3-D Secure step wants, for challenge sizing and locale.
public enum BrowserData {

    /// `@MainActor` for `UIScreen`. Every caller is an `async` plugin hook, so `await` costs nothing.
    @MainActor
    public static func make(locale: String?) -> [String: JSONValue] {
        let pixels = UIScreen.main.nativeBounds
        return [
            // No page URL on native; Android sends `android-app://{packageName}`.
            "referrer": .string("ios-app://\(Bundle.main.bundleIdentifier ?? "unknown")"),
            "user_agent": .string(webViewUserAgent()),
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
    /// as Android sends its WebView's. Built rather than read: a web view answers `navigator.userAgent`
    /// only asynchronously, after starting a web content process. A constant is not enough: worldpay
    /// rejects `"MOBILE"` (`bodyDoesNotMatchSchema`) and refuses the payment.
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
