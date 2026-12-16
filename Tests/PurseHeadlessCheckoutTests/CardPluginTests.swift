import Foundation
import PurseSecureFields
import Testing
import UIKit
@testable import PurseHeadlessCheckout

/// The card plugin's payload shapes. The form itself is exercised by the coordinator; this pins
/// what actually reaches `/validate`, which is where a wrong key silently breaks a payment.
@MainActor
@Suite(.serialized)
struct CardPluginTests {

    private func context(
        amount: Decimal = 100,
        collected: [String: JSONValue] = [:],
        token: PayToken? = nil
    ) throws -> PartnerUIContext {
        let params = try SessionCodec.decode(TestSessions.widgetData())
        return PartnerUIContext(
            partner: .purse,
            method: .creditCard,
            session: params.paymentSession,
            amount: amount,
            api: PaymentAPIClient(
                apiKey: "k", apiRoot: "https://api.example/payment/v1",
                entityId: "e", sessionId: "s", session: StubURLProtocol.session()
            ),
            token: token,
            collected: collected
        )
    }

    /// This suite's own host, so it cannot collide with another suite's stub state.
    private static let host = "api.example"

    private func stubInit(_ body: String = #"{"status":{"state":"SUCCESS"},"step_id":7}"#) {
        StubURLProtocol.reset(host: Self.host)
        StubURLProtocol.set("/init", .ok(body), host: Self.host)
    }

    // MARK: Fresh card

    @Test func freshCardCarriesTheVaultTokenAtTopLevel() async throws {
        stubInit()
        await BrowserData.loadUserAgent()  // the user agent then stays put
        let plugin = CardPlugin(partner: .purse)
        let payload = try await plugin.preValidation(context(collected: [
            CardPlugin.Collected.token: "vault-tok-1",
            CardPlugin.Collected.bin: "411111",
            CardPlugin.Collected.network: "VISA",
        ]))

        // `vault_vendor_token_id` is top level, NOT nested under `card` — the Vault reads it there.
        #expect(payload.paymentData["vault_vendor_token_id"]?.stringValue == "vault-tok-1")
        #expect(payload.paymentData["vault_vendor"]?.stringValue == "purse")
        #expect(payload.paymentData["card"]?["bin"]?.stringValue == "411111")
        #expect(payload.paymentData["card"]?["selected_network"]?.stringValue == "VISA")
        #expect(payload.stepId == nil)
        #expect(payload.partnerData["browser"]?["user_agent"]?.stringValue == BrowserData.userAgent)
    }

    @Test func freshCardWithoutATokenIsRefused() async throws {
        stubInit()
        let plugin = CardPlugin(partner: .purse)

        await #expect(throws: PartnerUIError.self) {
            _ = try await plugin.preValidation(try context())
        }
    }

    /// Omitting absent metadata rather than sending empty strings — the vault rejects blanks.
    @Test func absentCardMetadataIsOmitted() async throws {
        stubInit()
        let plugin = CardPlugin(partner: .purse)
        let payload = try await plugin.preValidation(context(collected: [
            CardPlugin.Collected.token: "vault-tok-1",
        ]))

        #expect(payload.paymentData["card"]?.objectValue?.isEmpty == true)
    }

    // MARK: Saved card

    /// A saved card that pays without a CVV carries its token and no vault tokenization at all.
    @Test func savedCardWithoutCVVNeedsNoVaultToken() async throws {
        stubInit()
        let token = PayToken(value: "tok-saved", expirationDate: "2030-04-30T00:00:00Z",
                             holderName: "A Shopper", selectedNetwork: "VISA", requiresCVV: false)
        let payload = try await CardPlugin(partner: .purse).preValidation(context(token: token))

        #expect(payload.paymentData["token"]?.stringValue == "tok-saved")
        #expect(payload.paymentData["holder"]?.stringValue == "A Shopper")
        #expect(payload.paymentData["card"]?["expiry_date"]?.stringValue == "2030-04-30")
        #expect(payload.paymentData["card"]?["selected_network"]?.stringValue == "VISA")
        #expect(payload.paymentData["vault_vendor_token_id"] == nil)
    }

    /// A saved card that still wants its cryptogram pairs `token` with the CVV-only tokenization —
    /// the same key a fresh card uses, and the Vault pairs the two server-side.
    @Test func savedCardWithCVVPairsTokenAndVaultToken() async throws {
        stubInit()
        let token = PayToken(value: "tok-saved", requiresCVV: true)
        let payload = try await CardPlugin(partner: .purse).preValidation(
            context(collected: [CardPlugin.Collected.token: "cvv-vault-tok"], token: token)
        )

        #expect(payload.paymentData["token"]?.stringValue == "tok-saved")
        #expect(payload.paymentData["vault_vendor_token_id"]?.stringValue == "cvv-vault-tok")
    }

    @Test func savedCardNeedingACVVWithoutOneIsRefused() async throws {
        stubInit()
        let token = PayToken(value: "tok-saved", requiresCVV: true)

        await #expect(throws: PartnerUIError.self) {
            _ = try await CardPlugin(partner: .purse).preValidation(try context(token: token))
        }
    }

    // MARK: validateUI

    @Test func validateUIGatesOnWhatTheFormProduced() async throws {
        let plugin = CardPlugin(partner: .purse)

        #expect(try await !plugin.validateUI(context()))
        #expect(try await plugin.validateUI(context(collected: [CardPlugin.Collected.token: "t"])))
        // A saved card that needs no form is always ready.
        #expect(try await plugin.validateUI(context(token: PayToken(value: "t", requiresCVV: false))))
        // …one that does need a form is not, until it has tokenized.
        #expect(try await !plugin.validateUI(context(token: PayToken(value: "t", requiresCVV: true))))
    }

    // MARK: /init — skipped, as web's `skipInit`, except for cybersource

    private func initCalled() -> Bool {
        StubURLProtocol.paths(host: Self.host).contains { $0.hasSuffix("/init") }
    }

    /// SDK-12557: worldpay refuses this `/init` ("Session data doesn't meet the partner's
    /// requirements"), and web stopped sending it.
    @Test func aVaultCardGoesStraightToValidate() async throws {
        stubInit()
        // On dalenys: worldpay's own 3-D Secure step now sends `/3ds/init` first (ExternalThreeDSTests).
        let payload = try await CardPlugin(partner: .other("dalenys")).preValidation(
            context(collected: [CardPlugin.Collected.token: "t"])
        )
        #expect(!initCalled())
        #expect(payload.stepId == nil)
        #expect(payload.toJSON()["step_id"] == nil)
    }

    /// SDK-12556: dalenys refuses a token payment and 3-D Secure never challenges without it.
    @Test func aSavedCardCarriesBrowserDataWithoutAnInit() async throws {
        stubInit()
        let payload = try await CardPlugin(partner: .other("dalenys")).preValidation(
            context(token: PayToken(value: "saved", requiresCVV: false))
        )
        #expect(!initCalled())
        let browser = try #require(payload.toJSON()["partner_data"]?["browser"])
        #expect(browser["accept_header"]?.stringValue == "text/html")
        #expect(browser["screen_width"] != nil)
    }

    /// Web's `vaultExtras.cybersource.skipInit: false`: its `/3ds/init` fails without one.
    @Test func cybersourceStillInitsWithBrowserData() async throws {
        stubInit()
        let payload = try await CardPlugin(partner: .other("cybersource")).preValidation(
            context(collected: [CardPlugin.Collected.token: "t"])
        )
        #expect(initCalled())
        #expect(payload.stepId == 7)
        let initBody = try #require(StubURLProtocol.body(for: "/init", host: Self.host)?.object)
        #expect(initBody["partner_data"]?["browser"] != nil)
        #expect(payload.partnerData["browser"] != nil)
    }

    /// A refused init must not be mistaken for a usable step id.
    @Test func aRefusedInitThrows() async throws {
        stubInit(#"{"status":{"state":"FAILED","description":"nope"}}"#)

        await #expect(throws: PaymentAPIError.self) {
            _ = try await CardPlugin(partner: .other("cybersource")).preValidation(
                try context(collected: [CardPlugin.Collected.token: "t"])
            )
        }
    }

    /// Partner wording can quote the shopper; the message reaches monitoring, so it carries the state only.
    @Test func aRefusedInitKeepsThePartnersWordingOutOfTheMessage() async throws {
        stubInit(#"{"status":{"state":"ERROR","description":"card of JANE DOE refused"}}"#)
        do {
            _ = try await CardPlugin(partner: .other("cybersource")).preValidation(context(collected: [CardPlugin.Collected.token: "t"]))
            Issue.record("expected a refused init")
        } catch let error as PaymentAPIError {
            #expect(error.message.contains("state=ERROR"))
            #expect(!error.message.contains("JANE DOE"))
        }
    }

    @Test func anInitWithoutAStepIdIsFine() async throws {
        stubInit(#"{"status":{"state":"SUCCESS"}}"#)
        let payload = try await CardPlugin(partner: .other("cybersource")).preValidation(
            context(collected: [CardPlugin.Collected.token: "t"])
        )
        #expect(payload.stepId == nil)
    }

    // MARK: Mode selection

    @Test func modeFollowsTheToken() {
        #expect(CardCoordinator.Mode.of(nil) == .freshCard)
        #expect(CardCoordinator.Mode.of(PayToken(value: "t", requiresCVV: true)) == .tokenCVV)
        #expect(CardCoordinator.Mode.of(PayToken(value: "t", requiresCVV: false)) == .tokenNoCVV)

        #expect(CardCoordinator.Mode.freshCard.rendersForm)
        #expect(CardCoordinator.Mode.tokenCVV.rendersForm)
        #expect(!CardCoordinator.Mode.tokenNoCVV.rendersForm)
    }

    // MARK: Brand vocabulary

    /// Secure Fields says `AMEX` where the Payment API says `AMERICAN_EXPRESS`. A raw-value cast
    /// would tokenize an Amex under the wrong network.
    @Test func brandMappingCrossesTheVocabularies() {
        #expect(CardBrand.americanExpress.secureFieldsBrand == .amex)
        #expect(CardBrand.fromSecureFields(.amex) == .americanExpress)
        #expect(CardBrand.carteBancaire.secureFieldsBrand == .carteBancaire)
        #expect(CardBrand.oney.secureFieldsBrand == .oney)
    }

    /// Brands the vault has no equivalent for are dropped, not guessed at.
    @Test func brandsSecureFieldsCannotExpressAreDropped() {
        #expect(CardBrand.jcb.secureFieldsBrand == nil)
        #expect(CardBrand.discover.secureFieldsBrand == nil)
        #expect(CardBrand.unionPay.secureFieldsBrand == nil)
        #expect(CardBrand.dinersClub.secureFieldsBrand == nil)
    }

    /// Every tier, not a sample: a tenant exists only in its own tier's vault, and a mismatch
    /// surfaces as "no tenant with id was found", which names nothing.
    @Test func everyEnvironmentMapsToItsOwnVaultTier() {
        #expect(PurseEnvironment.production.vaultEnvironment == .production)
        #expect(PurseEnvironment.sandbox.vaultEnvironment == .sandbox)
        #expect(PurseEnvironment.test.vaultEnvironment == .test)
        // Development has no vault of its own.
        #expect(PurseEnvironment.development.vaultEnvironment == .sandbox)
        // And nothing silently lands on production.
        let nonProduction: [PurseEnvironment] = [.sandbox, .development, .test]
        #expect(nonProduction.allSatisfy { $0.vaultEnvironment != .production })
    }

    // MARK: Fulfilment across a tokenization

    /// Records what the coordinator does to the checkout, so the assertion stays on two calls.
    private final class RecordingHost: PluginHost {
        var fulfilled: Bool?
        var collected: [String: JSONValue] = [:]
        let context: PartnerUIContext

        init(context: PartnerUIContext) { self.context = context }

        var environment: PurseEnvironment { .sandbox }
        var redirectionReturnURL: String? { nil }
        func buildContext() -> PartnerUIContext { context }
        func setCollected(_ data: [String: JSONValue]) { collected = data }
        func setAsPrimary() throws {}
        func setFulfilled(_ value: Bool) { fulfilled = value }
        func submitPayment() async throws -> ValidationResult {
            ValidationResult(globalStatus: "SUCCESS", redirection: nil, raw: .object([:]))
        }
    }

    /// Secure Fields reports the form invalid *before* its round trip, so a tokenization that then
    /// succeeds must re-fulfil the item — `submitPayment()` refuses an unfulfilled one outright.
    @Test func aSuccessfulTokenizationLeavesTheItemFulfilled() throws {
        let host = RecordingHost(context: try context())
        // No form, so no live vault is needed; the fulfilment logic is the same for every mode.
        let coordinator = CardCoordinator(
            host: host,
            tenantId: "tenant-1",
            supportedBrands: [.visa],
            token: PayToken(value: "tok", requiresCVV: false)
        )

        // What Secure Fields does as it wipes the buffers at submit.
        coordinator.secureFieldsFormValidityChanged(false)
        #expect(host.fulfilled == false)

        coordinator.apply(
            CardTokenization(vaultFormToken: "vault-1", bin: "411111", lastFourDigits: "1111", selectedNetwork: .visa)
        )

        #expect(host.fulfilled == true)
        #expect(coordinator.isFormValid)
        #expect(host.collected[CardPlugin.Collected.token] == .string("vault-1"))
        #expect(host.collected[CardPlugin.Collected.network] == .string(CardBrand.visa.wireValue))
    }

    // MARK: Delegate relay
    //
    // Called through the existential on purpose: these five methods have default no-op
    // implementations, so a near-miss signature would compile and silently never be called.

    private func coordinator(token: PayToken? = nil) throws -> CardCoordinator {
        CardCoordinator(host: RecordingHost(context: try context()), tenantId: "tenant-1", supportedBrands: [.visa], token: token)
    }

    @Test func aBlurIsRemembered() throws {
        let delegate: any SecureFieldsDelegate = try coordinator(token: PayToken(value: "tok", requiresCVV: false))
        delegate.secureFieldsFocusChanged(field: .cvv, isFocused: true)
        delegate.secureFieldsFocusChanged(field: .cvv, isFocused: false)
        #expect((delegate as! CardCoordinator).fieldStates[.cvv]?.wasBlurred == true)
    }

    @Test func aFailedBinLookupIsSurfacedUntilTheNextDetection() throws {
        let coordinator = try coordinator(token: PayToken(value: "tok", requiresCVV: false))
        let delegate: any SecureFieldsDelegate = coordinator
        delegate.secureFieldsBinLookupFailed(.invalidResponse)
        #expect(coordinator.binLookupFailed)
        delegate.secureFieldsBrandsDetected([.visa])
        #expect(!coordinator.binLookupFailed)
    }

    @Test func contentAndBrandChangesRefreshTheFieldStates() throws {
        for fire in [
            { (d: any SecureFieldsDelegate) in d.secureFieldsContentChanged() },
            { (d: any SecureFieldsDelegate) in d.secureFieldsBrandSelected(.visa) },
        ] {
            let coordinator = try coordinator()
            fire(coordinator)
            #expect(Set(coordinator.fieldStates.keys) == Set(CardField.allCases))
            #expect(coordinator.fieldStates[.cardNumber] == CardFieldState())
        }
    }

    @Test func fieldsCarryStableAccessibilityIdentifiers() throws {
        let views = try coordinator().fieldViews
        #expect(views[1].accessibilityIdentifier == "purse_card_exp_date")
        #expect(views[2].accessibilityIdentifier == "purse_card_cvv")
        #expect(views[3].accessibilityIdentifier == "purse_card_holder_name")
    }

    /// `cardNumber` is Secure Fields' `pan` — a name cast would not compile, but a wrong arm would.
    @Test func fieldNamesMapBothWays() {
        #expect(CardField(SecureField.pan) == .cardNumber)
        for field in [SecureField.pan, .expDate, .cvv, .holderName] {
            #expect(CardField(field)?.secureField == field)
        }
    }

    /// SDK-12564 #4b: a long message takes a second line instead of shrinking to 60 %. The French
    /// holder-name error is the longest one.
    @Test func anErrorAppearingWrapsAndGrowsTheForm() throws {
        let coordinator = CardCoordinator(
            host: RecordingHost(context: try context()), tenantId: "tenant-1", supportedBrands: [.visa],
            options: PluginOptions(locale: "fr-FR")
        )
        let form = CardFormView(coordinator: coordinator)
        func height() -> CGFloat {
            form.systemLayoutSizeFitting(
                CGSize(width: 200, height: 0),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
            ).height
        }
        let before = height()
        (coordinator as any SecureFieldsDelegate).secureFieldsFocusChanged(field: .holderName, isFocused: false)
        #expect(coordinator.errorMessage(for: .holderName) == "Entrez le nom du titulaire comme il apparaît sur la carte.")
        #expect(height() > before)
    }

    /// SDK-12564 #14: a host can default a missing state the way the SDK does.
    @Test func aFieldStateCanBeBuiltFromOutside() {
        let state = CardFieldState()
        #expect(!state.isValid && !state.isFocused && !state.hasContent && !state.wasBlurred)
    }

    /// SDK-12564 #16: one field is erased, the others keep their text.
    @Test func clearFieldErasesOnlyThatField() throws {
        let coordinator = try coordinator()
        func textField(_ field: CardField) throws -> UITextField {
            let index = try #require(coordinator.fields.firstIndex(of: field))
            return try #require(Self.firstTextField(in: coordinator.fieldViews[index]))
        }
        for field in [CardField.holderName, .expDate] {
            let input = try textField(field)
            input.text = field == .holderName ? "JANE DOE" : "12/30"
        }
        // What typing fires; `sendActions` delivers nothing without an app to route through.
        (coordinator as any SecureFieldsDelegate).secureFieldsContentChanged()
        #expect(coordinator.fieldStates[.holderName]?.hasContent == true)

        coordinator.clearField(.holderName)

        #expect(coordinator.fieldStates[.holderName]?.hasContent == false)
        #expect(coordinator.fieldStates[.expDate]?.hasContent == true)
    }

    /// SDK-12750: `SecurePANContainer` paints itself `.secondarySystemBackground`, so the card-number
    /// box stayed grey under a merchant colour while the three boxes the SDK builds took it.
    @Test func theThemeBackgroundPaintsAllFourBoxes() throws {
        let amber = UIColor(red: 1, green: 0xf3 / 255, blue: 0xc4 / 255, alpha: 1)
        let coordinator = CardCoordinator(
            host: RecordingHost(context: try context()), tenantId: "tenant-1", supportedBrands: [.visa],
            options: PluginOptions(theme: PurseTheme(input: .init(backgroundColor: amber)))
        )
        let boxes = Self.boxes(in: CardFormView(coordinator: coordinator))

        #expect(boxes.count == 4)
        #expect(boxes.first is SecurePANContainer)
        for box in boxes { #expect(box.backgroundColor == amber) }
    }

    /// The box follows the field's state, or the colour Secure Fields paints the field in shows as a
    /// rectangle inside it.
    @Test func theBoxFollowsTheFieldState() throws {
        let coordinator = CardCoordinator(
            host: RecordingHost(context: try context()), tenantId: "tenant-1", supportedBrands: [.visa],
            options: PluginOptions(theme: PurseTheme(input: .init(backgroundColor: .white), inputInvalid: .init(backgroundColor: .red)))
        )
        let form = CardFormView(coordinator: coordinator)
        let index = try #require(coordinator.fields.firstIndex(of: .holderName))
        let box = Self.boxes(in: form)[index]
        #expect(box.backgroundColor == .white)

        // Content with no validity callback behind it: Secure Fields counts that as invalid.
        try #require(Self.firstTextField(in: coordinator.fieldViews[index])).text = "J"
        (coordinator as any SecureFieldsDelegate).secureFieldsContentChanged()

        #expect(coordinator.fieldStates[.holderName] == CardFieldState(hasContent: true))
        #expect(box.backgroundColor == .red)
    }

    /// The same order `SecureFieldsStyle.stateStyle` applies to the field inside the box.
    @Test func theFillResolvesStatesInSecureFieldsOrder() {
        let theme = PurseTheme(
            input: .init(backgroundColor: .white),
            inputFocus: .init(backgroundColor: .blue),
            inputInvalid: .init(backgroundColor: .red),
            inputValid: .init(backgroundColor: .green)
        ).resolve()

        #expect(CardModule.fill(theme, for: CardFieldState()) == .white)
        #expect(CardModule.fill(theme, for: CardFieldState(isValid: true)) == .white)
        #expect(CardModule.fill(theme, for: CardFieldState(hasContent: true)) == .red)
        #expect(CardModule.fill(theme, for: CardFieldState(isValid: true, hasContent: true)) == .green)
        #expect(CardModule.fill(theme, for: CardFieldState(isFocused: true, hasContent: true)) == .blue)
    }

    /// The default theme's `.clear` is "paint nothing" for the field, not a colour for the box.
    @Test func aClearBackgroundFallsBackToTheSystemGrey() {
        let theme = PurseTheme.default.resolve()
        #expect(CardModule.fill(theme, for: CardFieldState()) == .secondarySystemBackground)
        #expect(CardModule.fill(theme, for: CardFieldState(isFocused: true)) == .secondarySystemBackground)
    }

    /// Each field's box: the middle row of its label / box / message column.
    private static func boxes(in form: CardFormView) -> [UIView] {
        form.arrangedSubviews.compactMap { ($0 as? UIStackView)?.arrangedSubviews[1] }
    }

    private static func firstTextField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField { return field }
        return view.subviews.lazy.compactMap(firstTextField).first
    }
}
