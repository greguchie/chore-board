#if DEBUG
import SwiftUI

/// Everything in the design system on one page, for Xcode previews.
struct DesignSystemPreview: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Flat 4B").textStyle(.title)
                    Text("3").textStyle(.number)
                    Text("tasks left").textStyle(.body)
                }
                Button("Add task") {}.buttonStyle(.main)
                Button("Add task") {}.buttonStyle(.main).disabled(true)
                Button("Invite") {}.buttonStyle(.quiet)
                Button {} label: {
                    HStack {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("Flat 4B").textStyle(.title)
                            Text("Bins overdue since Monday")
                                .textStyle(.body)
                                .foregroundStyle(Color.inkSecondary)
                        }
                        Spacer()
                        Text("3").textStyle(.title)
                    }
                }
                .buttonStyle(.card)
                HStack {
                    Text("Take the bins out").textStyle(.body, weight: .semibold)
                    Spacer()
                    StatusBadge("Overdue")
                }
                .card()
            }
            .padding(Spacing.l)
        }
        .foregroundStyle(Color.ink)
        .background(Color.screenBackground)
    }
}

#Preview("Light") { DesignSystemPreview() }
#Preview("Dark") { DesignSystemPreview().preferredColorScheme(.dark) }
#Preview("Largest text") { DesignSystemPreview().dynamicTypeSize(.accessibility5) }
#endif
