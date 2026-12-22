// Web: packages/headless-checkout `setSession(widgetData: string)` base64 decode
// Same: same blob; `three_ds_settings` merged into the session as `session-utils` does.
// Differs: nothing.

import Foundation

/// Decodes the base64-encoded `widget.data` blob handed to the app by the merchant backend.
public enum SessionCodec {

    /// - Throws: ``PurseSessionError/sessionMalformed(_:)``.
    public static func decode(_ widgetData: String) throws -> PurseSessionParams {
        guard let data = Data(base64Encoded: paddedBase64(widgetData)) else {
            throw PurseSessionError.sessionMalformed("could not base64-decode widget data")
        }

        let json: JSONValue
        do {
            json = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw PurseSessionError.sessionMalformed("could not parse widget data as JSON: \(error)")
        }

        guard let paymentSessionNode = json["payment_session"] else {
            throw PurseSessionError.sessionMalformed("payment_session is missing from widget data")
        }

        guard let environment = PurseEnvironment.fromWire(json["environment"]?.stringValue) else {
            throw PurseSessionError.sessionMalformed(
                "unknown or missing environment: \(json["environment"]?.stringValue ?? "nil")"
            )
        }

        var paymentSession = try LegacyPaymentSessionParser.parse(paymentSessionNode)
        // Permissive like the rest of the decode: a malformed block reads as no setting.
        paymentSession.threeDSSettings = json["three_ds_settings"]?.objectValue
            .map { ThreeDSSettings(vendor: $0["vendor"]?.stringValue) }

        return PurseSessionParams(
            apiKey: json["api_key"]?.stringValue ?? "",
            apiURL: json["api_url"]?.stringValue ?? "",
            environment: environment,
            entityId: json["entity_id"]?.stringValue ?? "",
            paymentSession: paymentSession,
            walletSession: parseWalletSession(json["wallet_session"])
        )
    }

    /// Restores the `=` padding `Data(base64Encoded:)` insists on — the JDK decoder Android uses
    /// does not require it, so the blob can arrive unpadded.
    private static func paddedBase64(_ base64: String) -> String {
        let remainder = base64.count % 4
        guard remainder != 0 else { return base64 }
        return base64 + String(repeating: "=", count: 4 - remainder)
    }

    /// A `wallet_session` missing its id or owner reference is dropped, not half-built — as Android.
    private static func parseWalletSession(_ json: JSONValue?) -> WalletSessionParams? {
        guard let json,
              let sessionId = json["session_id"]?.stringValue,
              let ownerReference = json["owner_reference"]?.stringValue
        else { return nil }

        return WalletSessionParams(
            sessionId: sessionId,
            ownerReference: ownerReference,
            merchant: json["merchant"]?.stringValue ?? "",
            expirationDate: json["expiration_date"]?.stringValue
        )
    }
}
