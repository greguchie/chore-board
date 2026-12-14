import Foundation
import SwiftUI

/// Product analytics and crash reporting, behind a protocol: views and view
/// models never import Firebase, tests record events with a fake, and without
/// a GoogleService-Info.plist the app simply sends nothing (`NoTelemetry`).
///
/// Privacy: events carry only fixed, non-personal values (see `TelemetryEvent`),
/// never emails, names, board or task text. The user id is the account's
/// random UUID, so reports can be grouped per user without identifying anyone.
nonisolated protocol TelemetryTracking: Sendable {
    func log(_ event: TelemetryEvent)
    /// The logged-in account (nil after logout).
    func setUser(id: UUID?)
    /// Something went wrong that shouldn't have (a bug, a server error): a Crashlytics non-fatal.
    func record(_ error: any Error)
}

/// Every event the app reports. A closed list keeps names consistent and
/// makes it impossible to attach free text by accident.
nonisolated enum TelemetryEvent: Equatable, Sendable {
    case signUp
    case login
    case logout
    case boardCreated
    case taskCreated
    case taskCompleted
    case inviteShared
    case inviteAccepted
    case paywallShown(source: PaywallSource)
    case subscriptionStarted(productId: String)
    case purchasesRestored(found: Bool)

    nonisolated enum PaywallSource: String, Sendable, Identifiable {
        var id: String { rawValue }
        case boardLimit = "board_limit"     // + / "Create a board" at the free limit
        case boardEditor = "board_editor"   // the server's 403 while saving a board
        case accountMenu = "account_menu"
    }

    /// Firebase's recommended names where one exists (sign_up, login), snake_case otherwise.
    var name: String {
        switch self {
        case .signUp: "sign_up"
        case .login: "login"
        case .logout: "logout"
        case .boardCreated: "board_created"
        case .taskCreated: "task_created"
        case .taskCompleted: "task_completed"
        case .inviteShared: "invite_shared"
        case .inviteAccepted: "invite_accepted"
        case .paywallShown: "paywall_shown"
        case .subscriptionStarted: "subscription_started"
        case .purchasesRestored: "purchases_restored"
        }
    }

    var parameters: [String: String] {
        switch self {
        case .signUp, .login: ["method": "email"]
        case .paywallShown(let source): ["source": source.rawValue]
        case .subscriptionStarted(let productId): ["product_id": productId]
        case .purchasesRestored(let found): ["found": found ? "yes" : "no"]
        default: [:]
        }
    }
}

/// Sends nothing: unit tests, previews, and builds without a Firebase config.
nonisolated struct NoTelemetry: TelemetryTracking {
    func log(_ event: TelemetryEvent) {}
    func setUser(id: UUID?) {}
    func record(_ error: any Error) {}
}

extension EnvironmentValues {
    /// For views that report what the user did (created a board, opened the paywall, ...).
    @Entry var telemetry: any TelemetryTracking = NoTelemetry()
}

extension APIError {
    /// Worth a crash report: the server failed, or sent something the app can't read.
    /// Offline, auth and validation errors are normal life, not bugs.
    var isUnexpected: Bool {
        switch self {
        case .server, .decoding, .unexpected: true
        default: false
        }
    }
}
