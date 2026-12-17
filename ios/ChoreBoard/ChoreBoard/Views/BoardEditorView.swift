import SwiftUI

struct BoardEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: BoardEditorViewModel
    @FocusState private var nameFocused: Bool
    @State private var showPaywall = false
    private let onSaved: (Board) -> Void

    init(service: any BoardsProviding, existing: Board?, onSaved: @escaping (Board) -> Void) {
        _viewModel = State(initialValue: BoardEditorViewModel(service: service, existing: existing))
        self.onSaved = onSaved
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text(viewModel.title)
                    .textStyle(.title)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Spacing.s)
                VStack(spacing: Spacing.l) {
                    FormField(label: "Name", prompt: "Flat 4B", text: $viewModel.name,
                              error: viewModel.visibleNameError)
                        .textInputAutocapitalization(.words)
                        .focused($nameFocused)
                    FormField(label: "Description", prompt: "Optional: who it's for", text: $viewModel.details,
                              error: viewModel.visibleDetailsError, minLines: 3)
                }
                .card(padding: Spacing.l)
                if let message = viewModel.errorMessage {
                    if viewModel.needsUpgrade {
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            Text(message)
                                .textStyle(.body)
                                .padding(.horizontal, Spacing.m)
                                .padding(.top, Spacing.s)
                            Button("See Premium") { showPaywall = true }
                                .buttonStyle(.quiet)
                        }
                        .card(padding: Spacing.s)
                    } else {
                        FieldErrorText(message: message)
                            .padding(.horizontal, Spacing.s)
                    }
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
            Button(viewModel.isSaving ? "Saving…" : viewModel.existing == nil ? "Create board" : "Save board",
                   action: save)
                .buttonStyle(.main)
                .disabled(viewModel.isSaving)
        }
        .interactiveDismissDisabled(viewModel.isSaving)
        .sheet(isPresented: $showPaywall) { PaywallView(source: .boardEditor) }
        .onAppear { nameFocused = viewModel.existing == nil }
    }

    private func save() {
        Task {
            if let board = await viewModel.save() {
                onSaved(board)
                dismiss()
            }
        }
    }
}
