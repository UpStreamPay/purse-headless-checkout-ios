import Foundation
import Testing
@testable import PurseHeadlessCheckout

/// `partner_data.browser`'s property names are a wire contract: the Payment API rejects the whole
/// `/init` with HTTP 400 on an unknown one, so an invented name breaks every affected method.
@MainActor
struct BrowserDataTests {

    /// Web's `getBrowserData` and Android's `RedirectionMapper.browserData` agree on these ten.
    private static let expected: Set<String> = [
        "referrer", "user_agent", "accept_header", "color_depth", "java_enabled",
        "javascript_enabled", "locale", "screen_height", "screen_width", "utc_time_zone",
    ]

    @Test func sendsExactlyThePropertyNamesTheAPIAccepts() {
        #expect(Set(BrowserData.make(locale: nil).keys) == Self.expected)
    }

    @Test func aMerchantLocaleWins() {
        #expect(BrowserData.make(locale: "fr-FR")["locale"]?.stringValue == "fr-FR")
        // Blank is not a choice — fall back rather than send an empty locale.
        #expect(BrowserData.make(locale: "  ")["locale"]?.stringValue != "  ")
    }

    /// JavaScript's `getTimezoneOffset()` convention: UTC − local in minutes, so a zone ahead of UTC
    /// is negative. Inverting this sends an ACS the wrong side of the world.
    @Test func theTimeZoneFollowsTheJavaScriptSignConvention() throws {
        let offset = try #require(BrowserData.make(locale: nil)["utc_time_zone"]?.intValue)
        #expect(offset == -TimeZone.current.secondsFromGMT() / 60)
    }

    /// A PSP validates the user agent: worldpay refuses the payment on `"MOBILE"`.
    @Test func theUserAgentIsTheWebViews() {
        #expect(BrowserData.webViewUserAgent(idiom: .phone, systemVersion: "18.2")
            == "Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148")
        #expect(BrowserData.webViewUserAgent(idiom: .pad, systemVersion: "18.2").contains("Macintosh"))
        #expect(BrowserData.make(locale: nil)["user_agent"]?.stringValue == BrowserData.webViewUserAgent())
    }
}
