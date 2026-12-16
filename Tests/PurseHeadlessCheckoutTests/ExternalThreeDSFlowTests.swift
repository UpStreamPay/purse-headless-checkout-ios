import Foundation
import Testing
import UIKit
@testable import PurseHeadlessCheckout

/// A card PSP's 3-D Secure step past `/validate` (SDK-12710), as the element and the public
/// redirect API run it: the step, then `redirection.url` — and the attempt ends as
/// `.returnedFromRedirect`, since `/validate`'s answer predates the authentication.
@MainActor
@Suite(.serialized)
struct ExternalThreeDSFlowTests {

    private static let host = "api.threeds-flow.example"
    private static let confirmationPage =
        "https://api.purse-test.com/payment/v2/client-sessions/session-threeds/redirection"

    private struct StubPlugin: PartnerUIPlugin {
        let partner: Partner
        let method: PaymentMethod
        func preValidation(_ context: PartnerUIContext) async throws -> ValidateItemPayload {
            ItemPayload(partner: partner, method: method, amount: context.amount)
        }
    }

    private struct StubModule: PartnerModule {
        let id = "test.threeds"
        @MainActor func register(into registry: PluginRegistry) {
            registry.registerVault(vendor: .purse) { StubPlugin(partner: $0.partner, method: $0.method) }
        }
        @MainActor func renders(_ plugin: any PartnerUIPlugin) -> Bool { plugin is StubPlugin }
        @MainActor func surface(for plugin: any PartnerUIPlugin, request: SurfaceRequest) -> PaymentSurface? {
            .headless(prepare: { request.listener.onReady(true) }, submit: { await request.captureNow() })
        }
    }

    private final class Spy: PaymentElementListener {
        var outcomes: [PaymentOutcome] = []
        var requiresAction = 0
        func onOutcome(_ outcome: PaymentOutcome) { outcomes.append(outcome) }
        func onRequiresAction() { requiresAction += 1 }
    }

    private final class SpyPresenter: RedirectPresenter {
        var presented: [RedirectAction] = []
        var answer: RedirectOutcome = .returned(url: nil)
        func present(_ action: RedirectAction) async throws -> RedirectOutcome {
            presented.append(action)
            return answer
        }
    }

    /// A payzen card in the Purse vault, on a session whose 3-D Secure is `vendor`'s.
    private func makeCheckout(
        vendor: String = "PARTNER",
        hooks: PurseCheckoutHooks? = nil
    ) throws -> (PurseHeadlessCheckout, [ThreeDSChallenge]) {
        let card = try #require(TestSessions.cardProtocol()["purse"])
        let registry = PluginRegistry()
        registry.reset()
        registry.install(StubModule())
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                apiURL: "https://\(Self.host)/payment/v1",
                paymentSession: TestSessions.paymentSession(id: "session-threeds", amount: 100, protocols: ["payzen": card]),
                threeDSSettings: ["vendor": vendor]
            ),
            hooks: hooks,
            registry: registry,
            urlSession: StubURLProtocol.session()
        )
        return (checkout, [])
    }

    private func select(_ checkout: PurseHeadlessCheckout) throws -> PaymentItem {
        let item = try #require(checkout.paymentMethods.first { $0.id == "payzen-creditcard" })
        guard case let .primaryMethod(method) = item else { throw CancellationError() }
        try checkout.setPrimary(method)
        return item
    }

    private func stubValidate(logs: String = #"{"publicKey":"pk","authenticationUrl":"https://api.payzen.eu/auth/abc"}"#) {
        StubURLProtocol.reset(host: Self.host)
        StubURLProtocol.set("/validate", .ok(#"""
        {"global_status":"SUCCESS","redirection":{"url":"\#(Self.confirmationPage)"},
         "results":[{"partner":"payzen","method":"creditcard","plugin_result":{"logs":\#(logs)}}]}
        """#), host: Self.host)
    }

    @Test(arguments: [RedirectOutcome.returned(url: URL(string: "https://merchant.example/back?purse-redirection-data=x")), .canceled])
    func aLyraChallengeRunsThenTheRedirectionAndTheAttemptIsAReturn(_ answer: RedirectOutcome) async throws {
        stubValidate()
        let (checkout, _) = try makeCheckout()
        var challenges: [ThreeDSChallenge] = []
        checkout.runThreeDSChallenge = { challenge, _ in challenges.append(challenge); return .completed }
        let spy = Spy()
        let presenter = SpyPresenter()
        presenter.answer = answer

        let element = checkout.paymentElement(for: try select(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        guard case let .lyra(_, publicKey, operationURL, nextURL) = try #require(challenges.first) else {
            Issue.record("expected the Lyra challenge"); return
        }
        #expect(publicKey == "pk")
        #expect(operationURL == "https://api.payzen.eu/auth/abc")
        #expect(nextURL == Self.confirmationPage)
        #expect(presenter.presented.map(\.targetURL) == [Self.confirmationPage], "followed after the step")
        #expect(spy.requiresAction == 1)
        guard case let .returnedFromRedirect(url) = try #require(spy.outcomes.first), spy.outcomes.count == 1 else {
            Issue.record("past a PSP step the attempt is a return, never completed or canceled — got \(spy.outcomes)"); return
        }
        if case let .returned(expected) = answer { #expect(url == expected) } else { #expect(url == nil) }
    }

    @Test func withoutAnAuthenticationUrlOrUnderPurse3DSTheConfirmationPageConcludesAsBefore() async throws {
        for (logs, vendor) in [("{}", "PARTNER"), (#"{"authenticationUrl":"https://api.payzen.eu/auth"}"#, "NETCETERA")] {
            stubValidate(logs: logs)
            let (checkout, _) = try makeCheckout(vendor: vendor)
            var stepped = false
            checkout.runThreeDSChallenge = { _, _ in stepped = true; return .completed }
            let spy = Spy()
            let element = checkout.paymentElement(for: try select(checkout), listener: spy, redirect: SpyPresenter())
            await element.submit().value

            #expect(!stepped)
            guard case .completed = try #require(spy.outcomes.first) else {
                Issue.record("no step: the final answer behind the confirmation page completes — got \(spy.outcomes)"); return
            }
        }
    }

    @Test func thePublicRedirectAPIRunsTheStepAndHandsBackTheRedirection() async throws {
        stubValidate()
        let (checkout, _) = try makeCheckout()
        _ = try select(checkout)
        var stepped = 0
        checkout.runThreeDSChallenge = { _, _ in stepped += 1; return .abandoned }
        let result = try await checkout.submitPayment()

        #expect(checkout.pendingRedirect(for: result)?.targetURL == Self.confirmationPage,
                "a step is still to run: not a settled answer")
        let presenter = SpyPresenter()
        presenter.answer = .canceled
        let outcome = try await checkout.presentRedirectIfNeeded(for: result, using: presenter)

        #expect(stepped == 1)
        #expect(presenter.presented.map(\.targetURL) == [Self.confirmationPage])
        #expect(outcome == .returned(url: nil), "closing the page past the step is a return, not a cancel")
    }

    private struct HookError: Error {}

    private actor Offered {
        var urls: [String] = []
        func add(_ url: String) { urls.append(url) }
    }

    /// The `onRedirection` hook taking the redirection over, or throwing on it, does not make the
    /// answer a verdict past a step: the attempt is still a return, as on Android (SDK-12826 merge).
    @Test(arguments: [true, false])
    func pastAStepTheHookTakingOverOrThrowingIsStillAReturn(_ takes: Bool) async throws {
        stubValidate()
        let hooks = PurseCheckoutHooks(onRedirection: { _ in if takes { return true }; throw HookError() })
        let (checkout, _) = try makeCheckout(hooks: hooks)
        checkout.runThreeDSChallenge = { _, _ in .completed }
        let spy = Spy()
        let presenter = SpyPresenter()

        let element = checkout.paymentElement(for: try select(checkout), listener: spy, redirect: presenter)
        await element.submit().value

        #expect(presenter.presented.isEmpty, "the hook took it, or threw: the SDK opens nothing")
        guard case let .returnedFromRedirect(url) = try #require(spy.outcomes.first), spy.outcomes.count == 1 else {
            Issue.record("past a PSP step the attempt is a return — got \(spy.outcomes)"); return
        }
        #expect(url == nil)
    }

    /// No presenter: the step still runs first (its sheet from the key window's top-most view
    /// controller), then the hook is offered the redirection, and the SUCCESS answer is not
    /// reported as `.completed` — the payment is not settled.
    @Test func withoutAPresenterTheStepRunsThenTheHookIsOfferedTheRedirection() async throws {
        stubValidate()
        let offered = Offered()
        let hooks = PurseCheckoutHooks(onRedirection: { await offered.add($0.targetURL ?? ""); return true })
        let (checkout, _) = try makeCheckout(hooks: hooks)
        var stepPresenters: [(any RedirectPresenter)?] = []
        checkout.runThreeDSChallenge = { _, presenter in
            stepPresenters.append(presenter)
            await offered.add("step")
            return .completed
        }
        let spy = Spy()

        let element = checkout.paymentElement(for: try select(checkout), listener: spy, redirect: nil)
        await element.submit().value

        #expect(stepPresenters.count == 1 && stepPresenters.first.map { $0 == nil } == true)
        #expect(await offered.urls == ["step", Self.confirmationPage], "the step, then the hook")
        #expect(spy.requiresAction == 1)
        guard case let .returnedFromRedirect(url) = try #require(spy.outcomes.first), spy.outcomes.count == 1 else {
            Issue.record("expected a return — got \(spy.outcomes)"); return
        }
        #expect(url == nil)
    }

    /// With a presenter, a hook that declines is still offered the redirection after the step, not
    /// before it — and then the SDK presents it.
    @Test func theHookIsOfferedTheRedirectionAfterTheStep() async throws {
        stubValidate()
        let offered = Offered()
        let hooks = PurseCheckoutHooks(onRedirection: { await offered.add($0.targetURL ?? ""); return false })
        let (checkout, _) = try makeCheckout(hooks: hooks)
        checkout.runThreeDSChallenge = { _, _ in await offered.add("step"); return .completed }
        let presenter = SpyPresenter()

        let element = checkout.paymentElement(for: try select(checkout), listener: Spy(), redirect: presenter)
        await element.submit().value

        #expect(await offered.urls == ["step", Self.confirmationPage])
        #expect(presenter.presented.map(\.targetURL) == [Self.confirmationPage])
    }

    // MARK: The challenge sheet never leaves its caller waiting

    private static let lyra = ThreeDSChallenge.lyra(
        scriptURL: "https://static.payzen.eu/static/js/authenticate-client/V1.0/kr-authenticate.umd.js",
        publicKey: "pk", operationURL: "https://api.payzen.eu/auth", nextURL: confirmationPage
    )

    private final class HostingPresenter: RedirectPresenter, ThreeDSChallengeHosting {
        let host: UIViewController?
        init(host: UIViewController?) { self.host = host }
        func present(_ action: RedirectAction) async throws -> RedirectOutcome { .returned(url: nil) }
        func threeDSChallengeHost() -> UIViewController? { host }
    }

    @Test func aChallengeWhoseURLMayNotBePostedToEndsAtOnceWithoutASheet() async {
        let host = UIViewController()
        let ending = await ThreeDSChallengeViewController.run(
            .frame(url: "http://acs.example/creq", fields: [:], end: .axepta, timeout: .seconds(45), nextURL: ""),
            from: HostingPresenter(host: host)
        )
        #expect(ending == .error)
        #expect(host.presentedViewController == nil)
    }

    /// `present` from a view controller outside any window does nothing, silently: the caller
    /// must not wait on a sheet that never shows.
    @Test func aHostThatCannotPresentEndsAtOnce() async {
        let ending = await ThreeDSChallengeViewController.run(Self.lyra, from: HostingPresenter(host: UIViewController()))
        #expect(ending == .error)
    }

    @Test func aCancelledTaskShowsNothing() async {
        let host = UIViewController()
        let task = Task { @MainActor in
            await ThreeDSChallengeViewController.run(Self.lyra, from: HostingPresenter(host: host))
        }
        task.cancel()
        #expect(await task.value == .abandoned)
        #expect(host.presentedViewController == nil)
    }
}
