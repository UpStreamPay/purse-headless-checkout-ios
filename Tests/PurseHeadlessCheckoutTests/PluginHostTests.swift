import Combine
import Foundation
import Testing
@testable import PurseHeadlessCheckout

/// `PurseHeadlessCheckout.host(for:)` — the concrete `PluginHost` every coordinator is built
/// against.
@MainActor
@Suite(.serialized)
struct PluginHostTests {

    private actor RecordingPlugin: PartnerUIPlugin {
        nonisolated let partner: Partner
        nonisolated let method: PaymentMethod
        private(set) var sessionSetCount = 0

        init(partner: Partner, method: PaymentMethod) {
            self.partner = partner
            self.method = method
        }

        func onSessionSet(_ context: PartnerUIContext) async throws {
            sessionSetCount += 1
        }

        nonisolated func preValidation(_ context: PartnerUIContext) async throws -> ValidateItemPayload {
            ItemPayload(partner: partner, method: method, amount: context.amount)
        }
    }

    private func checkoutAndPlugin(redirection: String? = "https://merchant.example/return") throws
        -> (PurseHeadlessCheckout, RecordingPlugin) {
        let plugin = RecordingPlugin(partner: .purse, method: .creditCard)
        let registry = PluginRegistry()
        registry.registerVault(vendor: .purse) { _ in plugin }
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                paymentSession: TestSessions.paymentSession(
                    amount: 100,
                    extra: redirection.map { ["redirection": $0] } ?? [:]
                )
            ),
            registry: registry,
            urlSession: StubURLProtocol.session()
        )
        return (checkout, plugin)
    }

    private func primaryMethod(_ checkout: PurseHeadlessCheckout) throws -> PrimaryMethod {
        try #require(checkout.paymentMethods.compactMap {
            if case let .primaryMethod(method) = $0 { return method }
            return nil
        }.first)
    }

    @Test func buildsAContextForTheSelectedItemAndExposesTheRedirectReturnURL() throws {
        let (checkout, _) = try checkoutAndPlugin()
        let method = try primaryMethod(checkout)

        let host = try checkout.host(for: method)

        #expect(host.environment == .sandbox)
        #expect(host.redirectionReturnURL == "https://merchant.example/return")

        let context = host.buildContext()
        #expect(context.partner == method.partner)
        #expect(context.method == method.method)
        #expect(context.amount == checkout.remainingAmountToPay)
        #expect(context.register == false)
        #expect(context.token == nil)
        #expect(context.collected.isEmpty)
    }

    @Test func setCollectedAndSetFulfilledMutateTheUnderlyingCheckout() throws {
        let (checkout, _) = try checkoutAndPlugin()
        let method = try primaryMethod(checkout)
        let host = try checkout.host(for: method)
        try host.setAsPrimary()

        host.setCollected(["step": .string("abc")])
        #expect(host.buildContext().collected["step"] == .string("abc"))

        host.setFulfilled(false)
        #expect(checkout.unfulfilledItemId == method.id)
        host.setFulfilled(true)
        #expect(checkout.unfulfilledItemId == nil)
    }

    @Test func setAsPrimaryCommitsAFreshMethodToTheSplit() throws {
        let (checkout, _) = try checkoutAndPlugin()
        let method = try primaryMethod(checkout)
        let host = try checkout.host(for: method)

        try host.setAsPrimary()

        #expect(checkout.amountSplit.contains { $0.source.id == method.id })
    }

    /// The CVV gate is armed before the split is republished: `amountSplit` never lists the token
    /// for one publication and then drops it (SDK-12583 #30).
    @Test func aCVVTokenNeverFlickersIntoTheSplit() throws {
        let token: [String: Any] = ["id": "tok-1", "value": "v1", "description": ["masked_pan": "•••• 1111"]]
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                paymentSession: TestSessions.paymentSession(
                    amount: 100, protocols: TestSessions.cardProtocol(integratedTokens: [token])
                )
            ),
            urlSession: StubURLProtocol.session()
        )
        let savedToken = try #require(checkout.paymentTokens.first)
        #expect(savedToken.requiresCVV)
        var published: [[String]] = []
        let subscription = checkout.$amountSplit.dropFirst().sink { published.append($0.map(\.source.id)) }
        defer { subscription.cancel() }

        try checkout.setPrimaryToken(savedToken)

        #expect(!published.contains { $0.contains(savedToken.id) })
        #expect(!checkout.isPaymentFulfilled)
    }

    @Test func setAsPrimaryCommitsASavedToken() throws {
        let token: [String: Any] = ["id": "tok-1", "value": "v1", "description": ["masked_pan": "•••• 1111"]]
        let registry = PluginRegistry()
        registry.registerVault(vendor: .purse) { RecordingPlugin(partner: $0.partner, method: $0.method) }
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                paymentSession: TestSessions.paymentSession(
                    amount: 100,
                    protocols: TestSessions.cardProtocol(integratedTokens: [token])
                )
            ),
            registry: registry,
            urlSession: StubURLProtocol.session()
        )
        let savedToken = try #require(checkout.paymentTokens.first)
        let host = try checkout.host(for: savedToken)

        try host.setAsPrimary()
        // SDK-12583 #30: a token wanting its CVV is engaged but stays out of the split until its
        // CVV form reports complete.
        #expect(savedToken.requiresCVV)
        #expect(!checkout.amountSplit.contains { $0.source.id == savedToken.id })
        host.setFulfilled(true)

        #expect(checkout.amountSplit.contains { $0.source.id == savedToken.id })
        #expect(host.buildContext().token?.value == "v1")
    }

    @Test func givesThePluginOnSessionSetExactlyOnceEvenAcrossRepeatedHostRequests() async throws {
        let (checkout, plugin) = try checkoutAndPlugin()
        let method = try primaryMethod(checkout)

        _ = try checkout.host(for: method)
        await checkout.pendingSessionSet[method.id]?.value
        _ = try checkout.host(for: method)
        await checkout.pendingSessionSet[method.id]?.value

        #expect(await plugin.sessionSetCount == 1)
    }

    /// A survivor's configuration is unchanged by definition, so there is nothing to refresh.
    @Test func rearmsTrackingForAnIdADroppedItemOnceHeld() async throws {
        let (checkout, plugin) = try checkoutAndPlugin()
        let method = try primaryMethod(checkout)
        _ = try checkout.host(for: method)
        await checkout.pendingSessionSet[method.id]?.value
        #expect(await plugin.sessionSetCount == 1)

        // A different `labels` set is a different configuration under the same id, not a survivor.
        try checkout.setSession(TestSessions.widgetData(
            paymentSession: TestSessions.paymentSession(
                id: "session-2",
                amount: 100,
                protocols: TestSessions.cardProtocol(labels: ["different"])
            )
        ))
        let newMethod = try primaryMethod(checkout)
        #expect(newMethod.id == method.id)

        _ = try checkout.host(for: newMethod)
        await checkout.pendingSessionSet[newMethod.id]?.value
        #expect(await plugin.sessionSetCount == 2)
    }

    @Test func throwsCheckoutTornDownAfterTeardown() throws {
        let (checkout, _) = try checkoutAndPlugin()
        let method = try primaryMethod(checkout)
        checkout.teardown()

        do {
            _ = try checkout.host(for: method)
            Issue.record("expected host(for:) to be refused after teardown")
        } catch let error as PurseCheckoutError {
            #expect(error.code == .checkoutTornDown)
        }
    }

    @Test func submitPaymentForwardsToTheCheckoutsOwnSubmit() async throws {
        let (checkout, _) = try checkoutAndPlugin()
        let method = try primaryMethod(checkout)
        let host = try checkout.host(for: method)

        // The same refusal `checkout.submitPayment()` gives: the host forwards, never reimplements.
        do {
            _ = try await host.submitPayment()
            Issue.record("expected submitPayment to be refused")
        } catch is PurseCheckoutError {
            // Any PurseCheckoutError proves the call reached the real submit path.
        }
    }
}

/// A merchant's locale, theme and card-form texts reaching the plugins the checkout builds.
///
/// They did not: `pluginContext` omitted `options:` and every plugin saw `PluginOptions()`, so a
/// configured `PurseTheme` could never reach the card form. Android threads its `options` through
/// the same seam.
@MainActor
@Suite
struct PluginOptionsTests {

    private struct OptionsSpy: PartnerUIPlugin {
        let partner: Partner
        let method: PaymentMethod
        let seen: Box

        final class Box: @unchecked Sendable {
            var options: PluginOptions?
        }

        func preValidation(_ context: PartnerUIContext) async throws -> ValidateItemPayload {
            seen.options = context.options
            return ItemPayload(partner: partner, method: method, amount: context.amount)
        }
    }

    @Test func theCheckoutHandsItsOptionsToEveryPlugin() throws {
        let box = OptionsSpy.Box()
        let registry = PluginRegistry()
        registry.registerVault(vendor: .purse) {
            OptionsSpy(partner: $0.partner, method: $0.method, seen: box)
        }
        let options = PluginOptions(locale: "fr-FR", theme: PurseTheme())
        let checkout = try PurseHeadlessCheckout(
            widgetData: TestSessions.widgetData(
                paymentSession: TestSessions.paymentSession(id: "plugin-options-session", amount: 100)
            ),
            registry: registry,
            options: options
        )

        #expect(checkout.options.locale == "fr-FR")

        let method = try #require(checkout.paymentMethods.compactMap { item -> PrimaryMethod? in
            if case let .primaryMethod(method) = item { return method }
            return nil
        }.first)
        let host = try checkout.host(for: method)
        #expect(host.buildContext().options.locale == "fr-FR")
        #expect(host.buildContext().options.theme != nil)
    }
}
