import Foundation

/// The App Store products that unlock Premium. They live in one subscription
/// group, so a user can only ever have one of them at a time.
nonisolated enum StoreProducts {
    static let premiumGroupID = "21534001"
    static let premiumMonthly = "com.greguchie.ChoreBoard.premium.monthly"
    static let premiumYearly = "com.greguchie.ChoreBoard.premium.yearly"
}

nonisolated struct SubmitTransactionRequest: Encodable, Sendable {
    let signedTransaction: String
}

extension API {
    static var entitlements: Endpoint { Endpoint(path: "entitlements") }

    static func submitTransaction(_ jws: String) -> Endpoint {
        Endpoint(method: .post, path: "subscriptions", body: SubmitTransactionRequest(signedTransaction: jws))
    }
}

/// The server side of plans: what you may do, and recording purchases. Tests use a fake.
@MainActor
protocol PlanProviding: AnyObject {
    func entitlements() async throws -> Entitlements
    /// Sends a StoreKit signed transaction (JWS); the server verifies it and returns the new plan.
    func submit(signedTransaction: String) async throws -> Entitlements
}

@MainActor
final class APIPlanService: PlanProviding {
    private let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    func entitlements() async throws -> Entitlements {
        try await api.send(API.entitlements, as: Entitlements.self)
    }

    func submit(signedTransaction: String) async throws -> Entitlements {
        try await api.send(API.submitTransaction(signedTransaction), as: Entitlements.self)
    }
}
