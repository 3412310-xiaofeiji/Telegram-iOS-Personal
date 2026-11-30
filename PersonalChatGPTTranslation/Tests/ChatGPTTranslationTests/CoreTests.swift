import XCTest
import Security
import CryptoKit
@testable import ChatGPTTranslation

final class MemoryStorage: SIWCStorage {
    private let lock = NSLock()
    private var items: [String: Data] = [:]
    func read(_ account: String) throws -> Data? { lock.lock(); defer { lock.unlock() }; return items[account] }
    func write(_ data: Data, account: String) throws { lock.lock(); defer { lock.unlock() }; items[account] = data }
    func remove(_ account: String) throws { lock.lock(); defer { lock.unlock() }; items[account] = nil }
}
final class MockTransport: SIWCTransport {
    var handler: (URLRequest) async throws -> (Data, Int)
    init(_ handler: @escaping (URLRequest) async throws -> (Data, Int)) { self.handler = handler }
    func send(_ request: URLRequest, maximumBytes: Int) async throws -> (Data, Int) {
        let result = try await handler(request)
        guard result.0.count <= maximumBytes else { throw SIWCError.tooLarge }
        return result
    }
}
actor Counts {
    private(set) var refreshes = 0
    func increment() { refreshes += 1 }
}
func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }
func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
}
func form(_ data: Data?) -> [String: String] {
    query(URL(string: "https://unused.invalid/?" + String(data: data!, encoding: .utf8)!)!)
}
func callback(_ authURL: URL, clientID: String? = "oaiapp_test", state: String? = nil, path: String = "/auth/callback") -> URL {
    let auth = query(authURL)
    var c = URLComponents(string: auth["redirect_uri"]!)!; c.path = path
    c.queryItems = [URLQueryItem(name: "state", value: state ?? auth["state"]!), URLQueryItem(name: "code", value: "mock-code")]
    if let clientID = clientID { c.queryItems!.append(URLQueryItem(name: "client_id", value: clientID)) }
    return c.url!
}

// Local test-only RSA key; never contacts a real account or accepts a forged JWT.
struct SigningFixture {
    let privateKey: SecKey
    let jwks: Data
    init() throws {
        privateKey = SecKeyCreateRandomKey([kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048] as CFDictionary, nil)!
        let publicKey = SecKeyCopyPublicKey(privateKey)!
        let der = SecKeyCopyExternalRepresentation(publicKey, nil)! as Data
        var position = 0
        func value(_ tag: UInt8) throws -> Data {
            guard position + 2 <= der.count, der[position] == tag else { throw SIWCError.invalidToken }
            position += 1
            var length = Int(der[position]); position += 1
            if length >= 128 {
                let count = length & 127; length = 0
                guard count > 0, count <= 4, position + count <= der.count else { throw SIWCError.invalidToken }
                for _ in 0..<count { length = length * 256 + Int(der[position]); position += 1 }
            }
            guard position + length <= der.count else { throw SIWCError.invalidToken }
            let data = der.subdata(in: position..<(position + length)); position += length; return data
        }
        // The public representation is a PKCS#1 sequence containing modulus and exponent.
        position = 1
        let outer = Int(der[position]); position += 1
        if outer >= 128 { position += outer & 127 }
        var n = try value(0x02); while n.first == 0 { n.removeFirst() }
        let e = try value(0x02)
        jwks = try json(["keys": [["kid": "test-key", "kty": "RSA", "alg": "RS256", "use": "sig",
                                 "n": Wire.b64(n), "e": Wire.b64(e)]]])
    }
    func token(nonce: String = "nonce", subject: String = "subject", audience: String = "oaiapp_test",
               issuer: String = "https://auth.openai.com", expiry: Double = Date().timeIntervalSince1970 + 3600,
               algorithm: String = "RS256") throws -> String {
        let header = Wire.b64(try json(["alg": algorithm, "kid": "test-key"]))
        let payload = Wire.b64(try json(["iss": issuer, "sub": subject, "aud": audience, "exp": expiry, "nonce": nonce]))
        let message = header + "." + payload
        let signature = SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil)! as Data
        return message + "." + Wire.b64(signature)
    }
}

class SIWCTestCase: XCTestCase {
    func expect(_ expected: SIWCError? = nil, _ operation: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do { try await operation(); XCTFail("Expected failure", file: file, line: line) }
        catch { if let expected = expected { XCTAssertEqual(error as? SIWCError, expected, file: file, line: line) } }
    }
    func seeded(_ storage: MemoryStorage, expired: Bool = false, scopes: Set<String> = ["openid", "resource.invoke", "chatgpt.tokens.use.direct"]) throws {
        let credential = Credential(clientID: "oaiapp_test", subject: "subject", accessToken: "old-access",
            refreshToken: "old-refresh", idToken: "previously.validated.token",
            expiresAt: Date().addingTimeInterval(expired ? -1 : 3600), scopes: scopes, refreshBlocked: nil)
        try storage.write(JSONEncoder().encode(credential), account: "connection.primary.credential")
        try storage.write(json(["clientID": "oaiapp_test", "subject": "subject"]), account: "connection.primary.registration")
    }
}

final class CryptographyTests: SIWCTestCase {
    func testRFC7636Challenge() throws {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        XCTAssertEqual(Wire.b64(Data(SHA256.hash(data: Data(verifier.utf8)))), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertEqual(try Wire.random().count, 43)
    }
    func testStrictBase64AndScopes() {
        for text in ["=", "a", "ab+", "ab/", "YWJj=", "YW Jj"] {
            XCTAssertThrowsError(try Wire.unb64(text, maximum: 32))
        }
        for scopes in ["", " openid", "openid ", "openid  email", "openid\nemail", "openid openid", "openid \"bad\""] {
            XCTAssertThrowsError(try Wire.scopes(scopes))
        }
    }
    func testRealRS256AndClaimFailures() async throws {
        let f = try SigningFixture()
        let verifier = IDTokenVerifier(transport: MockTransport { _ in (f.jwks, 200) })
        let valid = try f.token()
        let identity = try await verifier.verify(valid, clientID: "oaiapp_test", nonce: "nonce")
        XCTAssertEqual(identity.subject, "subject")
        let parts = valid.split(separator: ".").map(String.init)
        let forged = parts[0] + "." + Wire.b64(try json(["sub": "attacker", "iss": Wire.issuer, "aud": "oaiapp_test", "exp": Date().timeIntervalSince1970 + 3600, "nonce": "nonce"])) + "." + parts[2]
        for token in [forged, try f.token(algorithm: "none"), try f.token(algorithm: "HS256"),
                      try f.token(nonce: "wrong"), try f.token(audience: "other"),
                      try f.token(issuer: "https://attacker.invalid"), try f.token(expiry: 1)] {
            await expect(.invalidToken) { _ = try await verifier.verify(token, clientID: "oaiapp_test", nonce: "nonce") }
        }
        let wrongKey = try SigningFixture()
        let wrongVerifier = IDTokenVerifier(transport: MockTransport { _ in (wrongKey.jwks, 200) })
        await expect(.invalidToken) { _ = try await wrongVerifier.verify(valid, clientID: "oaiapp_test", nonce: "nonce") }
    }
}

final class StorageBoundaryTests: XCTestCase {
    func testKeychainRejectsInvalidInputsBeforeTouchingSystemStore() {
        let store = SIWCKeychain(service: "org.personal.siwc.tests." + UUID().uuidString)
        XCTAssertThrowsError(try store.write(Data(), account: "credential"))
        XCTAssertThrowsError(try store.write(Data(repeating: 0, count: 65_537), account: "credential"))
        XCTAssertThrowsError(try store.write(Data("mock".utf8), account: "bad\naccount"))
        XCTAssertThrowsError(try store.read(String(repeating: "x", count: 257)))
        XCTAssertThrowsError(try store.remove(""))
    }
    func testStoredCredentialValidatesHeaderSafeTokenAndSizes() throws {
        let valid = Credential(clientID: "oaiapp_test", subject: "subject", accessToken: "safe-access",
            refreshToken: "safe-refresh", idToken: "retained.signed.token", expiresAt: Date(), scopes: ["openid"], refreshBlocked: nil)
        XCTAssertNoThrow(try valid.validateStored())
        for token in ["", "bad\r\nAuthorization:injected", String(repeating: "x", count: 16_385)] {
            let invalid = Credential(clientID: valid.clientID, subject: valid.subject, accessToken: token,
                refreshToken: valid.refreshToken, idToken: valid.idToken, expiresAt: valid.expiresAt, scopes: valid.scopes, refreshBlocked: valid.refreshBlocked)
            XCTAssertThrowsError(try invalid.validateStored())
        }
    }
}
