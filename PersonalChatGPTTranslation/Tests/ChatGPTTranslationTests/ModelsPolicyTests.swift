import XCTest
@testable import ChatGPTTranslation

final class ModelsPolicyTests: SIWCTestCase {
    func testLogExportDisclosesOverwrittenEventsAndClearResetsCount() {
        let log = SIWCDiagnostics()
        for _ in 0..<200 { log.record(.modelsStart) }
        XCTAssertTrue(log.snapshot().contains("Earlier events overwritten: 40."))
        log.clear()
        XCTAssertTrue(log.snapshot().contains("Earlier events overwritten: 0."))
    }
    func testMalformedSSEJSONHasExplicitProtocolError() {
        XCTAssertThrowsError(try ResponsesSSE.translation(Data("data: not-json\n\n".utf8))) {
            XCTAssertEqual($0 as? SIWCError, .protocolViolation)
        }
    }
    func testMalformedJSONIsExplicitUnsupportedSchemaAndHasFinalFailure() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in
            (Data("<html>SENSITIVE-response-body</html>".utf8), 200)
        }, storage: storage)
        await expect(.protocolViolation) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        let log = auth.diagnostics.snapshot()
        XCTAssertTrue(log.contains("modelsUnsupportedSchema"))
        XCTAssertTrue(log.contains("modelsFailed safe_error=unsupported_or_invalid_schema"))
        XCTAssertFalse(log.contains("SENSITIVE-response-body"))
    }
    func testTranslationLogsFinalConsentFailureWithoutNetworkOrText() async throws {
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in
            XCTFail("No network before explicit consent"); throw SIWCError.network
        }, storage: MemoryStorage())
        let input = ChatGPTTranslationInput(text: "SENSITIVE-selected-message", isSecretChat: false, isProtected: false, isEphemeral: false)
        await expect(.consentRequired) {
            _ = try await ChatGPTTranslator(authorization: auth).translate(input, targetLanguage: "zh-Hans", modelSlug: "SENSITIVE-model", confirmed: false)
        }
        let log = auth.diagnostics.snapshot()
        XCTAssertTrue(log.contains("translationStart"))
        XCTAssertTrue(log.contains("translationFailed safe_error=confirmation_required"))
        XCTAssertFalse(log.contains("SENSITIVE"))
        XCTAssertFalse(log.contains("translationSucceeded"))
    }
    func testTransportLimitFailureRetainsSafeCountersInFinalModelFailure() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in
            throw SIWCResponseLimitError(http: 200, content: .json, declared: -1, received: 2_097_153,
                                         cap: 2_097_152, phase: .receivedBytes)
        }, storage: storage)
        do {
            _ = try await ChatGPTTranslator(authorization: auth).models()
            XCTFail("Oversized catalogs cannot become partial model choices")
        } catch is SIWCResponseLimitError { }
        let log = auth.diagnostics.snapshot()
        XCTAssertTrue(log.contains("modelsFailed safe_error=response_too_large"))
        XCTAssertTrue(log.contains("response_http=200"))
        XCTAssertTrue(log.contains("received_bytes=2097153 cap_bytes=2097152"))
        XCTAssertFalse(log.contains("modelsParsed"))
    }
    func testObserved831KiBCatalogAndLargerBoundedCatalogParse() async throws {
        for size in [850_906, 1_500_000, 2_097_152] {
            let storage = MemoryStorage(); try seeded(storage)
            var body = try json(["models": [["slug": "allowed", "display_name": "Allowed", "visibility": "list"]]])
            body.append(Data(repeating: 32, count: size - body.count))
            let auth = ChatGPTAuthorization(transport: MockTransport { _ in (body, 200) }, storage: storage)
            let models = try await ChatGPTTranslator(authorization: auth).models()
            XCTAssertEqual(models, [ChatGPTModel(slug: "allowed", displayName: "Allowed")])
        }
    }
    func testRaisedCapDoesNotAcceptPublicIDSchemaArraysOrTooManyModels() async throws {
        let bad: [Any] = [["data": [["id": "public-api-model"]]], ["id": "not-a-catalog"], [],
                          ["models": Array(repeating: ["visibility": "hidden"], count: 1025)],
                          ["models": [["visibility": "list", "slug": "duplicate", "display_name": "A"],
                                      ["visibility": "list", "slug": "duplicate", "display_name": "B"]]],
                          ["models": [["visibility": "list", "slug": String(repeating: "x", count: 257), "display_name": "A"]]],
                          ["models": [["visibility": "list", "slug": "valid", "display_name": String(repeating: "x", count: 513)]]]]
        for object in bad {
            let storage = MemoryStorage(); try seeded(storage)
            let auth = ChatGPTAuthorization(transport: MockTransport { _ in (try self.jsonFixture(object), 200) }, storage: storage)
            await expect(.protocolViolation) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        }
    }
    private func jsonFixture(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
    func testCatalogBeyondTwoMiBIsNotTruncatedIntoModelChoices() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in (Data(repeating: 32, count: 2_097_153), 200) }, storage: storage)
        await expect(.tooLarge) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        XCTAssertFalse(auth.diagnostics.snapshot().contains(" modelsParsed"))
    }

    func testCriticalErrorRetainedWhenProgressRingWrapsAndClearRemovesIt() {
        let log = SIWCDiagnostics()
        log.record(.modelsFailed, error: SIWCError.http(403))
        for _ in 0..<200 { log.record(.groupScanPage, processed: 100) }
        let snapshot = log.snapshot()
        XCTAssertTrue(snapshot.contains(" modelsFailed safe_error=permission_or_eligibility_denied"))
        XCTAssertTrue(snapshot.contains("level=error"))
        XCTAssertTrue(snapshot.contains("run="))
        XCTAssertTrue(snapshot.contains("Earlier events overwritten: 41."))
        log.clear()
        XCTAssertFalse(log.snapshot().contains(" modelsFailed safe_error="))
    }

}
