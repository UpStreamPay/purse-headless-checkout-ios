# Card form: two levels

Same split as Stripe (PaymentSheet / `STPPaymentCardTextField`) and Adyen (Drop-in / Components):
a drop-in element that reports only what a checkout screen needs, and a lower level for full
control.

## `paymentElement` — drop-in

```swift
let element = checkout.paymentElement(for: item, listener: self, redirect: presenter)
PaymentElementView(element)   // label, field, helper text and error per field, drawn by the SDK
element.submit()              // tokenize → /init → /validate → redirect
```

`presenter` is a `WebAuthRedirectPresenter(policy:)`. Without one the SDK opens no redirect: your
`onRedirection` hook can take it over (see below); otherwise the attempt ends on the `/validate`
answer, `.completed` when final and `.returnedFromRedirect(url: nil)` while pending.

You get `isReady` (enable your pay button) and one `PaymentOutcome` per attempt, through the
listener. Field errors are rendered inside the form; the element does not expose them.

## `CardCoordinator` — full control

```swift
let host = try checkout.host(for: method)
try host.setAsPrimary()                      // the split must cover the amount, or nothing pays
let context = host.buildContext()
let card = CardCoordinator(
    host: host,
    tenantId: context.vaultTenantId ?? "",
    supportedBrands: context.configuration?.vault?.supportedBrands ?? [],
    token: context.token,
    options: context.options
)
let form = CardFormView(coordinator: card)   // or lay out `card.fieldViews` yourself
```

Observe `isFormValid`, `fieldStates`, `detectedBrands`, `selectedBrand`, `binLookupFailed`, and
`errorMessage(for:)` to draw your own messages. `selectBrand(_:)` picks the scheme on a co-badged
card. `fieldViews` size themselves — do not constrain their height.

Paying takes **two** calls, and a redirect is yours to follow:

```swift
try await card.submit()                           // tokenizes only
let result = try await checkout.submitPayment()   // /init + /validate
let outcome = try await checkout.presentRedirectIfNeeded(for: result, using: presenter)
```

Calling `submitPayment()` without `card.submit()` fails with "client-side validation failed …
tokenize the card form first".

## When a refused payment is reported

`element.submit()` hands back no result. A refusal always arrives on the listener's `onOutcome`, as
`.completed(result)` with `isSuccess` `false` — same case, same moment, on iOS and Android and for
every PSP (SDK-12920):

| `/validate` | You get | When |
|---|---|---|
| `FAILED` or `ERROR`, no page to show | `.completed(result)` | at once |
| `FAILED` or `ERROR` with a page to show — the usual case: Purse's confirmation page, which leads back to your return URL | `.completed(result)` | once that page ends: the shopper is back, closed it, or it failed to load |
| the same, with no presenter, or the page taken over by your `onRedirection` hook | `.completed(result)` | at once |
| `SUCCESS` then a 3-D Secure challenge, refused there | `.returnedFromRedirect(url:)` | on the return: only your backend knows |
| an HTTP error, no answer about the payment | `.failed(error)` | at once |

`.completed` carries no return URL: after a refusal, the URL the shopper came back on, and its
`purse-redirection-data`, are not handed to you. `result` holds the answer; to record the refusal, read
the session from your backend.

With `CardCoordinator` you call `checkout.submitPayment()` yourself: the refusal is the result it
returns, before any page. Read `result.status` there; what `presentRedirectIfNeeded` returns next
does not change it.

`SUCCESS` means `/validate` was accepted, not that the bank authorized the payment: some PSPs settle,
or refuse, afterwards (Ingenico answers `SUCCESS` to a payment it then refuses). Confirm every order
from your backend, a `.completed` with `isSuccess` included.

## After the process is killed, the card is typed again

`CheckoutSavedState` and `PurseHeadlessCheckout.restore` bring back the session, the selected primary,
the applied gift cards and the save decisions. They do not bring back what the shopper typed: the
card fields are Secure Fields views, they keep nothing outside the process, and a restored checkout
builds a new, empty form. A card form starts invalid, so the restored checkout is not fulfilled
until the shopper types the card again. Web behaves the same way after a page reload.

## A second tap on Pay does nothing

While a payment is in flight, `element.submit()` returns the attempt already running: no second
`/validate`, no error and no second `PaymentOutcome`. The same holds for every surface (card,
redirection, Apple Pay, PayPal, Klarna), and it matches web. There is exactly one outcome per
attempt.

Only `checkout.submitPayment()` refuses, with `SUBMIT_BLOCKED`, when it is called while a payment is
being submitted, has been submitted, or the session has ended. `card.submit()`, which only tokenizes,
throws if a tokenization is already running, because it hands the tokenization back to its caller.
Disable your Pay button while either call is running.

## A redirect your `onRedirection` hook takes over

`PurseCheckoutHooks(onRedirection:)` sees every redirect before the presenter. Return `true` and
the SDK opens nothing: the page and the shopper's return are yours. The payment element then ends
the attempt at once on the `/validate` answer, as web's submit resolves without waiting for its
`redirectionHandler`, and as Android does:

| `/validate` answer | `PaymentOutcome` |
|---|---|
| final: `SUCCESS`, `FAILED`, `ERROR` | `.completed(result)` |
| pending: `WAITING`, `UNCERTAIN` | `.returnedFromRedirect(url: nil)` |

`onRequiresAction()` comes first (not for the session's success/failure page, which is only shown),
then the outcome. A pending answer is never `.canceled` or
`.failed`: the validation is spent. That outcome arrives as soon as your hook returns `true`, not when the
shopper comes back from your page: confirm it from your backend once your page returns, or it will
still read as pending. The hook is consulted with or without a presenter. A hook that throws opens nothing,
reports `HEADLESS_CHECKOUT_CLIENT_HOOK_ERROR` to monitoring and ends the attempt the same way: the
session is spent, and a `.failed` would invite a retry the checkout refuses. One that returns `false`
lets the presenter open the page as usual.
