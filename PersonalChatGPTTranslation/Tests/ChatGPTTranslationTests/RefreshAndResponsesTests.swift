import XCTest
@testable import ChatGPTTranslation

final class RefreshTests: SIWCTestCase {
    func testSingleFlightRotatesAndPersistsAsOneRecord() async throws {
        let storage = MemoryStorage(); try seeded(storage, expired: true)
        let counts = Counts()
        let auth = ChatGPTAuthorization(transport: MockTransport { request in
            if request.url == Wire.token {
                await counts.increment(); try await Task.sleep(nanoseconds: 40_000_000)
                XCTAssertEqual(form(request.httpBody)["refresh_token"], "old-refresh")
                XCTAssertNil(form(request.httpBody)["scope"])
                return (try json(["access_token": "rotated-access", "refresh_token": "rotated-refresh", "token_type": "Bearer", "expires_in": 3600]), 200)
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer rotated-access")
            return (Data("{}".utf8), 200)
        }, storage: storage)
        async let first = auth.sendAuthorized(url: Wire.models, maximumBytes: 1000)
        async let second = auth.sendAuthorized(url: Wire.models, maximumBytes: 1000)
        _ = try await (first, second)
        let count = await counts.refreshes; XCTAssertEqual(count, 1)
        let saved = try JSONDecoder().decode(Credential.self, from: storage.read("connection.primary.credential")!)
        XCTAssertEqual(saved.refreshToken, "rotated-refresh"); XCTAssertEqual(saved.accessToken, "rotated-access")
    }
    func testInvalidGrantClearsTokensButRetainsClientMapping() async throws {
        let storage = MemoryStorage(); try seeded(storage, expired: true)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in (try json(["error": "invalid_grant"]), 400) }, storage: storage)
        await expect(.signedOut) { _ = try await auth.sendAuthorized(url: Wire.models, maximumBytes: 1000) }
        XCTAssertNil(try storage.read("connection.primary.credential")); XCTAssertNotNil(try storage.read("connection.primary.registration"))
    }
    func testNetworkRefreshFailureDoesNotEraseCredentials() async throws {
        let storage = MemoryStorage(); try seeded(storage, expired: true)
        let before = try storage.read("connection.primary.credential")
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in throw SIWCError.network }, storage: storage)
        await expect(.network) { _ = try await auth.sendAuthorized(url: Wire.models, maximumBytes: 1000) }
        XCTAssertEqual(try storage.read("connection.primary.credential"), before)
    }
    func testCancelledWaiterDoesNotLoseRotatedRefreshToken() async throws {
        let storage = MemoryStorage(); try seeded(storage, expired: true)
        let counts = Counts()
        let auth = ChatGPTAuthorization(transport: MockTransport { request in
            if request.url == Wire.token {
                await counts.increment(); try await Task.sleep(nanoseconds: 60_000_000)
                return (try json(["access_token": "rotated-access", "refresh_token": "rotated-refresh", "token_type": "Bearer", "expires_in": 3600]), 200)
            }
            return (Data("{}".utf8), 200)
        }, storage: storage)
        let waiter = Task { try await auth.sendAuthorized(url: Wire.models, maximumBytes: 1000) }
        for _ in 0..<100 {
            let count = await counts.refreshes
            if count > 0 { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        waiter.cancel()
        do { _ = try await waiter.value; XCTFail("Cancelled waiter must fail") } catch is CancellationError {} catch { XCTFail("Unexpected cancellation error") }
        let saved = try JSONDecoder().decode(Credential.self, from: storage.read("connection.primary.credential")!)
        XCTAssertEqual(saved.refreshToken, "rotated-refresh")
    }
    func testLogoutCancelsInferenceAndNeverResurrectsTokens() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let started = expectation(description: "Inference started")
        let auth = ChatGPTAuthorization(transport: MockTransport { request in
            if request.url?.path.hasSuffix("/revoke") == true { return (Data(), 503) }
            started.fulfill(); try await Task.sleep(nanoseconds: 5_000_000_000)
            return (Data("{}".utf8), 200)
        }, storage: storage)
        let task = Task { try await auth.sendAuthorized(url: Wire.models, maximumBytes: 1000) }
        await fulfillment(of: [started], timeout: 2)
        let revoked = try await auth.signOut(); XCTAssertFalse(revoked)
        do { _ = try await task.value; XCTFail("Request must be cancelled") } catch {}
        XCTAssertNil(try storage.read("connection.primary.credential"))
        XCTAssertNotNil(try storage.read("connection.primary.registration"))
    }
}

final class ResponsesTests: SIWCTestCase {
    func sse(_ events: [[String: Any]]) throws -> Data {
        Data(try events.map { "data: " + String(data: try json($0), encoding: .utf8)! + "\n\n" }.joined().utf8)
    }
    let delta: [String: Any] = ["type": "response.output_text.delta", "delta": "你好"]
    let done: [String: Any] = ["type": "response.completed", "response": ["status": "completed"]]
    func testSuccessOnlyAfterTerminalCompleted() throws {
        XCTAssertEqual(try ResponsesSSE.translation(sse([delta, done])), "你好")
        XCTAssertThrowsError(try ResponsesSSE.translation(sse([delta]))) { XCTAssertEqual($0 as? SIWCError, .interrupted) }
        for terminal in ["response.failed", "response.incomplete", "error", "response.refusal.delta"] {
            XCTAssertThrowsError(try ResponsesSSE.translation(sse([delta, ["type": terminal]])))
        }
        var missingBoundary = try sse([delta, done]); missingBoundary.removeLast()
        XCTAssertThrowsError(try ResponsesSSE.translation(missingBoundary))
    }
    func testCRLFAndSizeCaps() throws {
        let crlf = String(data: try sse([delta, done]), encoding: .utf8)!.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertEqual(try ResponsesSSE.translation(Data(crlf.utf8)), "你好")
        XCTAssertThrowsError(try ResponsesSSE.translation(Data(repeating: 65, count: 1_048_577))) { XCTAssertEqual($0 as? SIWCError, .tooLarge) }
        XCTAssertThrowsError(try ResponsesSSE.translation(sse([["type": "response.output_text.delta", "delta": String(repeating: "x", count: 262_145)], done])))
        XCTAssertThrowsError(try ResponsesSSE.translation(sse([delta, done, delta])))
    }
    func testCatalogAndResponsesWireFormatNoPaidFallback() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let auth = ChatGPTAuthorization(transport: MockTransport { request in
            if request.url == Wire.models {
                return (try json(["models": [["slug": "allowed-slug", "display_name": "Allowed", "visibility": "list"],
                                             ["slug": "hidden", "display_name": "Hidden", "visibility": "hidden"]]]), 200)
            }
            XCTAssertEqual(request.url, Wire.responses)
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            XCTAssertEqual(body["model"] as? String, "allowed-slug")
            XCTAssertEqual(body["store"] as? Bool, false); XCTAssertEqual(body["stream"] as? Bool, true)
            XCTAssertNotNil(body["instructions"]); XCTAssertNotNil(body["input"] as? [[String: Any]])
            for forbidden in ["messages", "temperature", "max_output_tokens", "previous_response_id"] { XCTAssertNil(body[forbidden]) }
            return (try self.sse([self.delta, self.done]), 200)
        }, storage: storage)
        let translator = ChatGPTTranslator(authorization: auth)
        let input = ChatGPTTranslationInput(text: "Hello", isSecretChat: false, isProtected: false, isEphemeral: false)
        let result = try await translator.translate(input, targetLanguage: "zh-Hans", modelSlug: "allowed-slug", confirmed: true)
        XCTAssertEqual(result, "你好")
        await expect(.invalidModel) { _ = try await translator.translate(input, targetLanguage: "zh", modelSlug: "hidden", confirmed: true) }
        await expect(.consentRequired) { _ = try await translator.translate(input, targetLanguage: "zh", modelSlug: "allowed-slug", confirmed: false) }
        let protected = ChatGPTTranslationInput(text: "Private", isSecretChat: false, isProtected: true, isEphemeral: false)
        await expect(.blockedText) { _ = try await translator.translate(protected, targetLanguage: "zh", modelSlug: "allowed-slug", confirmed: true) }
    }
}

private final class FailingRotationStorage: SIWCStorage {
    let base: MemoryStorage
    init(_ base: MemoryStorage) { self.base = base }
    func read(_ account: String) throws -> Data? { try base.read(account) }
    func remove(_ account: String) throws { try base.remove(account) }
    func write(_ data: Data, account: String) throws {
        if account.hasSuffix(".credential") { throw SIWCError.keychain }
        try base.write(data, account: account)
    }
}
final class RotationPersistenceTests: SIWCTestCase {
    func testFailedRotationPersistenceNeverReusesOldRefreshToken() async throws {
        let base = MemoryStorage(); try seeded(base, expired: true)
        let counts = Counts()
        let auth = ChatGPTAuthorization(transport: MockTransport { request in
            XCTAssertEqual(request.url, Wire.token); await counts.increment()
            return (try json(["access_token": "rotated", "refresh_token": "new-refresh", "token_type": "Bearer", "expires_in": 3600]), 200)
        }, storage: FailingRotationStorage(base))
        for _ in 0..<2 {
            await expect(.keychain) { _ = try await auth.sendAuthorized(url: Wire.models, maximumBytes: 1000) }
        }
        let count = await counts.refreshes; XCTAssertEqual(count, 1)
        XCTAssertNil(try base.read("connection.primary.credential"))
    }
}
