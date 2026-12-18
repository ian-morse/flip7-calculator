import SwiftUI

extension View {
    /// Full-width label for the main button on a screen, with an easy-to-hit size.
    func bigButtonLabel() -> some View {
        font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 40)
    }
}

/// Buttons side by side, or stacked when the names or text size make them too wide.
struct ButtonRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { content }
            VStack { content }
        }
    }
}

/// A list row with something at each end, stacked when the text size makes them too wide to sit side by side.
struct SplitRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                leading
                Spacer()
                trailing
            }
            VStack(alignment: .leading, spacing: 8) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
