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
