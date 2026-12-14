import Foundation

enum AppConfig {
    static let apiBaseURL: URL = {
        #if DEBUG
        return URL(string: "http://localhost:3000")!
        #else
        // Hosted API on Railway (docs/deployment.md). Debug builds use the local server.
        return URL(string: "https://api-production-825b57a6.up.railway.app")!
        #endif
    }()

    /// The same server's WebSocket: http -> ws, https -> wss, at /ws.
    static var webSocketURL: URL {
        var components = URLComponents(url: apiBaseURL.appending(path: "ws"), resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        return components.url!
    }
}
