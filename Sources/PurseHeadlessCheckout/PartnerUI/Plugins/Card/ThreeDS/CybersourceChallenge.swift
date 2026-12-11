// Web: packages/partner-ui/src/plugins/partners/cybersource-creditcard/external3DS.ts (`get3DSRedirection`)
// Same: no StepUp JWT in the card item's logs, frictionless: on to `redirection.url`; else the StepUp form (`redirection_url` + the fields of `redirection_json`) in a frame, ended by the Purse CDN return page's `purse-return` message or Cardinal's `stepUp.error`, or 600 s.
// Differs: full screen instead of a dialog sized by `iframe_size`. As Android.

import Foundation

/// Cybersource's StepUp challenge after `/validate`.
enum CybersourceChallenge {

    /// Web's `CHALLENGE_TIMEOUT_MS`.
    static let challengeTimeout: Duration = .seconds(600)

    /// Web's `RETURN_ORIGINS_BY_ENV`: the CDNs whose return page may end the StepUp, per environment.
    static func returnOrigins(_ environment: PurseEnvironment) -> [String] {
        switch environment {
        case .production: ["https://cdn.purse-secure.com"]
        case .sandbox: ["https://cdn.purse-sandbox.com"]
        case .test, .development: ["https://cdn.purse-test.com", "https://cdn.purse-dev.com"]
        }
    }

    static func prepare(result: ValidationResult, method: String, nextURL: String, environment: PurseEnvironment) -> AfterValidate {
        let logs = result.pluginLogs(partner: "cybersource", method: method)
        guard let url = logs?["redirection_url"]?.stringValue?.nonBlank,
              let json = logs?["redirection_json"]?.stringValue?.nonBlank,
              let fields = Fingerprint.parseObject(json)
        else { return .continue(nextURL: nextURL) }
        return .show(.frame(
            url: url, fields: fields, end: .cybersource(returnOrigins: returnOrigins(environment)),
            timeout: challengeTimeout, nextURL: nextURL
        ))
    }

    /// Web's `matchChallengeEnd`: Cardinal's `stepUp.error`, or the return page's message from one of
    /// `returnOrigins`, the session environment's CDNs.
    static func ends(_ message: FrameMessage, returnOrigins: [String]) -> Bool {
        if isCardinal(message.origin) {
            return Fingerprint.cardinalMessage(message.data)?["MessageType"]?.stringValue == "stepUp.error"
        }
        return returnOrigins.contains(message.origin) && isReturnPageMessage(message.data)
    }

    private static func isCardinal(_ origin: String) -> Bool {
        guard let host = URLComponents(string: origin)?.host else { return false }
        return host == "cardinalcommerce.com" || host.hasSuffix(".cardinalcommerce.com")
    }

    /// Web's `decodeReturnPageMessage`: base64 UTF-8 JSON `{source: "purse-return", params: {…}}`.
    static func isReturnPageMessage(_ data: String) -> Bool {
        guard let bytes = Data(base64Encoded: data),
              let payload = try? JSONDecoder().decode(JSONValue.self, from: bytes)
        else { return false }
        return payload["source"]?.stringValue == "purse-return" && payload["params"]?.objectValue != nil
    }
}
