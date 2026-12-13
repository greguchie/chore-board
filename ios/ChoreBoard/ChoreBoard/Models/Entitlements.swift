import Foundation

/// What the user's plan allows, as decided by the server (GET /entitlements).
nonisolated struct Entitlements: Codable, Equatable, Sendable {
    enum Plan: String, Codable, Sendable {
        case free, premium
    }

    let plan: Plan
    /// How many boards you may own; nil means no limit.
    let boardLimit: Int?
    let ownedBoards: Int
    let canCreateBoard: Bool
    let productId: String?
    let expiresAt: Date?
}
