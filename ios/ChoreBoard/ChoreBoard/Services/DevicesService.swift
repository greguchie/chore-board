import Foundation

nonisolated enum PushEnvironment: String, Codable, Sendable {
    case sandbox      // builds run from Xcode
    case production   // TestFlight and App Store builds
    case simulator    // development stand-in: the Simulator can't get a real APNs token
}

nonisolated struct RegisterDeviceRequest: Encodable, Sendable {
    let token: String
    let environment: PushEnvironment
}

extension API {
    static func registerDevice(token: String, environment: PushEnvironment) -> Endpoint {
        Endpoint(method: .post, path: "devices",
                 body: RegisterDeviceRequest(token: token, environment: environment))
    }

    static func unregisterDevice(token: String) -> Endpoint {
        Endpoint(method: .delete, path: "devices/\(token)")
    }
}

/// Telling the server which device should get this user's notifications. Tests use a fake.
@MainActor
protocol DevicesProviding: AnyObject {
    func register(token: String, environment: PushEnvironment) async throws
    func unregister(token: String) async throws
}

@MainActor
final class APIDevicesService: DevicesProviding {
    private let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    func register(token: String, environment: PushEnvironment) async throws {
        try await api.sendNoContent(API.registerDevice(token: token, environment: environment))
    }

    func unregister(token: String) async throws {
        try await api.sendNoContent(API.unregisterDevice(token: token))
    }
}
