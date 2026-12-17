import SwiftUI

/// Decides what the app shows, owns navigation for the logged-in stack,
/// and receives choreboard:// links.
struct RootView: View {
    @Environment(AuthSession.self) private var session
    @Environment(RealtimeClient.self) private var realtime: RealtimeClient?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PushCoordinator.self) private var push: PushCoordinator?
    @Environment(PlanStore.self) private var plan: PlanStore?
    @Environment(\.telemetry) private var telemetry
    @State private var router: AppRouter
    @State private var deepLinks: DeepLinkHandler
    private let cache: any OfflineCaching
    private let invites: any InvitesProviding

    init(cache: any OfflineCaching) {
        self.cache = cache
        let invites = APIInvitesService(api: .shared)
        let router = AppRouter()
        self.invites = invites
        _router = State(initialValue: router)
        _deepLinks = State(initialValue: DeepLinkHandler(service: invites, router: router))
    }

    var body: some View {
        Group {
            if session.isLoggedIn {
                // The system tab bar is hidden: AppTabBar replaces it on each tab's first screen.
                TabView(selection: $router.tab) {
                    NavigationStack(path: $router.path) {
                        BoardsListView(service: APIBoardsService(api: .shared),
                                       tasksService: APITasksService(api: .shared),
                                       cache: cache,
                                       invites: invites)
                    }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(AppTab.boards)

                    AccountView()
                        .toolbar(.hidden, for: .tabBar)
                        .tag(AppTab.account)
                }
                .environment(router)
                .environment(deepLinks)
            } else {
                NavigationStack { LoginView(auth: session) }
                    .safeAreaInset(edge: .bottom) {
                        if deepLinks.pendingInvite != nil {
                            Label("Log in or create an account to join the board you were invited to.",
                                  systemImage: "envelope.open")
                                .font(.footnote)
                                .padding()
                                .frame(maxWidth: .infinity)
                                .background(.thinMaterial)
                        }
                    }
            }
        }
        .animation(.default, value: session.isLoggedIn)
        .overlay {
            if deepLinks.status == .joining {
                ProgressView("Joining board…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert("Couldn't join the board",
               isPresented: Binding(get: { deepLinks.errorMessage != nil },
                                    set: { if !$0 { deepLinks.dismissError() } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deepLinks.errorMessage ?? "")
        }
        .onChange(of: deepLinks.lastJoinedBoard?.id) { _, joined in
            if joined != nil { telemetry.log(.inviteAccepted) }
        }
        .onChange(of: scenePhase) { _, phase in
            // In the background iOS suspends the socket anyway; reconnect (and resync) on return.
            realtime?.setActive(phase != .background)
            // Renewals, refunds and expiry reach the server from Apple while the app is closed.
            if phase == .active { Task { await plan?.refresh() } }
        }
        // Register for push whenever someone is logged in (at launch and after login).
        .task(id: session.isLoggedIn) {
            if session.isLoggedIn { await push?.userDidLogIn() }
        }
        // The plan, and any purchase that wasn't delivered to the server yet.
        .task(id: session.isLoggedIn) {
            if session.isLoggedIn {
                await plan?.activate()
            } else {
                plan?.reset()
            }
        }
        .task { plan?.startListening() }
        // A tapped notification: open its board/task (ignored if nobody is logged in).
        .onChange(of: push?.pendingLink, initial: true) { _, link in
            guard let link else { return }
            push?.pendingLink = nil
            if session.isLoggedIn {
                Task { await deepLinks.handle(link, isLoggedIn: true) }
            }
        }
        .onOpenURL { url in
            Task { await deepLinks.handle(url, isLoggedIn: session.isLoggedIn) }
        }
        .onChange(of: session.isLoggedIn) { _, isLoggedIn in
            // Logging in or out always starts from the boards list.
            router.reset()
            if isLoggedIn {
                // An invite that arrived while logged out.
                Task { await deepLinks.acceptPendingInvite() }
            } else {
                // Never show one user's saved chores to the next person.
                cache.clear()
                realtime?.reset()
            }
        }
    }
}
