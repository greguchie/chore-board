import SwiftUI

extension View {
    /// Puts the tab bar under a tab's first screen. Pushed screens don't get it,
    /// which leaves the bottom of a board free for its main button.
    func appTabBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar() }
    }
}

/// Custom because the system bar's labels are about 10pt and the design's minimum is 16.
/// The only blurred surface in the app.
private struct AppTabBar: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        HStack(spacing: Spacing.s) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button { router.tab = tab } label: {
                    Label(tab.title, systemImage: tab.symbol)
                }
                .buttonStyle(TabButtonStyle(isSelected: router.tab == tab))
                .accessibilityAddTraits(router.tab == tab ? .isSelected : [])
                .accessibilityShowsLargeContentViewer()
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.xs)
        .background(.ultraThinMaterial)
        // Like system bars: stops growing at some point, then a long press shows it large.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }
}

private struct TabButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.body, weight: .semibold)
            .lineLimit(1)
            .foregroundStyle(isSelected ? Color.accent : .inkSecondary)
            .frame(maxWidth: .infinity, minHeight: Layout.mainButtonHeight)
            .background(configuration.isPressed ? Color.surfacePressed : .clear,
                        in: .rect(cornerRadius: Layout.cornerRadius))
            .contentShape(.rect(cornerRadius: Layout.cornerRadius))
    }
}

private extension AppTab {
    var title: String {
        switch self {
        case .boards: "Boards"
        case .account: "Account"
        }
    }

    var symbol: String {
        switch self {
        case .boards: "square.grid.2x2"
        case .account: "person"
        }
    }
}
