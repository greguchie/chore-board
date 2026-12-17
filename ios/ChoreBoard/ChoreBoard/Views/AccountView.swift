import SwiftUI

/// Who you are, what your plan allows, and the way out.
struct AccountView: View {
    @Environment(AuthSession.self) private var session
    @Environment(PushCoordinator.self) private var push: PushCoordinator?
    @Environment(PlanStore.self) private var plan: PlanStore?
    @State private var paywallSource: TelemetryEvent.PaywallSource?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                if let user = session.currentUser {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(user.displayName)
                            .textStyle(.title)
                            .accessibilityAddTraits(.isHeader)
                        Text(user.email)
                            .textStyle(.body)
                            .foregroundStyle(Color.inkSecondary)
                    }
                    .padding(.horizontal, Spacing.s)
                }
                if let entitlements = plan?.entitlements {
                    PlanCard(entitlements: entitlements) { paywallSource = .accountMenu }
                }
                actions
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.l)
        }
        .background(Color.screenBackground)
        .foregroundStyle(Color.ink)
        .appTabBar()
        .sheet(item: $paywallSource) { source in PaywallView(source: source) }
        // The paywall shows its own restore result.
        .alert("Restore Purchases",
               isPresented: Binding(get: { paywallSource == nil && plan?.restoreMessage != nil },
                                    set: { if !$0 { plan?.restoreMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(plan?.restoreMessage ?? "")
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let plan, !plan.isPremium {
                Button(plan.isRestoring ? "Restoring…" : "Restore purchases") {
                    Task { await plan.restore() }
                }
                .disabled(plan.isRestoring)
            }
            Button("Log out") {
                Task {
                    await push?.userWillLogOut()   // while the access token still works
                    await session.logout()
                }
            }
            #if DEBUG
            // Checks the Crashlytics setup. Run without the debugger attached
            // (it catches the crash first); the report is sent on the next launch.
            Button("Test crash (debug builds only)") { fatalError("Crashlytics test crash") }
            #endif
        }
        .buttonStyle(.quiet)
        .card(padding: Spacing.s)
    }
}

private struct PlanCard: View {
    let entitlements: Entitlements
    let onUpgrade: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entitlements.plan == .premium ? "Premium" : "Free plan")
                .textStyle(.title)
                .padding(.bottom, Spacing.s)
            Text(entitlements.usage)
                .textStyle(.number)
            Text(entitlements.usageCaption)
                .textStyle(.body)
            Text(entitlements.plan == .premium
                 ? "You can create as many boards as you like."
                 : "Premium removes the limit. Boards you join never count.")
                .textStyle(.body)
                .foregroundStyle(Color.inkSecondary)
                .padding(.top, Spacing.l)
            if entitlements.plan == .free {
                Button("See Premium", action: onUpgrade)
                    .buttonStyle(.main)
                    .padding(.top, Spacing.xl)
            }
        }
        .card()
    }
}

extension Entitlements {
    /// "2 of 3" with a limit, "5" without one.
    nonisolated var usage: String {
        boardLimit.map { "\(ownedBoards) of \($0)" } ?? "\(ownedBoards)"
    }

    nonisolated var usageCaption: String {
        boardLimit == nil && ownedBoards == 1 ? "board of your own" : "boards of your own"
    }
}
