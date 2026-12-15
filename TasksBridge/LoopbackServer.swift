import Foundation
import Network

/// One-shot HTTP server on 127.0.0.1 that receives Google's OAuth redirect
/// (`http://127.0.0.1:<port>/?code=...&state=...`).
/// All mutable state is only touched on `queue`, hence `@unchecked Sendable`.
final class LoopbackServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.luigiquitadamo.TasksBridge.loopback")
    private var continuation: CheckedContinuation<URLComponents, Error>?
    private var pendingResult: Result<URLComponents, Error>?
    private var startContinuation: CheckedContinuation<UInt16, Error>?
    private var finished = false

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the port the system picked.
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            queue.async { [weak self] in
                guard let self else { return cont.resume(throwing: CancellationError()) }
                self.startContinuation = cont
                self.listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.startContinuation?.resume(returning: self.listener.port?.rawValue ?? 0)
                        self.startContinuation = nil
                    case .failed(let error):
                        self.startContinuation?.resume(throwing: error)
                        self.startContinuation = nil
                        self.finish(.failure(error))
                    default:
                        break
                    }
                }
                self.listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
                self.listener.start(queue: self.queue)
            }
        }
    }

    /// Waits until the browser hits the redirect URL.
    func waitForCallback() async throws -> URLComponents {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                if let result = self.pendingResult {
                    self.pendingResult = nil
                    cont.resume(with: result)
                } else {
                    self.continuation = cont
                }
            }
        }
    }

    func cancel() {
        queue.async { self.finish(.failure(BridgeError.oauth("tempo scaduto o accesso annullato"))) }
    }

    // Runs on `queue`.
    private func finish(_ result: Result<URLComponents, Error>) {
        guard !finished else { return }
        finished = true
        listener.cancel()
        if let continuation {
            self.continuation = nil
            continuation.resume(with: result)
        } else {
            pendingResult = result
        }
    }

    // Runs on `queue`.
    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let requestLine = request.components(separatedBy: "\r\n").first ?? ""
            let parts = requestLine.split(separator: " ")
            let target = parts.count >= 2 ? String(parts[1]) : "/"
            let components = URLComponents(string: "http://127.0.0.1\(target)")
            let isCallback = components?.queryItems?.contains { $0.name == "code" || $0.name == "error" } ?? false

            let body = isCallback ? Self.donePage : ""
            let status = isCallback ? "200 OK" : "404 Not Found"
            let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })

            if isCallback, let components { self.finish(.success(components)) }
        }
    }

    private static let donePage = """
    <!doctype html><html lang="it"><head><meta charset="utf-8"><title>TasksBridge</title>
    <style>body{font:16px -apple-system,sans-serif;display:grid;place-items:center;height:100vh;margin:0;background:#f5f5f7;color:#1d1d1f}
    @media(prefers-color-scheme:dark){body{background:#1d1d1f;color:#f5f5f7}}</style></head>
    <body><div><h2>TasksBridge</h2><p>Fatto. Puoi chiudere questa finestra e tornare all'app.</p></div></body></html>
    """
}
