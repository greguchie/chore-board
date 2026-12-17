import SwiftUI

struct BoardsListView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(DeepLinkHandler.self) private var deepLinks
    @Environment(RealtimeClient.self) private var realtime: RealtimeClient?
    @Environment(PlanStore.self) private var plan: PlanStore?
    @Environment(\.telemetry) private var telemetry
    @State private var paywallSource: TelemetryEvent.PaywallSource?
    @State private var viewModel: BoardsViewModel
    @State private var sheet: BoardSheet?
    @State private var boardToDelete: Board?
    @State private var boardToOpen: UUID?
    private let service: any BoardsProviding
    private let tasksService: any TasksProviding
    private let cache: any OfflineCaching
    private let invites: any InvitesProviding

    init(service: any BoardsProviding, tasksService: any TasksProviding,
         cache: any OfflineCaching, invites: any InvitesProviding) {
        self.service = service
        self.tasksService = tasksService
        self.cache = cache
        self.invites = invites
        _viewModel = State(initialValue: BoardsViewModel(service: service, cache: cache))
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.screenBackground)
            .foregroundStyle(Color.ink)
            .appTabBar()
            .navigationTitle("Boards")               // names the back button on a board
            .toolbar(.hidden, for: .navigationBar)   // the screen draws its own heading
            .navigationDestination(for: Route.self) { route in
                destination(for: route)
                    // A link can swap one board for another in place. Without its own
                    // identity the screen would keep showing the first board.
                    .id(route)
            }
            .sheet(item: $sheet, onDismiss: openNewBoard) { sheet in
                BoardEditorView(service: service, existing: sheet.board) { saved in
                    viewModel.upsert(saved)
                    // A brand-new board opens once the sheet has finished closing.
                    if sheet.board == nil {
                        boardToOpen = saved.id
                        telemetry.log(.boardCreated)
                    }
                }
            }
            .sheet(item: $paywallSource) { source in PaywallView(source: source) }
            // Owned-board count changed (created, deleted, removed live): update the plan.
            .onChange(of: viewModel.boards.count) {
                Task { await plan?.refresh() }
            }
            .confirmationDialog(
                "Delete \(boardToDelete?.name ?? "board")?",
                isPresented: Binding(get: { boardToDelete != nil },
                                     set: { if !$0 { boardToDelete = nil } }),
                titleVisibility: .visible,
                presenting: boardToDelete
            ) { board in
                Button("Delete board", role: .destructive) {
                    Task { await viewModel.delete(board) }
                }
            } message: { _ in
                Text("This deletes the board and all its tasks for every member. It can't be undone.")
            }
            .alert("Something went wrong",
                   isPresented: Binding(get: { viewModel.actionError != nil },
                                        set: { if !$0 { viewModel.actionError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.actionError ?? "")
            }
            .task {
                await viewModel.load()
                if session.currentUser == nil {
                    try? await session.loadCurrentUser()
                }
            }
            // A board joined from an invite link appears in the list right away.
            .onChange(of: deepLinks.lastJoinedBoard) { _, board in
                if let board { viewModel.upsert(board) }
            }
            // A board deleted, or that you were removed from, while it was open.
            .onChange(of: realtime?.lastRevokedBoardId) { _, boardId in
                if let boardId { viewModel.remove(boardId: boardId) }
            }
    }

    /// The one place routes become screens.
    @ViewBuilder
    private func destination(for route: Route) -> some View {
        switch route {
        case .board(let id):
            boardRoute(id, focusTaskId: nil)
        case .task(let boardId, let taskId):
            boardRoute(boardId, focusTaskId: taskId)
        }
    }

    private func boardRoute(_ id: UUID, focusTaskId: UUID?) -> some View {
        BoardRouteView(boardId: id,
                       cached: viewModel.boards.first { $0.id == id },
                       boardsService: service,
                       tasksService: tasksService,
                       cache: cache,
                       invites: invites,
                       focusTaskId: focusTaskId)
    }

    private func openNewBoard() {
        guard let id = boardToOpen else { return }
        boardToOpen = nil
        router.open(.board(id))
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Loading boards…")
                .textStyle(.body)

        case .failed(let message):
            MessageView(title: "Couldn't load boards", message: message, actionTitle: "Try again") {
                Task { await viewModel.retry() }
            }

        case .loaded:
            // A List rather than a ScrollView for its swipe actions and pull to refresh.
            List {
                Group {
                    if viewModel.isOffline {
                        OfflineBanner(cachedAt: viewModel.cachedAt)
                            .padding(.horizontal, Spacing.s)
                    }
                    if viewModel.boards.isEmpty {
                        MessageView(title: "No boards yet",
                                    message: "Create a board for your home, flat or team, then invite people to share chores.",
                                    actionTitle: "Create a board", action: newBoard)
                    } else {
                        header
                        Button("New board", action: newBoard)
                            .buttonStyle(.main)
                            .padding(.bottom, Spacing.m)
                        ForEach(viewModel.boards) { board in
                            row(for: board)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.l,
                                          bottom: Spacing.s, trailing: Spacing.l))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { await viewModel.load() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your boards")
                .textStyle(.title)
                .accessibilityAddTraits(.isHeader)
            if let total = viewModel.openTaskTotal {
                Text(total, format: .number)
                    .textStyle(.number)
                    .contentTransition(.numericText())
                Text("\(total == 1 ? "task" : "tasks") open across \(boardCount)")
                    .textStyle(.body)
            }
        }
        .padding(.horizontal, Spacing.s)
        .padding(.top, Spacing.m)
        .padding(.bottom, Spacing.s)
        .accessibilityElement(children: .combine)
    }

    private var boardCount: String {
        viewModel.boards.count == 1 ? "1 board" : "\(viewModel.boards.count) boards"
    }

    private func row(for board: Board) -> some View {
        Button { router.open(.board(board.id)) } label: {
            BoardCard(board: board)
        }
        .buttonStyle(.card)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if board.myRole.canDeleteBoard {
                Button("Delete", systemImage: "trash") { boardToDelete = board }
                    .tint(.red)
            }
            if board.myRole.canEditBoard {
                Button("Edit", systemImage: "pencil") { sheet = .edit(board) }
                    .tint(.fieldBorder)   // readable under the white icon in both modes
            }
        }
    }
}

extension BoardsListView {
    /// At the plan's limit, offer Premium instead of an editor that can't save.
    private func newBoard() {
        if plan?.canCreateBoard == false {
            paywallSource = .boardLimit
        } else {
            sheet = .create
        }
    }
}

/// Which sheet is open: a new board, or editing an existing one.
private nonisolated enum BoardSheet: Identifiable {
    case create
    case edit(Board)

    var id: String {
        switch self {
        case .create: "create"
        case .edit(let board): board.id.uuidString
        }
    }

    var board: Board? {
        switch self {
        case .create: nil
        case .edit(let board): board
        }
    }
}

private struct BoardCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let board: Board

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(board.name)
                    .textStyle(.title)
                if let summary = board.summary() {
                    Text(summary)
                        .textStyle(.body)
                        .foregroundStyle(Color.inkSecondary)
                }
            }
            .multilineTextAlignment(.leading)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let count = board.openTaskCount {
                Text(count, format: .number)
                    .textStyle(.title)
                    .accessibilityLabel("\(count) open \(count == 1 ? "task" : "tasks")")
            }
            Image(systemName: "chevron.right")
                .textStyle(.body, weight: .semibold)
                .foregroundStyle(Color.accent)
                .accessibilityHidden(true)
        }
    }
}
