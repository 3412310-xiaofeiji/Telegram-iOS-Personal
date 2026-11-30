#if os(iOS)
import Foundation
import Network

// Actual IPv4 loopback listener, not a URL-scheme approximation of OpenAI's required HTTP callback.
// All mutable state is accessed only on queue; public entry points enqueue work.
final class LoopbackCallback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.personal.siwc.loopback")
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var startWaiter: CheckedContinuation<URL, Error>?
    private var callbackWaiter: CheckedContinuation<URL, Error>?
    private var result: Result<URL, Error>?
    private var redirect: URL?
    private var stopped = false
    func start() async throws -> URL {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    guard !self.stopped, self.listener == nil else {
                        continuation.resume(throwing: SIWCError.cancelled); return
                    }
                    self.startWaiter = continuation
                    do {
                        let parameters = NWParameters.tcp
                        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
                        parameters.allowLocalEndpointReuse = false
                        let listener = try NWListener(using: parameters)
                        self.listener = listener
                        listener.newConnectionHandler = { [weak self = self] connection in self?.accept(connection) }
                        listener.stateUpdateHandler = { [weak self = self] state in
                            guard let self = self else { return }
                            switch state {
                            case .ready:
                                guard let port = listener.port, port.rawValue >= 1024,
                                      let uri = URL(string: "http://127.0.0.1:\(port.rawValue)/auth/callback") else {
                                    self.finish(.failure(SIWCError.loopbackUnavailable)); return
                                }
                                self.redirect = uri; self.startWaiter?.resume(returning: uri); self.startWaiter = nil
                            case .failed: self.finish(.failure(SIWCError.loopbackUnavailable))
                            default: break
                            }
                        }
                        listener.start(queue: self.queue)
                        self.queue.asyncAfter(deadline: .now() + 300) { [weak self = self] in
                            self?.finish(.failure(SIWCError.cancelled))
                        }
                    } catch { self.finish(.failure(SIWCError.loopbackUnavailable)) }
                }
            }
        }, onCancel: { self.cancel() })
    }
    func callback() async throws -> URL {
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    if let result = self.result { continuation.resume(with: result) }
                    else if self.callbackWaiter != nil { continuation.resume(throwing: SIWCError.busy) }
                    else { self.callbackWaiter = continuation }
                }
            }
        }, onCancel: { self.cancel() })
    }
    func cancel() { queue.async { self.finish(.failure(SIWCError.cancelled)) } }
    private func finish(_ result: Result<URL, Error>) {
        guard !stopped else { return }
        stopped = true; self.result = result
        listener?.stateUpdateHandler = nil; listener?.newConnectionHandler = nil
        listener?.cancel(); listener = nil
        connections.values.forEach { $0.cancel() }; connections.removeAll()
        startWaiter?.resume(with: result); startWaiter = nil
        callbackWaiter?.resume(with: result); callbackWaiter = nil
    }
    private func accept(_ connection: NWConnection) {
        guard !stopped, connections.count < 4,
              case let .hostPort(host, _) = connection.endpoint,
              case let .ipv4(address) = host, address == IPv4Address("127.0.0.1")! else {
            connection.cancel(); return
        }
        let id = UUID(); connections[id] = connection
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { [weak self, weak connection] in
            connection?.cancel(); self?.connections[id] = nil
        }
        receive(connection, id: id, buffer: Data())
    }
    private func receive(_ connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self = self] data, _, ended, error in
            guard let self = self, !self.stopped else { connection.cancel(); return }
            var buffer = buffer; if let data = data { buffer.append(data) }
            guard buffer.count <= 8192, error == nil else { self.reject(connection, id: id); return }
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                guard range.upperBound == buffer.endIndex,
                      let request = String(data: buffer, encoding: .utf8), let redirect = self.redirect else {
                    self.reject(connection, id: id); return
                }
                let lines = request.components(separatedBy: "\r\n")
                let first = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: false)
                let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
                guard first.count == 3, first[0] == "GET", ["HTTP/1.1", "HTTP/1.0"].contains(String(first[2])),
                      first[1].hasPrefix("/auth/callback?"), !first[1].contains("#"),
                      hosts.count == 1,
                      hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(redirect.port!)",
                      !lines.contains(where: { $0.lowercased().hasPrefix("transfer-encoding:") || $0.lowercased().hasPrefix("content-length:") }),
                      let callback = URL(string: "http://127.0.0.1:\(redirect.port!)" + first[1]) else {
                    self.reject(connection, id: id); return
                }
                // Never echo code/state in the response body or send them to logs/analytics.
                let body = "You may return to the app."
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'\r\nConnection: close\r\n\r\n" + body
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                    self.queue.async { self.finish(.success(callback)) }
                })
            } else if ended { self.reject(connection, id: id) }
            else { self.receive(connection, id: id, buffer: buffer) }
        }
    }
    private func reject(_ connection: NWConnection, id: UUID) {
        connection.cancel(); connections[id] = nil
    }
}
#endif
