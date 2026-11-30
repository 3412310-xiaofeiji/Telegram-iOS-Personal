import Foundation
import CoreFoundation
import Security

struct VerifiedIdentity { let subject: String }

// Fixed issuer/JWKS trust anchor. No token-controlled jku, x5u, algorithm or key download.
struct IDTokenVerifier {
    let transport: SIWCTransport
    func verify(_ token: String, clientID: String, nonce: String?, now: Date = Date()) async throws -> VerifiedIdentity {
        guard Wire.printable(token, max: 32_768) else { throw SIWCError.invalidToken }
        let pieces = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard pieces.count == 3,
              let header = try JSONSerialization.jsonObject(with: Wire.unb64(pieces[0], maximum: 2048)) as? [String: Any],
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String,
              Wire.printable(kid, max: 256), header["crit"] == nil, header["jku"] == nil,
              header["x5u"] == nil, header["jwk"] == nil,
              let claims = try JSONSerialization.jsonObject(with: Wire.unb64(pieces[1], maximum: 16_384)) as? [String: Any]
        else { throw SIWCError.invalidToken }
        let signature = try Wire.unb64(pieces[2], maximum: 1024)
        let (data, status) = try await transport.send(URLRequest(url: Wire.jwks), maximumBytes: 131_072)
        guard status == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let keys = object["keys"] as? [[String: Any]], keys.count <= 32 else { throw SIWCError.invalidToken }
        let matching = keys.filter { $0["kid"] as? String == kid }
        guard matching.count == 1, let key = matching.first,
              key["kty"] as? String == "RSA", key["alg"] as? String == "RS256",
              key["use"] as? String == "sig",
              let n = key["n"] as? String, let e = key["e"] as? String else { throw SIWCError.invalidToken }
        if let ops = key["key_ops"] as? [String], !ops.contains("verify") { throw SIWCError.invalidToken }
        let modulus = try Wire.unb64(n, maximum: 1024), exponent = try Wire.unb64(e, maximum: 8)
        guard (256...1024).contains(modulus.count), modulus.first != 0,
              !exponent.isEmpty, exponent.first != 0 else { throw SIWCError.invalidToken }
        let der = Self.wrap(0x30, Self.integer(modulus) + Self.integer(exponent))
        let attrs: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                   kSecAttrKeyClass as String: kSecAttrKeyClassPublic]
        guard let publicKey = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, nil),
              SecKeyIsAlgorithmSupported(publicKey, .verify, .rsaSignatureMessagePKCS1v15SHA256),
              SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                  Data((pieces[0] + "." + pieces[1]).utf8) as CFData, signature as CFData, nil)
        else { throw SIWCError.invalidToken }
        // Only consume claims after cryptographic verification.
        guard claims["iss"] as? String == Wire.issuer,
              let sub = claims["sub"] as? String, !sub.isEmpty, sub.utf8.count <= 1024,
              let exp = Self.number(claims["exp"]), exp > now.timeIntervalSince1970 else { throw SIWCError.invalidToken }
        let audiences: [String]
        if let aud = claims["aud"] as? String { audiences = [aud] }
        else if let aud = claims["aud"] as? [String] { audiences = aud }
        else { throw SIWCError.invalidToken }
        guard audiences.contains(clientID), !audiences.isEmpty else { throw SIWCError.invalidToken }
        if audiences.count > 1 || claims["azp"] != nil {
            guard claims["azp"] as? String == clientID else { throw SIWCError.invalidToken }
        }
        if let nonce = nonce {
            guard let actual = claims["nonce"] as? String, Wire.constantEqual(actual, nonce) else { throw SIWCError.invalidToken }
        }
        if claims["nbf"] != nil {
            guard let nbf = Self.number(claims["nbf"]), nbf <= now.timeIntervalSince1970 + 30 else { throw SIWCError.invalidToken }
        }
        if claims["iat"] != nil {
            guard let iat = Self.number(claims["iat"]), iat <= now.timeIntervalSince1970 + 30, iat < exp else { throw SIWCError.invalidToken }
        }
        return VerifiedIdentity(subject: sub)
    }
    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    private static func integer(_ data: Data) -> Data {
        var bytes = data
        if (bytes.first ?? 0) >= 128 { bytes.insert(0, at: 0) }
        return wrap(0x02, bytes)
    }
    private static func wrap(_ tag: UInt8, _ data: Data) -> Data {
        var result = Data([tag])
        if data.count < 128 { result.append(UInt8(data.count)) }
        else {
            var n = data.count, length = [UInt8]()
            while n > 0 { length.insert(UInt8(n & 255), at: 0); n >>= 8 }
            result.append(0x80 | UInt8(length.count)); result.append(contentsOf: length)
        }
        result.append(data); return result
    }
}
