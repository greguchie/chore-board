import Foundation

/// One open WebSocket. RealtimeClient talks to this protocol, so tests can
/// plug in a fake socket and drive it message by message.
@MainActor
protocol WebSocketConnection: AnyObject {
    func send(_ text: String) async throws
    /// Waits for the next text message. Throws once the socket is closed.
    func receive() async throws -> String
    func sendPing() async throws
    func cancel()
    /// The close code the server sent (e.g. 4001 for an expired token), if any.
    var closeCode: Int? { get }
    /// The HTTP status of the upgrade (101 on success, 401 for a bad token).
    var handshakeStatus: Int? { get }
}

/// The real socket, backed by URLSessionWebSocketTask.
final class URLSessionWebSocket: WebSocketConnection {
    private let task: URLSessionWebSocketTask

    init(request: URLRequest, session: URLSession = .shared) {
        task = session.webSocketTask(with: request)
        task.resume()
    }

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): return text
        case .data(let data): return String(decoding: data, as: UTF8.self)
        @unknown default: return ""
        }
    }

    func sendPing() async throws {
        let task = self.task
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.sendPing { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func cancel() {
        task.cancel(with: .goingAway, reason: nil)
    }

    // Checked by experiment against our server: after receive() throws, closeCode
    // holds the server's custom 4001, and a refused upgrade shows its HTTP 401 here.
    var closeCode: Int? {
        task.closeCode == .invalid ? nil : task.closeCode.rawValue
    }

    var handshakeStatus: Int? {
        (task.response as? HTTPURLResponse)?.statusCode
    }
}
