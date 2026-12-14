import StoreKit
import SwiftUI

/// The upgrade screen: Apple's SubscriptionStoreView lists the Premium plans and
/// runs the purchase. We add the account id to every purchase and hand the
/// result to PlanStore, which gets it recorded by the server.
struct PaywallView: View {
    @Environment(PlanStore.self) private var plan
    @Environment(AuthSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.telemetry) private var telemetry
    /// Where it was opened from, for analytics: which prompt leads to upgrades.
    let source: TelemetryEvent.PaywallSource

    var body: some View {
        SubscriptionStoreView(groupID: StoreProducts.premiumGroupID) {
            header
        }
        .subscriptionStoreButtonLabel(.multiline)
        .storeButton(.visible, for: .cancellation)
        // Our own Restore button (in the header) also gets the server to record
        // what it restores; the built-in one would only re-sync StoreKit.
        .storeButton(.hidden, for: .restorePurchases)
        // Ties the purchase to this account; the server only accepts it for this user.
        .inAppPurchaseOptions { _ in
            guard let userId = session.currentUser?.id else { return [] }
            return [.appAccountToken(userId)]
        }
        .onInAppPurchaseCompletion { _, result in
            if await plan.handlePurchase(result) { dismiss() }
        }
        // Without the account id the server would refuse the purchase, so wait for it.
        .disabled(session.currentUser == nil)
        .task {
            if session.currentUser == nil { try? await session.loadCurrentUser() }
        }
        .onAppear { telemetry.log(.paywallShown(source: source)) }
        .alert("Purchase",
               isPresented: Binding(get: { plan.purchaseMessage != nil },
                                    set: { if !$0 { plan.purchaseMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(plan.purchaseMessage ?? "")
        }
        .alert("Restore Purchases",
               isPresented: Binding(get: { plan.restoreMessage != nil },
                                    set: { if !$0 { plan.restoreMessage = nil } })) {
            Button("OK", role: .cancel) {
                if plan.isPremium { dismiss() }
            }
        } message: {
            Text(plan.restoreMessage ?? "")
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Chore Board Premium")
                .font(.largeTitle.bold())
            Text("Unlimited boards for every household, flat and team.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let entitlements = plan.entitlements, let limit = entitlements.boardLimit {
                Text("You're using \(entitlements.ownedBoards) of \(limit) free boards.")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.tint.opacity(0.12), in: Capsule())
            }
            Button {
                Task { await plan.restore() }
            } label: {
                if plan.isRestoring {
                    ProgressView()
                } else {
                    Text("Restore Purchases")
                }
            }
            .font(.footnote)
            .disabled(plan.isRestoring || session.currentUser == nil)
        }
        .padding()
    }
}
