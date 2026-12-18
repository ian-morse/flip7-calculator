import Foundation

/// Which edition of the game is being played. Decides the cards and the scoring order.
public enum Deck: String, Codable, CaseIterable, Sendable {
    case original
    case vengeance
}

/// A card that affects a player's score. Action cards never score, so they are not modelled.
public enum Card: Hashable, Sendable {
    /// A plain number card. `number(0)` is the original deck's harmless zero.
    case number(Int)
    /// Vengeance: the round scores nothing unless the player flips seven.
    case theZero
    /// Vengeance: worth 7.
    case unlucky7
    /// Vengeance: worth 13, and allows one other 13 alongside it.
    case lucky13
    case plus(Int)
    case times2
    case minus(Int)
    case half

    /// The points printed on a number card, or nil for a modifier.
    public var faceValue: Int? {
        switch self {
        case .number(let value): value
        case .theZero: 0
        case .unlucky7: 7
        case .lucky13: 13
        case .plus, .times2, .minus, .half: nil
        }
    }

    public var isNumber: Bool { faceValue != nil }

    /// Short text as it appears on the card, also used as the saved form.
    public var label: String {
        switch self {
        case .number(let value): "\(value)"
        case .theZero: "Zero"
        case .unlucky7: "Unlucky 7"
        case .lucky13: "Lucky 13"
        case .plus(let value): "+\(value)"
        case .times2: "x2"
        case .minus(let value): "-\(value)"
        case .half: "÷2"
        }
    }
}

extension Deck {
    public var numberCards: [Card] {
        switch self {
        case .original: (0...12).map(Card.number)
        case .vengeance: (1...13).map(Card.number) + [.theZero, .unlucky7, .lucky13]
        }
    }

    public var modifierCards: [Card] {
        let values = [2, 4, 6, 8, 10]
        return switch self {
        case .original: values.map(Card.plus) + [.times2]
        case .vengeance: values.map(Card.minus) + [.half]
        }
    }

    public var cards: [Card] { numberCards + modifierCards }
}

extension Card: Codable {
    private static let byLabel: [String: Card] = Dictionary(
        Deck.allCases.flatMap(\.cards).map { ($0.label, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    public init?(label: String) {
        guard let card = Self.byLabel[label] else { return nil }
        self = card
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let label = try container.decode(String.self)
        guard let card = Card(label: label) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown card \(label)")
        }
        self = card
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(label)
    }
}
