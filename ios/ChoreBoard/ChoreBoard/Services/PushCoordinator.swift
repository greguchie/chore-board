import Foundation
import Observation

/// Push notifications, minus the UIKit parts (AppDelegate forwards those here),
/// so all of the logic can be unit tested.
///
/// - After login: ask permission once, get a device token, send it to the server.
/// - Before logout: tell the server to stop sending to this device.
/// - On a tap: hold the notification's link until RootView opens it.
@MainActor
@Observable
final class PushCoordinator {
    /// A link from a tapped notification, waiting for RootView to open it.
    /// (On a cold launch the tap arrives before any screen exists.)
    var pendingLink: URL?

    @ObservationIgnored private let devices: any DevicesProviding
    @ObservationIgnored private let requestAuthorization: () async -> Bool
    @ObservationIgnored private let registerForRemoteNotifications: () -> Void
    @ObservationIgnored private let isSimulator: Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let environment: PushEnvironment
    @ObservationIgnored private(set) var device: (token: String, environment: PushEnvironment)?
    @ObservationIgnored private var isLoggedIn = false

    init(devices: any DevicesProviding,
         requestAuthorization: @escaping () async -> Bool,
         registerForRemoteNotifications: @escaping () -> Void,
         isSimulator: Bool,
         defaults: UserDefaults = .standard,
         environment: PushEnvironment) {
        self.devices = devices
        self.requestAuthorization = requestAuthorization
        self.registerForRemoteNotifications = registerForRemoteNotifications
        self.isSimulator = isSimulator
        self.defaults = defaults
        self.environment = environment
    }

    // MARK: Session

    /// Call when a user is logged in (at launch or right after login).
    func userDidLogIn() async {
        isLoggedIn = true
        // iOS shows the permission prompt only once; later calls return the saved answer.
        guard await requestAuthorization() else { return }
        if isSimulator {
            // No APNs token without a paid developer account; use a stable stand-in
            // so the server can still target this Simulator via `xcrun simctl push`.
            await deviceTokenReceived(simulatorToken(), environment: .simulator)
        } else {
            registerForRemoteNotifications()   // the token arrives via AppDelegate
        }
    }

    /// Call before logging out, while the access token still works.
    func userWillLogOut() async {
        isLoggedIn = false
        guard let device else { return }
        try? await devices.unregister(token: device.token)   // offline: the next login moves the token anyway
    }

    // MARK: From AppDelegate

    func deviceTokenReceived(_ data: Data) async {
        await deviceTokenReceived(Self.hex(data), environment: environment)
    }

    func deviceTokenReceived(_ token: String, environment: PushEnvironment) async {
        device = (token, environment)
        guard isLoggedIn else { return }   // sent after login instead
        do {
            try await devices.register(token: token, environment: environment)
        } catch {
            #if DEBUG
            print("[Push] Couldn't register this device: \(error.localizedDescription)")
            #endif
        }
    }

    /// A notification was tapped. Only board and task links are accepted: a push
    /// must never be able to accept an invite (join a board) on your behalf.
    func notificationTapped(userInfo: [AnyHashable: Any]) {
        guard let text = userInfo["url"] as? String,
              let url = URL(string: text),
              let link = DeepLink(url: url), link.isNavigationOnly else { return }
        pendingLink = url
    }

    // MARK: Helpers

    /// APNs gives the token as raw bytes; the server stores it as lowercase hex.
    nonisolated static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private func simulatorToken() -> String {
        let key = "simulatorPushId"
        if let saved = defaults.string(forKey: key) { return saved }
        let token = "simulator-\(UUID().uuidString.lowercased())"
        defaults.set(token, forKey: key)
        return token
    }
}
