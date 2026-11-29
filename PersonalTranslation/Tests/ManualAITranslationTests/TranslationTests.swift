import XCTest
@testable import ManualAITranslation

private final class MockTransport: TranslationTransport {
    var requests: [URLRequest] = []
    var status = 200
    var data = Data("{\"choices\":[{\"message\":{\"content\":\"译文\"}}]}".utf8)
    func send(_ request: URLRequest, maximumBytes: Int) async throws -> (Data, Int) {
        requests.append(request)
        return (data, status)
    }
}

final class TranslationTests: XCTestCase {
    private func selection(_ text: String = "Only selected text", secret: Bool = false, protected: Bool = false, ephemeral: Bool = false) -> TranslationSelection {
        TranslationSelection(text: text, isSecretChat: secret, isProtected: protected, isEphemeral: ephemeral)
    }
    private func config() throws -> ProviderConfiguration {
        try ProviderConfiguration(endpoint: "https://example.invalid/v1/chat/completions", model: "test-model", targetLanguage: "Chinese")
    }
    func testUnsafeConfigurationsRejected() {
        for url in ["http://example.invalid", "https://user:pass@example.invalid", "https://example.invalid?key=x", "https://example.invalid#key", "file:///tmp/key"] {
            XCTAssertThrowsError(try ProviderConfiguration(endpoint: url, model: "test", targetLanguage: "Chinese"))
        }
        XCTAssertThrowsError(try ProviderConfiguration(endpoint: "https://example.invalid", model: "", targetLanguage: "Chinese"))
    }
    func testConsentRequiredMakesZeroRequests() async throws {
        let mock = MockTransport()
        do { _ = try await TranslationProvider(transport: mock).translate(selection(), configuration: config(), apiKey: "dummy-not-a-secret", confirmed: false); XCTFail("must reject") }
        catch { XCTAssertEqual(error as? TranslationFailure, .consentRequired) }
        XCTAssertTrue(mock.requests.isEmpty)
    }
    func testSensitiveSelectionsMakeZeroRequests() async throws {
        let mock = MockTransport()
        for text in [selection(secret: true), selection(protected: true), selection(ephemeral: true)] {
            do { _ = try await TranslationProvider(transport: mock).translate(text, configuration: config(), apiKey: "dummy-not-a-secret", confirmed: true); XCTFail("must reject") }
            catch { XCTAssertEqual(error as? TranslationFailure, .blocked) }
        }
        XCTAssertTrue(mock.requests.isEmpty)
    }
    func testLengthAndEmptySelection() {
        XCTAssertThrowsError(try selection(" ").validate())
        XCTAssertThrowsError(try selection(String(repeating: "a", count: 12_001)).validate())
        XCTAssertNoThrow(try selection(String(repeating: "a", count: 12_000)).validate())
    }
    func testOnlySelectedTextIsSent() async throws {
        let mock = MockTransport()
        let result = try await TranslationProvider(transport: mock).translate(selection(), configuration: config(), apiKey: "dummy-not-a-secret", confirmed: true)
        XCTAssertEqual(result, "译文")
        XCTAssertEqual(mock.requests.count, 1)
        let request = try XCTUnwrap(mock.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.timeoutInterval, 30)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), Set(["model", "messages", "stream"]))
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[1], ["role": "user", "content": "Only selected text"])
    }
    func testProviderErrorsAreSanitizedAndNotRetried() async throws {
        for (status, expected) in [(401, TranslationFailure.unauthorized), (403, .unauthorized), (429, .rateLimited), (500, .network), (302, .network)] {
            let mock = MockTransport(); mock.status = status
            mock.data = Data("sensitive-provider-error-body".utf8)
            do { _ = try await TranslationProvider(transport: mock).translate(selection(), configuration: config(), apiKey: "dummy-not-a-secret", confirmed: true); XCTFail("must fail") }
            catch { XCTAssertEqual(error as? TranslationFailure, expected) }
            XCTAssertEqual(mock.requests.count, 1)
        }
    }
    func testResponseLimitAndMalformedJSON() async throws {
        let mock = MockTransport()
        for (data, expected) in [(Data(repeating: 65, count: 262_145), TranslationFailure.responseTooLarge), (Data("bad json".utf8), .invalidResponse)] {
            mock.data = data
            do { _ = try await TranslationProvider(transport: mock).translate(selection(), configuration: config(), apiKey: "dummy-not-a-secret", confirmed: true); XCTFail("must fail") }
            catch { XCTAssertEqual(error as? TranslationFailure, expected) }
        }
    }
    func testMissingOrInjectedKeyMakesZeroRequests() async throws {
        let mock = MockTransport()
        for key in ["", "x\r\ny"] {
            do { _ = try await TranslationProvider(transport: mock).translate(selection(), configuration: config(), apiKey: key, confirmed: true); XCTFail("must fail") }
            catch { XCTAssertEqual(error as? TranslationFailure, .missingKey) }
        }
        XCTAssertTrue(mock.requests.isEmpty)
    }
    func testCancelledTaskMakesZeroRequests() async throws {
        let mock = MockTransport()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await TranslationProvider(transport: mock).translate(selection(), configuration: config(), apiKey: "dummy-not-a-secret", confirmed: true)
        }
        do { _ = try await task.value; XCTFail("must cancel") } catch is CancellationError {} catch { XCTFail("wrong error") }
        XCTAssertTrue(mock.requests.isEmpty)
    }
    func testKeychainRoundTripAndDelete() throws {
        let keychain = TranslationKeychain(service: "org.personal.translation.tests.\(UUID().uuidString)")
        defer { try? keychain.clear() }
        XCTAssertNil(try keychain.read())
        try keychain.save("dummy-not-a-secret")
        XCTAssertEqual(try keychain.read(), "dummy-not-a-secret")
        try keychain.save("second-dummy")
        XCTAssertEqual(try keychain.read(), "second-dummy")
        try keychain.clear()
        XCTAssertNil(try keychain.read())
    }
}
