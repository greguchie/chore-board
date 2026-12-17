import SwiftUI
import Testing
import UIKit
@testable import ChoreBoard

/// Guards the design rules that are easy to break by changing one value.
@MainActor
struct DesignSystemTests {
    @Test func thereAreThreeTextSizesAndNoneIsSmallerThan16() {
        #expect(TextStyle.allCases.map(\.size) == [48, 20, 16])
    }

    @Test func spacingIsOnThe4ptGrid() {
        let values = [Spacing.xs, Spacing.s, Spacing.m, Spacing.l, Spacing.xl, Spacing.xxl,
                      Layout.cornerRadius, Layout.mainButtonHeight, Layout.minTapHeight]
        for value in values {
            #expect(value.truncatingRemainder(dividingBy: 4) == 0)
        }
    }

    @Test func mainButtonLooksDifferentInEachState() {
        let normal = MainButtonStyle.fill(isPressed: false, isEnabled: true)
        let pressed = MainButtonStyle.fill(isPressed: true, isEnabled: true)
        let disabled = MainButtonStyle.fill(isPressed: false, isEnabled: false)
        #expect(Set([normal, pressed, disabled]).count == 3)
    }

    /// WCAG AA: 4.5:1 for text, 3:1 for the outline of a field.
    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func coloursAreReadable(in style: UIUserInterfaceStyle) {
        let text: [(String, UIColor, UIColor)] = [
            ("ink on screen", .ink, .screenBackground),
            ("ink on card", .ink, .cardBackground),
            ("ink on pressed card", .ink, .surfacePressed),
            ("secondary on screen", .inkSecondary, .screenBackground),
            ("secondary on card", .inkSecondary, .cardBackground),
            ("secondary on pressed card", .inkSecondary, .surfacePressed),
            ("accent on screen", .accent, .screenBackground),
            ("accent on card", .accent, .cardBackground),
            ("accent on pressed surface", .accent, .surfacePressed),
            ("main button", .onAccent, .accent),
            ("pressed main button", .onAccent, .accentPressed),
            ("error on card", .danger, .cardBackground),
            ("error on screen", .danger, .screenBackground),
            ("disabled main button", .inkSecondary, .controlDisabled),
        ]
        for (name, foreground, background) in text {
            let ratio = contrast(foreground, background, style)
            #expect(ratio >= 4.5, "\(name): \(ratio)")
        }
        #expect(contrast(.fieldBorder, .cardBackground, style) >= 3)
    }

    private func contrast(_ a: UIColor, _ b: UIColor, _ style: UIUserInterfaceStyle) -> Double {
        let values = [luminance(a, style), luminance(b, style)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }

    private func luminance(_ color: UIColor, _ style: UIUserInterfaceStyle) -> Double {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            .getRed(&r, green: &g, blue: &b, alpha: &a)
        let linear = [r, g, b].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}
