import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import ChoreBoard

@MainActor
final class FakePlanService: PlanProviding {
    var current = Entitlements.sample(.free)
    var error: Error?
    private(set) var submitted: [String] = []

    func entitlements() async throws -> Entitlements {
        if let error { throw error }
        return current
    }

    func submit(signedTransaction: String) async throws -> Entitlements {
        if let error { throw error }
        submitted.append(signedTransaction)
        current = .sample(.premium)
        return current
    }
}

extension Entitlements {
    static func sample(_ plan: Plan, owned: Int = 1) -> Entitlements {
        plan == .premium
            ? Entitlements(plan: .premium, boardLimit: nil, ownedBoards: owned, canCreateBoard: true,
                           productId: StoreProducts.premiumMonthly, expiresAt: Date().addingTimeInterval(86_400 * 30))
            : Entitlements(plan: .free, boardLimit: 3, ownedBoards: owned, canCreateBoard: owned < 3,
                           productId: nil, expiresAt: nil)
    }
}

@MainActor
struct PlanStoreTests {
    private let service = FakePlanService()

    private func activeStore() async -> PlanStore {
        let plan = PlanStore(service: service)
        await plan.activate()
        return plan
    }

    @Test func unknownPlanLetsTheServerDecide() {
        let plan = PlanStore(service: service)
        #expect(plan.entitlements == nil)
        #expect(plan.canCreateBoard)
        #expect(!plan.isPremium)
    }

    @Test func activateLoadsThePlan() async {
        service.current = .sample(.free, owned: 3)
        let plan = await activeStore()
        #expect(plan.entitlements?.plan == .free)
        #expect(!plan.canCreateBoard)
    }

    @Test func deliveredPurchaseUnlocksPremiumThenFinishes() async {
        let plan = await activeStore()
        var finished = 0

        let ok = await plan.deliver(signedTransaction: "jws") { finished += 1 }

        #expect(ok)
        #expect(plan.isPremium)
        #expect(finished == 1)
        #expect(service.submitted == ["jws"])
        #expect(plan.purchaseMessage == nil)
    }

    @Test func unreachableServerKeepsTheTransactionForNextLaunch() async {
        let plan = await activeStore()
        service.error = APIError.offline
        var finished = 0

        let ok = await plan.deliver(signedTransaction: "jws") { finished += 1 }

        #expect(!ok)
        #expect(finished == 0)   // StoreKit will hand it back
        #expect(plan.purchaseMessage?.contains("unlock automatically") == true)
    }

    @Test func rejectedTransactionIsFinishedSoItStopsRetrying() async {
        let plan = await activeStore()
        service.error = APIError.invalidInput("This purchase couldn't be verified")
        var finished = 0

        let ok = await plan.deliver(signedTransaction: "jws") { finished += 1 }

        #expect(!ok)
        #expect(finished == 1)
        #expect(plan.purchaseMessage == "This purchase couldn't be verified")
    }

    @Test func anotherAccountsPurchaseIsKeptForThem() async {
        let plan = await activeStore()
        service.error = APIError.forbidden("This purchase belongs to a different account")
        var finished = 0

        _ = await plan.deliver(signedTransaction: "jws") { finished += 1 }

        #expect(finished == 0)
    }

    @Test func nothingIsSentWhileLoggedOut() async {
        let plan = PlanStore(service: service)   // never activated
        var finished = 0

        let ok = await plan.deliver(signedTransaction: "jws") { finished += 1 }

        #expect(!ok)
        #expect(finished == 0)
        #expect(service.submitted.isEmpty)
    }

    @Test func resetForgetsThePlan() async {
        service.current = .sample(.premium)
        let plan = await activeStore()
        plan.reset()
        #expect(plan.entitlements == nil)
        await plan.refresh()   // logged out: no request
        #expect(plan.entitlements == nil)
    }

    @Test func pendingPurchaseExplainsTheWait() async {
        let plan = await activeStore()
        let ok = await plan.handlePurchase(.success(.pending))
        #expect(!ok)
        #expect(plan.purchaseMessage?.contains("waiting for approval") == true)
    }
}

@MainActor
struct PlanLimitTests {
    @Test func boardLimitResponseBecomesPlanLimit() {
        let body = Data(#"{"error":"The free plan includes 3 boards. Upgrade to Premium for more.","code":"board_limit_reached","boardLimit":3}"#.utf8)
        #expect(APIError(statusCode: 403, body: body)
                == .planLimit("The free plan includes 3 boards. Upgrade to Premium for more."))
    }

    @Test func otherForbiddenResponsesStayForbidden() {
        let body = Data(#"{"error":"This purchase belongs to a different account","code":"transaction_account_mismatch"}"#.utf8)
        #expect(APIError(statusCode: 403, body: body) == .forbidden("This purchase belongs to a different account"))
    }

    @Test func editorOffersPremiumAtTheLimit() async {
        let service = FakeBoardsService()
        service.error = APIError.planLimit("The free plan includes 3 boards. Upgrade to Premium for more.")
        let viewModel = BoardEditorViewModel(service: service)
        viewModel.name = "Fourth board"

        let saved = await viewModel.save()

        #expect(saved == nil)
        #expect(viewModel.needsUpgrade)
        #expect(viewModel.errorMessage == "The free plan includes 3 boards. Upgrade to Premium for more.")
    }

    @Test func decodesFreeAndPremiumPlans() throws {
        let decoder = JSONCoding.makeDecoder()
        let free = try decoder.decode(Entitlements.self, from: Data(#"""
            {"plan":"free","boardLimit":3,"ownedBoards":2,"canCreateBoard":true,"productId":null,"expiresAt":null}
            """#.utf8))
        #expect(free == .init(plan: .free, boardLimit: 3, ownedBoards: 2, canCreateBoard: true, productId: nil, expiresAt: nil))

        let premium = try decoder.decode(Entitlements.self, from: Data(#"""
            {"plan":"premium","boardLimit":null,"ownedBoards":5,"canCreateBoard":true,
             "productId":"com.greguchie.ChoreBoard.premium.yearly","expiresAt":"2027-12-13T12:00:00.000Z"}
            """#.utf8))
        #expect(premium.plan == .premium)
        #expect(premium.boardLimit == nil)
        #expect(premium.expiresAt != nil)
    }
}

// MARK: - Real StoreKit purchases (Xcode's local StoreKit test environment)

nonisolated enum StoreKitTesting {
    /// `xcodebuild test` doesn't load the .storekit file into iOS 26 simulators
    /// (Apple bug; see the PR), so there the products never appear. Run these on
    /// an iOS 18 simulator, or from Xcode.
    static var isAvailable: Bool {
        guard let session = try? SKTestSession(configurationFileNamed: "Products") else { return false }
        return !session.storefront.isEmpty
    }
}

@MainActor
@Suite(.serialized, .enabled(if: StoreKitTesting.isAvailable, "Needs Xcode's StoreKit test environment"))
struct StoreKitPurchaseTests {
    private let session: SKTestSession
    private let service = FakePlanService()

    init() throws {
        session = try SKTestSession(configurationFileNamed: "Products")
        session.disableDialogs = true
        session.clearTransactions()
    }

    private func buyMonthly(for userId: UUID) async throws -> Product.PurchaseResult {
        let product = try #require(try await Product.products(for: [StoreProducts.premiumMonthly]).first)
        return try await product.purchase(options: [.appAccountToken(userId)])
    }

    private func unfinishedCount() async -> Int {
        var count = 0
        for await _ in Transaction.unfinished { count += 1 }
        return count
    }

    private func payload(of jws: String) throws -> [String: Any] {
        let part = try #require(jws.split(separator: ".").dropFirst().first)
        var base64 = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        let data = try #require(Data(base64Encoded: base64))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func bothPremiumPlansAreForSale() async throws {
        let products = try await Product.products(for: [StoreProducts.premiumMonthly, StoreProducts.premiumYearly])
        #expect(Set(products.map(\.id)) == [StoreProducts.premiumMonthly, StoreProducts.premiumYearly])
        #expect(products.allSatisfy { $0.subscription?.subscriptionGroupID == StoreProducts.premiumGroupID })
    }

    @Test func purchaseGoesToTheServerBoundToTheAccountThenFinishes() async throws {
        let plan = PlanStore(service: service)
        await plan.activate()
        let userId = UUID()

        let ok = await plan.handlePurchase(.success(try await buyMonthly(for: userId)))

        #expect(ok)
        #expect(plan.isPremium)
        let sent = try payload(of: try #require(service.submitted.first))
        #expect(sent["appAccountToken"] as? String == userId.uuidString.lowercased())
        #expect(sent["productId"] as? String == StoreProducts.premiumMonthly)
        #expect(sent["environment"] as? String == "Xcode")
        #expect(await unfinishedCount() == 0)
    }

    @Test func purchaseMadeOfflineIsDeliveredOnTheNextLaunch() async throws {
        let plan = PlanStore(service: service)
        await plan.activate()
        service.error = APIError.offline

        let ok = await plan.handlePurchase(.success(try await buyMonthly(for: UUID())))
        #expect(!ok)
        #expect(await unfinishedCount() == 1)   // not lost: StoreKit keeps it

        // Next launch, server reachable again.
        service.error = nil
        let nextLaunch = PlanStore(service: service)
        await nextLaunch.activate()
        #expect(nextLaunch.isPremium)
        #expect(service.submitted.count == 1)
        #expect(await unfinishedCount() == 0)
    }
}

extension PurchaseHistory {
    /// An App Store that answers right away with these active subscriptions.
    static func fake(_ signed: [String] = [], syncError: (any Error)? = nil) -> PurchaseHistory {
        PurchaseHistory(
            sync: { if let syncError { throw syncError } },
            activeSubscriptions: { signed }
        )
    }
}

@MainActor
struct RestorePurchasesTests {
    private let service = FakePlanService()

    private func activeStore(_ history: PurchaseHistory) async -> PlanStore {
        let plan = PlanStore(service: service, history: history)
        await plan.activate()
        return plan
    }

    @Test func activeSubscriptionsAreSentToTheServer() async {
        let plan = await activeStore(.fake(["jws-1"]))

        let outcome = await plan.restore()

        #expect(outcome == .restored)
        #expect(service.submitted == ["jws-1"])
        #expect(plan.isPremium)
        #expect(plan.restoreMessage == "Premium is active on this account.")
        #expect(!plan.isRestoring)
    }

    @Test func nothingToRestoreSaysSo() async {
        let plan = await activeStore(.fake([]))

        let outcome = await plan.restore()

        #expect(outcome == .nothingToRestore)
        #expect(!plan.isPremium)
        #expect(plan.restoreMessage?.contains("No active Premium subscription") == true)
    }

    @Test func premiumTheServerAlreadyKnowsAboutCountsAsRestored() async {
        // Apple told the server directly (App Store Server Notification); nothing left to send.
        let plan = await activeStore(.fake([]))
        service.current = .sample(.premium)

        #expect(await plan.restore() == .restored)
        #expect(service.submitted.isEmpty)
    }

    @Test func cancellingTheAppStoreSignInChangesNothing() async {
        let plan = await activeStore(.fake(["jws-1"], syncError: StoreKitError.userCancelled))

        #expect(await plan.restore() == .cancelled)
        #expect(service.submitted.isEmpty)
        #expect(plan.restoreMessage == nil)
    }

    @Test func appStoreUnreachableExplainsIt() async {
        let plan = await activeStore(.fake(["jws-1"], syncError: URLError(.notConnectedToInternet)))

        #expect(await plan.restore() == .failed)
        #expect(plan.restoreMessage?.contains("Couldn't reach the App Store") == true)
    }

    @Test func anotherAccountsSubscriptionIsExplained() async {
        let plan = await activeStore(.fake(["jws-1"]))
        service.error = APIError.forbidden("This purchase belongs to a different account")

        #expect(await plan.restore() == .failed)
        #expect(plan.restoreMessage == "This purchase belongs to a different account")
    }

    @Test func nothingHappensWhileLoggedOut() async {
        let plan = PlanStore(service: service, history: .fake(["jws-1"]))   // never activated

        #expect(await plan.restore() == .failed)
        #expect(service.submitted.isEmpty)
        #expect(plan.restoreMessage == nil)
    }

    @Test func resetForgetsTheRestoreMessage() async {
        let plan = await activeStore(.fake([]))
        await plan.restore()
        plan.reset()
        #expect(plan.restoreMessage == nil)
    }
}
