import Foundation
import PurseSecureFields
import SwiftUI
import Testing
@testable import PurseHeadlessCheckout

/// The payment element: what it resolves to, and the one outcome each attempt produces. Its own
/// host and session id, since `StubURLProtocol` keys by host and `InitGuard.shared` is process-wide.
@MainActor
@Suite(.serialized)
struct PaymentElementTests {

    private nonisolated static let host = "api.purse-element.example"

    private struct StubPlugin: PartnerUIPlugin {
        let partner: Partner
        let method: PaymentMethod
        func preValidation(_ context: PartnerUIContext) async throws -> ValidateItemPayload {
            ItemPayload(partner: partner, method: method, amount: context.amount)
        }
    }

    /// Renders nothing and captures straight away — enough to drive `ElementFlow` without a vault.
    private struct StubModule: PartnerModule {
        let id = "test.element"
        @MainActor func register(into registry: PluginRegistry) {
            registry.registerVault(vendor: .purse) { StubPlugin(partner: $0.partner, method: $0.method) }
        }

        @MainActor func renders(_ plugin: any PartnerUIPlugin) -> Bool { plugin is StubPlugin }

        @MainActor func surface(for plugin: any PartnerUIPlugin, request: SurfaceRequest) -> PaymentSurface? {
            .headless(
                prepare: { request.listener.onReady(true) },
                submit: { await request.captureNow() }
            )
        }
    }

    private final class Spy: PaymentElementListener {
        var outcomes: [PaymentOutcome] = []
        var readies: [Bool] = []
        var paymentIds: [String] = []
        var requiresAction = 0

        func onReady(_ ready: Bool) { readies.append(ready) }
        func onOutcome(_ outcome: PaymentOutcome) { outcomes.append(outcome) }
        func onRequiresAction() { requiresAction += 1 }
        func onPaymentId(_ paymentId: String) { paymentIds.append(paymentId) }
    }

    private final class SpyPresenter: RedirectPresenter {
        var presented: [RedirectAction] = []
        var answer: RedirectOutcome = .returned(url: nil)
        var failure: (any Error)?
        func present(_ action: RedirectAction) async throws -> RedirectOutcome {
            presented.append(action)
            if let failure { throw failure }
            return answer
        }
    }

    /// `empty` drops even the built-in card and redirection modules, so nothing renders.
    private func makeCheckout(
        empty: Bool = false,
        extra: [String: Any] = [:],
        hooks: PurseCheckoutHooks? = nil
    ) throws -> PurseHeadlessCheckout {
        let registry = PluginRegistry()
        registry.reset()
        if !empty { registry.install(StubModule()) }
        return try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                apiURL: "https://\(Self.host)/payment/v1",
                paymentSession: TestSessions.paymentSession(id: "payment-element-session", amount: 100, extra: extra)
            ),
            hooks: hooks,
            registry: registry,
            urlSession: StubURLProtocol.session()
        )
    }

    private func cardItem(_ checkout: PurseHeadlessCheckout) throws -> PaymentItem {
        try #require(checkout.paymentMethods.first { $0.id == "purse-creditcard" })
    }

    /// Selecting is the host's job, never the element's, so every flow test does it first.
    @discardableResult
    private func selectCard(_ checkout: PurseHeadlessCheckout) throws -> PaymentItem {
        let item = try cardItem(checkout)
        guard case let .primaryMethod(method) = item else {
            Issue.record("the session's card is not a primary method")
            return item
        }
        try checkout.setPrimary(method)
        return item
    }

    private func stubValidate(_ body: String) {
        StubURLProtocol.reset(host: Self.host)
        StubURLProtocol.set("/validate", .ok(body), host: Self.host)
    }

    private static let success = #"{"global_status":"SUCCESS","results":[]}"#
    private static let withRedirect =
        #"{"global_status":"WAITING","results":[],"redirection":{"url":"https://acs.bank.example/3ds"}}"#

    // MARK: Hosting

    /// SDK-12564 #4b: an error wrapping to a second line after mounting grows the SwiftUI frame
    /// instead of being clipped to the height measured at mount.
    @Test func theHostedFormGrowsWhenAnErrorWraps() async throws {
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                apiURL: "https://\(Self.host)/payment/v1",
                paymentSession: TestSessions.paymentSession(id: "payment-element-hosting", amount: 100)
            ),
            registry: PluginRegistry(),
            urlSession: StubURLProtocol.session()
        )
        let element = checkout.paymentElement(for: try cardItem(checkout), listener: Spy())
        // A scroll view proposes no height, so the form's own measurement decides.
        let controller = UIHostingController(rootView: ScrollView {
            PaymentElementView(element)
        })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 160, height: 2000))
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }

        func settle() async {
            for _ in 0..<5 {
                controller.view.setNeedsLayout()
                controller.view.layoutIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        await settle()
        let form = try #require(Self.first(CardFormView.self, in: controller.view))
        let container = try #require(form.superview)
        let before = container.frame.height
        #expect(before > 0)

        let holder = try #require(form.arrangedSubviews.last as? UIStackView)
        let message = try #require(holder.arrangedSubviews.last as? UILabel)
        // The holder-name error, through the coordinator as a blur would raise it.
        (try #require(form.coordinator) as any SecureFieldsDelegate).secureFieldsFocusChanged(field: .holderName, isFocused: false)
        #expect(message.text?.isEmpty == false && message.text != " ")
        await settle()

        #expect(container.frame.height > before)
        #expect(message.frame.height >= message.intrinsicContentSize.height - 0.5)
    }

    private static func first<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { first(type, in: $0) }.first
    }

    // MARK: Resolution

    /// `host(for:)` takes a `PrimarySource`, and a secondary is not one.
    @Test func aSecondaryItemRefusesInsteadOfRendering() async throws {
        stubValidate(Self.success)
        let checkout = try makeCheckout()
        let spy = Spy()
        // Reuse the session's own card configuration; only the case matters here.
        let card = try cardItem(checkout)
        let secondary = PaymentItem.secondaryMethod(SecondaryMethod(
            id: "illicado-giftcard",
            partner: .illicado,
            method: .giftCard,
            configuration: card.configuration
        ))

        let element = checkout.paymentElement(for: secondary, listener: spy)
        #expect(element.hasUI == false)
        await element.submit().value

        guard case let .failed(error) = try #require(spy.outcomes.first) else {
            Issue.record("expected a failure, got \(spy.outcomes)")
            return
        }
        #expect(error.message.contains("applySecondary"))
        #expect(StubURLProtocol.paths(host: Self.host).isEmpty)
    }

    @Test func aTechnicallyDisabledItemReportsWhyItIsDisabled() async throws {
        stubValidate(Self.success)
        let checkout = try makeCheckout()
        let spy = Spy()
        let disabled = try cardItem(checkout).withDisabled(.tokenInitFailed)

        let element = checkout.paymentElement(for: disabled, listener: spy)
        #expect(element.hasUI == false)
        await element.submit().value

        guard case let .failed(error) = try #require(spy.outcomes.first) else {
            Issue.record("expected a failure, got \(spy.outcomes)")
            return
        }
        #expect(error.code == .methodDisabled)
        #expect(StubURLProtocol.paths(host: Self.host).isEmpty)
    }

    @Test func anItemWithNoRegisteredPluginReportsThatRatherThanRendering() async throws {
        stubValidate(Self.success)
        let checkout = try makeCheckout(empty: true)
        let spy = Spy()

        let element = checkout.paymentElement(for: try cardItem(checkout), listener: spy)
        #expect(element.hasUI == false)
        await element.submit().value

        guard case let .failed(error) = try #require(spy.outcomes.first) else {
            Issue.record("expected a failure, got \(spy.outcomes)")
            return
        }
        #expect(error.code == .methodNotImplemented)
    }

    /// SDK-12560, QA's case: axepta wero with `template: 'axepta_wero'`, which nothing serves. As on
    /// web it is retired at engagement: fatal code, out of the split, refused for the session.
    @Test func aMethodNothingServesIsRetiredWhenEngaged() async throws {
        stubValidate(Self.success)
        let protocols: [String: Any] = ["axepta": ["wero": ["configurations": [
            "stable": true, "labels": [], "template": "axepta_wero", "settings": [:],
        ]]]]
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                apiURL: "https://\(Self.host)/payment/v1",
                paymentSession: TestSessions.paymentSession(id: "unserved-template", amount: 100, protocols: protocols)
            ),
            registry: PluginRegistry(),
            urlSession: StubURLProtocol.session()
        )
        let wero = try #require(checkout.paymentMethods.first { $0.id == "axepta-wero" })
        guard case let .primaryMethod(method) = wero else {
            Issue.record("wero is not a primary method")
            return
        }
        _ = checkout.paymentElement(for: wero, listener: Spy())
        await Task.yield()

        #expect(checkout.paymentMethods.first { $0.id == "axepta-wero" }?.disabled?.code == .partnerUIFatalError)
        #expect(checkout.amountSplit.isEmpty)
        #expect(throws: PurseCheckoutError.self) { try checkout.setPrimary(method) }
    }

    /// SDK-12583 #44: `setPrimary` itself refuses it with `METHOD_DISABLED` and retires it, before
    /// any element is built. The primary already engaged stays engaged.
    @Test func engagingAMethodNothingServesIsRefusedAndRetiresIt() throws {
        let protocols: [String: Any] = [
            "axepta": ["wero": ["configurations": [
                "stable": true, "labels": [], "template": "axepta_wero", "settings": [:],
            ]]],
            "purse": ["creditcard": ["configurations": [
                "stable": true, "labels": [], "settings": [:],
                "vault": ["vendor": "purse", "supported_brands": ["VISA"]],
            ]]],
        ]
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                apiURL: "https://\(Self.host)/payment/v1",
                paymentSession: TestSessions.paymentSession(id: "unserved-engage", amount: 100, protocols: protocols)
            ),
            registry: PluginRegistry(),
            urlSession: StubURLProtocol.session()
        )
        guard case let .primaryMethod(card)? = checkout.paymentMethods.first(where: { $0.id == "purse-creditcard" }),
              case let .primaryMethod(wero)? = checkout.paymentMethods.first(where: { $0.id == "axepta-wero" })
        else {
            Issue.record("expected a card and wero primary")
            return
        }
        try checkout.setPrimary(card)

        do {
            try checkout.setPrimary(wero)
            Issue.record("expected an unserved method to be refused")
        } catch let error as PurseCheckoutError {
            #expect(error.code == .methodDisabled)
        }

        #expect(checkout.paymentMethods.first { $0.id == "axepta-wero" }?.disabled?.code == .partnerUIFatalError)
        #expect(checkout.amountSplit.map(\.source.id) == ["purse-creditcard"])
    }

    /// The same refusal through `setPrimaryToken`: the saved card is retired on the published
    /// `paymentTokens` list too, not only internally.
    @Test func engagingASavedTokenNothingServesShowsItDisabled() throws {
        let token: [String: Any] = ["id": "tok-unserved", "value": "v1", "description": ["masked_pan": "•••• 1111"]]
        let registry = PluginRegistry()
        registry.reset()
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                apiURL: "https://\(Self.host)/payment/v1",
                paymentSession: TestSessions.paymentSession(
                    id: "unserved-token", amount: 100,
                    protocols: TestSessions.cardProtocol(integratedTokens: [token])
                )
            ),
            registry: registry,
            urlSession: StubURLProtocol.session()
        )
        let saved = try #require(checkout.paymentTokens.first)
        #expect(saved.disabled == nil)

        do {
            try checkout.setPrimaryToken(saved)
            Issue.record("expected an unserved saved token to be refused")
        } catch let error as PurseCheckoutError {
            #expect(error.code == .methodDisabled)
        }

        #expect(checkout.paymentTokens.first { $0.id == saved.id }?.disabled?.code == .partnerUIFatalError)
        #expect(checkout.amountSplit.isEmpty)
    }

    // MARK: The flow

    @Test func aHeadlessElementCompletesWithTheAPIVerdict() async throws {
        stubValidate(Self.success)
        let checkout = try makeCheckout()
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy)
        await element.prepare()
        #expect(element.isReady)
        #expect(spy.readies == [true])

        await element.submit().value

        guard case let .completed(result) = try #require(spy.outcomes.first) else {
            Issue.record("expected a completion, got \(spy.outcomes)")
            return
        }
        #expect(result.isSuccess)
        #expect(spy.requiresAction == 0)
    }

    /// The return URL reaches the listener, so a host can read what the redirect reported without
    /// a round trip to its own backend.
    @Test func theReturnURLReachesTheListener() async throws {
        stubValidate(Self.withRedirect)
        let checkout = try makeCheckout()
        let spy = Spy()
        let presenter = SpyPresenter()
        let returned = "https://shop.example/return?purse-redirection-data=h.\(Self.claims).s"
        presenter.answer = .returned(url: URL(string: returned))

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        guard case let .returnedFromRedirect(url) = try #require(spy.outcomes.first) else {
            Issue.record("expected a redirect return, got \(spy.outcomes)")
            return
        }
        let data = try #require(url?.absoluteString.widgetRedirectionData)
        #expect(data.paymentId == "pay_777")
        #expect(data.isAuthorized)
    }

    private static let claims: String = {
        Data(#"{"payment_id":"pay_777","authorization_status":"AUTHORIZED"}"#.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }()

    @Test func aRedirectingValidateAnnouncesTheActionThenReportsTheReturn() async throws {
        stubValidate(Self.withRedirect)
        let checkout = try makeCheckout()
        let spy = Spy()
        let presenter = SpyPresenter()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        #expect(spy.requiresAction == 1)
        #expect(presenter.presented == [.get(url: "https://acs.bank.example/3ds")])
        guard case .returnedFromRedirect = try #require(spy.outcomes.first) else {
            Issue.record("a redirect return is never a completion — got \(spy.outcomes)")
            return
        }
        // And explicitly not a success: the final redirect is built server-side.
        #expect(spy.outcomes.first?.isSuccess == false)
    }

    /// The session's failure page is shown, but a known decline stays a completion — even when the
    /// shopper closes the page.
    @Test func aDeclineShowsTheFailurePageAndStillCompletes() async throws {
        stubValidate(#"{"global_status":"FAILED","results":[]}"#)
        let checkout = try makeCheckout(extra: [
            "failure": "https://shop.example/failure", "redirection": "https://shop.example/return",
        ])
        let spy = Spy()
        let presenter = SpyPresenter()
        presenter.answer = .canceled

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        #expect(presenter.presented.map(\.targetURL) == ["https://shop.example/failure"])
        #expect(spy.requiresAction == 0)
        guard case let .completed(result) = try #require(spy.outcomes.first) else {
            Issue.record("a decline is a completion — got \(spy.outcomes)")
            return
        }
        #expect(result.status == .failed)
    }

    private nonisolated static let confirmationPage =
        "https://\(host)/payment/v2/client-sessions/payment-element-session/redirection"

    private func stubValidateBehindConfirmation(_ status: String) {
        stubValidate(#"{"global_status":"\#(status)","results":[],"redirection":{"url":"\#(Self.confirmationPage)"}}"#)
    }

    private struct PageFailedToLoad: Error {}

    /// SDK-12583 #12: Purse's own confirmation page is followed like web and Android, and a final
    /// `/validate` answer stays the outcome — whether the shopper comes back, closes the page, or it
    /// fails to load.
    @Test(arguments: [RedirectOutcome?.some(.returned(url: nil)), .some(.canceled), nil])
    func aFinalAnswerFollowsTheConfirmationPageThenCompletes(_ answer: RedirectOutcome?) async throws {
        stubValidateBehindConfirmation("SUCCESS")
        let checkout = try makeCheckout()
        let spy = Spy()
        let presenter = SpyPresenter()
        if let answer { presenter.answer = answer } else { presenter.failure = PageFailedToLoad() }

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        #expect(presenter.presented.map(\.targetURL) == [Self.confirmationPage])
        #expect(spy.requiresAction == 1)
        #expect(spy.outcomes.count == 1)
        guard case let .completed(result) = try #require(spy.outcomes.first) else {
            Issue.record("a final answer behind the confirmation page is a completion — got \(spy.outcomes)")
            return
        }
        #expect(result.isSuccess)
    }

    /// SDK-12920: the `/validate` refusal is the outcome, whichever page the platform shows after
    /// it and however that page ends — back, closed, failed to load.
    @Test(arguments: ["FAILED", "ERROR"], [Self.confirmationPage, "https://psp.example.com/payment-refused?txn=1"])
    func aRefusalStaysTheOutcomeWhateverPageFollows(_ status: String, _ page: String) async throws {
        for ending in ["returned", "canceled", "failed"] {
            stubValidate(#"{"global_status":"\#(status)","results":[],"redirection":{"url":"\#(page)"}}"#)
            let checkout = try makeCheckout()
            let spy = Spy()
            let presenter = SpyPresenter()
            presenter.answer = ending == "canceled" ? .canceled : .returned(url: URL(string: "https://shop.example/return"))
            if ending == "failed" { presenter.failure = PageFailedToLoad() }

            let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
            await element.submit().value

            #expect(presenter.presented.map(\.targetURL) == [page])
            #expect(spy.requiresAction == 1)
            #expect(spy.outcomes.count == 1)
            guard case let .completed(result) = try #require(spy.outcomes.first) else {
                Issue.record("a refusal is a completion — \(ending) ended as \(spy.outcomes)")
                continue
            }
            #expect(result.globalStatus == status)
        }
    }

    /// A pending answer behind the confirmation page is not settled: `.completed` with WAITING
    /// reads as a refusal. It ends as any redirect does, and the merchant confirms from its backend.
    @Test func aPendingAnswerBehindTheConfirmationPageIsARedirectReturn() async throws {
        stubValidateBehindConfirmation("WAITING")
        let checkout = try makeCheckout()
        let spy = Spy()
        let presenter = SpyPresenter()
        let back = try #require(URL(string: "https://shop.example/return?purse-redirection-data=h.\(Self.claims).s"))
        presenter.answer = .returned(url: back)

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        #expect(presenter.presented.map(\.targetURL) == [Self.confirmationPage])
        #expect(spy.outcomes.count == 1)
        guard case let .returnedFromRedirect(url) = try #require(spy.outcomes.first) else {
            Issue.record("a pending answer is never settled here — got \(spy.outcomes)")
            return
        }
        #expect(url == back)
    }

    /// The validation is spent behind the confirmation page, so a pending answer is never
    /// `.canceled` or `.failed`: closed, failed to load or never opened (no presenter), it is a
    /// redirect return with no URL, which the merchant confirms from its backend.
    @Test(arguments: ["canceled", "failed", "no presenter"])
    func aPendingAnswerBehindTheConfirmationPageNeverCancelsOrFails(_ how: String) async throws {
        stubValidateBehindConfirmation("WAITING")
        let checkout = try makeCheckout()
        let spy = Spy()
        let presenter = SpyPresenter()
        presenter.answer = .canceled
        if how == "failed" { presenter.failure = PageFailedToLoad() }

        let element = checkout.paymentElement(
            for: try selectCard(checkout), listener: spy, redirect: how == "no presenter" ? nil : presenter
        )
        await element.submit().value

        #expect(spy.outcomes.count == 1)
        guard case let .returnedFromRedirect(url) = try #require(spy.outcomes.first) else {
            Issue.record("a spent validation never cancels or fails — got \(spy.outcomes)")
            return
        }
        #expect(url == nil)
    }

    /// With no presenter a final answer is the outcome, and nothing is opened.
    @Test func aFinalAnswerBehindTheConfirmationPageWithNoPresenterCompletes() async throws {
        stubValidateBehindConfirmation("SUCCESS")
        let checkout = try makeCheckout()
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy)
        await element.submit().value

        #expect(spy.requiresAction == 0)
        guard case .completed = try #require(spy.outcomes.first) else {
            Issue.record("expected a completion, got \(spy.outcomes)")
            return
        }
    }

    /// The merchant's `onRedirection` hook takes the confirmation page over: the SDK opens nothing
    /// and holds nothing for a return. The attempt concludes on the answer like any other end.
    @Test(arguments: ["SUCCESS", "WAITING"])
    func aConfirmationPageTheHookTakesOverConcludesOnTheAnswer(_ status: String) async throws {
        stubValidateBehindConfirmation(status)
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in true }))
        let spy = Spy()
        let presenter = SpyPresenter()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value
        await Task.yield()

        #expect(presenter.presented.isEmpty)
        #expect(spy.requiresAction == 1)
        #expect(spy.outcomes.count == 1)
        switch try #require(spy.outcomes.first) {
        case .completed: #expect(status == "SUCCESS")
        case let .returnedFromRedirect(url): #expect(status == "WAITING" && url == nil)
        default: Issue.record("expected the answer, got \(spy.outcomes)")
        }
    }

    /// SDK-12826: any redirect the `onRedirection` hook takes over ends the attempt at once on the
    /// `/validate` answer, as on Android and as web's submit resolves. A pending answer (a 3-D Secure
    /// step, WAITING or UNCERTAIN) is a redirect return with no URL, never a `.completed` that reads
    /// as a refusal; a final one is the outcome.
    @Test(arguments: ["WAITING", "UNCERTAIN", "SUCCESS", "FAILED"])
    func aRedirectTheHookTakesOverConcludesOnTheAnswer(_ status: String) async throws {
        stubValidate(#"{"global_status":"\#(status)","results":[],"redirection":{"url":"https://acs.bank.example/3ds"}}"#)
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in true }))
        let spy = Spy()
        let presenter = SpyPresenter()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value
        await Task.yield()

        #expect(presenter.presented.isEmpty)
        #expect(spy.requiresAction == 1)
        #expect(spy.outcomes.count == 1)
        switch try #require(spy.outcomes.first) {
        case let .completed(result):
            #expect(["SUCCESS", "FAILED"].contains(status))
            #expect(result.status.rawValue == status)
        case let .returnedFromRedirect(url):
            #expect(["WAITING", "UNCERTAIN"].contains(status))
            #expect(url == nil)
        default: Issue.record("a redirect the hook took over is never a cancel or a failure — got \(spy.outcomes)")
        }
    }

    private struct HookError: Error {}

    private final class HookCalls: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func hit() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// SDK-12826: a throwing hook opens nothing and the validation is spent, so the attempt ends on
    /// the answer, as on Android and web — never `.failed`, whose retry the checkout would refuse.
    @Test func aThrowingHookEndsOnThePendingAnswer() async throws {
        stubValidate(Self.withRedirect)
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in throw HookError() }))
        let spy = Spy()
        let presenter = SpyPresenter()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value
        await Task.yield()

        #expect(presenter.presented.isEmpty)
        #expect(spy.requiresAction == 0)
        #expect(spy.outcomes.count == 1)
        guard case let .returnedFromRedirect(url) = try #require(spy.outcomes.first) else {
            Issue.record("a throwing hook never fails a spent validation — got \(spy.outcomes)")
            return
        }
        #expect(url == nil)
    }

    @Test func aThrowingHookBehindTheConfirmationPageKeepsTheSettledAnswer() async throws {
        stubValidateBehindConfirmation("SUCCESS")
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in throw HookError() }))
        let spy = Spy()
        let presenter = SpyPresenter()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value
        await Task.yield()

        #expect(presenter.presented.isEmpty)
        #expect(spy.outcomes.count == 1)
        #expect(spy.outcomes.first?.isSuccess == true)
    }

    /// SDK-12826: with no presenter the hook is still the merchant's way to take a redirect over,
    /// as on Android with no launcher wired.
    @Test(arguments: ["WAITING", "SUCCESS"])
    func theHookIsConsultedWithoutAPresenter(_ status: String) async throws {
        stubValidate(#"{"global_status":"\#(status)","results":[],"redirection":{"url":"https://acs.bank.example/3ds"}}"#)
        let calls = HookCalls()
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in calls.hit(); return true }))
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy)
        await element.submit().value
        await Task.yield()

        #expect(calls.count == 1)
        #expect(spy.requiresAction == 1)
        #expect(spy.outcomes.count == 1)
        switch try #require(spy.outcomes.first) {
        case .completed: #expect(status == "SUCCESS")
        case let .returnedFromRedirect(url): #expect(status == "WAITING" && url == nil)
        default: Issue.record("expected the answer, got \(spy.outcomes)")
        }
    }

    /// SDK-12826: no presenter and no hook to take it, a redirect is opened by nobody. A final
    /// answer is the outcome; a pending one is never a `.completed`, which reads as a refusal.
    @Test(arguments: ["WAITING", "UNCERTAIN", "SUCCESS", "FAILED"])
    func aRedirectNobodyOpensConcludesOnTheAnswer(_ status: String) async throws {
        stubValidate(#"{"global_status":"\#(status)","results":[],"redirection":{"url":"https://acs.bank.example/3ds"}}"#)
        let checkout = try makeCheckout()
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy)
        await element.submit().value

        #expect(spy.requiresAction == 0)
        #expect(spy.outcomes.count == 1)
        switch try #require(spy.outcomes.first) {
        case let .completed(result): #expect(result.status.rawValue == status && result.isFinal)
        case let .returnedFromRedirect(url): #expect(["WAITING", "UNCERTAIN"].contains(status) && url == nil)
        default: Issue.record("expected the answer, got \(spy.outcomes)")
        }
    }

    /// A `CancellationError` from inside the hook, the task itself still running, is a throw like
    /// any other: the attempt ends on the answer, never left without an outcome.
    @Test func aCancellationInsideTheHookIsAThrow() async throws {
        stubValidate(Self.withRedirect)
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in throw CancellationError() }))
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: SpyPresenter())
        await element.submit().value
        await Task.yield()

        guard case .returnedFromRedirect(nil) = try #require(spy.outcomes.first) else {
            Issue.record("expected the pending answer, got \(spy.outcomes)")
            return
        }
    }

    /// The submit task cancelled while the hook waits: nobody is left to tell.
    @Test func aCancelledSubmitReportsNothing() async throws {
        stubValidate(Self.withRedirect)
        let calls = HookCalls()
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in
            calls.hit()
            try await Task.sleep(nanoseconds: 10_000_000_000)
            return true
        }))
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: SpyPresenter())
        let task = element.submit()
        for _ in 0..<400 where calls.count == 0 { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(calls.count == 1)
        task.cancel()
        await task.value
        await Task.yield()

        #expect(spy.outcomes.isEmpty)
    }

    @Test func theHookIsConsultedForTheConfirmationPageWithoutAPresenter() async throws {
        stubValidateBehindConfirmation("WAITING")
        let calls = HookCalls()
        let checkout = try makeCheckout(hooks: PurseCheckoutHooks(onRedirection: { _ in calls.hit(); return true }))
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy)
        await element.submit().value
        await Task.yield()

        #expect(calls.count == 1)
        #expect(spy.requiresAction == 1)
        guard case .returnedFromRedirect(nil) = try #require(spy.outcomes.first) else {
            Issue.record("expected a return without URL, got \(spy.outcomes)")
            return
        }
    }

    /// SDK-12583 #12, for a merchant who follows redirects itself: after a final answer the
    /// confirmation page is not handed back as a redirect to confirm, and nothing is opened. A
    /// pending answer still hands it back.
    @Test func thePublicRedirectAPIConcludesOnAFinalAnswerBehindTheConfirmationPage() async throws {
        stubValidateBehindConfirmation("SUCCESS")
        let checkout = try makeCheckout()
        try selectCard(checkout)
        let result = try await checkout.submitPayment()
        let presenter = SpyPresenter()

        #expect(checkout.pendingRedirect(for: result) == nil)
        #expect(try await checkout.presentRedirectIfNeeded(for: result, using: presenter) == nil)
        #expect(presenter.presented.isEmpty)
    }

    @Test func thePublicRedirectAPIStillHandsBackTheConfirmationPageForAPendingAnswer() async throws {
        stubValidateBehindConfirmation("WAITING")
        let checkout = try makeCheckout()
        try selectCard(checkout)
        let result = try await checkout.submitPayment()

        #expect(checkout.pendingRedirect(for: result)?.targetURL == Self.confirmationPage)
    }

    @Test func aDismissedRedirectIsACancel() async throws {
        stubValidate(Self.withRedirect)
        let checkout = try makeCheckout()
        let spy = Spy()
        let presenter = SpyPresenter()
        presenter.answer = .canceled

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        guard case .canceled = try #require(spy.outcomes.first) else {
            Issue.record("expected a cancel, got \(spy.outcomes)")
            return
        }
    }

    @Test func thePaymentIdIsReadFromTheWidgetConfirmationJWT() async throws {
        // `{"payment_id":"pay_123"}` as an unpadded base64url JWT payload.
        let payload = Data(#"{"payment_id":"pay_123"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let url = "https://shop.example/return?purse-redirection-data=header.\(payload).signature"
        stubValidate(#"{"global_status":"SUCCESS","results":[],"redirection":{"url":"\#(url)"}}"#)

        let checkout = try makeCheckout()
        let spy = Spy()
        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy)
        await element.submit().value

        #expect(spy.paymentIds == ["pay_123"])
    }

    // MARK: Re-entrancy

    /// Two taps in the same turn: sequential `await`s serialise and would pass against the bug.
    @Test func aDoubleTapPostsValidateOnce() async throws {
        stubValidate(Self.success)
        let checkout = try makeCheckout()
        let spy = Spy()

        let element = checkout.paymentElement(for: try selectCard(checkout), listener: spy)
        let first = element.submit()
        let second = element.submit()
        await first.value
        await second.value

        #expect(StubURLProtocol.paths(host: Self.host).filter { $0.hasSuffix("/validate") }.count == 1)
        #expect(spy.outcomes.count == 1)
    }
}

/// The height rule behind `PaymentElementView.sizeThatFits`. Extracted because a
/// `UIViewRepresentableContext` cannot be built in a test, so the branch is tested on its own.
@Suite
struct PaymentElementSizingTests {

    /// An express row stacking Apple Pay and PayPal needs one height, overriding both intrinsics.
    @Test func anExplicitHeightIsHonoured() {
        #expect(PaymentElementView.explicitHeight(ProposedViewSize(width: 320, height: 48)) == 48)
    }

    /// "Size yourself" in its three spellings: returning 0 or infinity collapses or explodes the row.
    @Test func anUnspecifiedHeightFallsBackToTheIntrinsicOne() {
        #expect(PaymentElementView.explicitHeight(ProposedViewSize(width: 320, height: nil)) == nil)
        #expect(PaymentElementView.explicitHeight(ProposedViewSize(width: 320, height: .infinity)) == nil)
        #expect(PaymentElementView.explicitHeight(ProposedViewSize(width: 320, height: 0)) == nil)
        #expect(PaymentElementView.explicitHeight(.unspecified) == nil)
    }
}
