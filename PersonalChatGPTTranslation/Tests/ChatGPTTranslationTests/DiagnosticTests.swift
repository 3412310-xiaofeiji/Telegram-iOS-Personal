import XCTest
@testable import ChatGPTTranslation

final class DiagnosticTests: SIWCTestCase {
    func testUntrustedErrorsCannotExportSecrets() {
        let log = SIWCDiagnostics()
        let marker = "SENSITIVE-code-token-cookie-key-chat-body"
        log.record(.authorizationFailed, error: NSError(domain: marker, code: 123,
                   userInfo: [NSLocalizedDescriptionKey: marker, NSURLErrorFailingURLErrorKey: marker]))
        log.record(.modelsFailed, error: NSError(domain: NSURLErrorDomain, code: -1202,
                   userInfo: [NSLocalizedDescriptionKey: marker]))
        XCTAssertFalse(log.snapshot().contains(marker))
        XCTAssertTrue(log.snapshot().contains("unclassified_failure"))
        XCTAssertTrue(log.snapshot().contains("tls_security_failed"))
    }
    func testBoundedMemoryAndClear() {
        let log = SIWCDiagnostics()
        for _ in 0..<200 { log.record(.modelsStart) }
        XCTAssertEqual(log.snapshot().components(separatedBy: "modelsStart").count - 1, 160)
        log.clear()
        XCTAssertFalse(log.snapshot().contains("modelsStart"))
        log.record(.groupBatch, processed: 200, total: 300, skipped: 0, batches: 2)
        XCTAssertTrue(log.snapshot().contains("batches=2"))
    }
    func testCancellationAndSafeStatusClasses() {
        XCTAssertEqual(SIWCDiagnostics.safeError(SIWCError.backgroundCancelled), "background_cancelled")
        XCTAssertEqual(SIWCDiagnostics.safeError(SIWCError.authorizationUserCancelled), "authorization_user_cancelled")
        XCTAssertEqual(SIWCDiagnostics.safeError(SIWCError.http(403)), "permission_or_eligibility_denied")
        XCTAssertEqual(SIWCDiagnostics.safeError(SIWCError.http(404)), "endpoint_unsupported")
        XCTAssertEqual(SIWCDiagnostics.safeError(SIWCError.http(429)), "rate_or_usage_limit")
    }
    func testModelsHTTPFailureDoesNotExportServerBody() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in
            (Data("SENSITIVE-server-error-body".utf8), 403)
        }, storage: storage)
        await expect(.http(403)) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        let text = auth.diagnostics.snapshot()
        XCTAssertTrue(text.contains("modelsHTTP http=403"))
        XCTAssertTrue(text.contains("permission_or_eligibility_denied"))
        XCTAssertFalse(text.contains("SENSITIVE-server-error-body"))
        XCTAssertFalse(text.contains("old-access"))
    }
    func testAPIKeyModelSchemaIsNotPlanEligibility() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in
            (try json(["data": [["id": "not-proof-of-plan-access"]]]), 200)
        }, storage: storage)
        await expect(.protocolViolation) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        XCTAssertTrue(auth.diagnostics.snapshot().contains("modelsUnsupportedSchema"))
    }
    func testCountsWithoutModelOrAccountNames() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in
            (try json(["models": [["slug": "private-model", "display_name": "private-name", "visibility": "list"],
                                   ["visibility": "hidden"]]]), 200)
        }, storage: storage)
        let models = try await ChatGPTTranslator(authorization: auth).models()
        XCTAssertEqual(models.count, 1)
        let text = auth.diagnostics.snapshot()
        XCTAssertTrue(text.contains("modelsParsed received=2 accepted=1"))
        XCTAssertFalse(text.contains("private-model")); XCTAssertFalse(text.contains("private-name"))
        XCTAssertFalse(text.contains("subject")); XCTAssertFalse(text.contains("oaiapp_test"))
    }
    func testMissingPermissionStopsBeforeHTTP() async throws {
        let storage = MemoryStorage(); try seeded(storage, scopes: ["openid"])
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in XCTFail("must not send"); throw SIWCError.network }, storage: storage)
        await expect(.planPermissionRequired) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        XCTAssertTrue(auth.diagnostics.snapshot().contains("permissionMissing"))
        XCTAssertFalse(auth.diagnostics.snapshot().contains("modelsHTTP"))
    }
}
