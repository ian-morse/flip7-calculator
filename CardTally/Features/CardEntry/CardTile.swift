import CardTallyCore
import SwiftUI

struct CardTile: View {
    let card: Card
    var needsCheck = false
    @ScaledMetric private var height: CGFloat = 84

    var body: some View {
        VStack(spacing: 0) {
            Text(card.symbol)
                .font(.system(.title, design: .rounded, weight: .heavy))
            if let caption = card.caption {
                Text(caption).font(.caption.bold())
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(Color.cardInk)
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: height)
        .background(card.tileColor, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    needsCheck ? Color.red : Color.cardInk.opacity(0.35),
                    style: StrokeStyle(lineWidth: needsCheck ? 3 : 1, dash: needsCheck ? [7, 4] : [])
                )
        }
        .overlay(alignment: .topTrailing) {
            if needsCheck {
                Image(systemName: "questionmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white, .red)
                    .offset(x: 6, y: -6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(needsCheck ? "\(card.spokenName), please check" : card.spokenName)
    }
}
