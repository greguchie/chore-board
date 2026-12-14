import SwiftUI

@main
struct ChoreBoardApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session: AuthSession
    @State private var realtime: RealtimeClient
    @State private var plan: PlanStore
    private let cache: SwiftDataCache
    private let telemetry: any TelemetryTracking

    init() {
        // First, so crashes during the rest of startup are reported too.
        let telemetry = FirebaseTelemetry.start()
        self.telemetry = telemetry
        APIClient.shared.telemetry = telemetry
        KeychainTokenStore.clearIfFreshInstall()
        let session = AuthSession(telemetry: telemetry)
        _session = State(initialValue: session)
        _realtime = State(initialValue: RealtimeClient(tokenProvider: session))
        _plan = State(initialValue: PlanStore(service: APIPlanService(api: .shared), telemetry: telemetry))
        cache = SwiftDataCache.onDisk()
    }

    var body: some Scene {
        WindowGroup {
            RootView(cache: cache)
                .environment(session)
                .environment(realtime)
                .environment(appDelegate.push)
                .environment(plan)
                .environment(\.telemetry, telemetry)
        }
    }
}
