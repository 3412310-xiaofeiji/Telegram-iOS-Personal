import Foundation
import CryptoKit

private struct Registration: Codable { let clientID: String; let subject: String }
struct PendingAuthorization {
    let id: UUID
    let redirect: URL
    let state: String
    let nonce: String
    let verifier: String
    let registration: RegistrationSnapshot?
    let createdAt: Date
}
struct RegistrationSnapshot { let clientID: String; let subject: String }

private struct TokenResponse: Decodable {
    let access_token: String
    let token_type: String
    let expires_in: Double
    let refresh_token: String?
    let id_token: String?
    let scope: String?
    let refreshBlocked: Bool
    private enum CodingKeys: String, CodingKey {
        case access_token, token_type, expires_in, refresh_token, id_token, scope, earliest_refresh_at
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        access_token = try c.decode(String.self, forKey: .access_token)
        token_type = try c.decode(String.self, forKey: .token_type)
        expires_in = try c.decode(Double.self, forKey: .expires_in)
        refresh_token = try c.decodeIfPresent(String.self, forKey: .refresh_token)
        id_token = try c.decodeIfPresent(String.self, forKey: .id_token)
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
        // Official reference names this field but specifies no wire type/units.
        // Includes null: presence is not permission to guess or silently ignore.
        refreshBlocked = c.contains(.earliest_refresh_at)
    }
    func credential(clientID: String, subject: String, prior: Credential?, now: Date) throws -> Credential {
        guard token_type.lowercased() == "bearer", Wire.printable(access_token),
              expires_in.isFinite, expires_in > 0, expires_in <= 31_536_000,
              refresh_token.map({ Wire.printable($0) }) ?? true else { throw SIWCError.invalidToken }
        let granted: Set<String>
        if let scope = scope { granted = try Wire.scopes(scope) }
        else if let prior = prior { granted = prior.scopes }
        else { throw SIWCError.invalidScopes }
        guard granted.contains("openid"), let id = id_token ?? prior?.idToken,
              !granted.contains("offline_access") || refresh_token != nil,
              prior?.refreshToken == nil || refresh_token != nil else { throw SIWCError.invalidToken }
        let result = Credential(clientID: clientID, subject: subject, accessToken: access_token,
            refreshToken: refresh_token ?? prior?.refreshToken, idToken: id,
            expiresAt: now.addingTimeInterval(expires_in), scopes: granted, refreshBlocked: refreshBlocked)
        try result.validateStored(); return result
    }
}

// One instance per connectionID, owned by the app service (not recreated for each screen).
// Use different connectionIDs for separate account/workspace registrations.
public actor ChatGPTAuthorization {
    public nonisolated let diagnostics = SIWCDiagnostics()
    private static let hostLock = NSLock()
    private let transport: SIWCTransport
    private let storage: SIWCStorage
    private let prefix: String
    private var pending: PendingAuthorization?
    private var exchangeID: UUID?
    private var generation = UUID()
    private var refresh: (id: UUID, task: Task<Credential, Error>)?
    private var signingOut = false
    private var credentialStorageFailed = false
    public init(connectionID: String = "primary", transport: SIWCTransport = SIWCHTTP(),
                storage: SIWCStorage = SIWCKeychain()) {
        precondition(!connectionID.isEmpty && connectionID.utf8.count <= 128 && connectionID.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        })
        self.prefix = "connection." + connectionID + "."
        self.transport = transport; self.storage = storage
    }
    public func account() throws -> AccountSummary? {
        do {
            let summary = try storedCredential()?.summary
            if let summary = summary { diagnostics.record(summary.hasPlanPermission ? .accountPlanPermission : .accountIdentityOnly) }
            else { diagnostics.record(.accountDisconnected) }
            return summary
        } catch { diagnostics.record(.accountReadFailed, error: error); throw error }
    }
    private func storedCredential() throws -> Credential? {
        guard let data = try storage.read(prefix + "credential") else { return nil }
        let c = try JSONDecoder().decode(Credential.self, from: data); try c.validateStored()
        guard let registration = try registration(), registration.clientID == c.clientID,
              registration.subject == c.subject else { throw SIWCError.identityChanged }
        return c
    }
    private func registration() throws -> Registration? {
        guard let data = try storage.read(prefix + "registration") else { return nil }
        let r = try JSONDecoder().decode(Registration.self, from: data)
        guard Wire.printable(r.clientID, max: 512), r.clientID != "dynamic_agent_client",
              !r.subject.isEmpty, r.subject.utf8.count <= 1024 else { throw SIWCError.invalidToken }
        return r
    }
    private func hostID() throws -> String {
        Self.hostLock.lock(); defer { Self.hostLock.unlock() }
        if let data = try storage.read("host-id") {
            guard let text = String(data: data, encoding: .utf8), text.hasPrefix("urn:uuid:"),
                  UUID(uuidString: String(text.dropFirst(9))) != nil else { throw SIWCError.keychain }
            return text
        }
        let id = "urn:uuid:" + UUID().uuidString.lowercased()
        try storage.write(Data(id.utf8), account: "host-id"); return id
    }
    public func beginAuthorization(redirectURI: URL, appName: String) throws -> URL {
        guard pending == nil, exchangeID == nil, refresh == nil, !signingOut else { throw SIWCError.busy }
        guard let c = URLComponents(url: redirectURI, resolvingAgainstBaseURL: false),
              c.scheme == "http", c.host == "127.0.0.1", let port = c.port, (1024...65535).contains(port),
              c.percentEncodedPath == "/auth/callback", c.query == nil, c.fragment == nil, c.user == nil, c.password == nil,
              !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, appName.utf8.count <= 128,
              appName.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { throw SIWCError.invalidCallback }
        let r = try registration(), credential = try storedCredential()
        let attempt = PendingAuthorization(id: UUID(), redirect: redirectURI, state: try Wire.random(),
            nonce: try Wire.random(), verifier: try Wire.random(),
            registration: r.map { RegistrationSnapshot(clientID: $0.clientID, subject: $0.subject) }, createdAt: Date())
        var params = ["client_id": r?.clientID ?? "dynamic_agent_client", "ext_agent_host_id": try hostID(),
            "response_type": "code", "redirect_uri": redirectURI.absoluteString,
            "scope": Wire.requestedScopes, "resource": Wire.resource, "state": attempt.state,
            "nonce": attempt.nonce, "code_challenge_method": "S256",
            "code_challenge": Wire.b64(Data(SHA256.hash(data: Data(attempt.verifier.utf8))))]
        if r == nil { params["agent_name_hint"] = appName }
        if let credential = credential { params["id_token_hint"] = credential.idToken }
        var url = URLComponents(url: Wire.authorize, resolvingAgainstBaseURL: false)!
        url.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let result = url.url else { throw SIWCError.invalidCallback }
        pending = attempt; diagnostics.record(.authorizationReady); return result
    }
    public func cancelAuthorization() { pending = nil; exchangeID = nil }
    public func completeAuthorization(callback: URL) async throws -> AccountSummary {
        diagnostics.record(.authorizationCallbackReceived)
        guard let attempt = pending else { throw SIWCError.invalidCallback }
        // A callback is single-use even when malformed. A browser retry needs a fresh attempt.
        pending = nil; exchangeID = attempt.id
        defer { if exchangeID == attempt.id { exchangeID = nil } }
        guard Date().timeIntervalSince(attempt.createdAt) < 300,
              let c = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              c.scheme == "http", c.host == "127.0.0.1", c.port == attempt.redirect.port,
              c.percentEncodedPath == "/auth/callback", c.user == nil, c.password == nil, c.fragment == nil,
              callback.absoluteString.utf8.count <= 8192 else { throw SIWCError.invalidCallback }
        let pairs = c.queryItems ?? []
        guard pairs.count <= 16, Set(pairs.map(\.name)).count == pairs.count,
              pairs.allSatisfy({ $0.value != nil && ($0.value?.utf8.count ?? 0) <= 4096 }),
              let state = pairs.first(where: { $0.name == "state" })?.value,
              Wire.constantEqual(state, attempt.state) else { throw SIWCError.invalidCallback }
        let params = Dictionary(uniqueKeysWithValues: pairs.map { ($0.name, $0.value!) })
        if params["error"] != nil { throw SIWCError.denied }
        guard let code = params["code"], Wire.printable(code, max: 4096) else { throw SIWCError.invalidCallback }
        let clientID: String
        if let registration = attempt.registration {
            if let supplied = params["client_id"], supplied != registration.clientID { throw SIWCError.identityChanged }
            clientID = registration.clientID
        } else {
            guard let issued = params["client_id"], Wire.printable(issued, max: 512), issued != "dynamic_agent_client"
            else { throw SIWCError.invalidCallback }
            clientID = issued
        }
        diagnostics.record(.authorizationCallbackValidated)
        var request = URLRequest(url: Wire.token); request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Wire.form(["grant_type": "authorization_code", "client_id": clientID,
            "code": code, "code_verifier": attempt.verifier, "redirect_uri": attempt.redirect.absoluteString,
            "resource": Wire.resource])
        let log = diagnostics
        let (data, status) = try await transport.send(request, maximumBytes: 65_536, observe: { metadata in
            log.record(.tokenHTTP, error: metadata.http == 200 ? nil : SIWCError.http(metadata.http),
                       http: metadata.http, metadata: metadata)
        })
        try Task.checkCancellation()
        guard status == 200 else { throw SIWCError.http(status) }
        let response = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let token = response.id_token else { throw SIWCError.invalidToken }
        let identity = try await IDTokenVerifier(transport: transport).verify(token, clientID: clientID, nonce: attempt.nonce)
        if let selected = attempt.registration, identity.subject != selected.subject { throw SIWCError.identityChanged }
        let credential = try response.credential(clientID: clientID, subject: identity.subject, prior: nil, now: Date())
        try Task.checkCancellation()
        guard exchangeID == attempt.id, !signingOut else { throw SIWCError.cancelled }
        // Registration is non-secret and retained on logout. Credentials are one atomic Keychain item.
        try storage.write(JSONEncoder().encode(Registration(clientID: clientID, subject: identity.subject)), account: prefix + "registration")
        try storage.write(JSONEncoder().encode(credential), account: prefix + "credential")
        generation = UUID(); credentialStorageFailed = false
        return credential.summary
    }
    private var requests: [UUID: Task<(Data, Int), Error>] = [:]
    private func currentCredential() async throws -> Credential {
        try Task.checkCancellation()
        guard !credentialStorageFailed else { throw SIWCError.keychain }
        guard !signingOut, let old = try storedCredential() else { throw SIWCError.signedOut }
        let remaining = old.expiresAt.timeIntervalSinceNow
        diagnostics.record(remaining > 90 ? .credentialValid : (remaining > 0 ? .credentialNearExpiry : .credentialExpired))
        if old.refreshBlocked == true {
            // Unknown earliest_refresh_at constrains refresh, NOT the validity of the access token.
            // Do not apply the proactive refresh window to a token we cannot safely refresh.
            guard remaining > 0 else {
                diagnostics.record(.refreshPolicyBlocked, error: SIWCError.refreshPolicyUnknown)
                throw SIWCError.refreshPolicyUnknown
            }
            return old
        }
        if remaining > 90 { return old }
        // Only responses without earliest_refresh_at use the legacy expiry-minus-90s schedule.
        guard pending == nil, exchangeID == nil else { throw SIWCError.busy }
        let capturedGeneration = generation
        let flight: (id: UUID, task: Task<Credential, Error>)
        if let existing = refresh { flight = existing }
        else {
            guard let refreshToken = old.refreshToken else { throw SIWCError.signedOut }
            diagnostics.record(.refreshStart)
            let transport = self.transport, id = UUID()
            flight = (id, Task {
                do {
                var request = URLRequest(url: Wire.token); request.httpMethod = "POST"
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.httpBody = Wire.form(["grant_type": "refresh_token", "client_id": old.clientID,
                    "refresh_token": refreshToken, "resource": Wire.resource])
                let log = self.diagnostics
                let (data, status) = try await transport.send(request, maximumBytes: 65_536, observe: { metadata in
                    log.record(.refreshHTTP, error: metadata.http == 200 ? nil : SIWCError.http(metadata.http),
                               http: metadata.http, metadata: metadata)
                })
                try Task.checkCancellation()
                if status != 200 {
                    let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                    if let code = body?["error"] as? String,
                       ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"].contains(code) {
                        throw SIWCError.signedOut
                    }
                    throw SIWCError.http(status)
                }
                let response = try JSONDecoder().decode(TokenResponse.self, from: data)
                if let idToken = response.id_token {
                    let identity = try await IDTokenVerifier(transport: transport).verify(idToken, clientID: old.clientID, nonce: nil)
                    guard identity.subject == old.subject else { throw SIWCError.identityChanged }
                }
                let credential = try response.credential(clientID: old.clientID, subject: old.subject, prior: old, now: Date())
                return try self.commitRefresh(credential, id: id, epoch: capturedGeneration)
                } catch {
                    try self.failRefresh(error, id: id, epoch: capturedGeneration)
                    throw error
                }
            })
            refresh = flight
        }
        let credential = try await flight.task.value
        try Task.checkCancellation()
        guard generation == capturedGeneration, !signingOut else { throw SIWCError.cancelled }
        return credential
    }
    private func commitRefresh(_ credential: Credential, id: UUID, epoch: UUID) throws -> Credential {
        guard refresh?.id == id, generation == epoch, !signingOut else { throw SIWCError.cancelled }
        do { try storage.write(JSONEncoder().encode(credential), account: prefix + "credential") }
        catch {
            // Rotation may have consumed the old refresh token. Never retry it after a failed save.
            credentialStorageFailed = true; generation = UUID(); refresh = nil
            try? storage.remove(prefix + "credential")
            throw SIWCError.keychain
        }
        refresh = nil
        return credential
    }
    private func failRefresh(_ error: Error, id: UUID, epoch: UUID) throws {
        guard refresh?.id == id, generation == epoch else { return }
        refresh = nil
        if (error as? SIWCError) == .signedOut || (error as? SIWCError) == .identityChanged {
            try storage.remove(prefix + "credential"); generation = UUID()
        }
    }
    // No bearer tokens escape into UI or a user-configured endpoint. No paid-key fallback.
    func sendAuthorized(url: URL, body: Data? = nil, maximumBytes: Int) async throws -> Data {
        guard url == Wire.models || url == Wire.responses else { throw SIWCError.network }
        let credential = try await currentCredential()
        guard credential.summary.hasPlanPermission else {
            diagnostics.record(.permissionMissing, error: SIWCError.planPermissionRequired)
            throw SIWCError.planPermissionRequired
        }
        diagnostics.record(.permissionGranted)
        try Task.checkCancellation()
        let epoch = generation, id = UUID(), transport = self.transport
        let log = diagnostics, event: SIWCDiagnosticEvent = url == Wire.models ? .modelsHTTP : .responsesHTTP
        var request = URLRequest(url: url)
        request.setValue("Bearer " + credential.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = body {
            request.httpMethod = "POST"; request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        }
        let task = Task {
            try await transport.send(request, maximumBytes: maximumBytes, observe: { metadata in
                log.record(event, error: metadata.http == 200 ? nil : SIWCError.http(metadata.http),
                           http: metadata.http, metadata: metadata)
            })
        }
        requests[id] = task
        defer { requests[id] = nil }
        let (data, status) = try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
        try Task.checkCancellation()
        guard generation == epoch, !signingOut else { throw SIWCError.cancelled }
        guard status == 200 else { throw SIWCError.http(status) }
        return data
    }
    // Explicit user-only cleanup for the retired experimental UI. No network or credential read.
    public func clearRetiredLocalCredential() throws {
        guard !signingOut else { throw SIWCError.busy }
        generation = UUID(); cancelAuthorization()
        refresh?.task.cancel(); refresh = nil
        requests.values.forEach { $0.cancel() }; requests.removeAll()
        try storage.remove(prefix + "credential"); credentialStorageFailed = false
    }

    // Returns false when remote revocation could not be confirmed; always clears local tokens.
    // Present that distinction to the user and link to ChatGPT Settings to disconnect remotely.
    public func signOut() async throws -> Bool {
        guard !signingOut else { throw SIWCError.busy }
        signingOut = true
        defer { signingOut = false }
        generation = UUID(); cancelAuthorization()
        let interruptedRefresh = refresh != nil
        refresh?.task.cancel(); refresh = nil
        requests.values.forEach { $0.cancel() }; requests.removeAll()
        // Even a corrupt local item must not prevent local logout/clear.
        let old = try? storedCredential()
        var revoked = old == nil ? false : old?.refreshToken == nil
        if let old = old, let token = old.refreshToken {
            var request = URLRequest(url: URL(string: Wire.issuer + "/api/accounts/oauth/revoke")!)
            request.httpMethod = "POST"; request.timeoutInterval = 10
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Wire.form(["token": token, "token_type_hint": "refresh_token", "client_id": old.clientID])
            // One bounded attempt. UI can explain remote failure; no token retained for background retries.
            if let (_, status) = try? await transport.send(request, maximumBytes: 8192) { revoked = status == 200 }
        }
        try storage.remove(prefix + "credential"); credentialStorageFailed = false
        // An in-flight rotation may have reached the server before cancellation; do not claim remote logout.
        return revoked && !interruptedRefresh
    }
}
