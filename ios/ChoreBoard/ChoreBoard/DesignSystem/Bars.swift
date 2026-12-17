import SwiftUI

// Plain bars in the screen's own colour. The system navigation bar blurs and, on
// iOS 26, floats its buttons with shadows; the design keeps blur for the tab bar.

extension View {
    /// Secondary actions at the top: Back, Cancel, Invite.
    func topBar(@ViewBuilder _ content: () -> some View) -> some View {
        let bar = HStack(spacing: 0, content: content)
        return safeAreaInset(edge: .top, spacing: 0) {
            bar
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.m)
                .background(Color.screenBackground)
        }
    }

    /// The screen's main button, always reachable, and above the keyboard.
    func bottomBar(@ViewBuilder _ content: () -> some View) -> some View {
        let bar = content()
        return safeAreaInset(edge: .bottom, spacing: 0) {
            bar
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.m)
                .background(Color.screenBackground)
        }
    }
}

/// Goes back to the boards list, as does a swipe from the left edge.
struct BackButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "chevron.left").accessibilityHidden(true)
                Text("Boards")
            }
        }
        .buttonStyle(.quiet)
        .accessibilityLabel("Back to boards")
        .allowsSwipeBack()
    }
}
