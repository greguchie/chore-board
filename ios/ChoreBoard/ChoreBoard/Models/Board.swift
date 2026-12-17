import Foundation

nonisolated enum BoardRole: String, Codable, Hashable, Sendable {
    case owner, admin, member

    /// Mirrors the server's rules. The server still enforces them;
    /// the app only uses these to hide buttons that would fail.
    var canEditBoard: Bool { self == .owner || self == .admin }
    var canDeleteBoard: Bool { self == .owner }

    var label: String { rawValue.capitalized }
}

nonisolated struct Board: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let description: String?
    let ownerId: UUID
    let createdAt: Date
    let updatedAt: Date
    let myRole: BoardRole   // every board endpoint includes the caller's role
    /// Only the board list (GET /boards) sends these two; nil means "not known".
    var openTaskCount: Int? = nil
    var nextDueTask: NextDueTask? = nil
}

/// The open task due first on a board. Its date may be in the past.
nonisolated struct NextDueTask: Codable, Hashable, Sendable {
    let title: String
    let dueDate: String     // "YYYY-MM-DD"
}

extension Board {
    /// One line for the boards list, e.g. "Overdue since Monday: Take the bins out".
    /// The date comes first so a long title can't push it off the card.
    nonisolated func summary(now: Date = .now, calendar: Calendar = .current) -> String? {
        if let next = nextDueTask {
            let day = DueDate.relative(next.dueDate, now: now, calendar: calendar)
            let isOverdue = next.dueDate < DueDate.string(from: now, calendar: calendar)
            return "\(isOverdue ? "Overdue since" : "Due") \(day): \(next.title)"
        }
        switch openTaskCount {
        case nil: return description
        case 0: return "Nothing to do"
        default: return "No due dates"
        }
    }
}
