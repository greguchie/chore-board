import SwiftUI

/// The app's only three text sizes. A screen leads with one `number`:
/// the figure that matters most there.
nonisolated enum TextStyle: CaseIterable {
    case number, title, body

    var size: CGFloat {
        switch self {
        case .number: 48
        case .title: 20
        case .body: 16
        }
    }

    var weight: Font.Weight {
        switch self {
        case .number: .bold
        case .title: .semibold
        case .body: .regular
        }
    }

    /// The system style whose Dynamic Type curve this size follows.
    var scalesLike: Font.TextStyle {
        switch self {
        case .number: .largeTitle
        case .title: .title3
        case .body: .body
        }
    }
}

extension View {
    /// Sets one of the three text sizes. It still grows with the user's text size setting.
    func textStyle(_ style: TextStyle, weight: Font.Weight? = nil) -> some View {
        modifier(TextStyleModifier(style: style, weight: weight ?? style.weight))
    }
}

private struct TextStyleModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(style: TextStyle, weight: Font.Weight) {
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.scalesLike)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}
