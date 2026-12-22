// Web: packages/partner-ui/src/plugins/generics/lyra/external3DS.ts + constants.ts
// Same: `plugin_result.logs.{publicKey, authenticationUrl}` of the card item; no `authenticationUrl`, no step; the brand's `kr-authenticate` script; `authenticate(operationUrl, callback)`.
// Differs: only the library mode — web's delegated expert loop serves `delegate3DSChallenge`, a popup an app has no equivalent of. As Android.

import Foundation

/// The Lyra family's 3-D Secure step after `/validate` (lyra, payzen, sogecommerce, systempay, scellius).
enum LyraChallenge {

    /// Web's `LyraEndpoints`: each brand's static host, where its `kr-authenticate` script lives.
    static let endpoints: [String: String] = [
        "lyra": "https://static.lyra.com",
        "payzen": "https://static.payzen.eu",
        "sogecommerce": "https://static-sogecommerce.societegenerale.eu",
        "systempay": "https://static.systempay.fr",
        "scellius": "https://static.scelliuspaiement.labanquepostale.fr",
    ]

    /// The script web's `getLyra3DSSource` loads, for every environment.
    static func scriptURL(for brand: String) -> String? {
        endpoints[brand].map { "\($0)/static/js/authenticate-client/V1.0/kr-authenticate.umd.js" }
    }

    /// The step for `brand` when the card item's logs carry an `authenticationUrl`, else none.
    static func challenge(for brand: String, result: ValidationResult, method: String, nextURL: String) -> ThreeDSChallenge? {
        let logs = result.pluginLogs(partner: brand, method: method)
        guard let operationURL = logs?["authenticationUrl"]?.stringValue?.nonBlank,
              let script = scriptURL(for: brand)
        else { return nil }
        return .lyra(
            scriptURL: script,
            publicKey: logs?["publicKey"]?.stringValue ?? "",
            operationURL: operationURL,
            nextURL: nextURL
        )
    }

    /// The page the challenge runs in: the script (from ``endpoints`` only, never from the API, so it
    /// is written into the attribute as is), then `authenticate`, reporting `done` from the library's
    /// callback or `error` on a script that did not load or threw.
    static func page(scriptURL: String, publicKey: String, operationURL: String) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="margin:0">
        <script>
        function purseReport(type, detail) {
          window.webkit.messageHandlers.\(ThreeDSPages.bridge).postMessage(JSON.stringify({ type: type, detail: String(detail || '') }));
        }
        </script>
        <script src="\(scriptURL)" onerror="purseReport('error', 'script')"></script>
        <script>
        (function () {
          // A script that failed to load has already reported through its onerror.
          if (typeof window.KrAuthenticate !== 'function') { purseReport('error', 'no KrAuthenticate'); return; }
          try {
            var kr = new window.KrAuthenticate(\(ThreeDSPages.jsString(publicKey)));
            kr.authenticate(\(ThreeDSPages.jsString(operationURL)), function () { purseReport('done'); });
          } catch (e) {
            purseReport('error', e && e.message);
          }
        })();
        </script>
        </body></html>
        """
    }
}
