// Web: packages/partner-ui/src/plugins/vaults/types.ts (`get3DSRedirection`) + vaults/purse/creditcard/bridge.ts `postValidate`
// Same: after a SUCCESS `/validate` on a session without Purse 3DS, the PSP's visible 3-D Secure step runs, then the shopper goes to `redirection.url`, where the server settles the payment.
// Differs: the step runs in ``ThreeDSChallengeViewController``; the redirection that follows goes through the usual redirect presenter — as Android's `ThreeDSChallengeActivity`.

import Foundation

/// A PSP's 3-D Secure step after `/validate`, and the ``nextURL`` the shopper is sent to once it ends
/// — `/validate`'s `redirection.url`, whatever the step's own result (web ignores it too).
enum ThreeDSChallenge: Sendable, Equatable {
    /// Web's `getLyraExternal3DS` (library mode): the brand's `kr-authenticate` script runs
    /// `new KrAuthenticate(publicKey).authenticate(operationURL, callback)` — device data, and the
    /// ACS challenge in its own modal when the issuer asks for one.
    case lyra(scriptURL: String, publicKey: String, operationURL: String, nextURL: String)
    /// An ACS challenge web shows in an iframe (axepta's `creq`, Cybersource's StepUp): the fields
    /// posted to the URL in a full-screen frame; the frame's first message `end` recognises ends it,
    /// or the timeout.
    case frame(url: String, fields: [String: JSONValue], end: FrameEnd, timeout: Duration, nextURL: String)

    var nextURL: String {
        switch self {
        case let .lyra(_, _, _, nextURL): nextURL
        case let .frame(_, _, _, _, nextURL): nextURL
        }
    }
}

/// Which message from its frame ends a ``ThreeDSChallenge/frame(url:fields:end:timeout:nextURL:)`` —
/// web's matcher for that PSP.
enum FrameEnd: Sendable, Equatable {
    /// Web's axepta `parseThreeDSMessage`.
    case axepta
    /// Web's cybersource `matchChallengeEnd`, with the session environment's CDN origins.
    case cybersource(returnOrigins: [String])

    func ends(_ message: FrameMessage) -> Bool {
        switch self {
        case .axepta: AxeptaChallenge.threeDSResponse(message.data) != nil
        case let .cybersource(returnOrigins): CybersourceChallenge.ends(message, returnOrigins: returnOrigins)
        }
    }
}

/// How a ``ThreeDSChallenge`` ended. Each one continues to its `nextURL`: only the server knows
/// whether the shopper authenticated.
enum ThreeDSChallengeEnding: Sendable, Equatable {
    /// The PSP's script, or the frame's end message, reported the end of its flow.
    case completed
    /// The shopper closed the page.
    case abandoned
    /// The step could not run (no view controller, a refused URL, a script error, a timeout).
    case error
}
