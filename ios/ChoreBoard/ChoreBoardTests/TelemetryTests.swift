import Foundation
import os
import StoreKit
import Testing
@testable import ChoreBoard

/// Records what the app reports, instead of sending it to Firebase.
nonisolated final class RecordingTelemetry: TelemetryTracking {
    private let state = OSAllocatedUnfairLock(initialState: (events: [TelemetryEvent](), users: [UUID?](), errors: [String]()))

    var events: [TelemetryEvent] { state.withLock { $0.events } }
    var users: [UUID?] { state.withLock { $0.users } }
    var errors: [String] { state.withLock { $0.errors } }

    func log(_ event: TelemetryEvent) { state.withLock { $0.events.append(event) } }
    func setUser(id: UUID?) { state.withLock { $0.users.append(id) } }
    func record(_ error: any Error) { state.withLock { $0.errors.append(String(describing: error)) } }
}

@MainActor
struct TelemetryTests {
    private let telemetry = RecordingTelemetry()
    private let userId = UUID(uuidString: "1b2c3d4e-5f60-4718-8a9b-0c1d2e3f4a5b")!

    private static let allEvents: [TelemetryEvent] = [
        .signUp, .login, .logout, .boardCreated, .taskCreated, .taskCompleted, .inviteShared, .inviteAccepted,
        .paywallShown(source: .boardLimit), .paywallShown(source: .boardEditor), .paywallShown(source: .accountMenu),
        .subscriptionStarted(productId: StoreProducts.premiumMonthly), .purchasesRestored(found: true),
    ]

    @Test func unitTestsNeverStartFirebase() {
        #expect(FirebaseTelemetry.start() is NoTelemetry)
    }

    @Test(arguments: allEvents)
    func eventNamesFollowFirebaseRules(_ event: TelemetryEvent) {
        // 1-40 characters, letters/digits/underscores, starting with a letter; reserved prefixes are dropped by Firebase.
        #expect(event.name.wholeMatch(of: /[a-z][a-z0-9_]{0,39}/) != nil)
        #expect(!["firebase_", "google_", "ga_"].contains { event.name.hasPrefix($0) })
        for (key, value) in event.parameters {
            #expect(key.wholeMatch(of: /[a-z][a-z0-9_]{0,39}/) != nil)
            #expect(value.count <= 100)
        }
    }

    @Test func eventsUseFirebaseNamesAndOnlyFixedValues() {
        #expect(TelemetryEvent.signUp.name == "sign_up")
        #expect(TelemetryEvent.signUp.parameters == ["method": "email"])
        #expect(TelemetryEvent.paywallShown(source: .boardLimit).parameters == ["source": "board_limit"])
        #expect(TelemetryEvent.purchasesRestored(found: false).parameters == ["found": "no"])
        #expect(TelemetryEvent.boardCreated.parameters.isEmpty)   // never the board's name
    }

    // MARK: Account

    private func session() -> AuthSession {
        let server = FakeServer()
        return AuthSession(api: APIClient(baseURL: URL(string: "http://example.test")!,
                                   transport: { try await server.handle($0) }),
                    store: InMemoryTokenStore(), telemetry: telemetry)
    }

    @Test func loginIdentifiesTheUserByIdOnly() async throws {
        try await session().login(email: "greg@example.test", password: "right-password")

        #expect(telemetry.events == [.login])
        #expect(telemetry.users == [userId])
    }

    @Test func signUpIsReportedOnceNotAsALogin() async throws {
        try await session().signUp(email: "greg@example.test", displayName: "Greg", password: "right-password")

        #expect(telemetry.events == [.signUp])
    }

    @Test func failedLoginReportsNothing() async {
        _ = try? await session().login(email: "greg@example.test", password: "wrong")

        #expect(telemetry.events.isEmpty)
        #expect(telemetry.users.isEmpty)
    }

    @Test func logoutForgetsTheUser() async throws {
        let session = session()
        try await session.login(email: "greg@example.test", password: "right-password")

        await session.logout()

        #expect(telemetry.events == [.login, .logout])
        #expect(telemetry.users == [userId, nil])
    }

    // MARK: Purchases

    @Test func restoreReportsWhetherPremiumWasFound() async {
        let found = PlanStore(service: FakePlanService(), history: .fake(["jws"]), telemetry: telemetry)
        await found.activate()
        await found.restore()

        let nothing = PlanStore(service: FakePlanService(), history: .fake([]), telemetry: telemetry)
        await nothing.activate()
        await nothing.restore()

        #expect(telemetry.events == [.purchasesRestored(found: true), .purchasesRestored(found: false)])
    }

    @Test func cancelledRestoreReportsNothing() async {
        let plan = PlanStore(service: FakePlanService(),
                             history: .fake(syncError: StoreKitError.userCancelled), telemetry: telemetry)
        await plan.activate()
        await plan.restore()

        #expect(telemetry.events.isEmpty)
    }

    // MARK: Crash reports (non-fatals)

    private func client(status: Int, body: String) -> APIClient {
        let client = APIClient(baseURL: URL(string: "http://example.test")!) { request in
            (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        client.telemetry = telemetry
        return client
    }

    @Test func serverErrorsAreReported() async {
        _ = try? await client(status: 503, body: #"{"error":"Down"}"#).send(Endpoint(path: "entitlements", requiresAuth: false), as: Entitlements.self)
        #expect(telemetry.errors.count == 1)
    }

    @Test func unreadableResponsesAreReported() async {
        _ = try? await client(status: 200, body: #"{"surprise":true}"#).send(Endpoint(path: "entitlements", requiresAuth: false), as: Entitlements.self)
        #expect(telemetry.errors.count == 1)
        #expect(telemetry.errors.first?.contains("decoding") == true)
    }

    @Test(arguments: [400, 403, 404, 409, 429])
    func everydayErrorsAreNotReported(_ status: Int) async {
        let api = client(status: status, body: #"{"error":"Nope"}"#)
        _ = try? await api.send(Endpoint(path: "entitlements", requiresAuth: false), as: Entitlements.self)
        #expect(telemetry.errors.isEmpty)
    }
}
