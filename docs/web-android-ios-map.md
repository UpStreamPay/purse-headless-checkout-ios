# Web ↔ Android ↔ iOS map

Cross-reference between `usp-widget` (web, the reference implementation),
`purse-headless-checkout-android` (the first native port) and this SDK. Update this file in the same
commit that adds or removes a divergence.

Web paths are under `usp-widget/packages/`. Android paths are under
`headless-checkout/src/main/kotlin/eu/purse/`.

## Core — landed

| Web | Android | iOS |
|---|---|---|
| `sdk/src/types.ts` (`Target`) | `core/environment/PurseEnvironment.kt` | `Core/Environment/PurseEnvironment.swift` |
| `sdk/src/types.ts` (`Partner` union) | `core/payment/Partner.kt` | `Core/Payment/Partner.swift` |
| `sdk/src/types.ts` (`Method` union) | `core/payment/Method.kt` | `Core/Payment/Method.swift` |
| `sdk/src/types.ts` (`VaultVendors`) | `core/vault/VaultVendor.kt` | `Core/Vault/VaultVendor.swift` |
| model card brands | `core/vault/CardBrand.kt` | `Core/Vault/CardBrand.swift` |
| model `vault.vendor_front_data` | `core/vault/SessionVault.kt` | `Core/Vault/SessionVault.swift` |
| `packages/assets` (`iconUrl`, card-scheme badges) | `core/assets/PurseAssets.kt` | `Core/Assets/PurseAssets.swift`, plus `iconURL(for:)`/`schemeAssets(for:)` on the checkout |
| model `protocols[…].configurations` | `core/payment/MethodConfiguration.kt` | `Core/Payment/MethodConfiguration.swift` |
| model `save_token_mode` | `core/payment/SaveTokenMode.kt` | `Core/Payment/SaveTokenMode.swift` |
| model `integrated_tokens[]` | `core/payment/IntegratedToken.kt` | `Core/Payment/IntegratedToken.swift` |
| `headless-checkout` base64 decode | `core/session/SessionCodec.kt` | `Core/Session/SessionCodec.swift` |
| model session decode | `core/session/LegacyPaymentSessionParser.kt` | `Core/Session/LegacyPaymentSessionParser.swift` |
| model `LegacyPaymentSession` | `core/session/LegacyPaymentSession.kt` | `Core/Session/LegacyPaymentSession.swift` |
| `sdk/src/API/payment-api.ts` | `core/api/PaymentApiClient.kt` | `Core/API/PaymentAPIClient.swift` |
| `partner-ui/.../initGuard.ts` | `core/api/InitGuard.kt` | `Core/API/InitGuard.swift` |
| `sdk/src/server-datetime-checker.ts` | `core/datetime/ServerDatetimeChecker.kt` | `Core/Datetime/ServerDatetimeChecker.swift` |
| `utils/error/error-codes.ts` | `core/error/PurseErrorCode.kt` | `Core/Error/PurseErrorCode.swift` |
| `utils/error/error.ts` | `core/error/PurseException.kt` | `Core/Error/PurseError.swift` |
| `sdk/src/API` error shape | `core/api/PaymentApiException.kt` | `Core/Error/PaymentAPIError.swift` |
| model `/validate` response | `core/payload/ValidationResult.kt` | `Core/Payload/ValidationResult.swift` |
| model `ItemPayload` | `core/payload/ItemPayload.kt` | `Core/Payload/ItemPayload.swift` |
| `sdk/src/API/types.ts` (`StatusStates`) | `core/payload/PaymentStatus.kt` | `Core/Payload/PaymentStatus.swift` |
| *(none — JS objects)* | *(none — `org.json.JSONObject`)* | `Core/JSON/JSONValue.swift` |

## Checkout — landed

| Web | Android | iOS |
|---|---|---|
| `mops/disabled.ts` | `checkout/payment/item/DisabledState.kt` | `Checkout/Payment/Item/DisabledState.swift` |
| mops recompute on `primaryReach` | `checkout/payment/item/MethodAvailability.kt` | `Checkout/Payment/Item/MethodAvailability.swift` |
| `mops/item-factory` | `checkout/payment/item/PaymentItem.kt`, `PaymentToken.kt` | `Checkout/Payment/Item/PaymentItem.swift` |
| `splitter/payment-splitter.ts` | `checkout/payment/split/PursePaymentSplitter.kt` | `Checkout/Payment/Split/PursePaymentSplitter.swift` |
| `splitter/types.ts` | `checkout/payment/split/{PaymentSplit,SplitSource,PrimarySource}.kt` | `Checkout/Payment/Split/SplitSource.swift` |
| secondaries token shape | `checkout/payment/secondary/SecondaryToken.kt` | `Checkout/Payment/Secondary/SecondaryToken.swift` |
| `secondaries/configs/*.ts` | `checkout/payment/secondary/SecondaryConfig.kt` | `Checkout/Payment/Secondary/SecondaryConfig.swift` |
| `secondaries` tokenization | `checkout/payment/secondary/SecondaryTokenizer.kt` | `Checkout/Payment/Secondary/SecondaryTokenizer.swift` |
| `plugins/generics/applepay/*` | *(none — Android ships Google Pay instead)* | `Sources/PurseCheckoutApplePay/` (net-new, not a port) |
| `plugins/partners/paypal/wallet/*` | `partner-paypal/…/wallet/{PaypalPlugin,PaypalMapper,PaypalCoordinator}.kt` | `Sources/PurseCheckoutPayPal/{PayPalPlugin,PayPalCoordinator}.swift` |
| `plugins/partners/klarna-installments/*` | `partner-klarna/…/klarna/{KlarnaPlugin,KlarnaMapper,KlarnaCoordinator}.kt` | `Sources/PurseCheckoutKlarna/{KlarnaPlugin,KlarnaCoordinator,KlarnaAuthorizationRegistry}.swift` |
| `item-factory/factories.ts` | `checkout/session/PaymentSessionBuilder.kt` | `Checkout/Session/PaymentSessionBuilder.swift` |
| `session/payment/payment.ts` | `checkout/session/PaymentSession.kt` | `Checkout/Session/PaymentSession.swift` |
| `headless-checkout.ts` | `checkout/PurseHeadlessCheckout.kt` | `Checkout/PurseHeadlessCheckout.swift` |
| `buildSecondaryPaymentToken` (saved-card balance) | `resolveSavedSecondaryBalances`/`resolveSavedSecondaryBalance` | `resolveSavedSecondaryBalances()`/`resolveSavedSecondaryBalance(_:api:)` in `Checkout/PurseHeadlessCheckout.swift` |
| `utils/error/error.ts` (thrown) | `checkout/PurseCheckoutException.kt` | `Checkout/PurseCheckoutError.swift` |
| `registration` stores | `checkout/payment/registration/RegistrationState.kt` | `Checkout/Payment/Registration/RegistrationState.swift` |
| wallet client + rename/delete/favorite/delete-all | `core/api/WalletApiClient.kt`, `checkout/wallet/WalletTokens.kt` | `Core/API/WalletAPIClient.swift`, `Checkout/Wallet/WalletTokens.swift` |
| `LoanProduct`/`LoanSimulation`/`simulateLoan(s)` | `core/payment/LoanSimulation.kt`, `checkout/simulation/LoanSimulator.kt` | `Core/Payment/LoanSimulation.swift`, `getSimulation`/`getSimulationMulti` on `PaymentAPIClient`, `simulateLoan`/`simulateLoans` on `PurseHeadlessCheckout` |
| `commons/PartnerUI/theming/*` | `partnerui/PurseTheme.kt`, `ThemeValues` | `PartnerUI/PurseTheme.swift` (`PurseTheme`, `CardFormTexts`) |
| none — web lands on the merchant's success page | `checkout/confirmation/PaymentSessionStatus.kt`, `sessionTransactions()`/`paymentStatus()`/`awaitPaymentOutcome()` | `Checkout/Confirmation/PaymentSessionStatus.swift`, same three methods on `PurseHeadlessCheckout` — deprecated: the read answers 401 to the client key (SDK-12559) |

## PartnerUI — landed

| Web | Android | iOS |
|---|---|---|
| `commons/Plugin/types.ts` (`Plugin<Context>`) | `partnerui/PartnerUiPlugin.kt` | `PartnerUI/PartnerUIPlugin.swift` |
| `commons/PartnerUI/types.ts` | `partnerui/PartnerUiContext.kt` | `PartnerUI/PartnerUIPlugin.swift` (`PartnerUIContext`) |
| `plugins/index.ts` (`getPlugin`) | `partnerui/PluginRegistry.kt` | `PartnerUI/PluginRegistry.swift` |
| none | `partnerui/PluginHost.kt` | `PartnerUI/PluginHost.swift` |
| `partner-ui/src/events.ts` | `partnerui/PluginEvent.kt` | `PartnerUI/PluginEvent.swift` — see the divergence row below |
| payment-element events | `partnerui/PaymentOutcome.kt` | `Element/PaymentOutcome.swift` |
| `headless-checkout/src/payment-element` | `element/PaymentElement.kt`, `partnerui/PaymentCoordinator.kt` | `Element/PaymentElement.swift`, `Element/ElementFlow.swift` |
| `manageRedirection` shapes | `partnerui/redirect/RedirectAction.kt` | `PartnerUI/Redirect/RedirectAction.swift` |
| `manageRedirection` | `partnerui/redirect/RedirectionResolver.kt` | `PartnerUI/Redirect/RedirectionResolver.swift` |
| page navigation | `partnerui/redirect/RedirectionCheckoutActivity.kt` | `PartnerUI/Redirect/WebAuthRedirectPresenter.swift` |
| `plugins/generics/redirection` | `plugins/generics/redirection/RedirectionPlugin.kt` | `PartnerUI/Plugins/RedirectionPlugin.swift` |
| `plugins/vaults/purse/creditcard` | `plugins/vaults/purse/creditcard/CardPlugin.kt`, `CardMapper.kt` | `PartnerUI/Plugins/Card/CardPlugin.swift` |
| hosted-fields mount | `plugins/vaults/purse/creditcard/CardCoordinator.kt` | `PartnerUI/Plugins/Card/CardCoordinator.swift` |
| `plugins/vaults/vaultExtras.ts` `external3DS` (+ `libs/3ds-fingerprinting`, `nca-3ds`, `3ds-in-document`, `generics/lyra/external3DS`) | `plugins/vaults/purse/creditcard/threeds/*`, `PaymentCoordinator.beforeRedirection` | `PartnerUI/Plugins/Card/ThreeDS/*`, `PurseHeadlessCheckout.presentRedirectIfNeeded` |
| `headless-checkout-validation.ts` | `checkout/validation/PaymentValidator.kt` | `Checkout/Validation/PaymentValidator.swift` |
| `PurseHeadlessCheckoutHooks` | `checkout/PurseCheckoutHooks.kt` | `Checkout/Validation/PaymentValidator.swift` (`PurseCheckoutHooks`) |

## Monitoring — landed

| Web | Android | iOS |
|---|---|---|
| `monitoring/monitoringConfigs.ts` | `checkout/monitoring/CheckoutEventCode.kt` (45 codes) | `Core/Monitoring/CheckoutEventCode.swift` (same 45) |
| common `Event`, `EventType` | `checkout/monitoring/CheckoutEventBus.kt` (`CheckoutMonitoringEvent`, `EventLevel`) | `Core/Monitoring/CheckoutEventCode.swift` (same types, same file as the codes) |
| `SimpleQueue.ts` | `core/monitoring/SimpleQueue.kt` | `Core/Monitoring/EventBatchQueue.swift` — an actor, not a lock; same 16/10s/64KB defaults |
| `checkout-event-bus.ts` (`postFromCode`) | `checkout/monitoring/CheckoutEventBus.kt` — **process-wide singleton** | `Core/Monitoring/CheckoutEventBus.swift` — **per checkout instance**, see the divergence row below |
| sdk `ApiLogger` (`monitoring-api.ts`) | `core/monitoring/MonitoringApiClient.kt` | `Core/Monitoring/MonitoringAPIClient.swift` |
| `headless-checkout-validation.ts` `summarizeValidationResults`, error payload | `checkout/monitoring/MonitoringPayloads.kt` | `Checkout/Monitoring/MonitoringPayloads.swift` |
| `navigator.userAgent` + `screen`, device parse | `checkout/monitoring/CheckoutMonitoring.kt` (`androidUserAgent`, `deviceContext`, `screen`) | `Checkout/Monitoring/CheckoutMonitoringContext.swift` |
| `ApiCallMonitor` (`PARTNER_API_CALL_START`/`_END`) | `core/monitoring/ApiCallMonitor.kt` | `PaymentAPIClient.monitor` — see the divergence row below |
| `pluginIsIncompatibleWithClient` partner-UI event, missing-artifact `METHOD_DISABLED` | `ensureClientCompatibility` probe at session build, `PartnerArtifacts` diagnosis | `runEligibilityChecks()` in `PurseHeadlessCheckout`, `PartnerUI/PartnerProducts.swift` |

## Divergences and why

| Topic | Android | iOS | Why |
|---|---|---|---|
| `teardown()` and plugin `destroyClient` | tracks every live plugin instance in `activePlugins`, calls `destroyClient` on each at teardown | calls none — no persistent plugin instance exists to call it on | iOS never retains a plugin across calls: each submit resolves and discards its own via `PluginRegistry.plugin(...)`, and each coordinator (`CardCoordinator`, `ApplePayCoordinator`, …) is a separate object the merchant already owns and releases with its own UI. `PurseHeadlessCheckout.host(for:)` tracks each item's resolved plugin (Android's `activePlugins`) for `onSessionSet` and `onAmountUpdate`, but calls no teardown on it — `destroyClient` still has no call site on iOS. |
| A concrete `PluginHost` | `PurseHeadlessCheckout.host(item)` implements it | `PurseHeadlessCheckout.host(for:)` implements it | Same shape: a per-item adapter forwarding to the checkout's own public members, giving the plugin `onSessionSet` once. iOS's `item` parameter is typed `any PrimarySource` rather than the broader `PaymentItem` Android accepts with a runtime `require` — a secondary or saved gift card is a compile-time type error here, not a thrown one. |
| Free-form JSON | `org.json.JSONObject` | `JSONValue` enum | `JSONObject` is a mutable reference type; Swift 6 needs a `Sendable` value type to cross an actor boundary. Also fixes decimal precision: numbers keep their literal text instead of going through `Double`. |
| Networking | blocking `HttpURLConnection`, callers hop to `Dispatchers.IO` | `async` `URLSession` | Nothing to offload — and nothing in the call path touches the main actor, so "no network on the main thread" is enforced by the compiler. |
| `InitGuard` | `object` + `synchronized` + `CountDownLatch` | `actor` + `Task` | Same three behaviours (coalesce, retry, fast-reject); waiters await the leader's `Task` rather than a latch. |
| `ServerDatetimeChecker` | `@Volatile` fields | `actor` | Same. |
| Sealed types with `Other` | `sealed class` + `by lazy` known-list | `enum` + `.other(String)` | Android needs `by lazy` to dodge a sealed-object init-order NPE; a Swift enum has no such hazard, so lookup is a plain switch. |
| `InitGuard` on an exhausted **retryable** failure | stores `Entry.Spent` unconditionally | clears the key instead; only a non-retryable (4xx) failure is stored | Both types document fast-rejection as being for a *terminal* failure ("a 4xx is a definitive backend decision"). Storing a transport failure contradicts that: `shared` is process-wide, the key is stable across retries, and nothing evicts a spent entry — so losing signal for two seconds during `/init` kills that method for the life of the app process. **Android has the same defect against the same doc; report it.** |
| Unpadded base64 in `widget.data` | accepted (JDK *basic* decoder: `'='` "is accepted … but is not required") | accepted — padding is restored before decoding | `Data(base64Encoded:)` rejects any length that is not a multiple of 4, so without this a backend that strips padding yields a working Android checkout and `SESSION_MALFORMED` on every iOS device. Same blob must not get two verdicts. |
| `outcomeUnknown` for a request that never left the device | `status == null`, so an unusable URL or unencodable body reads as "the payment may exist" | additionally requires `requestSent` | The caller acts on `outcomeUnknown` by **spending the session**. Doing that for a call that provably sent no byte is wrong in the one direction that costs a shopper their order. Such an error is also not retryable — it fails identically every time. |
| `PaymentItem` | `sealed class` + 4 data classes | `enum` + 4 structs | A `switch` over the four kinds is exhaustive, so a fifth kind cannot compile until every dispatch site handles it. |
| Splitter | `class`, mutable, not thread-safe | `struct`, mutating methods | Value semantics; only ever touched on the main actor, so no `Sendable` question arises. |
| Item ordering | inherits JSON object order | ties broken by id | Swift dictionaries have no stable iteration order, so items with no `position` would otherwise shuffle between builds. |
| A plugin's `postValidation` throwing **after** a successful `/validate` | propagates raw; the catch never sets `validationConsumed`, so the session reads as still submittable | `postValidationFailed(result:underlying:)` carries the result, and the session is spent | `/validate` answered, so the payment exists — Klarna's `postValidation` throws on a declined authorization, which is the ordinary way to reach this. Leaving the session submittable invites a second `/validate` against an already-charged session, contradicting the invariant both ports state ("a declined payment spends the session"). **Android has the same defect; report it.** |
| Expiry watchdog and server clock | `startExpiryWatchdog` every 5 s; `isExpiredForServer` checked in `acquireSubmitLock` and `setSession` | watchdog ported; server clock checked in `acquireSubmitLock`, device clock kept in `setSession` | `setSession` stays synchronous (making it `async` would break every caller for a check that only pre-screens: the gate that reaches the PSP is the submit-time one). |
| `PluginEvent` / `pluginEvents` stream | coordinators dispatch events; the checkout clears recoverable states, deactivates methods, terminates the session, and re-exposes them; emits `PARTNER_UI_EVENT` | same reactions, via `PartnerUIContext.dispatchEvent` / `PluginHost.dispatch`; re-exposed through the `onPluginEvent` callback | A callback, not an `AsyncStream`: AGENTS.md allows one observation mechanism, and these are events, not state. `Ready` and `EndOfSession` have no built-in producer, as on Android. PayPal and Apple Pay cancellations now end as `PaymentOutcome.canceled`, not `.failed`. |
| POST redirects | `FormRedirectHtmlBuilder` renders an auto-submitting `<form>` and loads it | same, ported as `FormRedirectHTML` | `WKWebView.load(_:)` silently drops a request's `httpBody`, so the previous `URLRequest`-with-body approach reached the ACS with an empty POST and was answered 400 — every form-POST 3-D Secure challenge failed. Android hit the mirror-image problem with `WebView.postUrl` and its builder exists to say so. |
| `ASWebAuthenticationSession` vs the web view for a GET | always an in-app `WebView` | browser **only when it can observe the return**, else the web view | Below iOS 17.4 the session can only match a custom scheme, so a Universal Link policy had to pass `callbackURLScheme: nil` — matching nothing, leaving a completed 3-D Secure reported as a cancellation. The deployment target is iOS 16, so that was most devices. The web view watches every navigation itself and works everywhere; the browser's ACS advantage is kept wherever it actually functions. |
| Card PSP's own 3-D Secure (SDK-12710) | before `/validate` in `CardPlugin.preValidation`, the runner lent through `collected`; after it in `PaymentCoordinator.beforeRedirection`, an Activity; pages under `https://appassets.androidplatform.net`, `addWebMessageListener` | before `/validate` in `CardPlugin.preValidation`, the runner from the plugin itself; after it in `presentRedirectIfNeeded` (the element and the two-call path alike), a `.formSheet` view controller; pages under `https://purse-3ds.invalid`, a `WKScriptMessageHandler` that answers the host page's main frame only (`frameInfo`) | `collected` is JSON-only on iOS, so no runner can travel in it. The step lives where the presenter is, and `presentRedirectIfNeeded` is also what a merchant on the low-level path calls, so it runs there too. The step runs before the `onRedirection` hook is offered the redirection, presenter or not, as Android's `beforeRedirection` comes before its `RedirectDispatcher`. `pendingRedirect(for:)`, synchronous, cannot run it: it hands back the redirection after the step, documented as not to be followed directly. WebKit has no way to answer a page's own origin locally, so iOS uses a reserved name that never resolves. Posted URLs are https only on both. |
| Error root | `abstract class PurseException` | `protocol PurseError` | Swift errors are values; a protocol lets session/API/checkout errors stay distinct types a caller can switch over. |
| Suspension codes | 11 (3 web codes dropped as DOM-only) | 11 | iOS follows Android for consistency across native platforms. **Web's own count of 14 includes three that only exist in a DOM.** |
| BNPL total | `initial + (count−2)×recurring + final` — fixes a web double-count | same | Web's figure is wrong in a credit disclosure; iOS keeps web's field names and Android's arithmetic. |
| Partner discovery | `ServiceLoader` over `META-INF/services` | explicit `install()` | No `ServiceLoader` and no lazy class loading on this platform. Android already supports explicit install; iOS makes it the only path. |
| Google Pay / Apple Pay | `:partner-googlepay` | `PurseCheckoutApplePay` | Not a rename — a different partner integration entirely. Net-new work, not a port. |
| `PATCH` requests | sent as `POST` + `X-HTTP-Method-Override` | real `PATCH` | `HttpURLConnection` refuses `PATCH`; `URLSession` does not. |
| Theming string parser (`ThemeValues`: colour/size/weight/family from CSS-like strings) | needed — Compose has no CSS-string reader | not ported — `PurseTheme` takes native `UIColor`/`UIFont`/`CGFloat` directly | Decided before writing any code (see "What changed" in the plan): no cross-platform merchant config exists to share, so the string layer would be pure overhead on iOS. |
| Theme → native field styling | `VaultStyles` (SecureFields Android) | `SecureFieldsStyle` (Secure Fields iOS) | Real native surface on both platforms — `PurseTheme.resolve()`'s `input`/`inputFocus`/`inputValid`/`inputInvalid` map directly onto it in `CardCoordinator`. |
| `CardFormTexts` (`label`/`helperText`/`requiredError`/`formatError`) | rendered by the Compose card form | **not rendered** — only `placeholder` has a native Secure Fields surface (`SecureFieldConfig`) | `CardCoordinator` exposes Secure Fields' bare views with no label/helper-text chrome of its own; the type is kept as data so a future rendering layer needs no new public API, not silently dropped. |
| Wallet API `WalletApiClient`/`WalletTokens` | blocking `HttpURLConnection` | `async` `URLSession`, same routes/headers | Same reasoning as `PaymentAPIClient`. |
| Wallet-brand vocabulary | n/a — Google Pay tokens carry no brand string PSPs need remapped this way | `ApplePayJSNetworkMapper` | Apple Pay JS network names (`"visa"`, `"masterCard"`, `"cartesBancaires"`) are not `PKPaymentNetwork.rawValue` (`"Visa"`, `"MasterCard"`, `"CartesBancaires"`, and `amex` → `"AmEx"`, not `"Amex"`). `PKPaymentNetwork(rawValue:)` on the JS string silently drops every network — caught by a test asserting against the real framework values, not by pattern review. Third instance of the same class of bug as the `CardBrand` mappings; see AGENTS.md. |
| PayPal approval-URL suppression | `PaypalMapper.isApprovalUrl`, consulted only inside `PaypalCoordinator` | `RedirectAction.isPayPalApprovalEcho`, consulted centrally inside `RedirectionResolver` | Android keeps this partner-specific because each coordinator resolves its own redirect. iOS mediates every plugin's redirect through one point (`PurseHeadlessCheckout.pendingRedirect(for:)`), so the check is centralized there instead of duplicated per future PSP plugin — the same class of problem the widget-confirmation-page suppression already solves the same way. |
| PayPal SDK module split | one Gradle module (`partner-paypal`) | `PurseCheckoutPayPal` depends on 3 upstream products (`CorePayments`, `PayPalWebPayments`, `PaymentButtons`) — none re-export each other, so all three are explicit dependencies | Verified by building the actual product, not assumed from `import PayPalWebPayments` alone: `CoreConfig`/`Environment` live in `CorePayments` and are not re-exported. |
| Klarna authorize callback | `KlarnaCoordinator` stashes a live `suspend () -> Boolean` in `PartnerUiContext.collected` (untyped `Map<String, Any>`); `KlarnaPlugin.postValidation` pulls it back out | `collected` is wire-safe `JSONValue` only, so the closure can't ride through it — `KlarnaAuthorizationRegistry` (an actor) holds it, keyed by a token stashed in `collected` instead | The Swift type doesn't allow Android's shortcut. First plugin that needed `postValidation` at all — Card, Apple Pay and PayPal all finish their native step *before* `/validate`. |
| Klarna distribution | Klarna's own CDN Maven repo (`https://x.klarnacdn.net/mobile-sdk/`), not Maven Central | real tagged GitHub releases (`klarna/klarna-mobile-sdk-spm`), binaries hosted on the same CDN but resolved normally by SwiftPM | Verified by a real `swift package resolve`, not assumed from the Android precedent — the iOS mirror turned out **not** to have the same distribution trap Secure Fields does. The sibling `klarna-mobile-sdk-basic-spm` is archived (`archived: true` on the repo itself) — checked via the GitHub API, not a search result. |
| Klarna product name | n/a | `PurseCheckoutKlarna` depends on the single `KlarnaPayments` product | Unlike PayPal's split, Klarna's manifest bundles the `KlarnaCore`/`KlarnaCoreWebView` *targets* inside the `KlarnaPayments` *product* — there is no separate `KlarnaCore` product, confirmed by reading the package's own `Package.swift` after a guessed dependency failed to resolve. |
| `Method` type name | `Method` | **`PaymentMethod`** | Foundation re-exports the Objective-C runtime's `Method` typedef. A merchant writing `-> Method` gets *"'Method' is ambiguous for type lookup"*, and cannot qualify it because the `PurseHeadlessCheckout` **class shadows the module of the same name**. Verified from a real consumer package, before and after. Web (TypeScript) and Android (Kotlin) have no such collision, so this is the one place naming parity had to give. |
| Following a redirect | `postValidation` opens an Activity | resolved after submit via `pendingRedirect(for:)` | Same as Android's reason: "follow a redirect" is `window.location` on web and needs nothing but the URL; natively it needs a presenter the pure protocol half must not own. |
| Presenting a GET redirect | in-app WebView | `ASWebAuthenticationSession` | Android's own docs warn that some ACS providers detect an embedded WebView and refuse to render the challenge, a card-network anti-phishing measure. `ASWebAuthenticationSession` is Safari, so it is not caught by that — a genuine iOS advantage. The POST cases still need a real `WKWebView`, exactly as on Android: no system browser can POST. |
| Partner module discovery | `ServiceLoader` | `PluginRegistry.install(_:)` | No `ServiceLoader`, no lazy class loading. Android already supports explicit install; iOS makes it the only path. |
| Secure Fields types | used directly | converted at the boundary | None of a Swift 5 module's public types are `Sendable` to us — `TokenizationResult`, and even `CardBrand`, a plain String enum. The coordinator converts inside the `nonisolated` delegate callback, before anything reaches the main actor. See AGENTS.md. |
| Secure Fields dependency | `securefields-android:1.4.2` from Maven | `from: "1.9.0"` over https | Was a revision pin: while `purse-securefields-ios` was private, its tags' binary-target release assets 404'd to SwiftPM under every auth method, so no tag resolved for anyone. The repository is public now and the artifact resolves, links and passes — the pin is gone. Note the URL must be `https://`, not `git@github.com:`, which authenticates regardless of visibility and so needs a key CI does not have. |
| Saved gift card name/expiry backfill from `/init` | `copy(name = it.name.ifBlank { parsed.name }, expirationDate = it.expirationDate ?: parsed.expirationDate…)` | not ported — `name`/`expirationDate`/`createdAt`/`pan`/`cvv` are `let`, not `internal(set) var` | Out of scope for this pass: iOS already sources the display name from the session's own `description.display_token` at build time (see `SavedSecondaryToken`'s doc comment), so Android's defensive fallback has nothing to guard against here. Revisit only if a real issuer is seen sending a blank name at session-build time. |
| Test-infra: a cached **terminal** `/init` failure | not applicable — Android has no equivalent global test double | `InitGuard.shared` caches a `spent` terminal failure indefinitely, keyed `sessionId:partner:method:amount` | A test driving a real terminal failure through `PaymentAPIClient.initPayment` must `await InitGuard.shared.reset()` before and after, or it poisons that key for any later test reusing the same `(sessionId, partner, method, amount)` — the identical hazard class `StubURLProtocol`'s host-keying already documents, one layer down. See AGENTS.md. |
| Monitoring event bus lifetime | one process-wide singleton, re-pointed by whichever checkout's `install()` ran last | one per `PurseHeadlessCheckout` instance | Every other piece of mutable checkout state is already per-instance; a shared singleton would be the one exception, and it has a real failure mode (two live checkouts, the second one's events silently redirecting the first's) that this design has no reason to accept. See AGENTS.md. |
| `HEADLESS_CHECKOUT_METHOD_LOAN_SIM` payload | includes `"amount"` — inconsistent with Android's own "no raw amount in any event" invariant | `partner`/`method`/`currencyCode` only, no amount | A real inconsistency in the Android source, not a design worth porting; iOS's own privacy tests (`MonitoringPayloadsTests`) hold every event to the stated invariant instead of to Android's actual behaviour. |
| Post-`/validate` fallback with no redirect (`postValidateItems`, `onValidateError`) | falls back on `session.redirection` after a success with no primary or no `results`, and after any non-success | falls back on `session.success` after that success, and `session.failure` after `FAILED`/`ERROR`; nothing on a pending answer or when the URL is the return URL | A product decision, not a port — Android has no fallback. The page is shown, never followed: the element still reports `.completed(result)`. |
| `HEADLESS_CHECKOUT_REDIRECTION` (SDK-12712) | not ported yet | logged once in `offerToHook(_:)` (delegated) or `presentToShopper(_:using:)` (not delegated), the two places every redirect — a payment element's or `presentRedirectIfNeeded`'s — goes through: hostname only, `url` for a `.get`, `action` for a `.postForm`, `string_form` for a `.postHTML` | Web sets `delegated` from whether a `redirectionHandler` is configured, because a web handler always performs the redirect. The iOS `onRedirection` hook can decline, so `delegated` is its answer: logged after it returns `true`, or as `false` just before the SDK's presenter runs. A throwing hook redirects nothing and logs only `CLIENT_HOOK_ERROR`. The post is fire-and-forget: the bus's `add` can flush a full batch over the network inline, which must not delay the redirect. A refused payment's failure page goes through the same method and may be delegated, where web's `onValidateError` never is. A host that reads `pendingRedirect(for:)` and follows it itself, bypassing `presentRedirectIfNeeded`, is not logged: the SDK cannot see it. |
| `ApiCallMonitor` (`PARTNER_API_CALL_START`/`_END`, per-call timing) | a process-wide listener seam `PaymentApiClient` calls into | a per-client `monitor` closure the checkout sets | Per-instance, like `CheckoutEventBus`: a process-wide listener would route one checkout's calls into another's bus. Carries `path`, never the URL. |
| `ensureClientCompatibility` probe / `PartnerArtifacts` diagnosis | proactively probes every plugin at session build, posts `PARTNER_UI_EVENT`/`METHOD_DISABLED` for an incompatible or missing one | same, after init and every `setSession` | SPM product names instead of Maven artifacts; Apple Pay (`canMakePayments()`) is the one built-in plugin that refuses a device. |

| `awaitPaymentOutcome` timeout/cancellation | `timeoutMs`/`pollIntervalMs` `Long`; returns the last status at timeout | `Duration`; returns the last status at timeout **and** on cancellation | `Task.sleep` throws `CancellationError`, so a caller driving it from a `.task { }` whose view disappears got a throw where the contract promised a status — exactly the case ("a caller that has just taken a shopper's money needs something to show them") the contract exists for. |
| `PaymentElementView` sizing | n/a — Compose measures the partner's composable | a finite, positive proposed height wins over the partner view's intrinsic one | Apple Pay renders ~30pt and PayPal ~43pt, so an express row stacking both got two button heights with no way to reconcile them. The partner view is already pinned to all four container edges, so it stretches; unspecified, infinite and non-positive proposals still mean "size yourself". |

## Vocabulary

| Web | Android | iOS |
|---|---|---|
| `mops` store | `paymentMethods` `StateFlow` | `paymentMethods` `@Published` |
| `PurseHeadlessCheckout.init(widgetData)` | `init(widgetData, lockedEnvironment, hooks, options, disabledMethods)` | `init(widgetData:lockedEnvironment:disabledMethods:)` |
| `teardown()` | `teardown()` | `teardown()` |
| `saveState()`/`restore()` | `CheckoutSavedState`, `PurseHeadlessCheckout.saveState()`/`.restore()` | `CheckoutSavedState`, `saveState()`/`PurseHeadlessCheckout.restore(_:)` |
| `apiClient()` as the one teardown choke point | `requireOpen()` called from `apiClient()`, `setSession`, `host()` | `requireOpen()` called from the `api` `get throws` computed property, `setSession`, `submitPayment`, `saveState` — iOS has no `host()` equivalent, see the divergence row below |
| `PurseErrorCodeCoverageTest` | one exception instance per code, several reused generically via an explicit `code` parameter | `PurseErrorCodeCoverageTests` — identical technique: `hookFailed`/`invalidTake`/`invalidSecondaryCard`/`secondaryTokenizationFailed`/`walletOperationFailed` each accept an explicit `PurseErrorCode`, so a code with no single dedicated case still gets a real carrier |
