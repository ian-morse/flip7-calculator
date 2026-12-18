import CardTallyCore
import Foundation

/// A score being worked on, before it is saved.
struct ScoreDraft: Equatable {
    struct DraftCard: Identifiable, Equatable {
        let id = UUID()
        var card: Card
        /// The photo was hard to read here, so the player should confirm it.
        var needsCheck = false
        /// Added by hand to stand in for a modifier the photo couldn't read.
        var settlesUnreadable = false
    }

    var cards: [DraftCard] = []
    var isBusted = false
    var manualPoints: Int?
    /// Modifier cards seen in the photo but not read.
    var unreadableCount = 0

    init(entry: ScoreEntry? = nil) {
        guard let entry else { return }
        cards = entry.cards.map { DraftCard(card: $0) }
        isBusted = entry.isBusted
        manualPoints = entry.manualPoints
    }

    var plainCards: [Card] { cards.map(\.card) }
    var isEmpty: Bool { cards.isEmpty && !isBusted && manualPoints == nil }

    func entry(for playerID: UUID) -> ScoreEntry {
        ScoreEntry(playerID: playerID, cards: plainCards, isBusted: isBusted, manualPoints: manualPoints)
    }

    /// A new photo replaces whatever was there.
    mutating func apply(_ result: CardRecognizer.Result) {
        cards = result.cards.map {
            DraftCard(card: $0.card, needsCheck: $0.confidence < CardRecognizer.reviewThreshold)
        }
        unreadableCount = result.unreadableCount
        isBusted = false
        manualPoints = nil
    }

    mutating func add(_ card: Card) {
        var item = DraftCard(card: card)
        // Adding a missing modifier by hand settles one unread card.
        if !card.isNumber && unreadableCount > 0 {
            unreadableCount -= 1
            item.settlesUnreadable = true
        }
        cards.append(item)
        isBusted = false
        manualPoints = nil
    }

    /// Takes out the most recently added copy of a card.
    mutating func removeOne(_ card: Card) {
        guard let item = cards.last(where: { $0.card == card }) else { return }
        remove(item.id)
    }

    mutating func replace(_ id: UUID, with card: Card) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        cards[index].card = card
        cards[index].needsCheck = false
    }

    mutating func remove(_ id: UUID) {
        // Taking back a stand-in brings back the warning about the card that couldn't be read.
        if cards.contains(where: { $0.id == id && $0.settlesUnreadable }) { unreadableCount += 1 }
        cards.removeAll { $0.id == id }
    }
}
