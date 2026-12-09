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

`presenter` is a `WebAuthRedirectPresenter(policy:)`; without one, a redirect is not followed.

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

`onRequiresAction()` comes first, then the outcome. A pending answer is never `.canceled` or
`.failed`: the validation is spent. That outcome arrives as the shopper **leaves** for your page, not
when they come back: confirm it from your backend once your page returns, or it will still read as
pending. A hook that throws opens nothing and ends the attempt as `.failed`; one that returns `false`
lets the presenter open the page as usual.
