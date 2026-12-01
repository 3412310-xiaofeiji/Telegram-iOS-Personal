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
            throw SIWCResponseLimitError(http: 200, content: .json, declared: -1, received: 262_145,
                                         cap: 262_144, phase: .receivedBytes)
        }, storage: storage)
        do {
            _ = try await ChatGPTTranslator(authorization: auth).models()
            XCTFail("Oversized catalogs cannot become partial model choices")
        } catch is SIWCResponseLimitError { }
        let log = auth.diagnostics.snapshot()
        XCTAssertTrue(log.contains("modelsFailed safe_error=response_too_large"))
        XCTAssertTrue(log.contains("response_http=200"))
        XCTAssertTrue(log.contains("received_bytes=262145 cap_bytes=262144"))
        XCTAssertFalse(log.contains("modelsParsed"))
    }
}
