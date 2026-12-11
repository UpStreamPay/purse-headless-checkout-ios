// Web: packages/partner-ui/src/plugins/vaults/purse/creditcard + generics/hostedfields
// Same: token from the vault into /validate with `partner_data.browser`; saved token + CVV-only token side by side; no /init (`skipInit`) except for cybersource (`vaultExtras.skipInit: false`); the PSP's `external3DS.preValidate` (`/3ds/init` + device-data collection, `utils.ts` `handleExternal3ds`) on a session without Purse 3DS.
// Differs: cybersource's /init runs inside `preValidation`, not at `onSessionSet` (nothing about rendering depends on it — Secure Fields tokenizes independently); a skipped /init omits `step_id` where web sends `null`, as Android does.

import Combine
import Foundation
import PurseSecureFields
import UIKit

/// The protocol half of the `purse`-vendor card plugin. The form and tokenization live in
/// ``CardCoordinator``.
public struct CardPlugin: PartnerUIPlugin {

    /// Keys ``CardCoordinator`` uses when handing its result back to the checkout.
    public enum Collected {
        public static let token = "cardVaultToken"
        public static let bin = "cardBin"
        public static let network = "selected_network"
    }

    static let vaultVendor = "purse"

    /// Web's `vaultExtras` with `skipInit: false`: cybersource's `/init` flags the transaction as
    /// vault mode. Every other PSP takes `/validate` with no `/init` — worldpay refuses one.
    static let partnersRequiringInit: Set<String> = ["cybersource"]

    public let partner: Partner
    public let method: PaymentMethod = .creditCard
    /// Where a PSP's device-data collection runs; a fake in tests.
    private let makeRunner: @MainActor @Sendable () -> (any ThreeDSRunner)?

    public init(partner: Partner) {
        self.init(partner: partner, makeRunner: { WebKitThreeDSRunner() })
    }

    init(partner: Partner, makeRunner: @escaping @MainActor @Sendable () -> (any ThreeDSRunner)?) {
        self.partner = partner
        self.makeRunner = makeRunner
    }

    /// The headless half of web's `validateUi`. The coordinator refuses to tokenize an invalid
    /// form, so a vault token is proof enough.
    public func validateUI(_ context: PartnerUIContext) async throws -> Bool {
        if let token = context.token, !token.requiresCVV { return true }
        return context.collected[Collected.token]?.stringValue != nil
    }

    public func preValidation(_ context: PartnerUIContext) async throws -> ValidateItemPayload {
        let partnerData: [String: JSONValue] = [
            "browser": .object(await BrowserData.make(locale: context.options.locale)),
        ]
        var stepId: Int?
        if Self.partnersRequiringInit.contains(partner.wireValue) {
            let initResponse = try await context.api.initPayment([
                "partner": .string(partner.wireValue),
                "method": .string(method.wireValue),
                "amount": .number(context.amount.description),
                "partner_data": .object(partnerData),
                "payment_data": .object(initPaymentData(context.token)),
                "payment_preferences": .object([:]),
            ])
            stepId = try parseInit(initResponse)
        }

        if let token = context.token {
            var paymentData = token.patch()
            paymentData["vault_vendor"] = .string(Self.vaultVendor)

            if token.requiresCVV {
                guard let cvvVaultToken = context.collected[Collected.token]?.stringValue else {
                    throw PartnerUIError(
                        "CVV vault token missing — collect the CVV with Secure Fields before submitting"
                    )
                }
                paymentData["vault_vendor_token_id"] = .string(cvvVaultToken)
            }

            let item = ItemPayload(
                partner: partner,
                method: method,
                amount: context.amount,
                stepId: stepId,
                paymentData: paymentData,
                partnerData: partnerData
            )
            return try await withExternal3DS(item, context: context, hasVaultToken: token.requiresCVV)
        }

        guard let vaultVendorTokenId = context.collected[Collected.token]?.stringValue else {
            throw PartnerUIError("card vault token missing — tokenize with Secure Fields before submitting")
        }

        // `vault_vendor_token_id` is top-level, **not** nested under `card`; `card` carries only the
        // non-sensitive metadata the vault echoed back.
        var card: [String: JSONValue] = [:]
        if let bin = context.collected[Collected.bin]?.stringValue?.nonBlank {
            card["bin"] = .string(bin)
        }
        if let network = context.collected[Collected.network]?.stringValue?.nonBlank {
            card["selected_network"] = .string(network)
        }

        let item = ItemPayload(
            partner: partner,
            method: method,
            amount: context.amount,
            stepId: stepId,
            paymentData: [
                "card": .object(card),
                "vault_vendor_token_id": .string(vaultVendorTokenId),
                "vault_vendor": .string(Self.vaultVendor),
            ],
            partnerData: partnerData
        )
        return try await withExternal3DS(item, context: context, hasVaultToken: true)
    }

    /// Web's `handleExternal3ds` with the PSP's `vaultExtras` (SDK-12710), for an item carrying a
    /// fresh vault token (`hasVaultToken`): when the PSP has a device-data collection and the
    /// session leaves 3-D Secure to the PSP (not Purse, see ``ThreeDSSettings/isPurseHosted``),
    /// `POST /3ds/init` with the item, run the PSP's collection, then send `/validate` with its
    /// result as `partner_data.session` and without `vault_vendor_token_id` — `/3ds/init` already
    /// took the token. Without the call, payline refuses the payment (`BAD_REQUEST`) and worldpay
    /// declines it (SDK-12584).
    ///
    /// `/3ds/init` gets the item without a step, as on web (cybersource answers 400 to one); a
    /// `/validate` that names a step then names `/3ds/init`'s, since naming `/init`'s answers 412.
    /// A failed `/3ds/init` fails the attempt before `/validate`. A collection that finds nothing —
    /// no frame, a timeout, no message — still sends `/validate`, with `session: null`.
    private func withExternal3DS(_ item: ItemPayload, context: PartnerUIContext, hasVaultToken: Bool) async throws -> ItemPayload {
        guard hasVaultToken, context.session.threeDSSettings?.isPurseHosted != true,
              let fingerprint = External3DSRegistry.forMethod(partner: partner.wireValue, method: method.wireValue)?.fingerprint
        else { return item }

        var body = item.toJSON().objectValue ?? [:]
        body["step_id"] = nil
        let initResult = try await context.api.init3DS(body)
        let session = await Self.collect(fingerprint, initResult: initResult, makeRunner: makeRunner)

        var paymentData = item.paymentData
        paymentData["vault_vendor_token_id"] = nil
        var partnerData = item.partnerData
        partnerData["session"] = session.map(JSONValue.string) ?? .null
        return ItemPayload(
            partner: item.partner,
            method: item.method,
            amount: item.amount,
            stepId: item.stepId.map { initResult.stepId ?? $0 },
            paymentData: paymentData,
            partnerData: partnerData,
            order: item.order,
            paymentPreferences: item.paymentPreferences
        )
    }

    @MainActor
    private static func collect(
        _ fingerprint: Fingerprint,
        initResult: Init3DSResult,
        makeRunner: @MainActor @Sendable () -> (any ThreeDSRunner)?
    ) async -> String? {
        await fingerprint.collect(initResult, runner: makeRunner())
    }

    /// Web's hosted-fields `/init` `payment_data`: the vault vendor, and a saved card's token.
    private func initPaymentData(_ token: PayToken?) -> [String: JSONValue] {
        var paymentData: [String: JSONValue] = ["vault_vendor": .string(Self.vaultVendor)]
        if let token { paymentData["token"] = .string(token.value) }
        return paymentData
    }

    /// `/init`'s `step_id`, or a throw when the init was refused.
    private func parseInit(_ response: JSONValue) throws -> Int? {
        let status = response["status"]
        if let state = status?["state"]?.stringValue, !state.isEmpty, state != "SUCCESS" {
            throw PaymentAPIError(
                "creditcard init not successful (state=\(state))",
                path: "/init"
            )
        }
        return response["step_id"]?.intValue
    }
}

/// Built in — a merchant never installs this one.
struct CardModule: PartnerModule {
    let id = "purse.card"

    @MainActor func register(into registry: PluginRegistry) {
        registry.registerVault(vendor: .purse) { CardPlugin(partner: $0.partner) }
    }

    @MainActor func renders(_ plugin: any PartnerUIPlugin) -> Bool { plugin is CardPlugin }

    @MainActor func surface(for plugin: any PartnerUIPlugin, request: SurfaceRequest) -> PaymentSurface? {
        let context = request.host.buildContext()
        let coordinator = CardCoordinator(
            host: request.host,
            tenantId: context.vaultTenantId ?? "",
            supportedBrands: context.configuration?.vault?.supportedBrands ?? [],
            token: context.token,
            options: context.options
        )
        let listener = request.listener
        let observer = CardReadinessObserver(coordinator: coordinator, listener: listener)

        return PaymentSurface(
            hasUI: coordinator.mode.rendersForm,
            selfSubmitting: false,
            makeView: {
                guard coordinator.mode.rendersForm else { return nil }
                return CardFormView(coordinator: coordinator)
            },
            prepare: { observer.start() },
            submit: {
                do {
                    _ = try await coordinator.submit()
                } catch {
                    listener.onOutcome(.failed(error.asPurseError()))
                    return
                }
                await request.captureNow()
            }
        )
    }
}

extension CardModule {
    /// The 48pt rounded box a secure field sits in. `SecurePANContainer` is its own box; the CVV,
    /// expiry and holder-name views are bare fields with no height and no background, so they get a
    /// matching one here. The box is left unpainted — ``CardFormView`` paints all four from
    /// ``fill(_:for:)``.
    @MainActor
    static func fieldBox(_ view: UIView) -> UIView {
        guard !(view is SecurePANContainer) else { return view }

        view.translatesAutoresizingMaskIntoConstraints = false
        let box = UIView()
        box.layer.cornerRadius = 10
        box.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: box.topAnchor, constant: 12),
            view.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 14),
            view.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -14),
            view.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -12),
            box.heightAnchor.constraint(equalToConstant: 48),
        ])
        return box
    }

    /// What a field's box is painted in for `state`.
    ///
    /// The field inside the box paints its own background, inset from the box's edges, so the box
    /// has to land on the very colour Secure Fields picks for the field, or the field shows up as a
    /// rectangle inside it. Secure Fields resolves focus first, then valid/invalid once there is
    /// content, then the base style (`SecureFieldsStyle.stateStyle`); every resolved state carries a
    /// text colour inherited from `global`, so none is ever `nil` there and the order below is
    /// exactly the one it applies. Android's `FieldFrame` reads `:focus` only — its field draws no
    /// background of its own, so nothing has to line up with it.
    ///
    /// `PurseTheme.default`'s `.clear` tells the *field* to paint nothing; it is not a colour for the
    /// box around it, which falls back to the grey `SecurePANContainer` paints by default.
    static func fill(_ theme: PurseTheme.Resolved, for state: CardFieldState) -> UIColor {
        let style = state.isFocused ? theme.inputFocus
            : state.hasContent ? (state.isValid ? theme.inputValid : theme.inputInvalid)
            : theme.input
        guard let color = style.backgroundColor, color.cgColor.alpha > 0 else { return .secondarySystemBackground }
        return color
    }
}

/// The card form as the SDK renders it: per field, a label, the secure field, and a line for the
/// helper text or error (Android `PurseCardForm`). `paymentElement` mounts it for you; mount it
/// yourself when driving a ``CardCoordinator`` directly.
@MainActor
public final class CardFormView: UIStackView {
    private var cancellable: AnyCancellable?
    /// For tests. Weak, so the form never extends the coordinator's life past its element's.
    weak var coordinator: CardCoordinator?

    public init(coordinator: CardCoordinator) {
        self.coordinator = coordinator
        let theme = coordinator.theme
        super.init(frame: .zero)
        axis = .vertical
        spacing = 12

        var rows: [(CardField, ResolvedFieldTexts, UILabel, UIView, UILabel)] = []
        for (field, view) in zip(coordinator.fields, coordinator.fieldViews) {
            guard let texts = coordinator.texts[field] else { continue }
            let label = UILabel()
            label.text = texts.label
            label.font = theme.label.font
            let message = UILabel()
            // Wraps: `PaymentElementView` re-measures when the form grows.
            message.numberOfLines = 0
            message.font = theme.helperText.font
            message.text = " "
            let box = CardModule.fieldBox(view)
            let column = UIStackView(arrangedSubviews: [label, box, message])
            column.axis = .vertical
            column.spacing = 4
            addArrangedSubview(column)
            rows.append((field, texts, label, box, message))
        }

        cancellable = coordinator.$fieldStates.sink { [weak self] states in
            var textChanged = false
            for (field, texts, label, box, message) in rows {
                let state = states[field] ?? CardFieldState()
                // SDK-12750: this overrides the grey `SecurePANContainer` hardcodes on itself too.
                box.backgroundColor = CardModule.fill(theme, for: state)
                let invalid = texts.error(for: state) != nil
                label.textColor = (invalid ? theme.labelInvalid.color : theme.label.color) ?? .label
                message.textColor = (invalid ? theme.helperTextInvalid.color : theme.helperText.color) ?? .secondaryLabel
                let text = texts.message(for: state) ?? " "
                if message.text != text { message.text = text; textChanged = true }
            }
            // A message that now wraps changes the form's height; `PaymentElementView`'s container
            // only re-measures on its own layout pass.
            if textChanged { self?.superview?.setNeedsLayout() }
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}

/// Bridges `CardCoordinator.$isFormValid` onto the element listener. A no-CVV token renders no form
/// and never publishes, so its readiness is asserted once instead.
@MainActor
private final class CardReadinessObserver {
    private let coordinator: CardCoordinator
    private let listener: any PaymentElementListener
    private var cancellable: AnyCancellable?

    init(coordinator: CardCoordinator, listener: any PaymentElementListener) {
        self.coordinator = coordinator
        self.listener = listener
    }

    func start() {
        guard coordinator.mode.rendersForm else {
            listener.onReady(true)
            return
        }
        cancellable = coordinator.$isFormValid.sink { [listener] valid in
            listener.onReady(valid)
        }
    }
}
