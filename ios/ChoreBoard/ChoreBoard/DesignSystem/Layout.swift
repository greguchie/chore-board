import CoreGraphics

/// Gaps and padding, all on a 4pt grid.
nonisolated enum Spacing {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
}

nonisolated enum Layout {
    /// The same corners on every card, button and field.
    static let cornerRadius: CGFloat = 16
    /// Height of a screen's main button.
    static let mainButtonHeight: CGFloat = 56
    /// Smallest tappable height (Apple's minimum is 44).
    static let minTapHeight: CGFloat = 48
}
