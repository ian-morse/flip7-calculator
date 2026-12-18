import Testing
@testable import CardTallyCore

@Suite struct ScoreStepsTests {
    @Test func showsTheWorking() {
        #expect(ScoreBreakdown.steps(for: [.number(2), .number(4), .times2, .number(11), .number(12)], deck: .original)
            == ["2 + 4 + 11 + 12 = 29", "29 × 2 = 58"])
        #expect(ScoreBreakdown.steps(for: [.number(5), .half, .minus(4)], deck: .vengeance)
            == ["5 ÷ 2 = 2 (rounded down)", "2 − 4 = 0 (can't go below 0)"])
        #expect(ScoreBreakdown.steps(for: [.theZero, .number(5)], deck: .vengeance) == ["The Zero: cards score 0"])
        #expect(ScoreBreakdown.steps(for: (0...6).map(Card.number), deck: .original).last == "Seven card bonus: 21 + 15 = 36")
    }

    /// The working shown to players must always end on the score that is saved.
    @Test func lastStepMatchesTheTotal() {
        for deck in Deck.allCases {
            for _ in 0..<500 {
                let cards = Array(deck.cards.shuffled().prefix(Int.random(in: 2...10)))
                guard let last = ScoreBreakdown.steps(for: cards, deck: deck).last else { continue }
                let total = ScoreCalculator.score(cards, deck: deck).total
                let shown = last.contains("cards score 0") ? "0" : last.components(separatedBy: " = ").last!
                #expect(shown.hasPrefix("\(total)"), "\(cards.map(\.label)): \(last)")
            }
        }
    }
}
