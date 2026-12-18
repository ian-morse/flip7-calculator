import CardTallyCore
import SwiftUI

extension Color {
    static let cardFace = Color(red: 1, green: 0.98, blue: 0.93)
    static let cardInk = Color(red: 0.05, green: 0.17, blue: 0.25)
    static let bonusCard = Color(red: 0.99, green: 0.80, blue: 0.40)
    static let penaltyCard = Color(red: 0.97, green: 0.68, blue: 0.60)
    /// Marks a card that is in the hand. Dark enough to show on every card colour.
    static let selectedCard = Color.green.mix(with: .black, by: 0.4)
}

extension Deck {
    var title: String {
        switch self {
        case .original: "Original"
        case .vengeance: "With a Vengeance"
        }
    }

    var summary: String {
        switch self {
        case .original: "Cards 0 to 12, with bonus cards like +4 and x2."
        case .vengeance: "Cards up to 13, with penalty cards like -4 and ÷2."
        }
    }
}

extension Card {
    var tileColor: Color {
        switch self {
        case .number, .theZero, .unlucky7, .lucky13: .cardFace
        case .plus, .times2: .bonusCard
        case .minus, .half: .penaltyCard
        }
    }

    /// The large text on a tile. Special cards carry their name underneath.
    var symbol: String {
        switch self {
        case .minus(let value): "−\(value)"
        case .times2: "×2"
        default: faceValue.map(String.init) ?? label
        }
    }

    var caption: String? {
        switch self {
        case .theZero: "Zero"
        case .unlucky7: "Unlucky"
        case .lucky13: "Lucky"
        default: nil
        }
    }

    var spokenName: String {
        switch self {
        case .number(let value): "\(value)"
        case .theZero: "The Zero"
        case .unlucky7: "Unlucky 7"
        case .lucky13: "Lucky 13"
        case .plus(let value): "plus \(value)"
        case .minus(let value): "minus \(value)"
        case .times2: "times 2"
        case .half: "divided by 2"
        }
    }
}
