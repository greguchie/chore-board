import UIKit
import UserNotifications

/// The UIKit side of push notifications. It only forwards to PushCoordinator,
/// which holds the logic and is unit tested.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    let push: PushCoordinator = {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        #if DEBUG
        let environment = PushEnvironment.sandbox
        #else
        let environment = PushEnvironment.production
        #endif
        return PushCoordinator(
            devices: APIDevicesService(api: .shared),
            requestAuthorization: {
                (try? await UNUserNotificationCenter.current()
                    .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            },
            registerForRemoteNotifications: { UIApplication.shared.registerForRemoteNotifications() },
            isSimulator: isSimulator,
            environment: environment)
    }()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Set before launch finishes, so a tap that launched the app isn't missed.
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await push.deviceTokenReceived(deviceToken) }
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Expected without the Push Notifications capability (needs a paid developer account).
        #if DEBUG
        print("[Push] Remote notifications unavailable: \(error.localizedDescription)")
        #endif
    }

    // Show the banner even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        push.notificationTapped(userInfo: response.notification.request.content.userInfo)
    }
}
