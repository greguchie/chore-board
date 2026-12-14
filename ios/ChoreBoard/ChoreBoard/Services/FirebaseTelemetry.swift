import FirebaseAnalytics
import FirebaseCore
import FirebaseCrashlytics
import Foundation

/// The real telemetry: Firebase Analytics for events, Crashlytics for crashes
/// and non-fatal errors. This is the only file that imports Firebase.
nonisolated final class FirebaseTelemetry: TelemetryTracking {
    /// Starts Firebase if this build has a config file and isn't running unit tests.
    /// Otherwise returns `NoTelemetry`, so CI and fresh clones build and run fine.
    static func start() -> any TelemetryTracking {
        let isUnitTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        guard !isUnitTest,
              Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else {
            return NoTelemetry()
        }
        FirebaseApp.configure()
        return FirebaseTelemetry()
    }

    private init() {}

    func log(_ event: TelemetryEvent) {
        Analytics.logEvent(event.name, parameters: event.parameters.isEmpty ? nil : event.parameters)
    }

    func setUser(id: UUID?) {
        // Lowercased, to match the id the server logs.
        let value = id?.uuidString.lowercased()
        Analytics.setUserID(value)
        Crashlytics.crashlytics().setUserID(value ?? "")
    }

    func record(_ error: any Error) {
        Crashlytics.crashlytics().record(error: error)
    }
}
