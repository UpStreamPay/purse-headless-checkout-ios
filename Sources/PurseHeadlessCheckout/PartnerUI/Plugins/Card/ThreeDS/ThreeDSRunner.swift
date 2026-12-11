// Web: packages/partner-ui/src/libs/3ds-fingerprinting/iframe-fingerprinting.ts
// Same: POST the PSP's 3DS Method / device-data collection fields into a hidden frame; the first message from an allowed origin that the PSP's extractor accepts ends the wait, else the frame navigating away (when asked) or a 10 s timeout.
// Differs: the frame lives in a WKWebView the SDK creates and never shows (``WebKitThreeDSRunner``); its messages reach Swift, where the origin check and the PSP's extractor run — as on Android.

import Foundation

/// Runs the browser half of a PSP's 3-D Secure step for the card plugin: the parts that only exist
/// as an HTML form posted into a frame and answered with `postMessage`. Which fields, which message
/// and which timeout stay with the PSP (``Fingerprint``, ``AxeptaChallenge``), testable without a
/// web view.
@MainActor
protocol ThreeDSRunner: AnyObject {

    /// Post `request`'s fields into a hidden frame and wait for the first message `accept` maps to a
    /// value. `accept` only sees messages from ``FrameOrigins/isAllowed(_:targetURL:)`` origins — or,
    /// with ``HiddenFrameRequest/onlyFromFrame``, only the frame's own.
    func collectInHiddenFrame(
        _ request: HiddenFrameRequest,
        accept: @escaping @MainActor (FrameMessage) -> String?
    ) async -> HiddenFrameOutcome
}

/// A device-data collection: POST ``fields`` to ``url`` in a hidden frame.
struct HiddenFrameRequest: Sendable, Equatable {
    let url: String
    let fields: [String: JSONValue]
    /// Web's `listenForNavigation`: the frame leaving its blank page ends the wait too (centralpay).
    var listenForNavigation = false
    /// Web's `waitForFrameMessage` instead of the fingerprint's origin check: only messages the frame
    /// itself posts count, from whatever origin it navigated to (axepta's notification page).
    var onlyFromFrame = false
    /// Web's fingerprint timeout.
    var timeout: Duration = .seconds(10)
}

/// A `message` event the hidden frame's host page received: its sender's origin and its data, a
/// string or JSON text.
struct FrameMessage: Sendable, Equatable {
    let origin: String
    let data: String
}

/// How a hidden-frame collection ended. Every outcome lets the payment go on: web continues on all of them.
enum HiddenFrameOutcome: Sendable, Equatable {
    /// A message the PSP's extractor accepted, and the value it extracted.
    case accepted(String)
    /// The frame navigated away from its blank page before any accepted message (`listenForNavigation`).
    case navigated
    /// Nothing ended the wait within the request's timeout.
    case timedOut
    /// No hidden frame could run here.
    case unavailable(String)

    var acceptedValue: String? {
        if case let .accepted(value) = self { return value }
        return nil
    }
}

/// Web's origin check on the fingerprint frame's messages, and the origin the SDK's 3DS pages run in.
enum FrameOrigins {

    /// The host pages' origin — web's `document.location.origin`. A reserved `.invalid` name: it
    /// never resolves, so nothing the pages would load from their own origin leaves the device.
    static let hostOrigin = "https://purse-3ds.invalid"

    /// ``hostOrigin`` as the base URL the pages are loaded with.
    static let hostBaseURL = URL(string: "https://purse-3ds.invalid/")!

    /// The Payment API hosts whose 3DS Method notification page posts the result back.
    private static let purseAPIHosts: Set<String> = [
        "api.purse-dev.com",
        "api.purse-test.com",
        "api.purse-sandbox.com",
        "api.purse-live.com",
    ]

    /// The host page's own origin, `targetURL`'s origin, or a Payment API host — nothing else.
    static func isAllowed(_ origin: String, targetURL: String) -> Bool {
        if origin == hostOrigin || origin == self.origin(of: targetURL) { return true }
        guard let host = URLComponents(string: origin)?.host else { return false }
        return purseAPIHosts.contains(host)
    }

    private static func origin(of url: String) -> String? {
        guard let components = URLComponents(string: url), let scheme = components.scheme,
              let host = components.host
        else { return nil }
        return components.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }

    /// Whether `url` may be posted to from a 3DS page: https only, as the redirect web view loads —
    /// never `javascript:` or a scheme an ACS has no business with.
    static func isPostable(_ url: String) -> Bool {
        guard let components = URLComponents(string: url), components.host?.isEmpty == false else { return false }
        return components.scheme?.lowercased() == "https"
    }
}

/// Builds the SDK's own 3DS pages. Every value from the API enters a script through ``jsString(_:)``.
enum ThreeDSPages {

    /// The message handler name the pages post to (`window.webkit.messageHandlers.purseThreeDS`).
    static let bridge = "purseThreeDS"

    /// A JavaScript string literal for `value`: quotes, backslashes and control characters escaped,
    /// and `<`, `>`, `&`, U+2028 and U+2029 as unicode escapes — inside a `<script>`, `</script>` or
    /// `<!--` in a string still drives the HTML tokenizer, an escape does not.
    static func jsString(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "<", ">", "&", "\u{2028}", "\u{2029}":
                out += String(format: "\\u%04x", scalar.value)
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// `fields` as the JSON text the pages `JSON.parse`.
    static func json(_ fields: [String: JSONValue]) -> String {
        guard let data = try? JSONEncoder().encode(JSONValue.object(fields)),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    /// The script that builds a POST form targeting the frame `frameName`, one hidden input per
    /// field, and submits it.
    static func postForm(url: String, fields: [String: JSONValue], frameName: String) -> String {
        """
          var target = \(jsString(url));
          var fields = JSON.parse(\(jsString(json(fields))));
          var form = document.createElement('form');
          form.method = 'post';
          form.action = target;
          form.target = \(jsString(frameName));
          Object.keys(fields).forEach(function (key) {
            var input = document.createElement('input');
            input.type = 'hidden';
            input.name = key;
            var value = fields[key];
            input.value = typeof value === 'string' ? value : JSON.stringify(value);
            form.appendChild(input);
          });
          document.body.appendChild(form);
          form.submit();
        """
    }

    /// The hidden-frame host page: a hidden iframe, the form posted into it, every `message` it
    /// receives forwarded as `{"type":"message","origin":…,"data":…}`, and web's two navigation
    /// signals (the blank window's `pagehide`, a `load` off `about:blank`) as `{"type":"navigated"}`.
    static func hiddenFrame(_ request: HiddenFrameRequest) -> String {
        """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"></head><body>
        <iframe name="purse3dsMethod" id="purse3dsMethod" style="display:none;width:0;height:0;border:0"></iframe>
        <script>
        (function () {
          var listenForNavigation = \(request.listenForNavigation);
          var onlyFromFrame = \(request.onlyFromFrame);
          var frame = document.getElementById('purse3dsMethod');
          function send(event) { window.webkit.messageHandlers.\(bridge).postMessage(JSON.stringify(event)); }
          window.addEventListener('message', function (e) {
            if (onlyFromFrame && e.source !== frame.contentWindow) return;
            var data = typeof e.data === 'string' ? e.data : JSON.stringify(e.data);
            send({ type: 'message', origin: String(e.origin), data: data });
          });
          if (listenForNavigation) {
            frame.contentWindow.addEventListener('pagehide', function () { send({ type: 'navigated' }); });
            frame.addEventListener('load', function () {
              try { if (frame.contentWindow.location.href === 'about:blank') return; } catch (err) { /* cross-origin: it navigated */ }
              send({ type: 'navigated' });
            });
          }
        \(postForm(url: request.url, fields: request.fields, frameName: "purse3dsMethod"))
        })();
        </script>
        </body></html>
        """
    }
}
