// Web: packages/partner-ui/src/plugins/vaults/vaultExtras.ts (`external3DS`) + types.ts
// Same: per-PSP 3-D Secure step of a Purse-vault card on a session without Purse 3DS — a device-data collection between `/3ds/init` and `/validate` (`preValidate`), its result sent as `partner_data.session`; a step after a SUCCESS `/validate` (`get3DSRedirection`).
// Differs: keyed on the wire values of partner and method, as web's partner → method mapping and Android; the browser half runs through a ``ThreeDSRunner`` or ``ThreeDSChallengeViewController``.

import Foundation

/// What a PSP adds to the Purse-vault card flow for its own 3-D Secure.
struct External3DS: Sendable {
    /// Web's `preValidate`: `/3ds/init`, then this collection, before `/validate`.
    var fingerprint: Fingerprint?
    /// Web's `get3DSRedirection`: a step after a SUCCESS `/validate`, before its redirection.
    var challenge: ChallengeStep?
}

/// Web's `vaultExtras` mapping, reduced to the PSPs with an `external3DS`: each on its `creditcard` only.
enum External3DSRegistry {

    /// The 3DS step of `partner`'s `method` in the Purse vault, or `nil` when it has none.
    static func forMethod(partner: String, method: String) -> External3DS? {
        guard method == "creditcard" else { return nil }
        return switch partner {
        case "payline": External3DS(fingerprint: .payline)
        case "centralpay": External3DS(fingerprint: .centralpay)
        case "worldpay": External3DS(fingerprint: .worldpay)
        case "cybersource": External3DS(fingerprint: .cybersource, challenge: .cybersource)
        case "axepta": External3DS(challenge: .axepta)
        default: LyraChallenge.endpoints[partner] != nil ? External3DS(challenge: .lyra(brand: partner)) : nil
        }
    }

    /// Whether `result` gets a step after `/validate` for the card of `partner` / `method`. Web runs
    /// a PSP's `get3DSRedirection` only after a SUCCESS `/validate` (the headless `postValidation`
    /// gate), never on a Purse 3DS session, and only with a `redirection.url` to go on to.
    static func stepApplies(
        after result: ValidationResult, partner: String, method: String, settings: ThreeDSSettings?
    ) -> Bool {
        guard result.isSuccess, settings?.isPurseHosted != true, result.redirection?.url != nil,
              let step = forMethod(partner: partner, method: method)?.challenge
        else { return false }
        return step.applies(to: result, method: method)
    }

    /// The step after `result`, once ``stepApplies(after:partner:method:settings:)`` said there is one,
    /// on the session's `environment`.
    @MainActor
    static func prepareStep(
        after result: ValidationResult, partner: String, method: String, runner: (any ThreeDSRunner)?,
        environment: PurseEnvironment
    ) async -> AfterValidate? {
        guard let nextURL = result.redirection?.url,
              let step = forMethod(partner: partner, method: method)?.challenge
        else { return nil }
        return await step.prepare(result: result, method: method, nextURL: nextURL, runner: runner, environment: environment)
    }
}

/// What a PSP's step after `/validate` leads to.
enum AfterValidate: Sendable, Equatable {
    /// Show the challenge, then go on to its `nextURL`.
    case show(ThreeDSChallenge)
    /// The step ran without anything to show (a frictionless 3DS Method): go on to the URL.
    case `continue`(nextURL: String)

    var nextURL: String {
        switch self {
        case let .show(challenge): challenge.nextURL
        case let .continue(nextURL): nextURL
        }
    }
}

// MARK: - Before /validate

/// A PSP's device-data collection (web's `external3DS.preValidate`): gets the `/3ds/init` answer and
/// a runner, returns what `/validate` carries as `partner_data.session`, or `nil`.
enum Fingerprint: Sendable, Equatable {
    /// Web's `paylineExternal3DS`: the 3DS Method notification, sent as received.
    case payline
    /// Web's `centralPayExternal3DS`: the same 3DS Method, waited for (message, navigation or the
    /// timeout) and discarded — its notification answers 204, so no `load` follows.
    case centralpay
    /// Web's `worldpayExternal3DS`: Cardinal's device-data collection; its `SessionId`.
    case worldpay
    /// Web's `cybersourceExternal3DS.preValidate`: Cardinal; a successful `profile.completed`'s
    /// `SessionId`, or `profile.completed`.
    case cybersource

    @MainActor
    func collect(_ initResult: Init3DSResult, runner: (any ThreeDSRunner)?) async -> String? {
        guard var request = Self.methodCollection(initResult.logs), let runner else { return nil }
        switch self {
        case .payline:
            return await runner.collectInHiddenFrame(request, accept: Self.threeDSMethodNotification).acceptedValue
        case .centralpay:
            request.listenForNavigation = true
            _ = await runner.collectInHiddenFrame(request, accept: Self.threeDSMethodNotification)
            return nil
        case .worldpay:
            return await runner.collectInHiddenFrame(request) {
                Self.cardinalMessage($0.data)?["SessionId"]?.stringValue?.nonBlank
            }.acceptedValue
        case .cybersource:
            return await runner.collectInHiddenFrame(request) { message in
                guard let cardinal = Self.cardinalMessage(message.data),
                      cardinal["MessageType"]?.stringValue == "profile.completed",
                      cardinal["Status"]?.boolValue == true
                else { return nil }
                return cardinal["SessionId"]?.stringValue?.nonBlank ?? "profile.completed"
            }.acceptedValue
        }
    }

    /// The collection `/3ds/init` asked for: `logs.redirection_url` and the fields of
    /// `logs.redirection_json`. `nil` — no collection, as web — when either is missing or unreadable.
    static func methodCollection(_ logs: JSONValue?) -> HiddenFrameRequest? {
        guard let url = logs?["redirection_url"]?.stringValue?.nonBlank,
              let json = logs?["redirection_json"]?.stringValue,
              let fields = parseObject(json)
        else { return nil }
        return HiddenFrameRequest(url: url, fields: fields)
    }

    /// Web's default fingerprint extractor: a base64 JSON message with a `threeDSServerTransID` — the
    /// 3DS Method notification — is returned as is.
    static func threeDSMethodNotification(_ message: FrameMessage) -> String? {
        guard let decoded = Data(base64Encoded: message.data).flatMap({ try? JSONDecoder().decode(JSONValue.self, from: $0) }),
              decoded["threeDSServerTransID"] != nil
        else { return nil }
        return message.data
    }

    /// Web's `parseCardinalMessage`: Cardinal posts JSON (the host page stringifies an object).
    static func cardinalMessage(_ data: String) -> JSONValue? {
        guard let object = parseObject(data) else { return nil }
        return .object(object)
    }

    static func parseObject(_ text: String) -> [String: JSONValue]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONDecoder().decode(JSONValue.self, from: data))?.objectValue
    }
}

// MARK: - After /validate

/// A PSP's step after `/validate` (web's `external3DS.get3DSRedirection`).
enum ChallengeStep: Sendable, Equatable {
    /// Web's `getLyraExternal3DS` for one brand of the family.
    case lyra(brand: String)
    /// Web's `axeptaExternal3DS`.
    case axepta
    /// Web's `cybersourceExternal3DS.get3DSRedirection`.
    case cybersource

    /// Whether this answer needs the step at all: Lyra only with an `authenticationUrl` (without
    /// one the redirection is followed as for any card); axepta and Cybersource always — even their
    /// frictionless path ran past `/validate`, so its answer no longer settles the payment.
    func applies(to result: ValidationResult, method: String) -> Bool {
        switch self {
        case let .lyra(brand): LyraChallenge.challenge(for: brand, result: result, method: method, nextURL: "") != nil
        case .axepta, .cybersource: true
        }
    }

    @MainActor
    func prepare(
        result: ValidationResult, method: String, nextURL: String, runner: (any ThreeDSRunner)?,
        environment: PurseEnvironment
    ) async -> AfterValidate? {
        switch self {
        case let .lyra(brand):
            LyraChallenge.challenge(for: brand, result: result, method: method, nextURL: nextURL).map(AfterValidate.show)
        case .axepta:
            await AxeptaChallenge.prepare(result: result, method: method, nextURL: nextURL, runner: runner)
        case .cybersource:
            CybersourceChallenge.prepare(result: result, method: method, nextURL: nextURL, environment: environment)
        }
    }
}
