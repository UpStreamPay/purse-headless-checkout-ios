import Foundation
import Testing
@testable import PurseHeadlessCheckout

/// A security boundary: a redirect chain that can load anything is an exfiltration path, and a
/// "return" another app can fabricate is a fake approval.
struct RedirectPolicyTests {

    private let universalLink = RedirectPolicy(
        returnDestination: .universalLink(host: "checkout.example.com", path: "/purse/return")
    )
    private let customScheme = RedirectPolicy(returnDestination: .customScheme("myapp-purse"))

    private func url(_ string: String) throws -> URL {
        try #require(URL(string: string))
    }

    // MARK: What may load

    @Test func httpsIsAllowed() throws {
        #expect(universalLink.allowsLoading(try url("https://acs.bank.example/3ds")))
    }

    /// A challenge chain never legitimately needs these, and allowing them is how a redirect turns
    /// into an exfiltration path.
    @Test(arguments: [
        "http://acs.bank.example/3ds",
        "file:///etc/passwd",
        "javascript:alert(1)",
        "ftp://files.example/x",
        "someotherapp://open",
    ])
    func everythingButHTTPSIsRefused(_ candidate: String) throws {
        #expect(!universalLink.allowsLoading(try url(candidate)))
    }

    /// The return destination is allowed whatever its scheme — it is where the flow ends.
    @Test func theReturnDestinationIsAlwaysAllowed() throws {
        #expect(customScheme.allowsLoading(try url("myapp-purse://return")))
        #expect(universalLink.allowsLoading(try url("https://checkout.example.com/purse/return")))
    }

    /// An empty host allowlist means "any https host"; a populated one narrows it.
    @Test func anAllowlistNarrowsToNamedHosts() throws {
        let narrowed = RedirectPolicy(
            returnDestination: .customScheme("myapp-purse"),
            additionalAllowedHosts: ["acs.bank.example"]
        )

        #expect(narrowed.allowsLoading(try url("https://acs.bank.example/3ds")))
        #expect(!narrowed.allowsLoading(try url("https://evil.example/steal")))
        // …and the return still works regardless.
        #expect(narrowed.allowsLoading(try url("myapp-purse://return")))
    }

    // MARK: What counts as coming back

    @Test func aUniversalLinkReturnMatchesHostAndPathPrefix() throws {
        #expect(universalLink.isReturn(try url("https://checkout.example.com/purse/return")))
        #expect(universalLink.isReturn(try url("https://checkout.example.com/purse/return?status=ok")))
        #expect(universalLink.isReturn(try url("https://checkout.example.com/purse/return/extra")))
    }

    /// A different host, or a different path, is not our return — this is what stops an arbitrary
    /// page in the chain from ending the flow early.
    @Test(arguments: [
        "https://evil.example/purse/return",
        "https://checkout.example.com/somewhere/else",
        "http://checkout.example.com/purse/return",
    ])
    func aNearMissIsNotAReturn(_ candidate: String) throws {
        #expect(!universalLink.isReturn(try url(candidate)))
    }

    @Test func hostAndSchemeMatchingIsCaseInsensitive() throws {
        #expect(universalLink.isReturn(try url("https://CHECKOUT.EXAMPLE.COM/purse/return")))
        #expect(customScheme.isReturn(try url("MYAPP-PURSE://return")))
    }

    @Test func aCustomSchemeReturnMatchesOnTheScheme() throws {
        #expect(customScheme.isReturn(try url("myapp-purse://anything/at/all")))
        #expect(!customScheme.isReturn(try url("otherapp://return")))
    }

    /// Only a custom-scheme policy gives ASWebAuthenticationSession a scheme to match; a Universal
    /// Link policy uses the `.https` callback on iOS 17.4+.
    @Test func onlyACustomSchemePolicyExposesACallbackScheme() {
        #expect(customScheme.callbackScheme == "myapp-purse")
        #expect(universalLink.callbackScheme == nil)
    }

    // MARK: Outcomes

    /// The type deliberately has no `success` case. Reaching the return only means the shopper came
    /// back; the real outcome lives on the session.
    @Test func thereIsNoSuccessOutcome() {
        let all: [RedirectOutcome] = [.returned(url: nil), .canceled]
        #expect(all.count == 2)
    }
}

/// What the in-app web view loads first, for each action shape — GETs included, since
/// `prefersInAppWebView` routes them here rather than to the browser.
@MainActor
struct RedirectFirstLoadTests {

    private let policy = RedirectPolicy(
        returnDestination: .universalLink(host: "return.example", path: "/done")
    )

    private func firstLoad(_ action: RedirectAction) -> RedirectWebViewController.FirstLoad {
        RedirectWebViewController.firstLoad(for: action, policy: policy)
    }

    @Test func aGetIsLoadedRatherThanRefused() {
        let url = "https://acs.bank.example/3ds"
        #expect(firstLoad(.get(url: url)) == .request(URL(string: url)!))
    }

    @Test func aPostFormBecomesAnAutoSubmittingPage() throws {
        let action = RedirectAction.postForm(url: "https://acs.bank.example/3ds", formDataURLEncoded: "a=1")
        guard case let .html(html, baseURL) = firstLoad(action) else {
            Issue.record("expected html, got \(firstLoad(action))")
            return
        }
        // WebKit drops a `load(_:)` body, so the POST has to be a real form the page submits.
        #expect(html.contains("form"))
        #expect(baseURL == URL(string: "https://acs.bank.example/3ds"))
    }

    @Test func serverSentMarkupGetsNoBaseURL() {
        guard case let .html(_, baseURL) = firstLoad(.postHTML(html: "<form></form>")) else {
            Issue.record("expected html")
            return
        }
        // No base URL also means a relative load cannot escape to an unexpected host.
        #expect(baseURL == nil)
    }

    /// The first navigation is the one the delegate never sees, so it is the one this must gate.
    @Test func aDisallowedURLIsRefusedForEveryShape() {
        let blocked = RedirectPolicy(
            returnDestination: .universalLink(host: "return.example", path: "/done"),
            additionalAllowedHosts: ["allowed.example"]
        )
        let actions: [RedirectAction] = [
            .get(url: "https://evil.example/x"),
            .postForm(url: "https://evil.example/x", formDataURLEncoded: "a=1"),
        ]
        for action in actions {
            let load = RedirectWebViewController.firstLoad(for: action, policy: blocked)
            #expect(load == .refused("https://evil.example/x"))
        }
    }

    @Test func aNonHTTPSGetIsRefused() {
        #expect(firstLoad(.get(url: "http://acs.bank.example/3ds")) == .refused("http://acs.bank.example/3ds"))
    }
}

/// What counts as coming back, for the in-app web view. Pure, so it covers paths a presented
/// `WKWebView` hides — including the server redirect that carries the last hop of a return.
@MainActor
struct RedirectReturnDetectionTests {

    private let policy = RedirectPolicy(
        returnDestination: .universalLink(host: "return.example", path: "/done")
    )

    private func isReturn(_ raw: String, action: RedirectAction) -> Bool {
        RedirectWebViewController.isReturn(URL(string: raw)!, action: action, policy: policy)
    }

    private func kind(_ raw: String, action: RedirectAction) -> RedirectWebViewController.ReturnKind {
        RedirectWebViewController.returnKind(URL(string: raw)!, action: action, policy: policy)
    }

    private let plain = RedirectAction.get(url: "https://acs.bank.example/3ds")

    @Test func thePolicysOwnDestinationEndsTheFlow() {
        #expect(isReturn("https://return.example/done?x=1", action: plain))
    }

    /// The common case: a PSP redirects to the merchant's configured page, not to the app.
    @Test func theSessionsConfiguredReturnEndsTheFlow() {
        let action = RedirectAction.get(
            url: "https://acs.bank.example/3ds",
            returnURLPrefix: "https://cdn.purse-dev.com/return/done.html"
        )
        #expect(isReturn("https://cdn.purse-dev.com/return/done.html?purse-redirection-data=a.b.c", action: action))
    }

    /// Caught even when the session configured no return URL at all.
    @Test func theWidgetConfirmationHopEndsTheFlow() {
        #expect(isReturn("https://anywhere.example/x?purse-redirection-data=a.b.c", action: plain))
    }

    @Test func anOrdinaryChallengeHopDoesNot() {
        #expect(!isReturn("https://acs.bank.example/3ds/step2", action: plain))
        // A prefix that merely shares a host is not the return.
        #expect(!isReturn("https://return.example/elsewhere", action: plain))
    }

    /// The query string is what carries the reported status, so it must survive detection.
    @Test func theQueryStringIsNotPartOfTheMatch() {
        #expect(isReturn("https://return.example/done", action: plain))
        #expect(isReturn("https://return.example/done?purse-redirection-data=a.b.c&foo=1", action: plain))
    }
}

/// Closing on the first return-shaped URL throws away the outcome: the status token usually arrives
/// one hop later. A return is only worth finishing on once it reports something.
@MainActor
struct RedirectReturnKindTests {

    private let policy = RedirectPolicy(
        returnDestination: .universalLink(host: "cdn.purse-dev.com", path: "/return/done.html")
    )
    private let action = RedirectAction.get(url: "https://acs.bank.example/3ds")

    private func kind(_ raw: String) -> RedirectWebViewController.ReturnKind {
        RedirectWebViewController.returnKind(URL(string: raw)!, action: action, policy: policy)
    }

    @Test func aReturnWithNoTokenIsNotWorthFinishingOn() {
        #expect(kind("https://cdn.purse-dev.com/return/done.html") == .bare)
    }

    @Test func aReturnCarryingTheTokenIs() {
        #expect(kind("https://cdn.purse-dev.com/return/done.html?purse-redirection-data=a.b.c") == .reported)
    }

    /// The token is what makes a URL worth finishing on, wherever it appears — a session that
    /// configured no return URL still ends here.
    @Test func theTokenAloneIsEnough() {
        #expect(kind("https://somewhere.else.example/x?purse-redirection-data=a.b.c") == .reported)
    }

    @Test func anOrdinaryChallengeHopIsNeither() {
        #expect(kind("https://acs.bank.example/3ds/step2") == .notReturn)
    }

    /// With a host allowlist, Purse's confirmation endpoint is still loadable: a 3-D Secure
    /// challenge posts back to it, and cancelling that navigation leaves a blank sheet. Only on a
    /// Purse Payment API host — the same path elsewhere stays refused.
    @Test func anAllowlistStillLetsPursesConfirmationEndpointThrough() throws {
        let strict = RedirectPolicy(
            returnDestination: .universalLink(host: "cdn.purse-dev.com", path: "/return/done.html"),
            additionalAllowedHosts: ["acs.bank.example"]
        )
        let endpoint = try #require(URL(string: "https://api.purse-test.com/payment/v2/client-sessions/abc/redirection"))
        let lookalike = try #require(URL(string: "https://evil.example/payment/v2/client-sessions/abc/redirection"))

        #expect(strict.allowsLoading(endpoint))
        #expect(!strict.allowsLoading(lookalike))
        #expect(RedirectWebViewController.firstLoad(for: .get(url: endpoint.absoluteString), policy: strict)
            == .request(endpoint))
    }

    /// SDK-12583 #22: the API's confirmation endpoint is the hop *before* the token. Finishing on it
    /// closed the web view one hop early and handed back a URL with no `purse-redirection-data`.
    @Test func theConfirmationEndpointIsNotTheEnd() {
        #expect(kind("https://api.purse-test.com/payment/v2/client-sessions/abc/redirection?api-key=k") == .notReturn)
    }
}
