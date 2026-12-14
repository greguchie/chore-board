import Foundation
import Observation
import StoreKit

/// The user's plan, and the bridge from StoreKit 2 to the server.
///
/// Every transaction StoreKit gives us (a purchase, a renewal, one bought on
/// another device) is sent to the server, which verifies Apple's signature and
/// records it. Only then do we call `finish()`. If the server can't be reached,
/// the transaction stays unfinished and StoreKit hands it back on the next
/// launch, so a purchase can't get lost.
///
/// The server also hears about renewals, refunds and expiry straight from
/// Apple (App Store Server Notifications), so `refresh()` is enough to pick
/// those up.
@MainActor
@Observable
final class PlanStore {
    private(set) var entitlements: Entitlements?
    /// Something to tell the user about the last purchase.
    var purchaseMessage: String?
    /// The outcome of the last Restore Purchases, to show the user.
    var restoreMessage: String?
    private(set) var isRestoring = false

    @ObservationIgnored private let service: any PlanProviding
    @ObservationIgnored private let history: PurchaseHistory
    @ObservationIgnored private let telemetry: any TelemetryTracking
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    /// Transactions only go to the server while someone is logged in.
    @ObservationIgnored private var isActive = false

    init(service: any PlanProviding, history: PurchaseHistory = .appStore,
         telemetry: any TelemetryTracking = NoTelemetry()) {
        self.service = service
        self.history = history
        self.telemetry = telemetry
    }

    var isPremium: Bool { entitlements?.plan == .premium }

    /// Not known yet (still loading, offline) counts as "yes": the server has the final say.
    var canCreateBoard: Bool { entitlements?.canCreateBoard ?? true }

    // MARK: Session

    /// After login (and at launch when already logged in).
    func activate() async {
        isActive = true
        await refresh()
        // Anything bought or renewed while we couldn't deliver it.
        for await result in Transaction.unfinished {
            await deliver(result)
        }
    }

    func reset() {
        isActive = false
        entitlements = nil
        purchaseMessage = nil
        restoreMessage = nil
    }

    func refresh() async {
        guard isActive, let latest = try? await service.entitlements() else { return }
        entitlements = latest
    }

    /// Start once at launch: renewals, Ask to Buy approvals and purchases from other devices.
    func startListening() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.deliver(result)
            }
        }
    }

    // MARK: Purchases

    /// Handles the result of a purchase from the paywall. Returns true once Premium is active.
    func handlePurchase(_ result: Result<Product.PurchaseResult, any Error>) async -> Bool {
        switch result {
        case .success(.success(let verification)):
            let unlocked = await deliver(verification)
            if unlocked, case .verified(let transaction) = verification {
                telemetry.log(.subscriptionStarted(productId: transaction.productID))
            }
            return unlocked
        case .success(.pending):
            purchaseMessage = "Your purchase is waiting for approval. Premium unlocks as soon as it's approved."
            return false
        case .success(.userCancelled):
            return false
        case .failure(let error):
            purchaseMessage = error.localizedDescription
            return false
        @unknown default:
            return false
        }
    }

    @discardableResult
    func deliver(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result else {
            // StoreKit's own signature check failed; the server would refuse it too.
            purchaseMessage = "This purchase couldn't be verified."
            return false
        }
        return await deliver(signedTransaction: result.jwsRepresentation) {
            await transaction.finish()
        }
    }

    /// The testable core: send to the server, and finish only when that's settled.
    @discardableResult
    func deliver(signedTransaction: String, finish: () async -> Void) async -> Bool {
        guard isActive else { return false }   // delivered after the next login instead
        do {
            entitlements = try await service.submit(signedTransaction: signedTransaction)
            purchaseMessage = nil
            await finish()
            return true
        } catch APIError.invalidInput(let message) {
            // The server will never accept it (not our product, bad signature): stop retrying.
            purchaseMessage = message
            await finish()
            return false
        } catch APIError.forbidden(let message) {
            // Bought by another account on this device: keep it for when they log in.
            purchaseMessage = message
            return false
        } catch {
            purchaseMessage = "Your purchase went through, but we couldn't reach the server. Premium will unlock automatically."
            return false
        }
    }

    // MARK: Restore

    enum RestoreOutcome: Equatable {
        case restored, nothingToRestore, cancelled, failed
    }

    /// Restore Purchases: for a new phone, a reinstall, or a purchase the server
    /// never received. Asks the App Store for this Apple Account's purchases,
    /// then has the server verify and record each active Premium subscription.
    @discardableResult
    func restore() async -> RestoreOutcome {
        guard isActive, !isRestoring else { return .failed }
        isRestoring = true
        defer { isRestoring = false }
        restoreMessage = nil

        do {
            try await history.sync()   // may ask the user to sign in to the App Store
        } catch StoreKitError.userCancelled {
            return .cancelled
        } catch {
            restoreMessage = "Couldn't reach the App Store. Check your connection and try again."
            return .failed
        }

        var problem: String?
        for jws in await history.activeSubscriptions() {
            do {
                entitlements = try await service.submit(signedTransaction: jws)
            } catch APIError.forbidden(let message), APIError.invalidInput(let message) {
                problem = message   // e.g. bought while logged in to another Chore Board account
            } catch {
                problem = "Couldn't reach Chore Board to restore your purchase. Try again in a moment."
            }
        }
        await refresh()   // the server may already know from Apple

        if isPremium {
            restoreMessage = "Premium is active on this account."
            telemetry.log(.purchasesRestored(found: true))
            return .restored
        }
        if let problem {
            restoreMessage = problem
            return .failed
        }
        restoreMessage = "No active Premium subscription was found for this Apple Account."
        telemetry.log(.purchasesRestored(found: false))
        return .nothingToRestore
    }
}

/// The App Store side of Restore Purchases. Tests use a fake.
nonisolated struct PurchaseHistory: Sendable {
    /// Re-syncs this device with the App Store (AppStore.sync()).
    var sync: @Sendable () async throws -> Void
    /// The signed transactions (JWS) of the Premium subscriptions currently active for this Apple Account.
    var activeSubscriptions: @Sendable () async -> [String]

    static let appStore = PurchaseHistory(
        sync: { try await AppStore.sync() },
        activeSubscriptions: {
            let premium: Set<String> = [StoreProducts.premiumMonthly, StoreProducts.premiumYearly]
            var signed: [String] = []
            for await result in Transaction.currentEntitlements {
                guard case .verified(let transaction) = result, premium.contains(transaction.productID) else { continue }
                signed.append(result.jwsRepresentation)
            }
            return signed
        }
    )
}
