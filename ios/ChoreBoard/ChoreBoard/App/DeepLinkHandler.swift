import Foundation
import Observation

/// Links the app understands. Links come from outside the app, so they're
/// parsed strictly and treated as untrusted input.
nonisolated enum DeepLink: Equatable, Sendable {
    case invite(token: String)
    case board(UUID)
    case task(boardId: UUID, taskId: UUID)

    /// Accepts only:
    /// - choreboard://invite/<token>, the token being 1 to 200 URL-safe characters
    /// - choreboard://board/<uuid>
    /// - choreboard://board/<uuid>/task/<uuid>  (push notification taps)
    init?(url: URL) {
        guard url.scheme?.lowercased() == "choreboard" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host?.lowercased() {
        case "invite":
            guard parts.count == 1, let token = parts.first,
                  (1...200).contains(token.count),
                  token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
            else { return nil }
            self = .invite(token: token)
        case "board":
            if parts.count == 1, let boardId = UUID(uuidString: parts[0]) {
                self = .board(boardId)
            } else if parts.count == 3, parts[1] == "task",
                      let boardId = UUID(uuidString: parts[0]), let taskId = UUID(uuidString: parts[2]) {
                self = .task(boardId: boardId, taskId: taskId)
            } else {
                return nil
            }
        default:
            return nil
        }
    }

    /// Links that only navigate. A notification may open these, but never an
    /// invite: a crafted push must not be able to make you join a board.
    var isNavigationOnly: Bool {
        switch self {
        case .board, .task: true
        case .invite: false
        }
    }
}

/// Receives links, joins boards, and navigates with the app router.
@MainActor
@Observable
final class DeepLinkHandler {
    enum Status: Equatable {
        case idle
        case joining
        case failed(String)
    }

    private(set) var status: Status = .idle
    /// A link that arrived while logged out, used straight after login.
    private(set) var pendingInvite: String?
    /// The board most recently joined, so the boards list can add it.
    private(set) var lastJoinedBoard: Board?

    private let service: any InvitesProviding
    private let router: AppRouter

    init(service: any InvitesProviding, router: AppRouter) {
        self.service = service
        self.router = router
    }

    var errorMessage: String? {
        if case .failed(let message) = status { return message }
        return nil
    }

    func handle(_ url: URL, isLoggedIn: Bool) async {
        switch DeepLink(url: url) {
        case .invite(let token):
            pendingInvite = token
            if isLoggedIn {
                await acceptPendingInvite()
            }
        case .board(let boardId):
            // Logged out: nothing to show. The server would refuse anyway.
            if isLoggedIn { router.showBoard(boardId) }
        case .task(let boardId, let taskId):
            if isLoggedIn { router.showTask(boardId: boardId, taskId: taskId) }
        case nil:
            status = .failed("Chore Board can't open that link.")
        }
    }

    func acceptPendingInvite() async {
        guard let token = pendingInvite, status != .joining else { return }
        pendingInvite = nil
        status = .joining
        do {
            let board = try await service.accept(token: token)
            lastJoinedBoard = board
            status = .idle
            router.showBoard(board.id)
        } catch APIError.notFound {
            status = .failed("This invite link is invalid or has expired. Ask for a new one.")
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    func dismissError() {
        status = .idle
    }
}
