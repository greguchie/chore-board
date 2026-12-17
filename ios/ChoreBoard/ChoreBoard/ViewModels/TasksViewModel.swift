import Foundation
import Observation

@MainActor
@Observable
final class TasksViewModel {
    enum State: Equatable {
        case loading
        case loaded
        case failed(String)
        /// Deleted, or you were removed, while the screen was open.
        case unavailable(String)
    }

    /// A var: a live board.updated event can rename it.
    private(set) var board: Board
    private(set) var tasks: [BoardTask] = []
    private(set) var members: [Member] = []
    /// User ids viewing this board right now (from presence.changed events).
    private(set) var onlineUserIds: Set<UUID> = []
    @ObservationIgnored private var presenceUpdatedAt: Date?
    private(set) var state: State = .loading
    /// True when the server can't be reached and the tasks are the saved copy.
    private(set) var isOffline = false
    private(set) var cachedAt: Date?
    /// A failed refresh, status change or delete. Shown as an alert; the list stays.
    var actionError: String?

    private let service: any TasksProviding
    private let cache: (any OfflineCaching)?

    init(board: Board, service: any TasksProviding, cache: (any OfflineCaching)? = nil) {
        self.board = board
        self.service = service
        self.cache = cache
    }

    /// Owners and admins can delete tasks, matching the server's rule.
    var canDeleteTasks: Bool { board.myRole.canEditBoard }

    func tasks(in status: TaskStatus) -> [BoardTask] {
        tasks.filter { $0.status == status }
    }

    // MARK: What the screen says

    var openTaskCount: Int { tasks.count { $0.status != .done } }

    /// Only one badge per screen, so it goes to the task that has been overdue longest.
    func badgedTaskId(today: String = DueDate.today) -> UUID? {
        tasks
            .filter { $0.isOverdue(today: today) }
            .min { ($0.dueDate ?? "", $0.createdAt) < ($1.dueDate ?? "", $1.createdAt) }?
            .id
    }

    /// The line under a task's title: "You, due tomorrow", "Sam, overdue since Monday".
    func detail(for task: BoardTask, myUserId: UUID?, now: Date = .now, calendar: Calendar = .current) -> String? {
        var parts: [String] = []
        if let member = members.first(where: { $0.id == task.assigneeId }) {
            parts.append(member.userId == myUserId ? "You" : member.name)
        }
        if let due = task.dueDate, task.status != .done {
            let today = DueDate.string(from: now, calendar: calendar)
            let day = DueDate.relative(due, now: now, calendar: calendar)
            if !task.isOverdue(today: today) {
                parts.append("due \(day)")
            } else if badgedTaskId(today: today) == task.id {
                parts.append("was due \(day)")       // the badge already says "Overdue"
            } else {
                parts.append("overdue since \(day)")
            }
        }
        guard let first = parts.first else { return nil }
        parts[0] = first.prefix(1).uppercased() + first.dropFirst()
        return parts.joined(separator: ", ")
    }

    /// Who else is here, or what's wrong with the live connection. Nil when there's nothing to say.
    func liveStatus(_ connection: RealtimeClient.ConnectionState, myUserId: UUID?) -> String? {
        switch connection {
        case .connected:
            let names = viewers(excluding: myUserId).map(\.name)
            guard !names.isEmpty else { return nil }
            return "\(names.formatted(.list(type: .and))) \(names.count == 1 ? "is" : "are") here now"
        case .connecting: return "Connecting…"
        case .waitingToRetry: return "Reconnecting…"
        case .idle: return nil
        }
    }

    /// Stale-while-revalidate: show the saved copy at once, then refresh.
    func load() async {
        if state == .loading, let cached = cache?.cachedContents(boardId: board.id) {
            tasks = cached.value.tasks
            members = cached.value.members
            state = .loaded
        }
        do {
            let newTasks = try await service.tasks(boardId: board.id)
            let newMembers = try await service.members(boardId: board.id)
            if case .unavailable = state { return }   // revoked while we were loading
            tasks = newTasks
            members = newMembers
            state = .loaded
            markOnline()
        } catch is CancellationError {
        } catch APIError.offline where state == .loaded {
            isOffline = true
            cachedAt = cache?.cachedContents(boardId: board.id)?.savedAt
        } catch {
            if state == .loaded {
                actionError = error.localizedDescription      // keep what's on screen
            } else {
                state = .failed(error.localizedDescription)   // nothing to show yet
            }
        }
    }

    func retry() async {
        state = .loading
        await load()
    }

    // MARK: Live updates

    func apply(_ update: RealtimeUpdate) async {
        switch update {
        case .event(let event): await apply(event)
        case .resync: await load()
        case .revoked(let reason): becameUnavailable(reason)
        }
    }

    /// Applies a change someone made, on this device or another one.
    /// Every case is idempotent, so the echo of our own change is harmless.
    func apply(_ event: BoardEvent) async {
        guard event.boardId == board.id else { return }
        // Presence doesn't depend on the task list, and the first snapshot usually
        // arrives while the list is still loading, so it's handled before the guard.
        if case .presenceChanged(let online) = event.change {
            applyPresence(online, at: event.occurredAt)
            return
        }
        guard state == .loaded else { return }
        switch event.change {
        case .taskCreated(let task), .taskUpdated(let task):
            applyServerVersion(task)
        case .taskDeleted(let taskId):
            tasks.removeAll { $0.id == taskId }
        case .memberAdded(let member):
            guard !members.contains(where: { $0.id == member.id }) else { return }
            members.append(member)
            // Events carry no names, so fetch the list to show the newcomer by name.
            if let fresh = try? await service.members(boardId: board.id) { members = fresh }
        case .memberUpdated(let member):
            guard let index = members.firstIndex(where: { $0.id == member.id }) else { return }
            let old = members[index]
            members[index] = Member(id: member.id, userId: member.userId, role: member.role,
                                    joinedAt: member.joinedAt, displayName: old.displayName, email: old.email)
        case .memberRemoved(let memberId, _):
            members.removeAll { $0.id == memberId }
            // The server unassigns their tasks (ON DELETE SET NULL); mirror that.
            tasks = tasks.map { $0.assigneeId == memberId ? $0.unassigned() : $0 }
        case .boardUpdated(let details):
            board = board.applying(details)
        case .presenceChanged, .boardDeleted, .unknown:
            return   // board.deleted is followed by .revoked; unknown events are skipped
        }
        markOnline()
    }

    /// Events and HTTP responses can arrive in either order (our own change echoes
    /// back too), so an older copy of a task never overwrites a newer one.
    private func applyServerVersion(_ task: BoardTask) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            guard task.updatedAt >= tasks[index].updatedAt else { return }
            tasks[index] = task
        } else {
            tasks.append(task)
        }
    }

    /// Everyone viewing the board except you, by name, once the member list knows them.
    func viewers(excluding myUserId: UUID?) -> [Member] {
        members
            .filter { onlineUserIds.contains($0.userId) && $0.userId != myUserId }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Snapshots can arrive out of order (they're published from different servers),
    /// so an older one never replaces a newer one.
    private func applyPresence(_ online: [UUID], at time: Date) {
        if let presenceUpdatedAt, time < presenceUpdatedAt { return }
        presenceUpdatedAt = time
        onlineUserIds = Set(online)
    }

    private func becameUnavailable(_ reason: String) {
        let message = switch reason {
        case "board_deleted": "This board was deleted."
        case "removed_from_board": "You were removed from this board."
        default: "This board is no longer available."
        }
        tasks = []
        members = []
        onlineUserIds = []
        isOffline = false
        state = .unavailable(message)
        cache?.removeBoard(board.id)
    }

    /// After the editor saves: replace the task if it's listed, otherwise add it.
    func upsert(_ task: BoardTask) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = task
        } else {
            tasks.append(task)
        }
        markOnline()
    }

    @discardableResult
    func toggleDone(_ task: BoardTask) async -> Bool {
        await setStatus(task, to: task.status == .done ? .todo : .done)
    }

    /// Optimistic: move the task right away, put it back if the server refuses.
    /// Writes need a connection; offline, this rolls back with an alert.
    /// Returns true once the server has saved the new status.
    @discardableResult
    func setStatus(_ task: BoardTask, to status: TaskStatus) async -> Bool {
        guard task.status != status,
              let index = tasks.firstIndex(where: { $0.id == task.id }) else { return false }
        let previous = tasks[index]
        tasks[index] = previous.withStatus(status)

        do {
            let saved = try await service.update(boardId: board.id, taskId: task.id,
                                                 with: TaskPatch(status: status))
            upsert(saved)   // the server's version, with its real completedAt
            return true
        } catch {
            if let current = tasks.firstIndex(where: { $0.id == task.id }) {
                tasks[current] = previous
            }
            actionError = error.localizedDescription
            return false
        }
    }

    /// Optimistic delete with rollback, same as boards.
    func delete(_ task: BoardTask) async {
        guard canDeleteTasks, let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        let removed = tasks.remove(at: index)
        do {
            try await service.delete(boardId: board.id, taskId: task.id)
            markOnline()
        } catch {
            tasks.insert(removed, at: min(index, tasks.count))
            actionError = error.localizedDescription
        }
    }

    /// A successful server response: clear the banner and save what's on screen.
    private func markOnline() {
        isOffline = false
        cachedAt = nil
        cache?.saveContents(BoardContents(tasks: tasks, members: members), boardId: board.id)
    }
}
