// Web: none — web navigates the page and never sees the answer come back.
// Same: `/validate`, then web's `manageRedirection` on the answer.
// Differs: smaller than Android's `PaymentCoordinator.capture` — `presentRedirectIfNeeded` already does what Android's `RedirectDispatcher`/`shouldFollow` do, and runs a card PSP's 3-D Secure step (Android's `beforeRedirection`). Behind Purse's confirmation page the attempt always concludes on the `/validate` answer, as on Android: `.completed` when final, `.returnedFromRedirect` when pending — unless a PSP step ran past it: `.returnedFromRedirect` always.

import Foundation

/// Where every element's submit ends: `/validate`, the redirect it asked for, one outcome.
enum ElementFlow {

    @MainActor
    static func capture(
        host: any PluginHost,
        checkout: PurseHeadlessCheckout,
        presenter: (any RedirectPresenter)?,
        listener: any PaymentElementListener
    ) async {
        let result: ValidationResult
        do {
            result = try await host.submitPayment()
        } catch {
            listener.onOutcome(.failed(error.asPurseError()))
            return
        }

        // Read before the redirect is followed — after that the URL stops being ours to inspect.
        if let paymentId = result.redirection?.url?.widgetConfirmationPaymentId {
            listener.onPaymentId(paymentId)
        }

        // A card PSP's own 3-D Secure step past `/validate` (SDK-12710): the answer predates the
        // authentication, so however the step and the redirection after it end, the attempt ends as
        // `.returnedFromRedirect` — never `.completed` on that answer, never `.canceled`. Without a
        // presenter the caller follows `pendingRedirect(for:)` itself, as for any redirect.
        if checkout.externalThreeDSPrimary(after: result) != nil, let presenter {
            host.dispatch(.redirect)
            listener.onRequiresAction()
            do {
                if case let .returned(url)? = try await checkout.presentRedirectIfNeeded(for: result, using: presenter) {
                    listener.onOutcome(.returnedFromRedirect(url: url))
                } else {
                    listener.onOutcome(.returnedFromRedirect(url: nil))
                }
            } catch {
                listener.onOutcome(isHookFailure(error) ? .failed(error.asPurseError()) : .returnedFromRedirect(url: nil))
            }
            return
        }

        // Purse's own confirmation page (`/client-sessions/{id}/redirection`): a page after the
        // answer, not a step the payment still needs. It is shown when there is a presenter, and
        // the attempt always concludes on the `/validate` answer — never `.canceled` or `.failed`,
        // since the validation is spent. Android's rule for the same hop (SDK-12583 #12).
        if let page = checkout.confirmationPage(for: result) {
            await concludeBehindConfirmationPage(page, result: result, host: host, checkout: checkout,
                                                 presenter: presenter, listener: listener)
            return
        }

        // No presenter is a choice, not an error: the caller said they would follow it themselves,
        // and `pendingRedirect(for:)` is public so they can.
        guard checkout.pendingRedirect(for: result) != nil, let presenter else {
            listener.onOutcome(.completed(result))
            return
        }

        // A page to show, not a step to take: the session's success/failure page. The answer is
        // the outcome, whatever the shopper does on the page.
        if checkout.responseRedirect(for: result) == nil {
            _ = try? await checkout.presentRedirectIfNeeded(for: result, using: presenter)
            listener.onOutcome(.completed(result))
            return
        }

        host.dispatch(.redirect)
        listener.onRequiresAction()
        do {
            switch try await checkout.presentRedirectIfNeeded(for: result, using: presenter) {
            case let .returned(url): listener.onOutcome(.returnedFromRedirect(url: url))
            case .canceled:
                host.dispatch(.cancelled)
                listener.onOutcome(.canceled)
            case nil: listener.onOutcome(.completed(result))  // the `onRedirection` hook took it over
            }
        } catch {
            listener.onOutcome(.failed(error.asPurseError()))
        }
    }

    /// A final answer is `.completed(result)`. A pending one is `.returnedFromRedirect(url:)`, with
    /// the URL the shopper came back on when there is one and `nil` otherwise (closed, failed to
    /// load, no presenter, the merchant's hook took the page): the merchant confirms from its
    /// backend. Only a throwing `onRedirection` hook fails the attempt, as for any redirect.
    @MainActor
    private static func concludeBehindConfirmationPage(
        _ page: RedirectAction,
        result: ValidationResult,
        host: any PluginHost,
        checkout: PurseHeadlessCheckout,
        presenter: (any RedirectPresenter)?,
        listener: any PaymentElementListener
    ) async {
        var cameBackOn: URL?
        if let presenter {
            host.dispatch(.redirect)
            listener.onRequiresAction()
            do {
                if case let .returned(url)? = try await checkout.present(page, using: presenter) {
                    cameBackOn = url
                }
            } catch {
                if isHookFailure(error) {
                    listener.onOutcome(.failed(error.asPurseError()))
                    return
                }
                // The page failed to open or load: the answer still stands.
            }
        }
        listener.onOutcome(result.isFinal ? .completed(result) : .returnedFromRedirect(url: cameBackOn))
    }

    private static func isHookFailure(_ error: any Error) -> Bool {
        if case PurseCheckoutError.hookFailed = error { return true }
        return false
    }
}
