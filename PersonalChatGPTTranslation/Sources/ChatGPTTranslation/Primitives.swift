import Foundation
import CryptoKit
import Security

public enum SIWCError: Error, Equatable {
    case cancelled, backgroundCancelled, authorizationUserCancelled, busy, invalidCallback, denied, invalidToken, invalidScopes
    case keychain, network, http(Int), tooLarge, protocolViolation, identityChanged
    case signedOut, planPermissionRequired, invalidModel, consentRequired, blockedText
    case failed, incomplete, interrupted, loopbackUnavailable, browserUnavailable, refreshPolicyUnknown
}

enum Wire {
    static let issuer = "https://auth.openai.com"
    static let authorize = URL(string: issuer + "/api/accounts/authorize")!
    static let token = URL(string: issuer + "/api/accounts/oauth/token")!
    static let jwks = URL(string: issuer + "/.well-known/jwks.json")!
    static let models = URL(string: "https://api.openai.com/v1/models")!
    static let responses = URL(string: "https://api.openai.com/v1/responses")!
    static let resource = "https://api.openai.com/v1"
    static let requestedScopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static func printable(_ s: String, max: Int = 16_384) -> Bool {
        !s.isEmpty && s.utf8.count <= max && s.utf8.allSatisfy { (33...126).contains($0) }
    }
    static func scopes(_ s: String) throws -> Set<String> {
        guard !s.isEmpty, s.utf8.count <= 2048,
              s.utf8.allSatisfy({ $0 == 32 || $0 == 33 || (35...91).contains($0) || (93...126).contains($0) }),
              !s.hasPrefix(" "), !s.hasSuffix(" "), !s.contains("  ") else { throw SIWCError.invalidScopes }
        let parts = s.split(separator: " ").map(String.init)
        guard Set(parts).count == parts.count else { throw SIWCError.invalidScopes }
        return Set(parts)
    }
    static func b64(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func unb64(_ s: String, maximum: Int) throws -> Data {
        guard !s.isEmpty, s.utf8.count <= maximum * 2, s.utf8.count % 4 != 1,
              s.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
        else { throw SIWCError.invalidToken }
        let padded = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - s.count % 4) % 4)
        guard let d = Data(base64Encoded: padded), d.count <= maximum, b64(d) == s else { throw SIWCError.invalidToken }
        return d
    }
    static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw SIWCError.invalidToken }
        return b64(Data(bytes))
    }
    static func constantEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    static func form(_ fields: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return Data(fields.sorted { $0.key < $1.key }.map {
            $0.key.addingPercentEncoding(withAllowedCharacters: allowed)! + "=" +
            $0.value.addingPercentEncoding(withAllowedCharacters: allowed)!
        }.joined(separator: "&").utf8)
    }
}

public struct AccountSummary: Equatable {
    public let subject: String
    public let clientID: String
    public let hasPlanPermission: Bool
}

struct Credential: Codable {
    let clientID: String
    let subject: String
    let accessToken: String
    let refreshToken: String?
    let idToken: String
    let expiresAt: Date
    let scopes: Set<String>
    // Unknown documented field format: never infer units or refresh before the server permits.
    let refreshBlocked: Bool?
    var summary: AccountSummary {
        AccountSummary(subject: subject, clientID: clientID,
                       hasPlanPermission: scopes.isSuperset(of: ["resource.invoke", "chatgpt.tokens.use.direct"]))
    }
    func validateStored() throws {
        guard Wire.printable(clientID, max: 512), clientID != "dynamic_agent_client",
              !subject.isEmpty, subject.utf8.count <= 1024,
              Wire.printable(accessToken), Wire.printable(idToken, max: 32_768),
              refreshToken.map({ Wire.printable($0) }) ?? true,
              expiresAt.timeIntervalSince1970.isFinite else { throw SIWCError.invalidToken }
        _ = try Wire.scopes(scopes.sorted().joined(separator: " "))
    }
}

// Only finite classifications and numeric counters may leave the transport on a limit failure.
// In particular: never retain response headers, URL, body, or server error descriptions here.
public enum SIWCContentType: String {
    case json, eventStream = "event_stream", html, other, missing
    init(_ value: String?) {
        guard let value = value else { self = .missing; return }
        switch value.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "application/json": self = .json
        case "text/event-stream": self = .eventStream
        case "text/html": self = .html
        default: self = .other
        }
    }
}
enum SIWCLimitPhase: String { case declaredLength = "declared_length", receivedBytes = "received_bytes" }
struct SIWCResponseLimitError: Error {
    let http: Int
    let content: SIWCContentType
    let declared: Int64
    let received: Int
    let cap: Int
    let phase: SIWCLimitPhase
}

public struct SIWCResponseMetadata {
    public let http: Int
    public let content: SIWCContentType
    public let declared: Int64
    public let received: Int
    public let cap: Int
    public let completed: Bool
}

public protocol SIWCTransport {
    // Must reject redirects, use HTTPS and enforce the cap while receiving, not after allocation.
    func send(_ request: URLRequest, maximumBytes: Int) async throws -> (Data, Int)
    func send(_ request: URLRequest, maximumBytes: Int,
              observe: @escaping (SIWCResponseMetadata) -> Void) async throws -> (Data, Int)
}
public extension SIWCTransport {
    // Existing injected transports remain source compatible; real HTTP also reports headers before receipt.
    func send(_ request: URLRequest, maximumBytes: Int,
              observe: @escaping (SIWCResponseMetadata) -> Void) async throws -> (Data, Int) {
        let (data, status) = try await send(request, maximumBytes: maximumBytes)
        observe(SIWCResponseMetadata(http: status, content: .missing, declared: -1,
                                    received: data.count, cap: maximumBytes, completed: true))
        return (data, status)
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

public final class SIWCHTTP: SIWCTransport {
    private let protocolClasses: [AnyClass]?
    public init() { self.protocolClasses = nil }
    // Test-only injection; production always uses the native HTTPS protocol implementation.
    init(protocolClasses: [AnyClass]) { self.protocolClasses = protocolClasses }
    public func send(_ request: URLRequest, maximumBytes: Int) async throws -> (Data, Int) {
        try await send(request, maximumBytes: maximumBytes, observe: { _ in })
    }
    public func send(_ request: URLRequest, maximumBytes: Int,
                     observe: @escaping (SIWCResponseMetadata) -> Void) async throws -> (Data, Int) {
        // Only the official model catalog needs the larger bounded receipt budget.
        // Token, JWKS, revocation and inference callers retain their smaller caps.
        let endpointCap = request.url?.scheme == Wire.models.scheme && request.url?.host == Wire.models.host && request.url?.path == Wire.models.path ? 2_097_152 : 1_048_576
        guard maximumBytes > 0, maximumBytes <= endpointCap else { throw SIWCError.network }
        guard let url = request.url, url.scheme == "https", url.user == nil, url.password == nil,
              ["auth.openai.com", "api.openai.com"].contains(url.host ?? ""),
              url.port == nil || url.port == 443 else { throw SIWCError.network }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = protocolClasses
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil; config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 45; config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw SIWCError.network }
        let content = SIWCContentType(response.value(forHTTPHeaderField: "Content-Type"))
        observe(SIWCResponseMetadata(http: response.statusCode, content: content,
            declared: response.expectedContentLength, received: 0, cap: maximumBytes, completed: false))
        func limit(_ phase: SIWCLimitPhase, received: Int) -> SIWCResponseLimitError {
            SIWCResponseLimitError(http: response.statusCode, content: content,
                declared: response.expectedContentLength, received: received, cap: maximumBytes, phase: phase)
        }
        guard response.expectedContentLength <= Int64(maximumBytes) else {
            throw limit(.declaredLength, received: 0)
        }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            // AsyncBytes yields individual UInt8 values, not arbitrary network chunks.
            // Exact-cap bodies succeed; the first extra byte fails without being appended.
            guard data.count < maximumBytes else { throw limit(.receivedBytes, received: data.count + 1) }
            data.append(byte)
        }
        observe(SIWCResponseMetadata(http: response.statusCode, content: content,
            declared: response.expectedContentLength, received: data.count, cap: maximumBytes, completed: true))
        return (data, response.statusCode)
    }
}

public protocol SIWCStorage {
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, account: String) throws
    func remove(_ account: String) throws
}

public final class SIWCKeychain: SIWCStorage {
    private let service: String
    public init(service: String = "org.personal.chatgpt-translation.siwc") { self.service = service }
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }
    public func read(_ account: String) throws -> Data? {
        guard Wire.printable(account, max: 256) else { throw SIWCError.keychain }
        var q = query(account); q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, data.count <= 65_536 else { throw SIWCError.keychain }
        return data
    }
    public func write(_ data: Data, account: String) throws {
        guard !data.isEmpty, data.count <= 65_536, Wire.printable(account, max: 256) else { throw SIWCError.keychain }
        let attrs: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query(account) as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(account); attrs.forEach { q[$0.key] = $0.value }
            guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { throw SIWCError.keychain }
        } else if status != errSecSuccess { throw SIWCError.keychain }
    }
    public func remove(_ account: String) throws {
        guard Wire.printable(account, max: 256) else { throw SIWCError.keychain }
        let s = SecItemDelete(query(account) as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw SIWCError.keychain }
    }
}
