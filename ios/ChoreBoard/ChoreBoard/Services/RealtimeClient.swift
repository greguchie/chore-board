import Foundation
import Observation

/// What a board screen receives from RealtimeClient.
nonisolated enum RealtimeUpdate: Equatable, Sendable {
    case event(BoardEvent)
    /// We were disconnected and are back. Events may have been missed meanwhile
    /// (Redis pub/sub doesn't store them), so the screen should reload.
    case resync
    /// The server stopped this board's updates: it was deleted, or you were removed.
    case revoked(reason: String)
}

/// One WebSocket to the server, shared by every open board screen.
///
/// - Screens call `updates(for:)` and loop over the stream; when the screen goes
///   away, the stream ends and the board is unsubscribed automatically.
/// - Connects only while some screen is listening and the app is in the foreground.
/// - Close code 4001 (token expired): refreshes the token and reconnects at once.
///   Any other drop: retries with exponential backoff and jitter.
@MainActor
@Observable
final class RealtimeClient {
    enum ConnectionState: Equatable {
        case idle, connecting, connected, waitingToRetry
    }

    private(set) var connectionState: ConnectionState = .idle
    /// The last board this user lost access to, so the boards list can drop it.
    private(set) var lastRevokedBoardId: UUID?

    typealias ConnectionFactory = @MainActor (URLRequest) -> any WebSocketConnection
    typealias Sleeper = (Duration) async throws -> Void

    /// Weak, like APIClient's, so the client and AuthSession don't keep each other alive.
    @ObservationIgnored weak var tokenProvider: (any AccessTokenProviding)?

    private let url: URL
    private let makeConnection: ConnectionFactory
    private let sleep: Sleeper
    private let pingInterval: Duration?

    /// boardId -> the open streams for it (usually one screen).
    @ObservationIgnored private var listeners: [UUID: [UUID: AsyncStream<RealtimeUpdate>.Continuation]] = [:]
    /// Boards the server has confirmed at least once; a second confirmation means a reconnect.
    @ObservationIgnored private var confirmedBefore: Set<UUID> = []
    @ObservationIgnored private var connection: (any WebSocketConnection)?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var isActive = true

    /// Defaults are filled in here, not as default arguments, because those run off the main actor.
    init(url: URL? = nil,
         tokenProvider: (any AccessTokenProviding)?,
         pingInterval: Duration? = .seconds(25),
         sleep: Sleeper? = nil,
         makeConnection: ConnectionFactory? = nil) {
        self.url = url ?? AppConfig.webSocketURL
        self.tokenProvider = tokenProvider
        self.pingInterval = pingInterval
        self.sleep = sleep ?? { try await Task.sleep(for: $0) }
        self.makeConnection = makeConnection ?? { URLSessionWebSocket(request: $0) }
    }

    // MARK: Used by screens and the app

    /// Live updates for one board, until the caller stops iterating.
    func updates(for boardId: UUID) -> AsyncStream<RealtimeUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: RealtimeUpdate.self)
        let listenerId = UUID()
        let isFirstListener = listeners[boardId] == nil
        listeners[boardId, default: [:]][listenerId] = continuation
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in self.removeListener(listenerId, from: boardId) }
        }
        if isFirstListener { sendSubscription("subscribe", boardId) }
        startIfNeeded()
        return stream
    }

    /// Foreground: connect if needed. Background: disconnect (iOS would suspend it anyway).
    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active { startIfNeeded() } else { stop() }
    }

    /// Logout: close everything and forget every board.
    func reset() {
        let all = listeners.values.flatMap(\.values)
        listeners = [:]
        confirmedBefore = []
        lastRevokedBoardId = nil
        all.forEach { $0.finish() }
        stop()
    }

    /// 1s, 2s, 4s … capped at 30s, each randomized between half and full.
    /// The jitter stops every phone reconnecting at the same moment after a server restart.
    nonisolated static func retryDelay(afterFailures failures: Int) -> Duration {
        let base = min(30.0, pow(2.0, Double(max(failures, 1) - 1)))
        return .seconds(base / 2 + Double.random(in: 0...(base / 2)))
    }

    // MARK: Connection loop

    private enum Outcome {
        case tokenRejected(wasConnected: Bool)   // close code 4001, or HTTP 401 on upgrade
        case dropped(wasConnected: Bool)          // network, server restart, missed pings
    }

    private func startIfNeeded() {
        guard runTask == nil, isActive, !listeners.isEmpty else { return }
        runTask = Task { await run() }
    }

    private func stop() {
        runTask?.cancel()
        runTask = nil
        connection?.cancel()
        connection = nil
        connectionState = .idle
    }

    private func run() async {
        var failures = 0
        var needsFreshToken = false

        while !Task.isCancelled {
            guard let provider = tokenProvider, var token = provider.accessToken else { break }

            let refreshedThisTime = needsFreshToken
            if needsFreshToken {
                do {
                    token = try await provider.refreshedAccessToken(after: token)
                } catch APIError.unauthorized {
                    break   // the session is over; AuthSession has logged out
                } catch {
                    if Task.isCancelled { return }
                    failures += 1   // e.g. offline: try again later
                    guard await pause(failures) else { return }
                    continue
                }
                needsFreshToken = false
                if Task.isCancelled { return }
            }

            connectionState = .connecting
            let socket = makeConnection(request(with: token))
            connection = socket
            let outcome = await listen(on: socket)
            socket.cancel()
            if Task.isCancelled { return }   // stop() already cleaned up
            connection = nil

            switch outcome {
            case .tokenRejected(let wasConnected):
                needsFreshToken = true
                if refreshedThisTime && !wasConnected {
                    // Even a brand-new token was refused: don't hammer the server.
                    failures += 1
                    guard await pause(failures) else { return }
                } else {
                    failures = 0   // the normal 4001 at expiry: reconnect right away
                }
            case .dropped(let wasConnected):
                failures = wasConnected ? 1 : failures + 1
                guard await pause(failures) else { return }
            }
        }

        // Ended on its own (logged out), not through stop().
        if !Task.isCancelled {
            runTask = nil
            connection = nil
            connectionState = .idle
        }
    }

    /// Reads messages until the socket closes, then says why it closed.
    private func listen(on socket: any WebSocketConnection) async -> Outcome {
        var connected = false
        let pinger = startPinging(socket)
        defer { pinger?.cancel() }
        do {
            while true {
                let text = try await socket.receive()
                if Task.isCancelled { return .dropped(wasConnected: connected) }
                if !connected {
                    // The first message is the server's welcome: we're in.
                    connected = true
                    connectionState = .connected
                    for boardId in listeners.keys { sendSubscription("subscribe", boardId) }
                }
                handle(text)
            }
        } catch {
            if socket.closeCode == 4001 || socket.handshakeStatus == 401 {
                return .tokenRejected(wasConnected: connected)
            }
            return .dropped(wasConnected: connected)
        }
    }

    /// A phone can lose signal without the socket noticing. If a ping fails,
    /// drop the socket so listen() returns and we reconnect.
    private func startPinging(_ socket: any WebSocketConnection) -> Task<Void, Never>? {
        guard let pingInterval else { return nil }
        let sleep = self.sleep
        return Task {
            while !Task.isCancelled {
                do {
                    try await sleep(pingInterval)
                    try await socket.sendPing()
                } catch {
                    if !Task.isCancelled { socket.cancel() }
                    return
                }
            }
        }
    }

    /// Waits before the next attempt. False if we were stopped meanwhile.
    private func pause(_ failures: Int) async -> Bool {
        connectionState = .waitingToRetry
        do {
            try await sleep(Self.retryDelay(afterFailures: failures))
        } catch {
            return false
        }
        return !Task.isCancelled
    }

    private func request(with token: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        // Header, not URL query, so the token never ends up in server logs.
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: Messages

    private func handle(_ text: String) {
        guard let message = try? JSONCoding.makeDecoder().decode(ServerMessage.self, from: Data(text.utf8)) else {
            #if DEBUG
            print("[Realtime] Ignored a message the app couldn't read")
            #endif
            return
        }
        switch message {
        case .event(let event):
            deliver(.event(event), to: event.boardId)

        case .subscribed(let boardId):
            guard listeners[boardId] != nil else { return }
            if !confirmedBefore.insert(boardId).inserted {
                deliver(.resync, to: boardId)   // confirmed again = we reconnected
            }

        case .unsubscribed(let boardId, let reason?):
            revoke(boardId, reason: reason)   // the server dropped us, not our own request

        case .error(let message, let boardId?):
            if message == "Board not found" {
                revoke(boardId, reason: "not_found")
            } else {
                retrySubscription(boardId)    // e.g. the server's database hiccuped
            }

        case .welcome, .unsubscribed, .error, .pong, .unknown:
            break
        }
    }

    private func deliver(_ update: RealtimeUpdate, to boardId: UUID) {
        listeners[boardId]?.values.forEach { $0.yield(update) }
    }

    private func revoke(_ boardId: UUID, reason: String) {
        guard let continuations = listeners.removeValue(forKey: boardId) else { return }
        confirmedBefore.remove(boardId)
        lastRevokedBoardId = boardId
        for continuation in continuations.values {
            continuation.yield(.revoked(reason: reason))
            continuation.finish()
        }
        if listeners.isEmpty { stop() }
    }

    private func removeListener(_ listenerId: UUID, from boardId: UUID) {
        guard listeners[boardId]?.removeValue(forKey: listenerId) != nil else { return }
        if listeners[boardId]?.isEmpty == true {
            listeners[boardId] = nil
            confirmedBefore.remove(boardId)
            sendSubscription("unsubscribe", boardId)
        }
        if listeners.isEmpty { stop() }
    }

    private func retrySubscription(_ boardId: UUID) {
        let sleep = self.sleep
        Task {
            try? await sleep(.seconds(2))
            if listeners[boardId] != nil { sendSubscription("subscribe", boardId) }
        }
    }

    /// Only sent once connected; on (re)connect every listened-to board is subscribed again.
    private func sendSubscription(_ type: String, _ boardId: UUID) {
        guard connectionState == .connected, let connection else { return }
        // Lowercase: Swift's uuidString is uppercase, but the server and Postgres use lowercase.
        let text = #"{"type":"\#(type)","boardId":"\#(boardId.uuidString.lowercased())"}"#
        Task { try? await connection.send(text) }
    }
}
