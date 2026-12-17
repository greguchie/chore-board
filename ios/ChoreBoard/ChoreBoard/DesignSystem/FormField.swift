import SwiftUI

/// A labelled text field with its error underneath.
struct FormField: View {
    let label: String
    var prompt: String = ""
    @Binding var text: String
    var error: String?
    /// More than 1 lets the field grow with its text.
    var minLines: Int = 1

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(label)
                .textStyle(.body, weight: .semibold)
                .accessibilityHidden(true)   // the field itself is announced with this label
            TextField(label, text: $text, prompt: Text(prompt).foregroundStyle(Color.inkSecondary),
                      axis: minLines > 1 ? .vertical : .horizontal)
                .lineLimit(minLines > 1 ? minLines...6 : 1...1)
                .textStyle(.body)
                .padding(Spacing.m)
                .frame(minHeight: Layout.minTapHeight)
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.cornerRadius)
                        .strokeBorder(error == nil ? Color.fieldBorder : .danger)
                }
            if let error {
                FieldErrorText(message: error)
            }
        }
    }
}
