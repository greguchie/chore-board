import SwiftUI

struct BoardsListView: View {
    @Environment(AuthSession.self) private var session
    @Environment(AppRouter.self) private var router
    @Environment(DeepLinkHandler.self) private var deepLinks
    @Environment(RealtimeClient.self) private var realtime: RealtimeClient?
    @Environment(PushCoordinator.self) private var push: PushCoordinator?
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
            .navigationTitle("Boards")
            .navigationDestination(for: Route.self) { route in
                destination(for: route)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    accountMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: newBoard) {
                        Label("New board", systemImage: "plus")
                    }
                }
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
            // Restore from the account menu (the paywall shows its own result).
            .alert("Restore Purchases",
                   isPresented: Binding(get: { paywallSource == nil && plan?.restoreMessage != nil },
                                        set: { if !$0 { plan?.restoreMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(plan?.restoreMessage ?? "")
            }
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't load boards", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await viewModel.retry() } }
                    .buttonStyle(.borderedProminent)
            }

        case .loaded:
            List {
                if viewModel.isOffline {
                    Section { OfflineBanner(cachedAt: viewModel.cachedAt) }
                }
                if viewModel.boards.isEmpty {
                    ContentUnavailableView {
                        Label("No boards yet", systemImage: "square.grid.2x2")
                    } description: {
                        Text("Create a board for your home, flat or team, then invite people to share chores.")
                    } actions: {
                        Button("Create a board", action: newBoard)
                            .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(viewModel.boards) { board in
                        NavigationLink(value: Route.board(board.id)) {
                            BoardRow(board: board)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if board.myRole.canDeleteBoard {
                                Button("Delete", systemImage: "trash") { boardToDelete = board }
                                    .tint(.red)
                            }
                            if board.myRole.canEditBoard {
                                Button("Edit", systemImage: "pencil") { sheet = .edit(board) }
                                    .tint(.blue)
                            }
                        }
                    }
                }
            }
            .refreshable { await viewModel.load() }
        }
    }

    private var accountMenu: some View {
        Menu {
            if let user = session.currentUser {
                Section(user.email) {
                    Text(user.displayName)
                }
            }
            if let plan {
                Section {
                    if plan.isPremium {
                        Label("Premium", systemImage: "checkmark.seal.fill")
                    } else {
                        Button("Upgrade to Premium", systemImage: "sparkles") { paywallSource = .accountMenu }
                        Button("Restore Purchases", systemImage: "arrow.clockwise") {
                            Task { await plan.restore() }
                        }
                        .disabled(plan.isRestoring)
                    }
                }
            }
            #if DEBUG
            Section("Debug") {
                // Checks the Crashlytics setup. Run without the debugger attached
                // (it catches the crash first); the report is sent on the next launch.
                Button("Test crash", systemImage: "ant") { fatalError("Crashlytics test crash") }
            }
            #endif
            Button("Log out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                Task {
                    await push?.userWillLogOut()   // while the access token still works
                    await session.logout()
                }
            }
        } label: {
            Label("Account", systemImage: "person.crop.circle")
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

private struct BoardRow: View {
    let board: Board

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(board.name)
                    .font(.headline)
                Spacer()
                RoleBadge(role: board.myRole)
            }
            if let description = board.description, !description.isEmpty {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}
