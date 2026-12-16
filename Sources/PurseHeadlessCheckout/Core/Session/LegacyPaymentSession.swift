// Web: packages/model `LegacyPaymentSession`
// Same: same fields.
// Differs: typed `Partner` / `PaymentMethod` keys.

import Foundation

/// The `payment_session` object decoded from `widget.data`.
public struct LegacyPaymentSession: Sendable, Equatable {
    public let id: String
    public let amount: Decimal?
    public let informationRequest: Bool?
    public let currencyCode: String
    public let expirationDate: Date
    public let success: String?
    public let failure: String?
    public let redirection: String?
    public let protocols: [Partner: [PaymentMethod: MethodEntry]]
    public let vault: SessionVault?
    /// `widget.data`'s `three_ds_settings`, carried next to `payment_session` and merged in by
    /// ``SessionCodec`` as web's `session-utils` does. `nil` when the session has none.
    public internal(set) var threeDSSettings: ThreeDSSettings?

    public init(
        id: String,
        amount: Decimal?,
        informationRequest: Bool?,
        currencyCode: String,
        expirationDate: Date,
        success: String?,
        failure: String?,
        redirection: String?,
        protocols: [Partner: [PaymentMethod: MethodEntry]],
        vault: SessionVault?,
        threeDSSettings: ThreeDSSettings? = nil
    ) {
        self.id = id
        self.amount = amount
        self.informationRequest = informationRequest
        self.currencyCode = currencyCode
        self.expirationDate = expirationDate
        self.success = success
        self.failure = failure
        self.redirection = redirection
        self.protocols = protocols
        self.vault = vault
        self.threeDSSettings = threeDSSettings
    }
}

/// Who runs 3-D Secure for the session's cards: Purse itself (``isPurseHosted``, e.g. `NETCETERA`)
/// or the PSP (`PARTNER`). Web's `three_ds_settings`; read by the card to choose between Purse 3DS
/// and the PSP's own 3-D Secure step (`vaultExtras.external3DS`).
public struct ThreeDSSettings: Sendable, Equatable {
    public let vendor: String?

    public init(vendor: String?) {
        self.vendor = vendor
    }

    /// Web's `isPurseThreeDS`: a vendor Purse hosts, so the PSP's 3DS step must not run.
    public var isPurseHosted: Bool { vendor.map(Self.purseHostedVendors.contains) ?? false }

    /// Web's `PURSE_HOSTED_3DS_VENDORS` (`partner-ui/src/plugins/vaults/purse/creditcard/threeDS.ts`).
    private static let purseHostedVendors: Set<String> = ["NETCETERA"]
}

public struct MethodEntry: Sendable, Equatable {
    public let configurations: MethodConfiguration
    public let integratedTokens: [IntegratedToken]

    public init(configurations: MethodConfiguration, integratedTokens: [IntegratedToken] = []) {
        self.configurations = configurations
        self.integratedTokens = integratedTokens
    }
}
