import SwiftUI

struct TaskEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: TaskEditorViewModel
    @State private var isPickingDate = false
    @FocusState private var titleFocused: Bool
    private let myUserId: UUID?
    private let onSaved: (BoardTask) -> Void

    init(service: any TasksProviding, boardId: UUID, members: [Member], myUserId: UUID? = nil,
         existing: BoardTask?, onSaved: @escaping (BoardTask) -> Void) {
        _viewModel = State(initialValue: TaskEditorViewModel(service: service, boardId: boardId,
                                                             members: members, existing: existing))
        self.myUserId = myUserId
        self.onSaved = onSaved
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header
                if isPickingDate, viewModel.hasDueDate { datePicker }
                VStack(spacing: Spacing.l) {
                    FormField(label: "Title", prompt: "What needs doing?",
                              text: $viewModel.title, error: viewModel.visibleTitleError)
                        .textInputAutocapitalization(.sentences)
                        .focused($titleFocused)
                    FormField(label: "Notes", prompt: "Optional", text: $viewModel.details,
                              error: viewModel.visibleDetailsError, minLines: 2)
                }
                .card(padding: Spacing.l)
                assignees
                if let message = viewModel.errorMessage {
                    FieldErrorText(message: message)
                        .padding(.horizontal, Spacing.s)
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(Color.ink)
        .background(Color.screenBackground)
        .topBar {
            Button("Cancel") { dismiss() }
                .buttonStyle(.quiet)
                .disabled(viewModel.isSaving)
        }
        .bottomBar {
            Button(viewModel.isSaving ? "Saving…" : "Save task", action: save)
                .buttonStyle(.main)
                .disabled(viewModel.isSaving)
        }
        .interactiveDismissDisabled(viewModel.isSaving)
        .onAppear { titleFocused = viewModel.existing == nil }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(viewModel.screenTitle)
                .textStyle(.title)
                .accessibilityAddTraits(.isHeader)
            // Falls back to two rows when the text is too large for one.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    dueDateText
                    Spacer(minLength: Spacing.s)
                    dateButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    dueDateText
                    dateButton
                }
            }
        }
        .padding(.leading, Spacing.s)
    }

    @ViewBuilder
    private var dueDateText: some View {
        if viewModel.hasDueDate {
            VStack(alignment: .leading, spacing: 0) {
                Text(DueDate.short(viewModel.dueDate))
                    .textStyle(.number)
                Text(DueDate.caption(viewModel.dueDate))
                    .textStyle(.body)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        } else {
            Text("No due date")
                .textStyle(.body)
                .lineLimit(1)
        }
    }

    private var dateButton: some View {
        Button(!viewModel.hasDueDate ? "Add date" : isPickingDate ? "Hide calendar" : "Change date") {
            titleFocused = false
            withAnimation {
                if viewModel.hasDueDate {
                    isPickingDate.toggle()
                } else {
                    viewModel.hasDueDate = true
                    isPickingDate = true
                }
            }
        }
        .buttonStyle(.quiet)
        .lineLimit(1)
    }

    private var datePicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            DatePicker("Due date", selection: $viewModel.dueDate, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            Button("Remove date") {
                withAnimation {
                    viewModel.hasDueDate = false
                    isPickingDate = false
                }
            }
            .buttonStyle(.quiet)
        }
        .card(padding: Spacing.s)
    }

    private var assignees: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Who does it")
                .textStyle(.title)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Spacing.s)
            VStack(spacing: 0) {
                choice("Nobody yet", memberId: nil)
                ForEach(viewModel.members) { member in
                    choice(member.userId == myUserId ? "\(member.name) (you)" : member.name, memberId: member.id)
                }
            }
            .card(padding: Spacing.s)
        }
    }

    private func choice(_ name: String, memberId: UUID?) -> some View {
        let isSelected = viewModel.assigneeId == memberId
        return Button { viewModel.assigneeId = memberId } label: {
            HStack(spacing: Spacing.m) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .textStyle(.title)
                    .foregroundStyle(Color.accent)
                Text(name)
                    .textStyle(.body)
                    .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.row)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func save() {
        Task {
            if let task = await viewModel.save() {
                onSaved(task)
                dismiss()
            }
        }
    }
}
