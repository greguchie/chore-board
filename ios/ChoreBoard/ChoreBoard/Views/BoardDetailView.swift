import SwiftUI

struct BoardDetailView: View {
    @Environment(RealtimeClient.self) private var realtime: RealtimeClient?
    @Environment(AuthSession.self) private var session: AuthSession?
    @Environment(\.telemetry) private var telemetry
    @State private var viewModel: TasksViewModel
    @State private var sheet: TaskSheet?
    @State private var showInvite = false
    @State private var focusHandled = false
    private let service: any TasksProviding
    private let invites: (any InvitesProviding)?
    /// A task to open once the board has loaded (from a notification tap).
    private let focusTaskId: UUID?

    init(board: Board, service: any TasksProviding,
         cache: (any OfflineCaching)? = nil, invites: (any InvitesProviding)? = nil,
         focusTaskId: UUID? = nil) {
        self.focusTaskId = focusTaskId
        self.service = service
        self.invites = invites
        _viewModel = State(initialValue: TasksViewModel(board: board, service: service, cache: cache))
    }

    /// Owners and admins can invite people, matching the server's rule,
    /// and only while the board is there (not after a live delete or removal).
    private var canInvite: Bool {
        invites != nil && viewModel.board.myRole.canEditBoard && viewModel.state == .loaded
    }

    private var myUserId: UUID? { session?.currentUser?.id }

    var body: some View {
        content
            .foregroundStyle(Color.ink)
            .background(Color.screenBackground)
            .topBar {
                BackButton()
                Spacer()
                if canInvite {
                    Button("Invite") { showInvite = true }
                        .buttonStyle(.quiet)
                }
            }
            .sheet(item: $sheet) { sheet in
                TaskEditorView(service: service, boardId: viewModel.board.id,
                               members: viewModel.members, myUserId: myUserId,
                               existing: sheet.task) { saved in
                    viewModel.upsert(saved)
                    if sheet.task == nil { telemetry.log(.taskCreated) }
                }
            }
            .sheet(isPresented: $showInvite) {
                if let invites {
                    InviteSheet(boardId: viewModel.board.id, boardName: viewModel.board.name,
                                service: invites)
                }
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
                openFocusedTask()
            }
            .task {
                // Ends (and unsubscribes) when the screen goes away.
                guard let realtime else { return }
                for await update in realtime.updates(for: viewModel.board.id) {
                    await viewModel.apply(update)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Loading tasks…")
                .textStyle(.body)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            MessageView(title: "Couldn't load tasks", message: message, actionTitle: "Try again") {
                Task { await viewModel.retry() }
            }
            .frame(maxHeight: .infinity)

        case .unavailable(let message):
            MessageView(title: "Board not available", message: message)
                .frame(maxHeight: .infinity)

        case .loaded:
            // A List rather than a ScrollView for its swipe actions and pull to refresh.
            List {
                Group {
                    header
                    if viewModel.tasks.isEmpty {
                        MessageView(title: "No tasks yet", message: "Add the first chore for this board.")
                    }
                    ForEach(TaskStatus.allCases, id: \.self) { status in
                        group(status)
                    }
                }
                .listRowInsets(EdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { await viewModel.load() }
            .bottomBar {
                Button("Add task") { sheet = .create }
                    .buttonStyle(.main)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(viewModel.board.name)
                .textStyle(.title)
                .accessibilityAddTraits(.isHeader)
            Text(viewModel.openTaskCount, format: .number)
                .textStyle(.number)
                .contentTransition(.numericText())
            Text(viewModel.openTaskCount == 1 ? "task left" : "tasks left")
                .textStyle(.body)
            Group {
                if viewModel.isOffline {
                    OfflineBanner(cachedAt: viewModel.cachedAt)
                } else if let realtime,
                          let status = viewModel.liveStatus(realtime.connectionState, myUserId: myUserId) {
                    Text(status)
                }
                if let description = viewModel.board.description, !description.isEmpty {
                    Text(description)
                }
            }
            .textStyle(.body)
            .foregroundStyle(Color.inkSecondary)
            .padding(.top, Spacing.xs)
        }
        .padding(.horizontal, Spacing.s)
        .accessibilityElement(children: .combine)
    }

    /// A heading and one card holding every task with this status.
    @ViewBuilder
    private func group(_ status: TaskStatus) -> some View {
        let tasks = viewModel.tasks(in: status)
        if !tasks.isEmpty {
            Text(status.title)
                .textStyle(.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Spacing.s)
                .padding(.top, Spacing.xxl)
                .padding(.bottom, Spacing.s)
            ForEach(tasks) { task in
                row(for: task, isFirst: task.id == tasks.first?.id, isLast: task.id == tasks.last?.id)
            }
        }
    }

    /// Opens the task a notification pointed at, once, after the fresh load.
    private func openFocusedTask() {
        guard let focusTaskId, !focusHandled, viewModel.state == .loaded else { return }
        focusHandled = true
        if let task = viewModel.tasks.first(where: { $0.id == focusTaskId }) {
            sheet = .edit(task)
        } else {
            viewModel.actionError = "That task no longer exists."
        }
    }

    private func row(for task: BoardTask, isFirst: Bool, isLast: Bool) -> some View {
        TaskRow(task: task,
                detail: viewModel.detail(for: task, myUserId: myUserId),
                showsBadge: task.id == viewModel.badgedTaskId(),
                onToggle: {
                    Task {
                        let target: TaskStatus = task.status == .done ? .todo : .done
                        if await viewModel.toggleDone(task), target == .done { telemetry.log(.taskCompleted) }
                    }
                },
                onEdit: { sheet = .edit(task) })
            // Rows share one card: only its outer corners are round.
            .background(Color.cardBackground, in: .rect(topLeadingRadius: isFirst ? Layout.cornerRadius : 0,
                                                        bottomLeadingRadius: isLast ? Layout.cornerRadius : 0,
                                                        bottomTrailingRadius: isLast ? Layout.cornerRadius : 0,
                                                        topTrailingRadius: isFirst ? Layout.cornerRadius : 0))
            .swipeActions(edge: .leading) {
                ForEach(TaskStatus.allCases.filter { $0 != task.status }, id: \.self) { target in
                    Button(target.moveLabel) {
                        Task {
                            if await viewModel.setStatus(task, to: target), target == .done { telemetry.log(.taskCompleted) }
                        }
                    }
                    .tint(.fieldBorder)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if viewModel.canDeleteTasks {
                    Button("Delete", systemImage: "trash") {
                        Task { await viewModel.delete(task) }
                    }
                    .tint(.red)
                }
            }
    }
}

/// Which sheet is open: a new task, or editing an existing one.
private nonisolated enum TaskSheet: Identifiable {
    case create
    case edit(BoardTask)

    var id: String {
        switch self {
        case .create: "create"
        case .edit(let task): task.id.uuidString
        }
    }

    var task: BoardTask? {
        switch self {
        case .create: nil
        case .edit(let task): task
        }
    }
}

private struct TaskRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let task: BoardTask
    let detail: String?
    let showsBadge: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void

    private var isDone: Bool { task.status == .done }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onToggle) {
                Image(systemName: task.status.symbol)
                    .imageScale(.large)
                    .textStyle(.title)
            }
            .buttonStyle(.quiet)
            .accessibilityLabel(isDone ? "Mark as not done" : "Mark as done")

            Button(action: onEdit) {
                // Side by side normally, stacked when the text is very large.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.s))
                    : AnyLayout(HStackLayout(spacing: Spacing.s))
                layout {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(task.title)
                            .textStyle(.body, weight: .semibold)
                            .strikethrough(isDone)
                            .foregroundStyle(isDone ? Color.inkSecondary : .ink)
                        if let detail {
                            Text(detail)
                                .textStyle(.body)
                                .foregroundStyle(Color.inkSecondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if showsBadge {
                        StatusBadge("Overdue")
                    }
                }
            }
            .buttonStyle(.row)
            .accessibilityHint("Opens the task")
        }
        .padding(.vertical, Spacing.s)
        .padding(.leading, Spacing.xs)
        .padding(.trailing, Spacing.s)
    }
}
