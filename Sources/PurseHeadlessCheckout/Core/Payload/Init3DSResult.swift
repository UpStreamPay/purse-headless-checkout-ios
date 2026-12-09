// Web: packages/sdk/src/API/types.ts `Init3DSData` (same shape as `InitData`)
// Same: `step_id` and `plugin_result.logs`, the PSP's device-data collection request.
// Differs: raw JSON kept; only what the card plugin reads is typed.

import Foundation

/// The `POST /3ds/init` answer: the transaction ``stepId`` and the PSP's ``logs`` — for a
/// fingerprint PSP, the 3DS Method / device-data collection request (`redirection_url` +
/// `redirection_json`) the client posts in a hidden frame before `/validate`. No logs when the PSP
/// needs no collection (payline's frictionless test card).
struct Init3DSResult: Sendable, Equatable {
    let stepId: Int?
    let logs: JSONValue?
    let raw: JSONValue

    init(json: JSONValue) {
        stepId = json["step_id"]?.intValue
        logs = json["plugin_result"]?["logs"]
        raw = json
    }
}
