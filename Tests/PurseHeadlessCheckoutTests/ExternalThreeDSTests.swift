import Foundation
import Testing
@testable import PurseHeadlessCheckout

/// The card PSP's own 3-D Secure step (SDK-12710) — web's `vaultExtras.external3DS`, as Android
/// ports it: `/3ds/init` and a hidden collection before `/validate`, a step after it.
@MainActor
@Suite(.serialized)
struct ExternalThreeDSTests {

    private static let host = "api.threeds.example"

    /// Answers every collection with the messages it was given, through the PSP's own extractor.
    private final class FakeRunner: ThreeDSRunner {
        let messages: [FrameMessage]
        var requests: [HiddenFrameRequest] = []
        init(_ messages: [FrameMessage] = []) { self.messages = messages }

        func collectInHiddenFrame(
            _ request: HiddenFrameRequest, accept: @escaping @MainActor (FrameMessage) -> String?
        ) async -> HiddenFrameOutcome {
            requests.append(request)
            return messages.lazy.compactMap(accept).first.map(HiddenFrameOutcome.accepted) ?? .timedOut
        }
    }

    private static let methodLogs = #"""
    {"step_id": 9, "plugin_result": {"logs": {
      "redirection_url": "https://3ds-acs.test.modirum.com/mdpayacs/3ds-method",
      "redirection_json": "{\"threeDSMethodData\":\"md\"}"}}}
    """#

    private static let notification = Data(#"{"threeDSServerTransID":"123"}"#.utf8).base64EncodedString()

    private func context(
        partner: String,
        vendor: String? = "PARTNER",
        collected: [String: JSONValue] = [CardPlugin.Collected.token: "vft-1", CardPlugin.Collected.bin: "49701090"],
        token: PayToken? = nil
    ) throws -> PartnerUIContext {
        var session = try SessionCodec.decode(TestSessions.widgetData()).paymentSession
        session.threeDSSettings = vendor.map { ThreeDSSettings(vendor: $0) }
        return PartnerUIContext(
            partner: .other(partner),
            method: .creditCard,
            session: session,
            amount: 100,
            api: PaymentAPIClient(
                apiKey: "k", apiRoot: "https://\(Self.host)/payment/v1",
                entityId: "e", sessionId: "s", session: StubURLProtocol.session()
            ),
            token: token,
            collected: collected
        )
    }

    /// `"/init"` would also match `/3ds/init`: the stub matches on suffixes.
    private func stub(init3DS: String? = nil, initBody: String? = nil) {
        StubURLProtocol.reset(host: Self.host)
        if let init3DS { StubURLProtocol.set("/3ds/init", .ok(init3DS), host: Self.host) }
        if let initBody { StubURLProtocol.set("/sessions/s/init", .ok(initBody), host: Self.host) }
    }

    private func prevalidate(_ partner: String, runner: FakeRunner?, vendor: String? = "PARTNER",
                             token: PayToken? = nil, collected: [String: JSONValue]? = nil) async throws -> JSONValue {
        let plugin = CardPlugin(partner: .other(partner), makeRunner: { runner })
        let context = try collected.map { try self.context(partner: partner, vendor: vendor, collected: $0, token: token) }
            ?? self.context(partner: partner, vendor: vendor, token: token)
        return try await plugin.preValidation(context).toJSON()
    }

    private var paths: [String] { StubURLProtocol.paths(host: Self.host) }

    // MARK: Session

    @Test func widgetDataThreeDSSettingsReachTheSession() throws {
        func settings(_ blob: [String: Any]?) throws -> ThreeDSSettings? {
            try SessionCodec.decode(TestSessions.widgetData(threeDSSettings: blob)).paymentSession.threeDSSettings
        }
        #expect(try settings(["vendor": "PARTNER"]) == ThreeDSSettings(vendor: "PARTNER"))
        #expect(try settings(["vendor": "PARTNER"])?.isPurseHosted == false)
        #expect(try settings(["vendor": "NETCETERA"])?.isPurseHosted == true)
        #expect(try settings(nil) == nil)
    }

    // MARK: Before /validate

    @Test func paylineInitsThenValidatesWithTheNotificationAsSessionAndNoVaultToken() async throws {
        stub(init3DS: Self.methodLogs)
        let runner = FakeRunner([FrameMessage(origin: "https://api.purse-test.com", data: Self.notification)])

        let item = try await prevalidate("payline", runner: runner)

        let initBody = try #require(StubURLProtocol.body(for: "/3ds/init", host: Self.host)?.object)
        #expect(initBody["payment_data"]?["vault_vendor_token_id"]?.stringValue == "vft-1")
        #expect(initBody["partner_data"]?["browser"] != nil)
        #expect(runner.requests.first?.url == "https://3ds-acs.test.modirum.com/mdpayacs/3ds-method")
        #expect(runner.requests.first?.fields["threeDSMethodData"]?.stringValue == "md")
        #expect(item["payment_data"]?["vault_vendor_token_id"] == nil)
        #expect(item["partner_data"]?["session"]?.stringValue == Self.notification)
        #expect(item["payment_data"]?["card"]?["bin"]?.stringValue == "49701090")
        #expect(item["step_id"] == nil)
    }

    @Test func noCollectionRequestOrNoRunnerStillValidatesWithANullSession() async throws {
        stub(init3DS: #"{"step_id": 1, "plugin_result": {"status": "SUCCESS"}}"#)
        let runner = FakeRunner()
        let frictionless = try await prevalidate("payline", runner: runner)
        #expect(runner.requests.isEmpty)
        #expect(frictionless["partner_data"]?.objectValue?["session"] == .null)

        stub(init3DS: Self.methodLogs)
        let unhosted = try await prevalidate("payline", runner: nil)
        #expect(unhosted["partner_data"]?.objectValue?["session"] == .null)
        #expect(paths.contains { $0.hasSuffix("/3ds/init") })
    }

    @Test func messagesOtherThanTheNotificationDoNotEndTheCollection() async throws {
        stub(init3DS: Self.methodLogs)
        let runner = FakeRunner([
            FrameMessage(origin: "https://api.purse-test.com", data: "not base64"),
            FrameMessage(origin: "https://api.purse-test.com", data: Data(#"{"other":1}"#.utf8).base64EncodedString()),
        ])
        let item = try await prevalidate("payline", runner: runner)
        #expect(item["partner_data"]?.objectValue?["session"] == .null)
    }

    @Test func centralpayWaitsForNavigationAndDiscardsTheResult() async throws {
        stub(init3DS: Self.methodLogs)
        let runner = FakeRunner([FrameMessage(origin: "https://api.purse-test.com", data: Self.notification)])
        let item = try await prevalidate("centralpay", runner: runner)
        #expect(runner.requests.first?.listenForNavigation == true)
        #expect(item["partner_data"]?.objectValue?["session"] == .null)
        #expect(item["payment_data"]?["vault_vendor_token_id"] == nil)
    }

    @Test func worldpaySendsCardinalsSessionId() async throws {
        stub(init3DS: #"""
        {"plugin_result": {"logs": {"redirection_url": "https://centinelapistag.cardinalcommerce.com/V1/Cruise/Collect",
         "redirection_json": "{\"Bin\":\"400000\",\"JWT\":\"jwt\"}"}}}
        """#)
        let cardinal = "https://centinelapistag.cardinalcommerce.com"
        let runner = FakeRunner([
            FrameMessage(origin: cardinal, data: #"{"MessageType":"profile.started"}"#),
            FrameMessage(origin: cardinal, data: #"{"MessageType":"profile.completed","SessionId":"0_abc","Status":true}"#),
        ])
        let item = try await prevalidate("worldpay", runner: runner)
        #expect(runner.requests.first?.fields["JWT"]?.stringValue == "jwt")
        #expect(item["partner_data"]?["session"]?.stringValue == "0_abc")
    }

    @Test func cybersourceInitsThen3DSInitsAndValidatesOnThe3DSInitStep() async throws {
        stub(
            init3DS: #"""
            {"step_id": 9, "plugin_result": {"logs": {"redirection_url": "https://centinelapistag.cardinalcommerce.com/V1/Cruise/Collect",
             "redirection_json": "{\"JWT\":\"ddc\"}"}}}
            """#,
            initBody: #"{"status":{"state":"SUCCESS"},"step_id":3}"#
        )
        let runner = FakeRunner([FrameMessage(
            origin: "https://centinelapistag.cardinalcommerce.com",
            data: #"{"MessageType":"profile.completed","SessionId":"0_cs","Status":true}"#
        )])

        let item = try await prevalidate("cybersource", runner: runner)

        #expect(paths.map { $0.hasSuffix("/3ds/init") ? "3ds/init" : "init" } == ["init", "3ds/init"])
        let init3DS = try #require(StubURLProtocol.body(for: "/3ds/init", host: Self.host)?.object)
        #expect(init3DS["step_id"] == nil, "web's /3ds/init names no step; cybersource answers 400 to one")
        #expect(item["step_id"]?.intValue == 9, "a step that is not /3ds/init's answers 412")
        #expect(item["partner_data"]?["session"]?.stringValue == "0_cs")
    }

    @Test func cybersourceKeepsItsInitUnderPurse3DSAndForASavedCard() async throws {
        stub(initBody: #"{"status":{"state":"SUCCESS"},"step_id":3}"#)
        let purse3DS = try await prevalidate("cybersource", runner: FakeRunner(), vendor: "NETCETERA")
        #expect(purse3DS["step_id"]?.intValue == 3)
        #expect(purse3DS["payment_data"]?["vault_vendor_token_id"]?.stringValue == "vft-1")

        stub(initBody: #"{"status":{"state":"SUCCESS"},"step_id":3}"#)
        let saved = try await prevalidate("cybersource", runner: FakeRunner(),
                                          token: PayToken(value: "tok-9", requiresCVV: false), collected: [:])
        #expect(saved["step_id"]?.intValue == 3)
        let initBody = try #require(StubURLProtocol.body(for: "/sessions/s/init", host: Self.host)?.object)
        #expect(initBody["payment_data"]?["token"]?.stringValue == "tok-9")
        #expect(!paths.contains { $0.hasSuffix("/3ds/init") }, "no vault token, no /3ds/init")
    }

    @Test func aSavedCardsCVVTokenGoesThrough3DSInitToo() async throws {
        stub(init3DS: Self.methodLogs)
        let runner = FakeRunner([FrameMessage(origin: "https://api.purse-test.com", data: Self.notification)])
        let item = try await prevalidate("payline", runner: runner, token: PayToken(value: "tok-1", requiresCVV: true))
        let initBody = try #require(StubURLProtocol.body(for: "/3ds/init", host: Self.host)?.object)
        #expect(initBody["payment_data"]?["vault_vendor_token_id"]?.stringValue == "vft-1")
        #expect(item["payment_data"]?["token"]?.stringValue == "tok-1")
        #expect(item["payment_data"]?["vault_vendor_token_id"] == nil)
        #expect(item["partner_data"]?["session"]?.stringValue == Self.notification)
    }

    @Test func purse3DSAndPSPsWithoutTheStepValidateAsBefore() async throws {
        stub()
        let purse3DS = try await prevalidate("payline", runner: FakeRunner(), vendor: "NETCETERA")
        let dalenys = try await prevalidate("dalenys", runner: FakeRunner())
        #expect(paths.isEmpty)
        #expect(purse3DS["payment_data"]?["vault_vendor_token_id"]?.stringValue == "vft-1")
        #expect(purse3DS["partner_data"]?["session"] == nil)
        #expect(dalenys["payment_data"]?["vault_vendor_token_id"]?.stringValue == "vft-1")
    }

    @Test func aRefused3DSInitFailsBeforeValidate() async throws {
        StubURLProtocol.reset(host: Self.host)
        StubURLProtocol.set("/3ds/init", .failure(400, #"{"error":"BAD_REQUEST"}"#), host: Self.host)
        await #expect(throws: PaymentAPIError.self) {
            _ = try await self.prevalidate("payline", runner: FakeRunner())
        }
        #expect(!paths.contains { $0.hasSuffix("/validate") })
    }

    // MARK: After /validate — the steps

    private static let next = "https://api.purse-test.com/payment/v2/client-sessions/s-1/redirection"

    private func validate(partner: String, logs: String, status: String = "SUCCESS", redirection: Bool = true) -> ValidationResult {
        let json = #"{"global_status":"\#(status)",\#(redirection ? #""redirection":{"url":"\#(Self.next)"},"# : "")"results":[{"partner":"\#(partner)","method":"creditcard","plugin_result":{"logs":\#(logs)}}]}"#
        return ValidationResult.fromJSON(try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    private static let lyraLogs = #"{"publicKey":"pk","authenticationUrl":"https://api.payzen.eu/auth/abc"}"#

    @Test func lyraOpensKrAuthenticateFromTheBrandsHostThenTheRedirection() async {
        let step = await External3DSRegistry.prepareStep(
            after: validate(partner: "payzen", logs: Self.lyraLogs), partner: "payzen", method: "creditcard", runner: nil,
            environment: .test
        )
        #expect(step == .show(.lyra(
            scriptURL: "https://static.payzen.eu/static/js/authenticate-client/V1.0/kr-authenticate.umd.js",
            publicKey: "pk", operationURL: "https://api.payzen.eu/auth/abc", nextURL: Self.next
        )))
    }

    @Test func theStepAppliesOnlyAfterASuccessWithARedirectionAndWithoutPurse3DS() {
        func applies(_ result: ValidationResult, _ partner: String = "payzen", vendor: String? = "PARTNER") -> Bool {
            External3DSRegistry.stepApplies(after: result, partner: partner, method: "creditcard",
                                            settings: vendor.map { ThreeDSSettings(vendor: $0) })
        }
        #expect(applies(validate(partner: "payzen", logs: Self.lyraLogs)))
        #expect(applies(validate(partner: "sogecommerce", logs: Self.lyraLogs), "sogecommerce"))
        #expect(!applies(validate(partner: "payzen", logs: "{}")), "frictionless Lyra: no step")
        #expect(!applies(validate(partner: "payzen", logs: Self.lyraLogs, status: "FAILED")))
        #expect(!applies(validate(partner: "payzen", logs: Self.lyraLogs, redirection: false)))
        #expect(!applies(validate(partner: "payzen", logs: Self.lyraLogs), vendor: "NETCETERA"))
        #expect(!applies(validate(partner: "dalenys", logs: Self.lyraLogs), "dalenys"))
        #expect(applies(validate(partner: "axepta", logs: "{}"), "axepta"), "axepta always ran past /validate")
    }

    /// Web's `vaultExtras` maps partner → method: every step is the PSP's `creditcard`'s.
    @Test func theRegistryKeysAStepOnPartnerAndMethod() {
        #expect(External3DSRegistry.forMethod(partner: "payzen", method: "creditcard")?.challenge == .lyra(brand: "payzen"))
        #expect(External3DSRegistry.forMethod(partner: "payzen", method: "bancontact") == nil)
        #expect(External3DSRegistry.forMethod(partner: "payline", method: "bancontact") == nil)
        #expect(External3DSRegistry.forMethod(partner: "dalenys", method: "creditcard") == nil)
    }

    private static func b64(_ json: String) -> String { Data(json.utf8).base64EncodedString() }

    private static let axeptaLogs = #"{"redirection_url":"https://acs.axepta.example/3ds-method","redirection_json":"{\"threeDSMethodData\":\"md\"}"}"#

    @Test func axeptaRunsTheMethodThenTheChallengeWhenAsked() async {
        let runner = FakeRunner([
            FrameMessage(origin: "https://acs.axepta.example", data: "not base64"),
            FrameMessage(origin: "https://acs.axepta.example",
                         data: Self.b64(#"{"acsURL":"https://acs.bank.example/creq","base64EncodedChallengeRequest":"creq-1"}"#)),
        ])
        let step = await AxeptaChallenge.prepare(result: validate(partner: "axepta", logs: Self.axeptaLogs),
                                                 method: "creditcard", nextURL: Self.next, runner: runner)
        #expect(runner.requests.first?.onlyFromFrame == true)
        #expect(runner.requests.first?.timeout == .seconds(45))
        #expect(step == .show(.frame(url: "https://acs.bank.example/creq", fields: ["creq": "creq-1"],
                                     end: .axepta, timeout: .seconds(600), nextURL: Self.next)))
        #expect(FrameEnd.axepta.ends(FrameMessage(origin: "x", data: Self.b64(#"{"PayID":"p"}"#))))
        #expect(!FrameEnd.axepta.ends(FrameMessage(origin: "x", data: Self.b64(#"{"other":1}"#))))
    }

    @Test func axeptaFrictionlessSilentOrUnhostedGoesOnToTheRedirection() async {
        let frictionless = FakeRunner([FrameMessage(origin: "x", data: Self.b64(#"{"PayID":"p"}"#))])
        let result = validate(partner: "axepta", logs: Self.axeptaLogs)
        #expect(await AxeptaChallenge.prepare(result: result, method: "creditcard", nextURL: Self.next, runner: frictionless)
                == .continue(nextURL: Self.next))
        #expect(await AxeptaChallenge.prepare(result: result, method: "creditcard", nextURL: Self.next, runner: FakeRunner())
                == .continue(nextURL: Self.next))
        #expect(await AxeptaChallenge.prepare(result: result, method: "creditcard", nextURL: Self.next, runner: nil)
                == .continue(nextURL: Self.next))
    }

    @Test func cybersourceStepUpOrFrictionless() {
        let stepUp = #"{"redirection_url":"https://centinelapistag.cardinalcommerce.com/V2/Cruise/StepUp","redirection_json":"{\"JWT\":\"j\"}"}"#
        #expect(CybersourceChallenge.prepare(result: validate(partner: "cybersource", logs: stepUp), method: "creditcard",
                                             nextURL: Self.next, environment: .test)
                == .show(.frame(url: "https://centinelapistag.cardinalcommerce.com/V2/Cruise/StepUp", fields: ["JWT": "j"],
                                end: .cybersource(returnOrigins: ["https://cdn.purse-test.com", "https://cdn.purse-dev.com"]),
                                timeout: .seconds(600), nextURL: Self.next)))
        #expect(CybersourceChallenge.prepare(result: validate(partner: "cybersource", logs: "{}"), method: "creditcard",
                                             nextURL: Self.next, environment: .test)
                == .continue(nextURL: Self.next))
    }

    @Test func cybersourceEndsOnTheReturnPageOrCardinalsError() {
        let back = Self.b64(#"{"source":"purse-return","params":{"s":"ok"}}"#)
        func ends(_ origin: String, _ data: String, _ environment: PurseEnvironment = .test) -> Bool {
            CybersourceChallenge.ends(FrameMessage(origin: origin, data: data),
                                      returnOrigins: CybersourceChallenge.returnOrigins(environment))
        }
        #expect(ends("https://cdn.purse-test.com", back))
        #expect(ends("https://cdn.purse-dev.com", back))
        #expect(ends("https://cdn.purse-secure.com", back, .production))
        #expect(ends("https://cdn.purse-sandbox.com", back, .sandbox))
        #expect(ends("https://centinelapistag.cardinalcommerce.com", #"{"MessageType":"stepUp.error"}"#))
        #expect(!ends("https://evil.example", back))
        #expect(!ends("https://cdn.purse-test.com", Self.b64(#"{"source":"purse-return"}"#)))
        #expect(!ends("https://evilcardinalcommerce.com", #"{"MessageType":"stepUp.error"}"#))
        // Web's RETURN_ORIGINS_BY_ENV: only the session environment's CDN.
        #expect(!ends("https://cdn.purse-secure.com", back), "production CDN on a test session")
        #expect(!ends("https://cdn.purse-test.com", back, .production), "test CDN on a production session")
        #expect(!ends("https://cdn.purse-sandbox.com", back, .production))
    }

    // MARK: Pages and origins

    @Test func theOriginCheckIsWebs() {
        let target = "https://3ds-acs.test.modirum.com/mdpayacs/3ds-method"
        #expect(FrameOrigins.isAllowed(FrameOrigins.hostOrigin, targetURL: target))
        #expect(FrameOrigins.isAllowed("https://3ds-acs.test.modirum.com", targetURL: target))
        #expect(FrameOrigins.isAllowed("https://api.purse-live.com", targetURL: target))
        #expect(!FrameOrigins.isAllowed("https://evil.example", targetURL: target))
        #expect(!FrameOrigins.isAllowed("https://3ds-acs.test.modirum.com:8443", targetURL: target))
        #expect(!FrameOrigins.isAllowed("https://api.purse-test.com.evil.example", targetURL: target))
        #expect(!FrameOrigins.isAllowed("null", targetURL: target))
    }

    @Test func onlyHttpsIsPostedTo() {
        #expect(FrameOrigins.isPostable("https://acs.example/creq"))
        #expect(!FrameOrigins.isPostable("javascript:alert(1)"))
        #expect(!FrameOrigins.isPostable("http://acs.example/creq"))
        #expect(!FrameOrigins.isPostable("data:text/html,x"))
        #expect(ThreeDSChallengeViewController.page(for: .frame(url: "javascript:alert(1)", fields: [:], end: .axepta,
                                                                timeout: .seconds(1), nextURL: "")) == nil)
    }

    @Test func thePagesCannotBeBrokenOutOfByAValueFromTheAPI() {
        let hostile = "x\"</script><script>alert(1)</script><!--'\u{2028}"
        let hidden = ThreeDSPages.hiddenFrame(HiddenFrameRequest(url: "https://acs.example/m?\(hostile)",
                                                                  fields: ["threeDSMethodData": .string(hostile)]))
        let lyra = LyraChallenge.page(scriptURL: LyraChallenge.scriptURL(for: "payzen")!, publicKey: hostile, operationURL: hostile)
        let frame = ThreeDSChallengeViewController.framePage(url: "https://acs.example/\(hostile)", fields: ["creq": .string(hostile)])
        for page in [hidden, frame] {
            #expect(page.components(separatedBy: "</script>").count == 2, "only the page's own script")
            #expect(!page.contains("<!--"))
        }
        #expect(lyra.components(separatedBy: "</script>").count == 4)
        #expect(!lyra.contains("<!--"))
        #expect(ThreeDSPages.jsString("a\"b\\c</") == #""a\"b\\c\u003c/""#)
    }
}
