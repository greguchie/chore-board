import SwiftUI

extension View {
    /// A flat card: no shadow, no border, the shared corner radius.
    func card(fill: Color = .cardBackground, padding: CGFloat = Spacing.xl) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: .rect(cornerRadius: Layout.cornerRadius))
    }
}

/// A short status such as "Overdue". At most one per screen, or it stops standing out.
/// Ink, not the accent colour, because it can't be tapped.
struct StatusBadge: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .textStyle(.body, weight: .semibold)
            .lineLimit(1)
            .foregroundStyle(Color.screenBackground)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
            .background(Color.ink, in: .rect(cornerRadius: Layout.cornerRadius))
    }
}
