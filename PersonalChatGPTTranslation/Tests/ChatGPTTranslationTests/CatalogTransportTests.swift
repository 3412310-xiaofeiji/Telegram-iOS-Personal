import XCTest
@testable import ChatGPTTranslation

private final class CatalogFixtureProtocol: URLProtocol {
    struct Fixture {
        let headers: [String: String]
        let chunks: [Data]
        let status: Int
    }
    private static let lock = NSLock()
    private static var fixtures: [String: Fixture] = [:]
    static func request(headers: [String: String], chunks: [Data], status: Int = 200) -> URLRequest {
        let url = URL(string: "https://api.openai.com/v1/models?fixture=" + UUID().uuidString)!
        lock.lock(); fixtures[url.absoluteString] = Fixture(headers: headers, chunks: chunks, status: status); lock.unlock()
        return URLRequest(url: url)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); let fixture = Self.fixtures.removeValue(forKey: request.url!.absoluteString); Self.lock.unlock()
        guard let fixture = fixture else { client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: fixture.status, httpVersion: "HTTP/1.1", headerFields: fixture.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in fixture.chunks { client?.urlProtocol(self, didLoad: chunk) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class CatalogTransportTests: XCTestCase {
    private func transport() -> SIWCHTTP { SIWCHTTP(protocolClasses: [CatalogFixtureProtocol.self]) }

    func testDeclaredLengthOverCapReportsHeadersWithoutBody() async throws {
        let request = CatalogFixtureProtocol.request(headers: ["Content-Length": "17", "Content-Type": "application/json; charset=utf-8"], chunks: [Data(repeating: 65, count: 17)], status: 403)
        let log = SIWCDiagnostics()
        do {
            _ = try await transport().send(request, maximumBytes: 16, observe: { meta in
                log.record(.modelsHTTP, http: meta.http, metadata: meta)
            })
            XCTFail("Must not accept an oversized declaration")
        } catch let error as SIWCResponseLimitError {
            XCTAssertEqual(error.http, 403); XCTAssertEqual(error.content, .json)
            XCTAssertEqual(error.phase, .declaredLength); XCTAssertEqual(error.declared, 17)
            XCTAssertEqual(error.received, 0); XCTAssertEqual(error.cap, 16)
            log.record(.modelsFailed, error: error)
        }
        XCTAssertTrue(log.snapshot().contains("modelsHTTP http=403 http_phase=headers"))
        XCTAssertTrue(log.snapshot().contains("limit_phase=declared_length"))
        XCTAssertTrue(log.snapshot().contains("cap_bytes=16"))
    }

    func testUnknownLengthAtExactCapAcrossUnevenChunksSucceeds() async throws {
        let expected = Data(repeating: 66, count: 16)
        let request = CatalogFixtureProtocol.request(headers: ["Content-Type": "application/json"], chunks: [expected.prefix(1), expected.prefix(7), expected.prefix(8)])
        let (body, status) = try await transport().send(request, maximumBytes: 16)
        XCTAssertEqual(status, 200); XCTAssertEqual(body, expected)
    }

    func testUnknownLengthCapPlusOneFailsBeforeAppendingExtraByte() async throws {
        let request = CatalogFixtureProtocol.request(headers: ["Content-Type": "text/html"], chunks: [Data(repeating: 67, count: 8), Data(repeating: 68, count: 9)])
        do {
            _ = try await transport().send(request, maximumBytes: 16)
            XCTFail("Must not return a truncated body as success")
        } catch let error as SIWCResponseLimitError {
            XCTAssertEqual(error.phase, .receivedBytes); XCTAssertEqual(error.content, .html)
            XCTAssertEqual(error.declared, -1); XCTAssertEqual(error.received, 17); XCTAssertEqual(error.cap, 16)
        }
    }

    func testUntrustedContentTypeCannotEnterDiagnostics() {
        let marker = "secret-cookie-response-body"
        let log = SIWCDiagnostics()
        let error = SIWCResponseLimitError(http: 200, content: SIWCContentType(marker), declared: -1, received: 17, cap: 16, phase: .receivedBytes)
        log.record(.modelsFailed, error: error)
        XCTAssertFalse(log.snapshot().contains(marker))
        XCTAssertTrue(log.snapshot().contains("content_type=other"))
        XCTAssertEqual(SIWCDiagnostics.safeError(error), "response_too_large")
    }
    func testTwoMiBCatalogReceiptBoundariesAndObservedLargeJSON() async throws {
        for size in [850_906, 2_097_152] {
            let request = CatalogFixtureProtocol.request(headers: ["Content-Type": "application/json"], chunks: [Data(repeating: 32, count: size)])
            let (body, status) = try await transport().send(request, maximumBytes: 2_097_152)
            XCTAssertEqual(status, 200); XCTAssertEqual(body.count, size)
        }
        for declared in [false, true] {
            var headers = ["Content-Type": "application/json"]
            if declared { headers["Content-Length"] = "2097153" }
            let request = CatalogFixtureProtocol.request(headers: headers, chunks: [Data(repeating: 32, count: 2_097_153)])
            do { _ = try await transport().send(request, maximumBytes: 2_097_152); XCTFail("Never accept cap+1") }
            catch let error as SIWCResponseLimitError {
                XCTAssertEqual(error.cap, 2_097_152)
                XCTAssertEqual(error.phase, declared ? .declaredLength : .receivedBytes)
                XCTAssertEqual(error.received, declared ? 0 : 2_097_153)
            }
        }
    }
    func testLargerBudgetCannotBeRequestedForInferenceOrTokenEndpoint() async throws {
        for url in [Wire.responses, Wire.token] {
            do { _ = try await transport().send(URLRequest(url: url), maximumBytes: 2_097_152); XCTFail("Catalog-only allowance") }
            catch { XCTAssertEqual(error as? SIWCError, .network) }
        }
        do { _ = try await transport().send(URLRequest(url: Wire.models), maximumBytes: 2_097_153); XCTFail("Still bounded") }
        catch { XCTAssertEqual(error as? SIWCError, .network) }
    }

}
