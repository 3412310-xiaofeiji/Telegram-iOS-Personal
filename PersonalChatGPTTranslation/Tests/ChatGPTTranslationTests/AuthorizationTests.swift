import XCTest
import CryptoKit
@testable import ChatGPTTranslation

final class AuthorizationTests: SIWCTestCase {
    func testRetiredLocalCleanupDoesNotReadOrRevokeOverNetwork() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        try storage.write(Data("synthetic-imported-key".utf8), account: "synthetic.imported.credential")
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in
            XCTFail("Local cleanup must never send a request"); return (Data(), 500)
        }, storage: storage)
        try await auth.clearRetiredLocalCredential()
        XCTAssertNil(try storage.read("connection.primary.credential"))
        XCTAssertEqual(try storage.read("synthetic.imported.credential"), Data("synthetic-imported-key".utf8))
    }

    let redirect = URL(string: "http://127.0.0.1:54321/auth/callback")!
    func testBootstrapFreshValuesStableHostAndCallbackRejections() async throws {
        let storage = MemoryStorage()
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in XCTFail("Callback must fail before network"); return (Data(), 500) }, storage: storage)
        let first = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机")
        let p = query(first)
        XCTAssertEqual(p["client_id"], "dynamic_agent_client")
        XCTAssertEqual(p["resource"], Wire.resource)
        XCTAssertEqual(p["agent_name_hint"], "小飞机")
        XCTAssertEqual(p["code_challenge_method"], "S256")
        await expect(.busy) { _ = try await auth.beginAuthorization(redirectURI: self.redirect, appName: "小飞机") }
        await expect(.invalidCallback) { _ = try await auth.completeAuthorization(callback: callback(first, state: "wrong")) }
        await expect(.invalidCallback) { _ = try await auth.completeAuthorization(callback: callback(first)) }
        let second = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机")
        let q = query(second)
        for key in ["state", "nonce", "code_challenge"] { XCTAssertNotEqual(p[key], q[key]) }
        XCTAssertEqual(p["ext_agent_host_id"], q["ext_agent_host_id"])
        await expect(.invalidCallback) { _ = try await auth.completeAuthorization(callback: callback(second, path: "/callback")) }
        let third = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机")
        await expect(.invalidCallback) { _ = try await auth.completeAuthorization(callback: callback(third, clientID: nil)) }
    }
    func testDuplicateStateAndDenial() async throws {
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in XCTFail("No exchange"); return (Data(), 500) }, storage: MemoryStorage())
        let start = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机")
        var duplicate = URLComponents(url: callback(start), resolvingAgainstBaseURL: false)!
        duplicate.queryItems!.append(URLQueryItem(name: "state", value: query(start)["state"]))
        await expect(.invalidCallback) { _ = try await auth.completeAuthorization(callback: duplicate.url!) }
        let next = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机")
        var denied = URLComponents(url: redirect, resolvingAgainstBaseURL: false)!
        denied.queryItems = [URLQueryItem(name: "state", value: query(next)["state"]), URLQueryItem(name: "error", value: "access_denied")]
        await expect(.denied) { _ = try await auth.completeAuthorization(callback: denied.url!) }
    }
    func testCompleteRegistrationValidatesSignatureAndUsesIssuedClient() async throws {
        let storage = MemoryStorage(), fixture = try SigningFixture()
        var nonce = "", verifierChallenge = ""
        let transport = MockTransport { request in
            if request.url == Wire.jwks { return (fixture.jwks, 200) }
            XCTAssertEqual(request.url, Wire.token)
            let fields = form(request.httpBody)
            XCTAssertEqual(fields["client_id"], "oaiapp_test")
            XCTAssertEqual(fields["redirect_uri"], self.redirect.absoluteString)
            XCTAssertNil(fields["client_secret"])
            XCTAssertEqual(Wire.b64(Data(SHA256.hash(data: Data(fields["code_verifier"]!.utf8)))), verifierChallenge)
            return (try json(["access_token": "new-access", "refresh_token": "new-refresh", "token_type": "Bearer", "expires_in": 3600,
                              "id_token": fixture.token(nonce: nonce), "scope": Wire.requestedScopes]), 200)
        }
        let auth = ChatGPTAuthorization(transport: transport, storage: storage)
        let start = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机")
        nonce = query(start)["nonce"]!; verifierChallenge = query(start)["code_challenge"]!
        let summary = try await auth.completeAuthorization(callback: callback(start))
        XCTAssertEqual(summary.clientID, "oaiapp_test"); XCTAssertTrue(summary.hasPlanPermission)
        let returning = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机")
        let params = query(returning)
        XCTAssertEqual(params["client_id"], "oaiapp_test"); XCTAssertNil(params["agent_name_hint"])
        XCTAssertNotNil(params["id_token_hint"])
        await expect(.identityChanged) { _ = try await auth.completeAuthorization(callback: callback(returning, clientID: "oaiapp_other")) }
    }
    func testForgedSignInDoesNotPersistOrReplaceActiveAccount() async throws {
        let storage = MemoryStorage(); try seeded(storage)
        let before = try storage.read("connection.primary.credential")
        let signer = try SigningFixture(), trusted = try SigningFixture()
        var nonce = ""
        let auth = ChatGPTAuthorization(transport: MockTransport { request in
            if request.url == Wire.jwks { return (trusted.jwks, 200) }
            return (try json(["access_token": "fake", "token_type": "Bearer", "expires_in": 3600,
                              "scope": Wire.requestedScopes, "id_token": signer.token(nonce: nonce)]), 200)
        }, storage: storage)
        let start = try await auth.beginAuthorization(redirectURI: redirect, appName: "小飞机"); nonce = query(start)["nonce"]!
        await expect(.invalidToken) { _ = try await auth.completeAuthorization(callback: callback(start)) }
        XCTAssertEqual(try storage.read("connection.primary.credential"), before)
    }
    func testScopesAreNotAssumedFromAccountPlan() async throws {
        let storage = MemoryStorage(); try seeded(storage, scopes: ["openid"])
        let auth = ChatGPTAuthorization(transport: MockTransport { _ in XCTFail("No inference without permission"); return (Data(), 500) }, storage: storage)
        await expect(.planPermissionRequired) { _ = try await auth.sendAuthorized(url: Wire.models, maximumBytes: 1000) }
    }
}
