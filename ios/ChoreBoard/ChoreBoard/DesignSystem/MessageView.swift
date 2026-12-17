import SwiftUI

/// A whole-screen message for empty lists and errors, usually with the one thing to do about it.
struct MessageView: View {
    let title: String
    let message: String
    /// Leave out when the screen already has its main button.
    var actionTitle: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: Spacing.s) {
            Text(title)
                .textStyle(.title)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .textStyle(.body)
                .foregroundStyle(Color.inkSecondary)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.main)
                    .padding(.top, Spacing.l)
            }
        }
        .multilineTextAlignment(.center)
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity)
    }
}
