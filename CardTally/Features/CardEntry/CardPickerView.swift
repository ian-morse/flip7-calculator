import CardTallyCore
import SwiftUI

/// Choose cards by hand, either to add several or to correct one.
struct CardPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let deck: Deck
    let title: String
    /// How many of each card are already in the hand, shown while adding.
    var counts: [Card: Int] = [:]
    var closesAfterPick = false
    /// When set, tapping a card that is already in the hand takes it out again.
    var onRemove: ((Card) -> Void)?
    let onPick: (Card) -> Void

    @ScaledMetric private var minimumTileWidth: CGFloat = 64

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if onRemove != nil {
                        Text("Tap a card to add it. Tap it again to take it out.")
                            .foregroundStyle(.secondary)
                    }
                    section("Number cards", deck.numberCards)
                    section(deck == .original ? "Bonus cards" : "Penalty cards", deck.modifierCards)
                }
                .padding()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(closesAfterPick ? "Cancel" : "Done") { dismiss() }
                }
            }
        }
    }

    private func section(_ title: String, _ cards: [Card]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumTileWidth), spacing: 10)], spacing: 10) {
                ForEach(cards, id: \.self) { card in
                    let count = counts[card] ?? 0
                    let isInHand = count > 0 && onRemove != nil
                    Button {
                        if isInHand, let onRemove {
                            onRemove(card)
                        } else {
                            onPick(card)
                        }
                        if closesAfterPick { dismiss() }
                    } label: {
                        CardTile(card: card)
                            .overlay {
                                if isInHand {
                                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color.selectedCard, lineWidth: 4)
                                }
                            }
                            .overlay(alignment: .topTrailing) {
                                if count > 0 { badge(count) }
                            }
                    }
                    .buttonStyle(.plain)
                    .sensoryFeedback(.selection, trigger: count)
                    .accessibilityLabel(card.spokenName)
                    .accessibilityValue(count == 0 ? "" : count == 1 ? "In hand" : "\(count) in hand")
                    .accessibilityHint(isInHand ? "Double tap to take it out" : "")
                    .accessibilityAddTraits(isInHand ? .isSelected : [])
                    .accessibilityIdentifier("pick-\(card.label)")
                }
            }
        }
    }

    /// A tick for a card in the hand, or how many there are if a photo found more than one.
    private func badge(_ count: Int) -> some View {
        Group {
            if count == 1 {
                Image(systemName: "checkmark").font(.caption.weight(.heavy))
            } else {
                Text("\(count)").font(.caption.bold())
            }
        }
        .foregroundStyle(.white)
        .frame(minWidth: 14, minHeight: 14)
        .padding(6)
        .background(Color.selectedCard, in: .circle)
        .offset(x: 6, y: -6)
    }
}
