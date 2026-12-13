import SwiftUI

@main
struct ChoreBoardApp: App {
    @State private var session: AuthSession
    @State private var realtime: RealtimeClient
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
        }
    }
}
