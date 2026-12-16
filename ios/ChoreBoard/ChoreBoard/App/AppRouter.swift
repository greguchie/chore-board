import Foundation
import Observation

/// Every screen the logged-in stack can push. Routes carry ids, never whole
/// models: a route can be built from a URL or a notification, stays valid if
/// the board changes, and is Codable for state restoration.
nonisolated enum Route: Hashable, Codable, Sendable {
    case board(UUID)
    /// A board with one task opened, e.g. from a push notification.
    case task(boardId: UUID, taskId: UUID)
}

/// The two places in the tab bar.
nonisolated enum AppTab: CaseIterable {
    case boards, account
}

/// Owns the logged-in tab and navigation path. Screens ask the router to navigate
/// instead of pushing views themselves.
@MainActor
@Observable
final class AppRouter {
    var tab: AppTab = .boards
    var path: [Route] = []

    func open(_ route: Route) {
        path.append(route)
    }

    /// Jump straight to a board from anywhere: invite links (Step 9)
    /// and push notification taps (Phase 4).
    func showBoard(_ id: UUID) {
        tab = .boards
        path = [.board(id)]
    }

    /// Notification taps: open the board with that task showing.
    func showTask(boardId: UUID, taskId: UUID) {
        tab = .boards
        path = [.task(boardId: boardId, taskId: taskId)]
    }

    func reset() {
        tab = .boards
        path.removeAll()
    }
}
