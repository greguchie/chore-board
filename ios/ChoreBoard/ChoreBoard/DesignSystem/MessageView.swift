import SwiftUI

/// A whole-screen message with the one thing to do about it: empty lists and errors.
struct MessageView: View {
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: Spacing.s) {
            Text(title)
                .textStyle(.title)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .textStyle(.body)
                .foregroundStyle(Color.inkSecondary)
            Button(actionTitle, action: action)
                .buttonStyle(.main)
                .padding(.top, Spacing.l)
        }
        .multilineTextAlignment(.center)
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity)
    }
}
