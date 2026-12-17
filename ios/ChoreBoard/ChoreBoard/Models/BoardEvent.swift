import Foundation

/// The board fields every member shares. Events don't carry `myRole`,
/// because that is different for each person who receives them.
nonisolated struct BoardDetails: Codable, Hashable, Sendable {
    let id: UUID
    let name: String
    let description: String?
    let ownerId: UUID
    let createdAt: Date
    let updatedAt: Date
}

/// A change to a board, pushed by the server over the WebSocket.
/// Matches the server envelope `{ id, boardId, name, data, actorId, occurredAt }`.
nonisolated struct BoardEvent: Decodable, Equatable, Sendable {
    enum Change: Equatable, Sendable {
        case taskCreated(BoardTask)
        case taskUpdated(BoardTask)
        case taskDeleted(taskId: UUID)
        case memberAdded(Member)
        case memberUpdated(Member)
        case memberRemoved(memberId: UUID, userId: UUID)
        case boardUpdated(BoardDetails)
        case boardDeleted
        /// Full list of user ids viewing the board right now (a snapshot, not a diff).
        case presenceChanged(online: [UUID])
        /// An event this version of the app doesn't know yet: ignored, not an error,
        /// so the server can add new events without breaking older apps.
        case unknown(String)
    }

    let id: UUID
    let boardId: UUID
    /// Who made the change (nil for system changes).
    let actorId: UUID?
    let occurredAt: Date
    let change: Change

    private enum CodingKeys: String, CodingKey { case id, boardId, actorId, occurredAt, name, data }
    private enum DataKeys: String, CodingKey { case task, taskId, member, memberId, userId, board, online }

    init(id: UUID = UUID(), boardId: UUID, actorId: UUID? = nil, occurredAt: Date = .now, change: Change) {
        self.id = id
        self.boardId = boardId
        self.actorId = actorId
        self.occurredAt = occurredAt
        self.change = change
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        boardId = try container.decode(UUID.self, forKey: .boardId)
        actorId = try container.decodeIfPresent(UUID.self, forKey: .actorId)
        occurredAt = try container.decode(Date.self, forKey: .occurredAt)

        let name = try container.decode(String.self, forKey: .name)
        let data = try container.nestedContainer(keyedBy: DataKeys.self, forKey: .data)
        switch name {
        case "task.created": change = .taskCreated(try data.decode(BoardTask.self, forKey: .task))
        case "task.updated": change = .taskUpdated(try data.decode(BoardTask.self, forKey: .task))
        case "task.deleted": change = .taskDeleted(taskId: try data.decode(UUID.self, forKey: .taskId))
        case "member.added": change = .memberAdded(try data.decode(Member.self, forKey: .member))
        case "member.updated": change = .memberUpdated(try data.decode(Member.self, forKey: .member))
        case "member.removed":
            change = .memberRemoved(memberId: try data.decode(UUID.self, forKey: .memberId),
                                    userId: try data.decode(UUID.self, forKey: .userId))
        case "board.updated": change = .boardUpdated(try data.decode(BoardDetails.self, forKey: .board))
        case "board.deleted": change = .boardDeleted
        case "presence.changed": change = .presenceChanged(online: try data.decode([UUID].self, forKey: .online))
        default: change = .unknown(name)
        }
    }
}

/// Everything the server can send on /ws, keyed by its "type" field.
nonisolated enum ServerMessage: Decodable, Equatable, Sendable {
    case welcome(userId: UUID)
    case subscribed(boardId: UUID)
    /// `reason` is set when the server dropped the subscription itself
    /// ("removed_from_board", "board_deleted"); nil when we asked to leave.
    case unsubscribed(boardId: UUID, reason: String?)
    case event(BoardEvent)
    case error(message: String, boardId: UUID?)
    case pong
    case unknown(String)

    private enum CodingKeys: String, CodingKey { case type, userId, boardId, reason, message }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "welcome": self = .welcome(userId: try container.decode(UUID.self, forKey: .userId))
        case "subscribed": self = .subscribed(boardId: try container.decode(UUID.self, forKey: .boardId))
        case "unsubscribed":
            self = .unsubscribed(boardId: try container.decode(UUID.self, forKey: .boardId),
                                 reason: try container.decodeIfPresent(String.self, forKey: .reason))
        case "event": self = .event(try BoardEvent(from: decoder))   // the event fields sit beside "type"
        case "error":
            self = .error(message: try container.decode(String.self, forKey: .message),
                          boardId: try container.decodeIfPresent(UUID.self, forKey: .boardId))
        case "pong": self = .pong
        default: self = .unknown(type)
        }
    }
}

extension Board {
    /// Shared fields from an event. This user's own role and the task summary are kept.
    func applying(_ details: BoardDetails) -> Board {
        Board(id: id, name: details.name, description: details.description, ownerId: details.ownerId,
              createdAt: details.createdAt, updatedAt: details.updatedAt, myRole: myRole,
              openTaskCount: openTaskCount, nextDueTask: nextDueTask)
    }
}

extension BoardTask {
    /// Mirrors the server's ON DELETE SET NULL when the assignee leaves the board.
    func unassigned() -> BoardTask {
        BoardTask(id: id, boardId: boardId, title: title, description: description, status: status,
                  assigneeId: nil, dueDate: dueDate, completedAt: completedAt,
                  createdAt: createdAt, updatedAt: updatedAt)
    }
}
