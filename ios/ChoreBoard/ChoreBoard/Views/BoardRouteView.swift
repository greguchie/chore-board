import SwiftUI

/// The destination for a .board(id) route.
struct BoardRouteView: View {
    @State private var viewModel: BoardRouteViewModel
    private let tasksService: any TasksProviding
    private let cache: (any OfflineCaching)?
    private let invites: (any InvitesProviding)?
    private let focusTaskId: UUID?

    init(boardId: UUID, cached: Board?,
         boardsService: any BoardsProviding, tasksService: any TasksProviding,
         cache: (any OfflineCaching)? = nil, invites: (any InvitesProviding)? = nil,
         focusTaskId: UUID? = nil) {
        self.focusTaskId = focusTaskId
        self.tasksService = tasksService
        self.cache = cache
        self.invites = invites
        _viewModel = State(initialValue: BoardRouteViewModel(boardId: boardId, cached: cached,
                                                             service: boardsService))
    }

    var body: some View {
        Group {
            switch viewModel.state {
            case .loading:
                ProgressView("Opening board…")
                    .textStyle(.body)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .topBar { BackButton() }

            case .loaded(let board):
                BoardDetailView(board: board, service: tasksService, cache: cache, invites: invites,
                                focusTaskId: focusTaskId)

            case .notFound:
                MessageView(title: "Board not available",
                            message: "It may have been deleted, or you're no longer a member.")
                    .frame(maxHeight: .infinity)
                    .topBar { BackButton() }

            case .failed(let message):
                MessageView(title: "Couldn't open board", message: message, actionTitle: "Try again") {
                    Task { await viewModel.load() }
                }
                .frame(maxHeight: .infinity)
                .topBar { BackButton() }
            }
        }
        .foregroundStyle(Color.ink)
        .background(Color.screenBackground)
        .toolbar(.hidden, for: .navigationBar)   // replaced by topBar: no blur or floating buttons
        .task { await viewModel.load() }
    }
}
