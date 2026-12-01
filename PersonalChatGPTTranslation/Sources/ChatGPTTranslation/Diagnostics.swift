import Foundation

// Deliberately no String payload API: URLs, bodies, headers, identity and NSError descriptions
// must never enter this memory-only ring buffer. Export is an explicit settings-page action.
public enum SIWCDiagnosticEvent: String {
    case accountDisconnected, accountIdentityOnly, accountPlanPermission, accountReadFailed
    case authorizationStart, authorizationReady, authorizationBrowserPresented
    case authorizationCallbackReceived, authorizationCallbackValidated, authorizationSucceeded, authorizationFailed
    case authorizationCancelledUser, authorizationCancelledBackground, authorizationCancelledTask, authorizationCancelledView
    case groupScan, groupReady, groupBatch, groupWaiting, groupFinished, groupCancelled
    case groupFailurePermission, groupFailureAccess, groupFailureRateLimit, groupFailureNetwork, groupFailureSafety
    case tokenHTTP, refreshHTTP, modelsStart, modelsHTTP, modelsParsed, modelsFailed
    case modelsUnsupportedSchema, responsesHTTP, permissionMissing
    case modelsCancelledBackground, modelsCancelledView, translationCancelledBackground
}

public final class SIWCDiagnostics {
    private let lock = NSLock()
    private var rows: [String] = []
    private var sequence = 0
    static let capacity = 160
    public init() {}

    public func record(_ event: SIWCDiagnosticEvent, error: Error? = nil,
                       http: Int? = nil, received: Int? = nil, accepted: Int? = nil,
                       processed: Int? = nil, total: Int? = nil, skipped: Int? = nil, pending: Int? = nil, batches: Int? = nil) {
        // No arbitrary error string, domain, userInfo or server message is ever formatted.
        let time = ISO8601DateFormatter().string(from: Date())
        var fields = [time, event.rawValue]
        if let http = http, (100...599).contains(http) { fields.append("http=\(http)") }
        if let error = error { fields.append("safe_error=\(Self.safeError(error))") }
        if let received = received, (0...1024).contains(received) { fields.append("received=\(received)") }
        if let accepted = accepted, (0...1024).contains(accepted) { fields.append("accepted=\(accepted)") }
        for (key, value) in [("processed", processed), ("total", total), ("skipped", skipped), ("pending", pending), ("batches", batches)] {
            if let value = value, (0...10_000_000).contains(value) { fields.append("\(key)=\(value)") }
        }
        lock.lock(); defer { lock.unlock() }
        sequence += 1
        rows.append("\(sequence) " + fields.joined(separator: " "))
        if rows.count > Self.capacity { rows.removeFirst(rows.count - Self.capacity) }
    }
    public func snapshot() -> String {
        lock.lock(); defer { lock.unlock() }
        return """
        ChatGPT translation / own-group-deletion safe diagnostics v1
        Local memory only; last 160 events; cleared on app restart or manual clear.
        No OAuth code/token/cookie/API key, callback URL, identity, body or chat text.
        Endpoints: official OAuth; models=/v1/models; responses=/v1/responses.
        HTTP 401: authentication; 403: permission/eligibility; 404/405/501: endpoint unsupported; 429: limit.
        These statuses do not prove subscription eligibility. No private-cookie or paid-key fallback.
        modelsUnsupportedSchema: catalog is not the supported plan-model schema; fail closed.
        Group counts: processed=acknowledged IDs (scan: examined), total=candidates, skipped=revalidation skips.
        batches=acknowledged delete RPC batches, NOT exact deleted-message count.
        groupWaiting pending=server wait seconds; groupCancelled/groupFailure pending=possibly-in-flight IDs.
        ---
        """ + "\n" + (rows.isEmpty ? "No events in this app session." : rows.joined(separator: "\n"))
    }
    public func clear() { lock.lock(); defer { lock.unlock() }; rows.removeAll(); sequence = 0 }

    static func safeError(_ error: Error) -> String {
        if error is CancellationError { return "task_cancelled" }
        if error is DecodingError { return "decode_failed" }
        if let e = error as? SIWCError {
            switch e {
            case .cancelled: return "cancelled"
            case .backgroundCancelled: return "background_cancelled"
            case .authorizationUserCancelled: return "authorization_user_cancelled"
            case .busy: return "busy"
            case .invalidCallback: return "invalid_callback"
            case .denied: return "authorization_denied"
            case .invalidToken: return "invalid_token"
            case .invalidScopes: return "invalid_scopes"
            case .keychain: return "keychain"
            case .network: return "network_security_policy"
            case .http(let status):
                switch status {
                case 401: return "authentication_required"
                case 403: return "permission_or_eligibility_denied"
                case 404, 405, 501: return "endpoint_unsupported"
                case 429: return "rate_or_usage_limit"
                default: return "http_failure"
                }
            case .tooLarge: return "response_too_large"
            case .protocolViolation: return "unsupported_or_invalid_schema"
            case .identityChanged: return "identity_changed"
            case .signedOut: return "signed_out"
            case .planPermissionRequired: return "plan_permission_missing"
            case .invalidModel: return "invalid_model"
            case .consentRequired: return "confirmation_required"
            case .blockedText: return "protected_input_blocked"
            case .failed: return "response_failed"
            case .incomplete: return "response_incomplete"
            case .interrupted: return "response_interrupted"
            case .loopbackUnavailable: return "loopback_unavailable"
            case .browserUnavailable: return "foreground_or_presenter_unavailable"
            case .refreshPolicyUnknown: return "refresh_policy_unknown"
            }
        }
        let e = error as NSError
        if e.domain == NSURLErrorDomain {
            switch e.code {
            case -999: return "url_cancelled"
            case -1001: return "network_timeout"
            case -1009: return "network_offline"
            case -1003: return "dns_failed"
            case -1004: return "connection_failed"
            case -1206 ... -1200: return "tls_security_failed"
            default: return "network_failure"
            }
        }
        return "unclassified_failure"
    }
}
