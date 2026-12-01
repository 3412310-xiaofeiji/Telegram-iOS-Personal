import XCTest
@testable import ChatGPTTranslation

final class IntegrationSecurityTests: SIWCTestCase {
    func testOpaqueRefreshPolicyNeverSendsRefresh() async throws {
        for opaque: Any in [NSNull(), 1790036132, "2026-11-30T10:00:00Z", ["unknown": true]] {
            let storage = MemoryStorage()
            try seeded(storage, expired: true)
            var object = try JSONSerialization.jsonObject(with: storage.read("connection.primary.credential")!) as! [String: Any]
            object["refreshBlocked"] = true
            try storage.write(json(object), account: "connection.primary.credential")
            let auth = ChatGPTAuthorization(transport: MockTransport { _ in
                XCTFail("Blocked policy must never contact token or inference endpoint: \(type(of: opaque))")
                throw SIWCError.network
            }, storage: storage)
            await expect(.refreshPolicyUnknown) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        }
    }

    func testOpaquePolicyDoesNotInvalidateUnexpiredTokenInsideRefreshWindow() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let old = try JSONDecoder().decode(Credential.self, from: storage.read("connection.primary.credential")!)
        let valid = Credential(clientID: old.clientID, subject: old.subject, accessToken: old.accessToken,
            refreshToken: old.refreshToken, idToken: old.idToken, expiresAt: Date().addingTimeInterval(60),
            scopes: old.scopes, refreshBlocked: true)
        try storage.write(JSONEncoder().encode(valid), account: "connection.primary.credential")
        let auth = ChatGPTAuthorization(transport: MockTransport { request in
            XCTAssertEqual(request.url, Wire.models, "Unknown policy must never trigger refresh")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
            return (try json(["models": []]), 200)
        }, storage: storage)
        _ = try await ChatGPTTranslator(authorization: auth).models()
        let log = auth.diagnostics.snapshot()
        // The export header documents refreshPolicyBlocked even when it never occurred.
        // Assert actual event rows, not explanatory prose, so this is a semantic guard.
        let sections = log.components(separatedBy: "\n---\n")
        XCTAssertEqual(sections.count, 2)
        let events = sections.last ?? ""
        XCTAssertTrue(events.contains(" credentialNearExpiry"))
        XCTAssertTrue(events.contains(" permissionGranted"))
        XCTAssertFalse(events.contains(" refreshStart"))
        XCTAssertFalse(events.contains(" refreshPolicyBlocked"))
    }

    func testPresenceOfUnknownRefreshFieldSurvivesRotation() async throws {
        for opaque: Any in [NSNull(), 1790036132, "2026-11-30T10:00:00Z", ["unknown": true]] {
            let storage = MemoryStorage(); try seeded(storage, expired: true)
            let transport = MockTransport { request in
                if request.url == Wire.token {
                    return (try json(["access_token": "rotated", "refresh_token": "replacement", "token_type": "Bearer", "expires_in": 3600, "earliest_refresh_at": opaque]), 200)
                }
                return (try json(["models": []]), 200)
            }
            let auth = ChatGPTAuthorization(transport: transport, storage: storage)
            _ = try await ChatGPTTranslator(authorization: auth).models()
            let saved = try JSONDecoder().decode(Credential.self, from: storage.read("connection.primary.credential")!)
            XCTAssertEqual(saved.refreshBlocked, true)
        }
    }

    func testNoConsentAndPrivacyFlagsNeverContactServer() async throws {
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in XCTFail("No network before consent/privacy checks"); throw SIWCError.network }, storage: MemoryStorage())
        let translator = ChatGPTTranslator(authorization: auth)
        let safe = ChatGPTTranslationInput(text: "chosen message", isSecretChat: false, isProtected: false, isEphemeral: false)
        await expect(.consentRequired) { _ = try await translator.translate(safe, targetLanguage: "zh-Hans", modelSlug: "model", confirmed: false) }
        for flags in [(true, false, false), (false, true, false), (false, false, true)] {
            let input = ChatGPTTranslationInput(text: "private", isSecretChat: flags.0, isProtected: flags.1, isEphemeral: flags.2)
            await expect(.blockedText) { _ = try await translator.translate(input, targetLanguage: "zh-Hans", modelSlug: "model", confirmed: true) }
        }
    }

    func testRefreshCannotRacePendingReauthorization() async throws {
        let storage = MemoryStorage(); try seeded(storage, expired: true)
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in XCTFail("Refresh must not overlap authorization"); throw SIWCError.network }, storage: storage)
        _ = try await auth.beginAuthorization(redirectURI: URL(string: "http://127.0.0.1:54321/auth/callback")!, appName: "test")
        await expect(.busy) { _ = try await ChatGPTTranslator(authorization: auth).models() }
        await auth.cancelAuthorization()
    }
}
