import Foundation

/// The score for one set of cards, with each step kept so the app can show its working.
public struct ScoreBreakdown: Equatable, Sendable {
    /// Something that can't happen in a legal, unbusted hand: either a bust or a misread photo.
    public enum Issue: Equatable, Sendable {
        case duplicateNumber(Int)
        case duplicateModifier(Card)
        case tooManyNumbers(Int)
        case wrongDeck(Card)
    }

    public var numberSum = 0
    /// The number sum after x2 or ÷2.
    public var scaledSum = 0
    /// Total of the + or - cards.
    public var modifierSum = 0
    public var flip7Bonus = 0
    /// The Vengeance Zero card wiped out everything except the bonus.
    public var isZeroed = false
    public var total = 0
    public var issues: [Issue] = []

    public var isFlip7: Bool { flip7Bonus > 0 }
    public var needsReview: Bool { !issues.isEmpty }
}

public enum ScoreCalculator {
    public static let flip7Count = 7
    public static let flip7Bonus = 15

    public static func score(_ cards: [Card], deck: Deck) -> ScoreBreakdown {
        var result = ScoreBreakdown()
        let numbers = cards.filter(\.isNumber)

        result.issues = issues(in: cards, numbers: numbers, deck: deck)
        result.numberSum = numbers.compactMap(\.faceValue).reduce(0, +)

        // Multiply or divide the number cards first, then apply the + and - cards.
        result.scaledSum = result.numberSum
        for card in cards {
            switch card {
            case .times2: result.scaledSum *= 2
            case .half: result.scaledSum /= 2
            case .plus(let value): result.modifierSum += value
            case .minus(let value): result.modifierSum -= value
            case .number, .theZero, .unlucky7, .lucky13: break
            }
        }

        result.isZeroed = cards.contains(.theZero)
        result.flip7Bonus = numbers.count >= flip7Count ? flip7Bonus : 0

        let beforeBonus = result.isZeroed ? 0 : max(0, result.scaledSum + result.modifierSum)
        result.total = beforeBonus + result.flip7Bonus
        return result
    }

    private static func issues(in cards: [Card], numbers: [Card], deck: Deck) -> [ScoreBreakdown.Issue] {
        var issues: [ScoreBreakdown.Issue] = []

        let allowed = Set(deck.cards)
        for card in Set(cards).subtracting(allowed).sorted(by: { $0.label < $1.label }) {
            issues.append(.wrongDeck(card))
        }

        let counts = Dictionary(grouping: numbers.compactMap(\.faceValue), by: { $0 }).mapValues(\.count)
        for (value, count) in counts.sorted(by: { $0.key < $1.key }) {
            let limit = value == 13 && numbers.contains(.lucky13) ? 2 : 1
            if count > limit { issues.append(.duplicateNumber(value)) }
        }

        // There is only one of each modifier in a deck.
        for card in deck.modifierCards where cards.filter({ $0 == card }).count > 1 {
            issues.append(.duplicateModifier(card))
        }

        if numbers.count > flip7Count { issues.append(.tooManyNumbers(numbers.count)) }
        return issues
    }
}
