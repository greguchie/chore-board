import Foundation

enum AppConfig {
    static let apiBaseURL: URL = {
        #if DEBUG
        return URL(string: "http://localhost:3000")!
        #else
        return URL(string: "https://api.example.com")! // replaced in Phase 6 (AWS)
        #endif
    }()

    /// The same server's WebSocket: http -> ws, https -> wss, at /ws.
    static var webSocketURL: URL {
        var components = URLComponents(url: apiBaseURL.appending(path: "ws"), resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        return components.url!
    }
}
