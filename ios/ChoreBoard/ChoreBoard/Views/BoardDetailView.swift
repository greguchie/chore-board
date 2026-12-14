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

    var body: some View {
        content
            .navigationTitle(viewModel.board.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sheet = .create } label: {
                        Label("New task", systemImage: "plus")
                    }
                    .disabled(viewModel.state != .loaded)
                }
                if canInvite {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showInvite = true } label: {
                            Label("Invite people", systemImage: "person.badge.plus")
                        }
                    }
                }
            }
            .sheet(item: $sheet) { sheet in
                TaskEditorView(service: service, boardId: viewModel.board.id,
                               members: viewModel.members, existing: sheet.task) { saved in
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't load tasks", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await viewModel.retry() } }
                    .buttonStyle(.borderedProminent)
            }

        case .unavailable(let message):
            ContentUnavailableView("Board not available",
                                   systemImage: "questionmark.folder",
                                   description: Text(message))

        case .loaded:
            List {
                if viewModel.isOffline {
                    Section { OfflineBanner(cachedAt: viewModel.cachedAt) }
                }
                Section {
                    if let description = viewModel.board.description, !description.isEmpty {
                        Text(description)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Your role") {
                        RoleBadge(role: viewModel.board.myRole)
                    }
                    if let realtime {
                        LabeledContent("Live updates") {
                            LiveStatus(state: realtime.connectionState)
                        }
                        // Only while connected: when offline we don't know who's here.
                        if realtime.connectionState == .connected {
                            LabeledContent("Here now") {
                                Text(hereNow)
                            }
                        }
                    }
                }

                if viewModel.tasks.isEmpty {
                    ContentUnavailableView {
                        Label("No tasks yet", systemImage: "checklist")
                    } description: {
                        Text("Add the first chore for this board.")
                    } actions: {
                        Button("Add a task") { sheet = .create }
                            .buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(TaskStatus.allCases, id: \.self) { status in
                        let group = viewModel.tasks(in: status)
                        if !group.isEmpty {
                            Section("\(status.title) (\(group.count))") {
                                ForEach(group) { task in
                                    row(for: task)
                                }
                            }
                        }
                    }
                }
            }
            .refreshable { await viewModel.load() }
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

    /// "Just you", "Sam", "Alex and Sam", "Alex, Jo and Sam".
    private var hereNow: String {
        let others = viewModel.viewers(excluding: session?.currentUser?.id).map(\.name)
        return others.isEmpty ? "Just you" : others.formatted(.list(type: .and))
    }

    private func row(for task: BoardTask) -> some View {
        TaskRow(task: task,
                assigneeName: viewModel.assigneeName(for: task),
                onToggle: {
                    Task {
                        let target: TaskStatus = task.status == .done ? .todo : .done
                        if await viewModel.toggleDone(task), target == .done { telemetry.log(.taskCompleted) }
                    }
                },
                onEdit: { sheet = .edit(task) })
            .swipeActions(edge: .leading) {
                ForEach(TaskStatus.allCases.filter { $0 != task.status }, id: \.self) { target in
                    Button(target.moveLabel) {
                        Task {
                            if await viewModel.setStatus(task, to: target), target == .done { telemetry.log(.taskCompleted) }
                        }
                    }
                    .tint(tint(for: target))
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

    private func tint(for status: TaskStatus) -> Color {
        switch status {
        case .todo: .gray
        case .inProgress: .blue
        case .done: .green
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

/// Shows whether changes from other people are arriving live.
private struct LiveStatus: View {
    let state: RealtimeClient.ConnectionState

    var body: some View {
        switch state {
        case .connected:
            // Not a Label: a Label moves the list separator to its title and makes the row tall.
            HStack(spacing: 6) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 8))
                    .accessibilityHidden(true)
                Text("On")
            }
            .foregroundStyle(.green)
        case .connecting:
            Text("Connecting…").foregroundStyle(.secondary)
        case .waitingToRetry:
            Text("Reconnecting…").foregroundStyle(.orange)
        case .idle:
            Text("Off").foregroundStyle(.secondary)
        }
    }
}

private struct TaskRow: View {
    let task: BoardTask
    let assigneeName: String?
    let onToggle: () -> Void
    let onEdit: () -> Void

    private var isDone: Bool { task.status == .done }
    private var isOverdue: Bool {
        guard let due = task.dueDate, !isDone else { return false }
        return due < DueDate.today   // "YYYY-MM-DD" strings sort like dates
    }
    private var statusColor: Color {
        switch task.status {
        case .todo: .secondary
        case .inProgress: .blue
        case .done: .green
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: task.status.symbol)
                    .font(.title2)
                    .foregroundStyle(statusColor)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isDone ? "Mark as not done" : "Mark as done")

            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? Color.secondary : Color.primary)

                if assigneeName != nil || task.dueDate != nil {
                    HStack(spacing: 12) {
                        if let assigneeName {
                            Label(assigneeName, systemImage: "person")
                        }
                        if let due = task.dueDate {
                            Label(isOverdue ? "Overdue · \(DueDate.display(due))" : DueDate.display(due),
                                  systemImage: "calendar")
                                .foregroundStyle(isOverdue ? Color.red : Color.secondary)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onEdit)
        }
        .padding(.vertical, 2)
    }
}
