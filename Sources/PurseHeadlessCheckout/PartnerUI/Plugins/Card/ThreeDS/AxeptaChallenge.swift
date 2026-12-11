// Web: packages/partner-ui/src/plugins/partners/axepta-creditcard/external3DS.ts
// Same: after a SUCCESS /validate, the 3DS Method from the card item's logs in a hidden frame (45 s), whose base64 answer carries the AReq outcome; a challenge (`acsURL` + `creq`) when the issuer asks, waited for up to 600 s; then `redirection.url` in every case.
// Differs: the challenge shows in ``ThreeDSChallengeViewController``, not in a dialog or popup. As Android.

import Foundation

/// Axepta's 3-D Secure after `/validate`.
enum AxeptaChallenge {

    /// Web's `METHOD_TIMEOUT_MS`: Axepta answers the 3DS Method with the AReq outcome, slower than EMVCo's 10 s.
    static let methodTimeout: Duration = .seconds(45)
    /// Web's `CHALLENGE_TIMEOUT_MS`.
    static let challengeTimeout: Duration = .seconds(600)

    @MainActor
    static func prepare(result: ValidationResult, method: String, nextURL: String, runner: (any ThreeDSRunner)?) async -> AfterValidate {
        guard let request = methodRequest(result.pluginLogs(partner: "axepta", method: method)), let runner else {
            return .continue(nextURL: nextURL)
        }
        let outcome = await runner.collectInHiddenFrame(request) { message in
            threeDSResponse(message.data).map { ThreeDSPages.json($0) }
        }
        // Web reports `axeptaThreeDSTimeout` and lets the backend decide at the redirection.
        guard let value = outcome.acceptedValue, let response = Fingerprint.parseObject(value),
              let acsURL = response["acsURL"]?.stringValue?.nonBlank,
              let creq = response["base64EncodedChallengeRequest"]?.stringValue?.nonBlank
        else { return .continue(nextURL: nextURL) }
        return .show(.frame(url: acsURL, fields: ["creq": .string(creq)], end: .axepta,
                            timeout: challengeTimeout, nextURL: nextURL))
    }

    /// The 3DS Method web's `createIframeAndInit3DSMethod` posts: `threeDSMethodData` (from
    /// `logs.redirection_json`) to `logs.redirection_url`, answered by the frame itself.
    static func methodRequest(_ logs: JSONValue?) -> HiddenFrameRequest? {
        guard let url = logs?["redirection_url"]?.stringValue?.nonBlank,
              let json = logs?["redirection_json"]?.stringValue,
              let data = Fingerprint.parseObject(json)?["threeDSMethodData"]?.stringValue?.nonBlank
        else { return nil }
        return HiddenFrameRequest(url: url, fields: ["threeDSMethodData": .string(data)],
                                  onlyFromFrame: true, timeout: methodTimeout)
    }

    /// Web's `parseThreeDSMessage`: Axepta's base64 JSON answer, with a `PayID` or a
    /// `base64EncodedChallengeRequest`; `nil` for any other message.
    static func threeDSResponse(_ data: String) -> [String: JSONValue]? {
        guard let bytes = Data(base64Encoded: data),
              let decoded = try? JSONDecoder().decode(JSONValue.self, from: bytes),
              let object = decoded.objectValue,
              object["PayID"]?.stringValue?.nonBlank != nil
                || object["base64EncodedChallengeRequest"]?.stringValue?.nonBlank != nil
        else { return nil }
        return object
    }
}
