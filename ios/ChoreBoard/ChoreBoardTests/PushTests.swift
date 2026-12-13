import Foundation
import Testing
@testable import ChoreBoard

@MainActor
final class FakeDevicesService: DevicesProviding {
    private(set) var registered: [(token: String, environment: PushEnvironment)] = []
    private(set) var unregistered: [String] = []

    func register(token: String, environment: PushEnvironment) async throws {
        registered.append((token, environment))
    }

    func unregister(token: String) async throws {
        unregistered.append(token)
    }
}

@MainActor
struct PushCoordinatorTests {
    private let devices = FakeDevicesService()
    private let defaults = UserDefaults(suiteName: "PushTests-\(UUID().uuidString)")!

    private func coordinator(allowed: Bool = true, isSimulator: Bool,
                             onRegister: @escaping () -> Void = {}) -> PushCoordinator {
        PushCoordinator(devices: devices,
                        requestAuthorization: { allowed },
                        registerForRemoteNotifications: onRegister,
                        isSimulator: isSimulator,
                        defaults: defaults,
                        environment: .sandbox)
    }

    @Test func simulatorRegistersAStableStandInTokenAfterLogin() async {
        await coordinator(isSimulator: true).userDidLogIn()
        await coordinator(isSimulator: true).userDidLogIn()   // e.g. the next launch

        #expect(devices.registered.count == 2)
        #expect(devices.registered.allSatisfy { $0.environment == .simulator })
        #expect(devices.registered[0].token.hasPrefix("simulator-"))
        #expect(devices.registered[0].token == devices.registered[1].token)   // same device, same token
    }

    @Test func realDeviceAsksIOSForATokenAndSendsItAsHex() async {
        var askedIOS = false
        let push = coordinator(isSimulator: false, onRegister: { askedIOS = true })
        await push.userDidLogIn()
        #expect(askedIOS)
        #expect(devices.registered.isEmpty)   // nothing until iOS answers

        await push.deviceTokenReceived(Data([0x0a, 0xff, 0x00, 0x7b]))
        #expect(devices.registered.first?.token == "0aff007b")
        #expect(devices.registered.first?.environment == .sandbox)
    }

    @Test func tokenThatArrivesBeforeLoginIsSentAfterLogin() async {
        let push = coordinator(isSimulator: false)
        await push.deviceTokenReceived(Data([0x01, 0x02]))
        #expect(devices.registered.isEmpty)

        await push.userDidLogIn()
        await push.deviceTokenReceived(Data([0x01, 0x02]))   // iOS hands it over again
        #expect(devices.registered.map(\.token) == ["0102"])
    }

    @Test func deniedPermissionRegistersNothing() async {
        var askedIOS = false
        await coordinator(allowed: false, isSimulator: false, onRegister: { askedIOS = true }).userDidLogIn()
        #expect(!askedIOS)
        #expect(devices.registered.isEmpty)
    }

    @Test func logoutUnregistersThisDevice() async throws {
        let push = coordinator(isSimulator: true)
        await push.userDidLogIn()
        let token = try #require(devices.registered.first?.token)

        await push.userWillLogOut()
        #expect(devices.unregistered == [token])
    }

    @Test func tapOnATaskNotificationQueuesItsLink() {
        let push = coordinator(isSimulator: true)
        let boardId = UUID(), taskId = UUID()
        let url = "choreboard://board/\(boardId.uuidString.lowercased())/task/\(taskId.uuidString.lowercased())"

        push.notificationTapped(userInfo: ["aps": [:], "url": url])
        #expect(push.pendingLink == URL(string: url))
    }

    @Test func notificationsCannotAcceptInvitesOrCarryJunk() {
        let push = coordinator(isSimulator: true)
        push.notificationTapped(userInfo: ["url": "choreboard://invite/abc123"])   // would join a board
        push.notificationTapped(userInfo: ["url": "https://example.com"])
        push.notificationTapped(userInfo: ["url": 42])
        push.notificationTapped(userInfo: [:])
        #expect(push.pendingLink == nil)
    }
}

@MainActor
struct BoardAndTaskLinkTests {
    private func url(_ text: String) -> URL { URL(string: text)! }

    @Test func parsesBoardAndTaskLinks() {
        let boardId = UUID(), taskId = UUID()
        let board = boardId.uuidString.lowercased(), task = taskId.uuidString.lowercased()
        #expect(DeepLink(url: url("choreboard://board/\(board)")) == .board(boardId))
        #expect(DeepLink(url: url("choreboard://board/\(board)/task/\(task)")) == .task(boardId: boardId, taskId: taskId))
    }

    @Test func rejectsMalformedBoardLinks() {
        let id = UUID().uuidString
        #expect(DeepLink(url: url("choreboard://board/not-a-uuid")) == nil)
        #expect(DeepLink(url: url("choreboard://board/\(id)/task")) == nil)
        #expect(DeepLink(url: url("choreboard://board/\(id)/tasks/\(id)")) == nil)
        #expect(DeepLink(url: url("choreboard://board/\(id)/task/\(id)/extra")) == nil)
        #expect(DeepLink(url: url("choreboard://board")) == nil)
    }

    @Test func taskLinkOpensTheBoardWithTheTaskWhenLoggedIn() async {
        let router = AppRouter()
        let handler = DeepLinkHandler(service: FakeInvitesService(), router: router)
        let boardId = UUID(), taskId = UUID()
        let link = url("choreboard://board/\(boardId.uuidString)/task/\(taskId.uuidString)")

        await handler.handle(link, isLoggedIn: false)
        #expect(router.path.isEmpty)   // logged out: nothing to show

        await handler.handle(link, isLoggedIn: true)
        #expect(router.path == [.task(boardId: boardId, taskId: taskId)])
        #expect(handler.status == .idle)
    }

    @Test func unknownLinksShowAFriendlyError() async {
        let handler = DeepLinkHandler(service: FakeInvitesService(), router: AppRouter())
        await handler.handle(url("choreboard://settings"), isLoggedIn: true)
        #expect(handler.errorMessage == "Chore Board can't open that link.")
    }

    @Test func showTaskReplacesTheStack() {
        let router = AppRouter()
        router.open(.board(UUID()))
        let boardId = UUID(), taskId = UUID()
        router.showTask(boardId: boardId, taskId: taskId)
        #expect(router.path == [.task(boardId: boardId, taskId: taskId)])
    }
}
