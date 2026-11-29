import AppKit
import Foundation
import Network

/// A short-lived HTTP listener bound to IPv4 loopback for Google's desktop OAuth redirect.
struct DriveOAuthCallback: Sendable {
    private enum Event: Sendable {
        case ready(NWEndpoint.Port)
        case code(String)
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "Rejoin.GoogleOAuth")
    private let state: String

    init(state: String) throws {
        self.state = state
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func authorize(browserURL: (String) -> URL) async throws -> (value: String, redirect: String) {
        let events = AsyncThrowingStream<Event, Error> { continuation in
            listener.stateUpdateHandler = { status in
                switch status {
                case .ready:
                    if let port = listener.port { continuation.yield(.ready(port)) }
                case .failed(let error): continuation.finish(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                receive(connection, accumulated: Data(), continuation: continuation)
            }
            let timeout = DispatchWorkItem {
                continuation.finish(throwing: fail(String(localized: "Google authorization timed out. Try connecting again.")))
            }
            continuation.onTermination = { _ in
                listener.cancel()
            }
            listener.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 180, execute: timeout)
        }
        defer { listener.cancel() }
        var redirect: String?
        for try await event in events {
            switch event {
            case .ready(let port):
                let callback = "http://127.0.0.1:\(port.rawValue)/oauth/callback"
                redirect = callback
                let url = browserURL(callback)
                guard await MainActor.run(body: { NSWorkspace.shared.open(url) }) else {
                    throw fail(String(localized: "Could not open Google authorization in the browser."))
                }
            case .code(let code):
                guard let redirect else { break }
                return (code, redirect)
            }
        }
        try Task.checkCancellation()
        throw fail(String(localized: "Google authorization ended before it was completed."))
    }

    private func receive(
        _ connection: NWConnection, accumulated: Data,
        continuation: AsyncThrowingStream<Event, Error>.Continuation
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { bytes, _, complete, error in
            var request = accumulated
            if let bytes { request.append(bytes) }
            if request.count > 16_384 || error != nil {
                connection.cancel()
                return
            }
            guard let headerEnd = request.range(of: Data("\r\n\r\n".utf8)) else {
                if complete { connection.cancel() }
                else { receive(connection, accumulated: request, continuation: continuation) }
                return
            }
            let header = String(decoding: request[..<headerEnd.lowerBound], as: UTF8.self)
            let requestLine = header.components(separatedBy: "\r\n")[0].split(separator: " ")
            guard requestLine.count == 3, requestLine[0] == "GET", requestLine[1].hasPrefix("/oauth/callback?"),
                  let query = URLComponents(string: String(requestLine[1]))?.queryItems,
                  query.first(where: { $0.name == "state" })?.value == state else {
                respond(connection, status: "400 Bad Request", message: "Invalid request.")
                return
            }

            let code = query.first(where: { $0.name == "code" })?.value
            if let code, !code.isEmpty {
                respond(connection, status: "200 OK", message: "Google authorization received. You can return to Rejoin.")
                continuation.yield(.code(code))
                continuation.finish()
            } else {
                respond(connection, status: "200 OK", message: "Authorization was not granted. You can return to Rejoin.")
                continuation.finish(throwing: fail(String(localized: "Google did not grant access.")))
            }
        }
    }

    private func respond(_ connection: NWConnection, status: String, message: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\n"
            + "Content-Length: \(message.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n\(message)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
