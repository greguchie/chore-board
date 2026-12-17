import SwiftUI

// Every button in the app uses one of these styles, so each has a pressed state.
// The accent colour appears only here and on other controls, never on plain content.

/// The screen's one main button: solid and full width.
struct MainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.body, weight: .semibold)
            .multilineTextAlignment(.center)
            .foregroundStyle(isEnabled ? Color.onAccent : .inkSecondary)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .frame(maxWidth: .infinity, minHeight: Layout.mainButtonHeight)
            .background(Self.fill(isPressed: configuration.isPressed, isEnabled: isEnabled),
                        in: .rect(cornerRadius: Layout.cornerRadius))
            .contentShape(.rect(cornerRadius: Layout.cornerRadius))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    static func fill(isPressed: Bool, isEnabled: Bool) -> Color {
        guard isEnabled else { return .controlDisabled }
        return isPressed ? .accentPressed : .accent
    }
}

/// Every other action: accent-coloured text that tints while pressed.
struct QuietButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.body, weight: .semibold)
            .foregroundStyle(isEnabled ? Color.accent : .inkSecondary)
            .padding(.horizontal, Spacing.m)
            .frame(minWidth: Layout.minTapHeight, minHeight: Layout.minTapHeight)
            .background(configuration.isPressed ? Color.surfacePressed : .clear,
                        in: .rect(cornerRadius: Layout.cornerRadius))
            .contentShape(.rect(cornerRadius: Layout.cornerRadius))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A whole card that can be tapped, such as a board in the list.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .card(fill: configuration.isPressed ? .surfacePressed : .cardBackground)
            .contentShape(.rect(cornerRadius: Layout.cornerRadius))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A tappable row inside a card. Tints itself while pressed.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: Layout.minTapHeight, alignment: .leading)
            .padding(.horizontal, Spacing.s)
            .background(configuration.isPressed ? Color.surfacePressed : .clear,
                        in: .rect(cornerRadius: Layout.cornerRadius))
            .contentShape(.rect(cornerRadius: Layout.cornerRadius))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == RowButtonStyle {
    static var row: Self { Self() }
}

extension ButtonStyle where Self == MainButtonStyle {
    static var main: Self { Self() }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: Self { Self() }
}

extension ButtonStyle where Self == CardButtonStyle {
    static var card: Self { Self() }
}
