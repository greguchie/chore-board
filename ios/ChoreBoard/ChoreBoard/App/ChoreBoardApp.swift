import SwiftUI

@main
struct ChoreBoardApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session: AuthSession
    @State private var realtime: RealtimeClient
    @State private var plan = PlanStore(service: APIPlanService(api: .shared))
    private let cache: SwiftDataCache

    init() {
        KeychainTokenStore.clearIfFreshInstall()
        let session = AuthSession()
        _session = State(initialValue: session)
        _realtime = State(initialValue: RealtimeClient(tokenProvider: session))
        cache = SwiftDataCache.onDisk()
    }

    var body: some Scene {
        WindowGroup {
            RootView(cache: cache)
                .environment(session)
                .environment(realtime)
                .environment(appDelegate.push)
                .environment(plan)
        }
    }
}
