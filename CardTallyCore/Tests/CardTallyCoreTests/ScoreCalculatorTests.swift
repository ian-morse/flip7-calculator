import Foundation
import Testing
@testable import CardTallyCore

private func numbers(_ values: Int...) -> [Card] { values.map(Card.number) }

@Suite struct OriginalScoring {
    private func total(_ cards: [Card]) -> Int { ScoreCalculator.score(cards, deck: .original).total }

    @Test func exampleFromTheBrief() {
        #expect(total(numbers(2, 4, 11, 12) + [.times2]) == 58)
    }

    @Test func rulebookExamples() {
        let hand = numbers(3, 11, 5, 7, 10)
        #expect(total(hand) == 36)
        #expect(total(hand + [.times2]) == 72)
        #expect(total(hand + [.plus(10)]) == 46)
        #expect(total(numbers(3, 11, 5, 7, 10, 9, 4)) == 64)
    }

    @Test func doublesOnlyTheNumberCards() {
        #expect(total([.plus(10)] + numbers(5) + [.times2]) == 20)
        #expect(total(numbers(0, 1, 2, 3, 4, 5, 6) + [.times2, .plus(4)]) == 21 * 2 + 4 + 15)
    }

    @Test func zeroCountsTowardsFlip7ButModifiersDoNot() {
        #expect(ScoreCalculator.score(numbers(0, 1, 2, 3, 4, 5, 6), deck: .original).isFlip7)
        #expect(!ScoreCalculator.score(numbers(1, 2, 3, 4, 5, 6) + [.plus(2)], deck: .original).isFlip7)
    }

    @Test func modifiersScoreWithoutNumbers() {
        #expect(total([.plus(8)]) == 8)
        #expect(total([.times2]) == 0)
        #expect(total([]) == 0)
    }

    @Test func impossibleHandsAreFlagged() {
        #expect(ScoreCalculator.score(numbers(7, 7), deck: .original).issues == [.duplicateNumber(7)])
        #expect(ScoreCalculator.score([.plus(4), .plus(4)], deck: .original).issues == [.duplicateModifier(.plus(4))])
        #expect(ScoreCalculator.score([.half], deck: .original).issues == [.wrongDeck(.half)])
        #expect(ScoreCalculator.score(numbers(0, 1, 2, 3, 4, 5, 6, 7), deck: .original).issues == [.tooManyNumbers(8)])
    }
}

@Suite struct VengeanceScoring {
    private func total(_ cards: [Card]) -> Int { ScoreCalculator.score(cards, deck: .vengeance).total }

    @Test func halvesRoundingDownThenSubtracts() {
        #expect(total(numbers(13, 12) + [.half]) == 12)
        #expect(total(numbers(13, 12) + [.minus(4), .half]) == 8)
        // 48 ÷2 -4 +15, the rulebook's worked example.
        #expect(total(numbers(1, 2, 3, 8, 10, 11, 13) + [.half, .minus(4)]) == 35)
    }

    @Test func neverDropsBelowZeroAndKeepsTheBonus() {
        #expect(total(numbers(3) + [.minus(10)]) == 0)
        #expect(total(numbers(1, 2, 3, 4, 5, 6, 7) + [.half, .minus(10), .minus(8)]) == 15)
    }

    @Test func zeroWipesEverythingExceptTheBonus() {
        #expect(total(numbers(12, 13) + [.theZero]) == 0)
        #expect(total(numbers(8, 9, 10, 11, 12, 13) + [.theZero]) == 15)
    }

    @Test func lucky13AllowsExactlyOneOther13() {
        let pair = ScoreCalculator.score([.lucky13, .number(13)], deck: .vengeance)
        #expect(pair.total == 26 && !pair.needsReview)
        #expect(ScoreCalculator.score(numbers(13, 13), deck: .vengeance).needsReview)
        #expect(ScoreCalculator.score([.lucky13] + numbers(13, 13), deck: .vengeance).needsReview)
        #expect(total([.lucky13] + numbers(13, 1, 2, 3, 4, 5)) == 41 + 15)
    }

    @Test func unlucky7ClashesWithAnother7() {
        #expect(total([.unlucky7]) == 7)
        #expect(ScoreCalculator.score([.unlucky7, .number(7)], deck: .vengeance).issues == [.duplicateNumber(7)])
    }
}
