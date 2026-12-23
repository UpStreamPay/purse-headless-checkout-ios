// Web: none — web navigates the page and never sees the answer come back.
// Same: `/validate`, then web's `manageRedirection` on the answer.
// Differs: smaller than Android's `PaymentCoordinator.capture` — `offerToHook` + `presentToShopper` do what Android's `RedirectDispatcher` does, and the hook is consulted presenter or not, as Android consults it launcher or not. Behind Purse's confirmation page, behind any page that follows a refusal, behind any redirect the `onRedirection` hook takes over or throws on, and when no presenter can open it, the attempt concludes on the `/validate` answer, as on Android: `.completed` when final, `.returnedFromRedirect` when pending.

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

        // Purse's own confirmation page (`/client-sessions/{id}/redirection`): a page after the
        // answer, not a step the payment still needs. It is shown when there is a presenter, and
        // the attempt always concludes on the `/validate` answer — never `.canceled` or `.failed`,
        // since the validation is spent. Android's rule for the same hop (SDK-12583 #12).
        // A refusal (`FAILED`, `ERROR`) ends the same way behind any page: nothing on it can change
        // the answer (SDK-12920). Not `SUCCESS`, which also precedes a 3-D Secure challenge.
        if let page = checkout.confirmationPage(for: result)
            ?? (result.isRefused ? checkout.responseRedirect(for: result) : nil) {
            await concludeBehindConfirmationPage(page, result: result, host: host, checkout: checkout,
                                                 presenter: presenter, listener: listener)
            return
        }

        guard let action = checkout.pendingRedirect(for: result) else {
            listener.onOutcome(.completed(result))
            return
        }
        // A step the payment still needs, or only a page to show: the session's success/failure
        // page, after a final answer that stays the outcome whatever the shopper does on it.
        let isStep = checkout.responseRedirect(for: result) != nil

        // The `onRedirection` hook goes first, presenter or not — Android's `RedirectDispatcher`
        // consults it with or without a launcher. When it takes the redirect, or throws (nothing
        // opened, `CLIENT_HOOK_ERROR` reported), no return comes back here: the attempt ends on the
        // answer, as on Android and as web's submit resolves without waiting for its
        // `redirectionHandler`. A pending answer is not a refusal (SDK-12826).
        switch await askHook(action, checkout: checkout) {
        case .took:
            if isStep {
                host.dispatch(.redirect)
                listener.onRequiresAction()
            }
            listener.onOutcome(concluded(on: result, cameBackOn: nil))
            return
        case .threw:
            listener.onOutcome(concluded(on: result, cameBackOn: nil))
            return
        case .cancelled:
            return  // the task is gone: nobody is left to tell
        case .declined:
            break
        }

        // No presenter and no hook taking it: nothing opens the redirect. The answer is the outcome
        // when final; a pending one is never a `.completed`, which reads as a refusal (SDK-12826).
        guard let presenter else {
            listener.onOutcome(concluded(on: result, cameBackOn: nil))
            return
        }

        guard isStep else {
            _ = try? await checkout.presentToShopper(action, using: presenter)
            listener.onOutcome(.completed(result))
            return
        }

        host.dispatch(.redirect)
        listener.onRequiresAction()
        do {
            switch try await checkout.presentToShopper(action, using: presenter) {
            case let .returned(url): listener.onOutcome(.returnedFromRedirect(url: url))
            case .canceled:
                host.dispatch(.cancelled)
                listener.onOutcome(.canceled)
            }
        } catch {
            listener.onOutcome(.failed(error.asPurseError()))
        }
    }

    /// A final answer is `.completed(result)`. A pending one is `.returnedFromRedirect(url:)`, with
    /// the URL the shopper came back on when there is one and `nil` otherwise (closed, failed to
    /// load, no presenter, the merchant's hook took the page or threw): the merchant confirms from
    /// its backend.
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
        switch await askHook(page, checkout: checkout) {
        case .took:
            host.dispatch(.redirect)
            listener.onRequiresAction()
        case .threw:
            break
        case .cancelled:
            return
        case .declined:
            if let presenter {
                host.dispatch(.redirect)
                listener.onRequiresAction()
                // A page that fails to open or load leaves the answer standing.
                if case let .returned(url)? = try? await checkout.presentToShopper(page, using: presenter) {
                    cameBackOn = url
                }
            }
        }
        listener.onOutcome(concluded(on: result, cameBackOn: cameBackOn))
    }

    /// The outcome of an attempt that ends on the `/validate` answer while a page is still in front
    /// of the shopper: `.completed` when it is final (`SUCCESS`, `FAILED`, `ERROR`) — a `.completed`
    /// with any other status reads as a refusal — and `.returnedFromRedirect(url:)` while it is pending.
    private static func concluded(on result: ValidationResult, cameBackOn: URL?) -> PaymentOutcome {
        result.isFinal ? .completed(result) : .returnedFromRedirect(url: cameBackOn)
    }

    private enum HookAnswer { case took, declined, threw, cancelled }

    /// The `onRedirection` hook's answer for `action`. A throw is already reported to monitoring
    /// (`CLIENT_HOOK_ERROR`) by ``PurseHeadlessCheckout/offerToHook(_:)``.
    @MainActor
    private static func askHook(_ action: RedirectAction, checkout: PurseHeadlessCheckout) async -> HookAnswer {
        do {
            return try await checkout.offerToHook(action) ? .took : .declined
        } catch is CancellationError where Task.isCancelled {
            return .cancelled
        } catch {
            return .threw
        }
    }
}
