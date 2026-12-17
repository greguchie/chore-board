import SwiftUI
import UIKit

struct InviteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: InviteLinkViewModel
    @State private var copied = false
    @State private var isSharing = false
    @Environment(\.telemetry) private var telemetry
    private let boardName: String

    init(boardId: UUID, boardName: String, service: any InvitesProviding) {
        self.boardName = boardName
        _viewModel = State(initialValue: InviteLinkViewModel(boardId: boardId, service: service))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Invite people")
                        .textStyle(.title)
                        .accessibilityAddTraits(.isHeader)
                    Text("7 days")
                        .textStyle(.number)
                    Text("until this link stops working")
                        .textStyle(.body)
                }
                .padding(.horizontal, Spacing.s)
                .accessibilityElement(children: .combine)

                linkCard

                Text("Anyone with the link can join \(boardName) as a member.")
                    .textStyle(.body)
                    .foregroundStyle(Color.inkSecondary)
                    .padding(.horizontal, Spacing.s)
                if let summary = viewModel.shareSummary {
                    Text(summary)
                        .textStyle(.body, weight: .semibold)
                        .padding(.horizontal, Spacing.s)
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.l)
        }
        .foregroundStyle(Color.ink)
        .background(Color.screenBackground)
        .topBar {
            Button("Done") { dismiss() }
                .buttonStyle(.quiet)
        }
        .bottomBar {
            if viewModel.errorMessage == nil {
                Button("Share link") { isSharing = true }
                    .buttonStyle(.main)
                    .disabled(viewModel.link == nil)
            } else {
                Button("Try again") { Task { await viewModel.create() } }
                    .buttonStyle(.main)
            }
        }
        .sheet(isPresented: $isSharing) {
            if let link = viewModel.link {
                ShareSheet(items: [link], excludedActivityTypes: ShareSheet.linkExclusions) { result in
                    viewModel.recordShare(result)
                    if case .shared = result { telemetry.log(.inviteShared) }
                    isSharing = false   // close our wrapper sheet too, so no blank sheet is left
                }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
            }
        }
        .task {
            if viewModel.link == nil { await viewModel.create() }
        }
    }

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let link = viewModel.link {
                Text(link.absoluteString)
                    .textStyle(.body)
                    .textSelection(.enabled)
                    .padding(.horizontal, Spacing.m)
                    .padding(.top, Spacing.s)
                Button(copied ? "Copied" : "Copy link") {
                    UIPasteboard.general.string = link.absoluteString
                    copied = true
                }
                .buttonStyle(.quiet)
            } else if let message = viewModel.errorMessage {
                FieldErrorText(message: message)
                    .padding(Spacing.m)
            } else {
                ProgressView("Creating link…")
                    .textStyle(.body)
                    .padding(Spacing.m)
            }
        }
        .card(padding: Spacing.s)
    }
}
