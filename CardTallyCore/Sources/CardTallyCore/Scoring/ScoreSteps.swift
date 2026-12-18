import Foundation

extension ScoreBreakdown {
    /// The sum one step at a time, such as "2 + 4 + 11 + 12 = 29" then "29 × 2 = 58".
    public static func steps(for cards: [Card], deck: Deck) -> [String] {
        let score = ScoreCalculator.score(cards, deck: deck)
        let numbers = cards.compactMap(\.faceValue)
        var steps: [String] = []

        if score.isZeroed {
            steps.append("The Zero: cards score 0")
        } else {
            if numbers.count > 1 {
                steps.append(numbers.map(String.init).joined(separator: " + ") + " = \(score.numberSum)")
            }
            var running = score.numberSum
            for card in cards {
                if card == .times2 {
                    steps.append("\(running) × 2 = \(running * 2)")
                    running *= 2
                } else if card == .half {
                    let roundedDown = running % 2 != 0 ? " (rounded down)" : ""
                    steps.append("\(running) ÷ 2 = \(running / 2)\(roundedDown)")
                    running /= 2
                }
            }
            for card in cards {
                if case .plus(let value) = card {
                    steps.append("\(running) + \(value) = \(running + value)")
                    running += value
                } else if case .minus(let value) = card {
                    let floored = running < value ? " (can't go below 0)" : ""
                    steps.append("\(running) − \(value) = \(max(0, running - value))\(floored)")
                    running = max(0, running - value)
                }
            }
        }
        if score.isFlip7 {
            steps.append("Seven card bonus: \(score.total - score.flip7Bonus) + \(score.flip7Bonus) = \(score.total)")
        }
        return steps
    }
}
