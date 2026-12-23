// Web: packages/headless-checkout payment-element events.
// Same: one terminal signal per payment attempt.
// Differs: not `Sendable` — `PurseError.underlying` is an arbitrary vendor error. Everything here is `@MainActor`.

import Foundation

/// How a payment attempt ended. The shopper may retry after ``canceled`` or ``failed(_:)``, never
/// after ``completed(_:)``.
public enum PaymentOutcome {

    /// `/validate` answered without a redirect, or with only a page to show after it: the
    /// session's success/failure page, or Purse's confirmation page
    /// (`/client-sessions/{id}/redirection`) after a final answer (`SUCCESS`, `FAILED`, `ERROR`).
    /// Closing that page does not change the answer. A refusal (`FAILED`, `ERROR`) ends here behind
    /// any page, once that page ends (SDK-12920). Also a final answer behind a redirect the
    /// `onRedirection` hook took over, reported at once (SDK-12826). A pending answer behind the
    /// confirmation page, or behind a redirect the hook took over, ends as
    /// ``returnedFromRedirect(url:)`` instead, never as ``canceled`` or ``failed(_:)``.
    case completed(ValidationResult)

    /// The shopper came back from a redirect, or the payment is pending with no return to wait
    /// for. **Not** an outcome: the final redirect is built server-side and can land on a URL this
    /// client cannot read. Confirm from your backend.
    ///
    /// `url` is `nil` when the presenter could not see it, and in every case where the SDK opened
    /// nothing while the answer was pending (`WAITING`, `UNCERTAIN`): the `onRedirection` hook took
    /// the redirect over (reported as soon as it returns), the hook threw, or the element has no
    /// presenter and no hook took it. In the last two the redirect was never shown.
    case returnedFromRedirect(url: URL?)

    case canceled

    /// No payment was made, and nothing was charged — except a `validateFailed` wrapping a
    /// `PaymentAPIError` with `outcomeUnknown`, which left the device unanswered. Confirm that one.
    case failed(any PurseError)

    public var status: PaymentStatus? {
        if case let .completed(result) = self { return result.status }
        return nil
    }

    /// A redirect return is not a success.
    public var isSuccess: Bool {
        if case let .completed(result) = self { return result.isSuccess }
        return false
    }
}
