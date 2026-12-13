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
@MainActor
@Observable
final class PlanStore {
    private(set) var entitlements: Entitlements?
    /// Something to tell the user about the last purchase.
    var purchaseMessage: String?

    @ObservationIgnored private let service: any PlanProviding
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    /// Transactions only go to the server while someone is logged in.
    @ObservationIgnored private var isActive = false

    init(service: any PlanProviding) {
        self.service = service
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
            return await deliver(verification)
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
}
