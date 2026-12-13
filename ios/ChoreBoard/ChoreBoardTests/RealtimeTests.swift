import Foundation
import Testing
@testable import ChoreBoard

// MARK: Fakes

/// A socket the test drives by hand: push server messages in, read what the app sent.
@MainActor
final class FakeSocket: WebSocketConnection {
    private(set) var sent: [String] = []
    private(set) var isCancelled = false
    var closeCode: Int?
    var handshakeStatus: Int? = 101
    private var inbox: [String] = []
    private var waiter: CheckedContinuation<String, Error>?
    private var closedError: Error?

    /// The server sends a message.
    func push(_ text: String) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: text)
        } else {
            inbox.append(text)
        }
    }

    /// The server closes the socket, optionally with a close code such as 4001.
    func close(code: Int? = nil) {
        closeCode = code
        fail(URLError(.networkConnectionLost))
    }

    func send(_ text: String) async throws { sent.append(text) }
    func sendPing() async throws {}

    func receive() async throws -> String {
        if !inbox.isEmpty { return inbox.removeFirst() }
        if let closedError { throw closedError }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func cancel() {
        isCancelled = true
        fail(URLError(.cancelled))
    }

    private func fail(_ error: Error) {
        guard closedError == nil else { return }
        closedError = error
        waiter?.resume(throwing: error)
        waiter = nil
    }
}

@MainActor
final class FakeTokens: AccessTokenProviding {
    var accessToken: String? = "token-1"
    private(set) var refreshCount = 0

    func refreshedAccessToken(after failedToken: String) async throws -> String {
        refreshCount += 1
        let fresh = "token-\(refreshCount + 1)"
        accessToken = fresh
        return fresh
    }

    func sessionExpired() { accessToken = nil }
}

/// Builds a RealtimeClient wired to fakes, and records sockets and back-off delays.
@MainActor
final class RealtimeHarness {
    let tokens = FakeTokens()
    private(set) var sockets: [FakeSocket] = []
    private(set) var requests: [URLRequest] = []
    private(set) var delays: [Duration] = []
    private(set) var client: RealtimeClient!

    init() {
        client = RealtimeClient(
            url: URL(string: "ws://test/ws")!,
            tokenProvider: tokens,
            pingInterval: nil,
            sleep: { [weak self] duration in self?.delays.append(duration) },
            makeConnection: { [weak self] request in
                let socket = FakeSocket()
                self?.requests.append(request)
                self?.sockets.append(socket)
                return socket
            })
    }

    var socket: FakeSocket? { sockets.last }
}

/// Collects a stream's updates in the background so a test can check them later.
@MainActor
final class Collector {
    private(set) var updates: [RealtimeUpdate] = []
    private(set) var finished = false
    private var task: Task<Void, Never>?

    init(_ stream: AsyncStream<RealtimeUpdate>) {
        task = Task {
            for await update in stream { updates.append(update) }
            finished = true
        }
    }

    /// Like a screen going away.
    func stop() { task?.cancel() }
}

/// Lets queued tasks run until the condition holds (or ~1s passes).
@MainActor
func eventually(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

private func eventJSON(_ name: String, boardId: UUID, data: String) -> String {
    #"{"type":"event","id":"\#(UUID().uuidString.lowercased())","boardId":"\#(boardId.uuidString.lowercased())","name":"\#(name)","data":\#(data),"actorId":null,"occurredAt":"2026-12-13T10:00:00.000Z"}"#
}

private func taskJSON(id: UUID, title: String, status: String = "todo", updatedAt: String) -> String {
    #"{"id":"\#(id.uuidString.lowercased())","boardId":"\#(UUID().uuidString.lowercased())","title":"\#(title)","description":null,"status":"\#(status)","assigneeId":null,"dueDate":null,"completedAt":null,"createdAt":"2026-12-13T09:00:00.000Z","updatedAt":"\#(updatedAt)"}"#
}

private func subscribedJSON(_ boardId: UUID) -> String {
    #"{"type":"subscribed","boardId":"\#(boardId.uuidString.lowercased())"}"#
}

private let welcome = #"{"type":"welcome","userId":"6a6b9198-6377-4ae0-9cbd-ffcb19630000"}"#

// MARK: Decoding

struct BoardEventDecodingTests {

    private func decode(_ json: String) throws -> ServerMessage {
        try JSONCoding.makeDecoder().decode(ServerMessage.self, from: Data(json.utf8))
    }

    @Test func decodesTaskCreatedFromServerJSON() throws {
        let boardId = UUID(), taskId = UUID()
        let message = try decode(eventJSON("task.created", boardId: boardId,
                                           data: #"{"task":\#(taskJSON(id: taskId, title: "Bins", updatedAt: "2026-12-13T10:00:00.000Z"))}"#))
        guard case .event(let event) = message, case .taskCreated(let task) = event.change else {
            Issue.record("Expected task.created, got \(message)")
            return
        }
        #expect(event.boardId == boardId)
        #expect(task.id == taskId)
        #expect(task.title == "Bins")
    }

    @Test func decodesMemberRemovedAndBoardDeleted() throws {
        let boardId = UUID(), memberId = UUID(), userId = UUID()
        let removed = try decode(eventJSON("member.removed", boardId: boardId,
            data: #"{"memberId":"\#(memberId.uuidString.lowercased())","userId":"\#(userId.uuidString.lowercased())"}"#))
        let deleted = try decode(eventJSON("board.deleted", boardId: boardId,
            data: #"{"boardId":"\#(boardId.uuidString.lowercased())"}"#))
        guard case .event(let removedEvent) = removed, case .event(let deletedEvent) = deleted else {
            Issue.record("Expected events")
            return
        }
        #expect(removedEvent.change == .memberRemoved(memberId: memberId, userId: userId))
        #expect(deletedEvent.change == .boardDeleted)
    }

    @Test func unknownEventNamesDecodeAsUnknownInsteadOfFailing() throws {
        let message = try decode(eventJSON("task.archived", boardId: UUID(), data: "{}"))
        guard case .event(let event) = message else { Issue.record("Expected an event"); return }
        #expect(event.change == .unknown("task.archived"))
    }

    @Test func decodesPresenceSnapshot() throws {
        let sam = UUID(), alex = UUID()
        let message = try decode(eventJSON("presence.changed", boardId: UUID(),
            data: #"{"online":["\#(sam.uuidString.lowercased())","\#(alex.uuidString.lowercased())"]}"#))
        guard case .event(let event) = message else { Issue.record("Expected an event"); return }
        #expect(event.change == .presenceChanged(online: [sam, alex]))
    }

    @Test func decodesServerUnsubscribeWithReason() throws {
        let boardId = UUID()
        let message = try decode(#"{"type":"unsubscribed","boardId":"\#(boardId.uuidString.lowercased())","reason":"board_deleted"}"#)
        #expect(message == .unsubscribed(boardId: boardId, reason: "board_deleted"))
    }
}

// MARK: RealtimeClient

@MainActor
struct RealtimeClientTests {

    @Test func connectsWithBearerHeaderAndSubscribesWithLowercaseId() async throws {
        let harness = RealtimeHarness()
        let boardId = UUID()
        let collector = Collector(harness.client.updates(for: boardId))
        defer { collector.stop() }

        await eventually { harness.socket != nil }
        #expect(harness.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer token-1")
        #expect(harness.requests.first?.url?.query == nil)   // token never in the URL

        let socket = try #require(harness.socket)
        socket.push(welcome)
        await eventually { !socket.sent.isEmpty }
        #expect(harness.client.connectionState == .connected)
        #expect(socket.sent == [#"{"type":"subscribe","boardId":"\#(boardId.uuidString.lowercased())"}"#])
    }

    @Test func deliversEventsOnlyToTheirBoard() async throws {
        let harness = RealtimeHarness()
        let boardA = UUID(), boardB = UUID()
        let a = Collector(harness.client.updates(for: boardA))
        let b = Collector(harness.client.updates(for: boardB))
        defer { a.stop(); b.stop() }
        await eventually { harness.socket != nil }
        let socket = try #require(harness.socket)
        socket.push(welcome)

        socket.push(eventJSON("task.deleted", boardId: boardA, data: #"{"taskId":"\#(UUID().uuidString.lowercased())"}"#))
        await eventually { !a.updates.isEmpty }
        #expect(a.updates.count == 1)
        #expect(b.updates.isEmpty)
    }

    @Test func tokenExpiryRefreshesAndReconnectsImmediatelyThenResyncs() async throws {
        let harness = RealtimeHarness()
        let boardId = UUID()
        let collector = Collector(harness.client.updates(for: boardId))
        defer { collector.stop() }
        await eventually { harness.socket != nil }
        let first = try #require(harness.socket)
        first.push(welcome)
        first.push(subscribedJSON(boardId))
        await eventually { harness.client.connectionState == .connected }

        first.close(code: 4001)   // the server's "token expired"
        await eventually { harness.sockets.count == 2 }

        #expect(harness.tokens.refreshCount == 1)
        #expect(harness.delays.isEmpty)   // no back-off for a normal expiry
        #expect(harness.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer token-2")

        let second = try #require(harness.socket)
        second.push(welcome)
        await eventually { !second.sent.isEmpty }
        #expect(second.sent.first?.contains(boardId.uuidString.lowercased()) == true)   // re-subscribed
        second.push(subscribedJSON(boardId))
        await eventually { !collector.updates.isEmpty }
        #expect(collector.updates == [.resync])   // events may have been missed: reload
    }

    @Test func networkDropBacksOffBeforeReconnecting() async throws {
        let harness = RealtimeHarness()
        let collector = Collector(harness.client.updates(for: UUID()))
        defer { collector.stop() }
        await eventually { harness.socket != nil }
        let first = try #require(harness.socket)
        first.push(welcome)
        await eventually { harness.client.connectionState == .connected }

        first.close()
        await eventually { harness.sockets.count == 2 }
        #expect(harness.delays.count == 1)
        #expect(harness.tokens.refreshCount == 0)   // the token is fine
    }

    @Test func rejectedFreshTokenBacksOffInsteadOfLooping() async throws {
        let harness = RealtimeHarness()
        let collector = Collector(harness.client.updates(for: UUID()))
        defer { collector.stop() }
        await eventually { harness.socket != nil }

        harness.socket?.handshakeStatus = 401
        harness.socket?.close()                    // refused: refresh and retry at once
        await eventually { harness.sockets.count == 2 }
        #expect(harness.delays.isEmpty)
        harness.socket?.handshakeStatus = 401
        harness.socket?.close()                    // a fresh token refused too: back off
        await eventually { harness.sockets.count == 3 }
        #expect(harness.delays.count == 1)
    }

    @Test func serverRevocationEndsTheStream() async throws {
        let harness = RealtimeHarness()
        let boardId = UUID()
        let collector = Collector(harness.client.updates(for: boardId))
        await eventually { harness.socket != nil }
        let socket = try #require(harness.socket)
        socket.push(welcome)
        socket.push(#"{"type":"unsubscribed","boardId":"\#(boardId.uuidString.lowercased())","reason":"removed_from_board"}"#)

        await eventually { collector.finished }
        #expect(collector.updates == [.revoked(reason: "removed_from_board")])
        #expect(harness.client.lastRevokedBoardId == boardId)
        #expect(harness.client.connectionState == .idle)   // nothing left to listen to
        #expect(socket.isCancelled)
    }

    @Test func leavingTheScreenUnsubscribesAndDisconnects() async throws {
        let harness = RealtimeHarness()
        let boardId = UUID()
        let collector = Collector(harness.client.updates(for: boardId))
        await eventually { harness.socket != nil }
        let socket = try #require(harness.socket)
        socket.push(welcome)
        await eventually { socket.sent.count == 1 }

        collector.stop()
        await eventually { socket.isCancelled }
        #expect(socket.sent.last == #"{"type":"unsubscribe","boardId":"\#(boardId.uuidString.lowercased())"}"#)
        #expect(harness.client.connectionState == .idle)
    }

    @Test func backgroundDisconnectsAndForegroundReconnects() async throws {
        let harness = RealtimeHarness()
        let collector = Collector(harness.client.updates(for: UUID()))
        defer { collector.stop() }
        await eventually { harness.socket != nil }

        harness.client.setActive(false)
        #expect(harness.socket?.isCancelled == true)
        harness.client.setActive(true)
        await eventually { harness.sockets.count == 2 }
        #expect(harness.sockets.count == 2)
    }

    @Test func retryDelayGrowsAndIsCapped() {
        for _ in 0..<50 {
            let first = RealtimeClient.retryDelay(afterFailures: 1)
            let fourth = RealtimeClient.retryDelay(afterFailures: 4)
            let tenth = RealtimeClient.retryDelay(afterFailures: 10)
            #expect(first >= .milliseconds(500) && first <= .seconds(1))
            #expect(fourth >= .seconds(4) && fourth <= .seconds(8))
            #expect(tenth >= .seconds(15) && tenth <= .seconds(30))
        }
    }
}

// MARK: Applying events in TasksViewModel

@MainActor
struct LiveTasksTests {

    private func loadedViewModel(board: Board = .sample(role: .member), tasks: [BoardTask] = [],
                                 members: [Member] = [], cache: (any OfflineCaching)? = nil)
        async -> (TasksViewModel, FakeTasksService) {
        let service = FakeTasksService()
        service.tasks = tasks
        service.members = members
        let viewModel = TasksViewModel(board: board, service: service, cache: cache)
        await viewModel.load()
        return (viewModel, service)
    }

    private func task(_ id: UUID, _ title: String, updatedAt: Date) -> BoardTask {
        BoardTask(id: id, boardId: UUID(), title: title, description: nil, status: .todo, assigneeId: nil,
                  dueDate: nil, completedAt: nil, createdAt: .distantPast, updatedAt: updatedAt)
    }

    @Test func createdTaskIsAddedOnceEvenIfEchoedTwice() async {
        let (viewModel, _) = await loadedViewModel()
        let new = task(UUID(), "Dishes", updatedAt: .now)
        let event = BoardEvent(boardId: viewModel.board.id, change: .taskCreated(new))

        await viewModel.apply(.event(event))
        await viewModel.apply(.event(event))
        #expect(viewModel.tasks.map(\.title) == ["Dishes"])
    }

    @Test func newerUpdateReplacesButOlderOneIsIgnored() async {
        let id = UUID()
        let now = Date.now
        let (viewModel, _) = await loadedViewModel(tasks: [task(id, "Current", updatedAt: now)])

        await viewModel.apply(.event(BoardEvent(boardId: viewModel.board.id,
                                                change: .taskUpdated(task(id, "Stale", updatedAt: now - 60)))))
        #expect(viewModel.tasks.first?.title == "Current")

        await viewModel.apply(.event(BoardEvent(boardId: viewModel.board.id,
                                                change: .taskUpdated(task(id, "Newer", updatedAt: now + 60)))))
        #expect(viewModel.tasks.first?.title == "Newer")
    }

    @Test func deletedTaskDisappears() async {
        let id = UUID()
        let (viewModel, _) = await loadedViewModel(tasks: [task(id, "Bins", updatedAt: .now)])
        await viewModel.apply(.event(BoardEvent(boardId: viewModel.board.id, change: .taskDeleted(taskId: id))))
        #expect(viewModel.tasks.isEmpty)
    }

    @Test func eventsForAnotherBoardAreIgnored() async {
        let (viewModel, _) = await loadedViewModel()
        await viewModel.apply(.event(BoardEvent(boardId: UUID(),
                                                change: .taskCreated(task(UUID(), "Elsewhere", updatedAt: .now)))))
        #expect(viewModel.tasks.isEmpty)
    }

    @Test func removedMemberIsDroppedAndTheirTasksUnassigned() async {
        let sam = Member.sample(name: "Sam")
        let (viewModel, _) = await loadedViewModel(tasks: [.sample(title: "Bins", assigneeId: sam.id)],
                                                   members: [sam])
        await viewModel.apply(.event(BoardEvent(boardId: viewModel.board.id,
                                                change: .memberRemoved(memberId: sam.id, userId: sam.userId))))
        #expect(viewModel.members.isEmpty)
        #expect(viewModel.tasks.first?.assigneeId == nil)
    }

    @Test func addedMemberIsFetchedWithTheirName() async {
        let (viewModel, service) = await loadedViewModel()
        let alex = Member.sample(name: "Alex")
        service.members = [alex]   // what GET /members now returns
        let fromEvent = Member(id: alex.id, userId: alex.userId, role: .member, joinedAt: .now,
                               displayName: nil, email: nil)
        await viewModel.apply(.event(BoardEvent(boardId: viewModel.board.id, change: .memberAdded(fromEvent))))
        #expect(viewModel.members.map(\.name) == ["Alex"])
    }

    @Test func boardRenameKeepsMyRole() async {
        let (viewModel, _) = await loadedViewModel(board: .sample(name: "Home", role: .admin))
        let board = viewModel.board
        let details = BoardDetails(id: board.id, name: "Flat 4", description: "Shared", ownerId: board.ownerId,
                                   createdAt: board.createdAt, updatedAt: .now)
        await viewModel.apply(.event(BoardEvent(boardId: board.id, change: .boardUpdated(details))))
        #expect(viewModel.board.name == "Flat 4")
        #expect(viewModel.board.myRole == .admin)
    }

    @Test func resyncReloadsFromTheServer() async {
        let (viewModel, service) = await loadedViewModel()
        service.tasks = [.sample(title: "Added while offline")]
        await viewModel.apply(.resync)
        #expect(viewModel.tasks.map(\.title) == ["Added while offline"])
    }

    @Test func revokedBoardBecomesUnavailableAndLeavesTheCache() async {
        let cache = SwiftDataCache.inMemory()
        let board = Board.sample()
        cache.saveBoards([board])
        let (viewModel, _) = await loadedViewModel(board: board, tasks: [.sample()], cache: cache)
        #expect(cache.cachedContents(boardId: board.id) != nil)

        await viewModel.apply(.revoked(reason: "board_deleted"))
        #expect(viewModel.state == .unavailable("This board was deleted."))
        #expect(viewModel.tasks.isEmpty)
        #expect(cache.cachedContents(boardId: board.id) == nil)
        #expect(cache.cachedBoards()?.value.isEmpty == true)
    }

    private func presence(_ users: [UUID], boardId: UUID, at time: Date = .now) -> RealtimeUpdate {
        .event(BoardEvent(boardId: boardId, occurredAt: time, change: .presenceChanged(online: users)))
    }

    @Test func presenceShowsOtherViewersByNameButNotMe() async {
        let me = Member.sample(name: "Greg"), sam = Member.sample(name: "Sam"), alex = Member.sample(name: "Alex")
        let (viewModel, _) = await loadedViewModel(members: [me, sam, alex])
        await viewModel.apply(presence([me.userId, sam.userId, alex.userId], boardId: viewModel.board.id))
        #expect(viewModel.viewers(excluding: me.userId).map(\.name) == ["Alex", "Sam"])

        await viewModel.apply(presence([me.userId], boardId: viewModel.board.id))
        #expect(viewModel.viewers(excluding: me.userId).isEmpty)
    }

    @Test func presenceArrivingWhileLoadingIsKept() async {
        let sam = Member.sample(name: "Sam")
        let service = FakeTasksService()
        service.members = [sam]
        let viewModel = TasksViewModel(board: .sample(), service: service)   // still .loading
        await viewModel.apply(presence([sam.userId], boardId: viewModel.board.id))
        await viewModel.load()
        #expect(viewModel.viewers(excluding: nil).map(\.name) == ["Sam"])
    }

    @Test func olderPresenceSnapshotIsIgnored() async {
        let sam = Member.sample(name: "Sam")
        let (viewModel, _) = await loadedViewModel(members: [sam])
        let now = Date.now
        await viewModel.apply(presence([sam.userId], boardId: viewModel.board.id, at: now))
        await viewModel.apply(presence([], boardId: viewModel.board.id, at: now - 5))   // late, stale
        #expect(viewModel.onlineUserIds == [sam.userId])
    }

    @Test func revokedBoardClearsPresence() async {
        let sam = Member.sample(name: "Sam")
        let (viewModel, _) = await loadedViewModel(members: [sam])
        await viewModel.apply(presence([sam.userId], boardId: viewModel.board.id))
        await viewModel.apply(.revoked(reason: "removed_from_board"))
        #expect(viewModel.onlineUserIds.isEmpty)
    }

    @Test func liveChangesAreSavedToTheCache() async {
        let cache = SwiftDataCache.inMemory()
        let (viewModel, _) = await loadedViewModel(cache: cache)
        await viewModel.apply(.event(BoardEvent(boardId: viewModel.board.id,
                                                change: .taskCreated(task(UUID(), "Hoover", updatedAt: .now)))))
        #expect(cache.cachedContents(boardId: viewModel.board.id)?.value.tasks.map(\.title) == ["Hoover"])
    }
}
