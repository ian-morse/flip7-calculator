import CoreGraphics
import Foundation

/// A card found in a photo.
public struct RecognizedCard: Identifiable, Sendable {
    public let id = UUID()
    public var card: Card
    /// 0 to 1. Below `CardRecognizer.reviewThreshold` the app asks the player to check it.
    public var confidence: Double
    /// Roughly the middle of the card's text, in photo pixels.
    public var position: CGPoint
}

/// Works out which cards a set of text fragments came from. No image access, so it is easy to test.
struct CardInterpreter {
    let deck: Deck
    /// Solid orange or red patches, each holding one or more modifier cards.
    var modifierAreas: [CGRect] = []
    /// The symbol in front of a modifier's 2, judged by its shape where text recognition can't be trusted.
    var symbolShapes: [(position: CGPoint, op: Operator)] = []

    struct Interpretation {
        var cards: [RecognizedCard] = []
        /// Modifier cards we can see but couldn't read.
        var unreadable: [CGPoint] = []
        /// Big numerals with no word found beneath them: worth a closer look.
        var unconfirmedNumerals: [TextFragment] = []
        /// Original deck numerals read as a 2 on a modifier, whose + or × is worth checking by shape.
        var plusOrTimesNumerals: [TextFragment] = []
    }

    func interpret(_ fragments: [TextFragment]) -> Interpretation {
        var result = Interpretation()
        let numbers = numberCards(in: fragments)
        let modifiers = modifierCards(in: fragments, labels: numbers.map(\.label))
        let modifierPoints = modifiers.cards.map(\.position) + modifiers.unreadable
        // A numeral on top of a modifier is that modifier read without its symbol.
        let orphans = orphanNumerals(in: fragments, labels: numbers.map(\.label)).filter { orphan in
            !modifierPoints.contains { $0.distance(to: orphan.fragment.center) < orphan.fragment.height }
        }

        result.unconfirmedNumerals = orphans.map(\.fragment)
        result.cards = numbers.map(\.card)
            + orphans.map { RecognizedCard(card: .number($0.value), confidence: 0.4, position: $0.fragment.center) }
            + modifiers.cards
        result.unreadable = modifiers.unreadable
        result.plusOrTimesNumerals = modifiers.plusOrTimes
        return result
    }

    /// How much card text was understood, used to tell which way the cards are facing.
    func legibility(of fragments: [TextFragment]) -> Int {
        fragments.filter { numberCard(for: $0.text) != nil || smallPrintReading($0.text) != nil }.count
    }

    // MARK: Number cards

    /// The word is printed plainly and reads far better than the ornate numeral, so it decides the card.
    private var words: [(word: String, card: Card)] {
        let plain = [
            "ZERO", "ONE", "TWO", "THREE", "FOUR", "FIVE", "SIX", "SEVEN",
            "EIGHT", "NINE", "TEN", "ELEVEN", "TWELVE", "THIRTEEN",
        ]
        switch deck {
        case .original:
            return plain.prefix(13).enumerated().map { ($1, .number($0)) }
        case .vengeance:
            return plain.enumerated().dropFirst().map { ($1, .number($0)) }
                + [("ZERO", .theZero), ("THEZERO", .theZero), ("UNLUCKY", .unlucky7), ("LUCKY", .lucky13)]
        }
    }

    /// Other words printed on the cards that a misread could turn into a number ("YOUR" and "FOUR").
    private static let otherWords = [
        "YOUR", "LUCK", "FLIP", "MORE", "JUST", "ANY", "THE", "SUM", "CARD", "CARDS", "GAMES", "PRESS",
        "PLAY", "PLAYER", "FREEZE", "SECOND", "CHANCE", "STEAL", "SWAP", "DISCARD", "ACTION", "INSTANT",
        "NUMBER", "ONCE", "OTHER", "THIS", "UNTIL", "NEEDED", "SAVE", "FORCE", "OVER",
    ]

    func numberCard(for text: String) -> (card: Card, confidence: Double)? {
        let letters = text.uppercased()
            .replacingOccurrences(of: "0", with: "O")
            .replacingOccurrences(of: "1", with: "I")
            .filter { $0.isLetter }
        guard letters.count >= 3 else { return nil }

        let matches = words
            .map { (card: $0.card, length: $0.word.count, distance: letters.editDistance(to: $0.word)) }
            .sorted { $0.distance < $1.distance }
        guard let best = matches.first else { return nil }
        let allowance = switch best.length {
        case ...3: 0
        case 4...5: 1
        case 6...7: 2
        default: 3
        }
        guard best.distance <= allowance else { return nil }
        if best.distance == 0 { return (best.card, 1) }

        let rival = matches.dropFirst().first { $0.card != best.card }?.distance ?? .max
        let other = Self.otherWords.map { letters.editDistance(to: $0) }.min() ?? .max
        guard other > best.distance else { return nil }
        return (best.card, rival > best.distance ? 0.8 : 0.4)
    }

    private func numberCards(in fragments: [TextFragment]) -> [(card: RecognizedCard, label: TextFragment)] {
        let flips = fragments.filter {
            let letters = $0.text.uppercased().filter(\.isLetter)
            return letters.count >= 3 && letters.count <= 5 && letters.editDistance(to: "FLIP") <= 1
        }
        let candidates = fragments.compactMap { label -> (card: RecognizedCard, label: TextFragment)? in
            guard let match = numberCard(for: label.text) else { return nil }
            // "FLIP THREE" and "FLIP FOUR" are action cards, not a 3 or a 4.
            let isActionCard = flips.contains { flip in
                let offset = label.offset(to: flip.center)
                return abs(offset.x) < 4 * label.height && offset.y < 0 && offset.y > -4 * label.height
            }
            guard !isActionCard else { return nil }
            return (RecognizedCard(card: match.card, confidence: match.confidence, position: label.center), label)
        }
        // The same card is often read in several passes. Keep its best reading.
        var kept: [(card: RecognizedCard, label: TextFragment)] = []
        for candidate in candidates.sorted(by: { $0.card.confidence > $1.card.confidence }) {
            let isRepeat = kept.contains {
                $0.label.center.distance(to: candidate.label.center) < 4 * max($0.label.height, candidate.label.height)
            }
            if !isRepeat { kept.append(candidate) }
        }
        return kept
    }

    private func orphanNumerals(
        in fragments: [TextFragment], labels: [TextFragment]
    ) -> [(fragment: TextFragment, value: Int)] {
        let typicalLabel = labels.map(\.height).sorted().dropFirst(labels.count / 2).first
        var kept: [(fragment: TextFragment, value: Int)] = []
        for fragment in fragments {
            let text = fragment.text.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            guard let value = Int(text), deck.numberCards.contains(.number(value)), String(value) == text else { continue }
            if let typicalLabel {
                guard fragment.height > 3 * typicalLabel, fragment.height < 12 * typicalLabel else { continue }
            }
            guard !isOnModifierCard(fragment) else { continue }
            let hasLabel = labels.contains {
                let offset = fragment.offset(to: $0.center)
                return abs(offset.x) < fragment.height && abs(offset.y) < 1.4 * fragment.height
            }
            let isRepeat = kept.contains { $0.fragment.center.distance(to: fragment.center) < fragment.height }
            if !hasLabel && !isRepeat { kept.append((fragment, value)) }
        }
        return kept
    }

    // MARK: Modifier cards

    enum Operator: Hashable { case add, subtract, multiply, divide }

    struct ModifierReading: Equatable {
        var value: Int?
        var op: Operator?
        var weight: Double
    }

    /// Reads a modifier's big numeral, such as "+4" or "÷2". The symbols are often misread, so odd ones are tolerated.
    func numeralReading(_ text: String) -> ModifierReading? {
        let compact = text.filter { !$0.isWhitespace && !"().,'\"".contains($0) }
            .replacingOccurrences(of: "O", with: "0")
        guard (1...4).contains(compact.count) else { return nil }
        // Upside-down cards can still be read: "-6" becomes "9-" and "-10" becomes "OL-".
        if let last = compact.last, "-–—".contains(last) {
            let flipped: [String: Int] = ["9": 6, "6": 6, "8": 8, "0L": 10, "01": 10]
            return flipped[String(compact.dropLast())].map { ModifierReading(value: $0, op: .subtract, weight: 1) }
        }
        let value: Int
        let symbol: String
        if compact.hasSuffix("10") {
            (value, symbol) = (10, String(compact.dropLast(2)))
        } else if let last = compact.last, let digit = Int(String(last)), [2, 4, 6, 8].contains(digit) {
            (value, symbol) = (digit, String(compact.dropLast()))
        } else {
            return nil
        }
        guard symbol.count <= 1, symbol != "1" else { return nil }
        return ModifierReading(value: value, op: op(for: symbol, value: value), weight: symbol.isEmpty ? 0.75 : 1.5)
    }

    /// Whether every reading in a single card's patch already agrees, so that more zooming in has nothing to settle.
    ///
    /// A 2 is never settled: "x2", "+2", "÷2" and "-2" are confused with each other, so it always gets every look.
    func isSettled(_ area: CGRect, by fragments: [TextFragment]) -> Bool {
        let inside = fragments.filter { area.contains($0.center) }
        let numerals = inside.compactMap { numeralReading($0.text)?.value }
        let smallPrint = inside.compactMap { smallPrintReading($0.text)?.value }
        // The numeral and the small print must back each other up, each read more than once.
        guard numerals.count >= 2, smallPrint.count >= 2, let value = numerals.first, value != 2 else { return false }
        return (numerals + smallPrint).allSatisfy { $0 == value }
    }

    /// Reads the small print, "+4 THE SUM OF YOUR NUMBER CARDS".
    func smallPrintReading(_ text: String) -> ModifierReading? {
        let tokens = text.uppercased().split(separator: " ").map(String.init)
        let hits = ["SUM", "YOUR", "NUMBER"].filter { word in
            tokens.contains { $0.editDistance(to: word) <= (word.count > 4 ? 2 : word.count > 3 ? 1 : 0) }
        }
        guard hits.count >= 2 || hits.contains("NUMBER") else { return nil }
        var reading = ModifierReading(value: nil, op: nil, weight: 1)
        guard let first = tokens.first else { return reading }
        let digits = first.replacingOccurrences(of: "O", with: "0")
        if digits.hasSuffix("10") {
            reading.value = 10
        } else if digits.count <= 2, let last = digits.last, let digit = Int(String(last)), [2, 4, 6, 8].contains(digit) {
            reading.value = digit
        }
        if let value = reading.value {
            let symbol = String(digits.dropLast(value == 10 ? 2 : 1))
            reading.op = op(for: symbol, value: value)
            // A tiny ÷ easily loses its dots, so "-2" here is weak evidence.
            if deck == .vengeance, value == 2, reading.op == .subtract { reading.weight = 0.5 }
        }
        return reading
    }

    /// Only a 2 is ever in doubt: every other value has a single possible symbol in each deck.
    private func op(for symbol: String, value: Int) -> Operator? {
        switch deck {
        case .original:
            guard value == 2 else { return .add }
            if "+tT†".contains(symbol), !symbol.isEmpty { return .add }
            if ["X", "x", "×", "х", "Х", "K", "8"].contains(symbol) { return .multiply }
            return nil
        case .vengeance:
            guard value == 2 else { return .subtract }
            if ["-", "–", "—", "=", "_", "~"].contains(symbol) { return .subtract }
            return symbol.isEmpty ? nil : .divide
        }
    }

    /// Whether this could be a modifier's big numeral: inside a coloured patch that is large enough to be its card.
    private func isOnModifierCard(_ fragment: TextFragment) -> Bool {
        modifierAreas.contains { area in
            let size = min(area.width, area.height)
            return area.contains(fragment.center) && size > 1.5 * fragment.height && size < 14 * fragment.height
        }
    }

    private struct ModifierCluster {
        var center: CGPoint
        var radius: CGFloat
        var readings: [ModifierReading]
    }

    private func modifierCards(
        in fragments: [TextFragment], labels: [TextFragment]
    ) -> (cards: [RecognizedCard], unreadable: [CGPoint], plusOrTimes: [TextFragment]) {
        var clusters: [ModifierCluster] = []
        var plusOrTimes: [TextFragment] = []
        func add(_ reading: ModifierReading, at point: CGPoint, radius: CGFloat) {
            if let i = clusters.indices.filter({ clusters[$0].center.distance(to: point) < clusters[$0].radius })
                .min(by: { clusters[$0].center.distance(to: point) < clusters[$1].center.distance(to: point) }) {
                clusters[i].readings.append(reading)
            } else {
                clusters.append(ModifierCluster(center: point, radius: radius, readings: [reading]))
            }
        }

        // Numerals first: each sits in the middle of its card, so it makes a good anchor.
        for fragment in fragments where isOnModifierCard(fragment) {
            // A numeral with its word right underneath belongs to a number card.
            let isNumberCard = labels.contains {
                let offset = fragment.offset(to: $0.center)
                return abs(offset.x) < 0.8 * fragment.height && abs(offset.y) < 1.2 * fragment.height
            }
            if !isNumberCard, let reading = numeralReading(fragment.text) {
                add(reading, at: fragment.center, radius: 1.05 * fragment.height)
                if deck == .original, reading.value == 2 { plusOrTimes.append(fragment) }
            }
        }
        for fragment in fragments {
            if let reading = smallPrintReading(fragment.text) {
                add(reading, at: fragment.center, radius: 1.2 * fragment.width)
            }
        }

        var cards: [RecognizedCard] = []
        var unreadable: [CGPoint] = []
        for cluster in clusters {
            let shapes = symbolShapes.filter { $0.position.distance(to: cluster.center) < cluster.radius }.map(\.op)
            if let (card, confidence) = resolve(cluster.readings, shapes: shapes) {
                cards.append(RecognizedCard(card: card, confidence: confidence, position: cluster.center))
            } else {
                unreadable.append(cluster.center)
            }
        }
        // A deck has one of each modifier, so the same one twice is two readings of one card.
        var best: [Card: RecognizedCard] = [:]
        for card in cards where card.confidence > best[card.card]?.confidence ?? 0 { best[card.card] = card }
        cards = Array(best.values)

        // A lone scrap of small print next to a card we did read belongs to that card.
        unreadable.removeAll { point in
            clusters.contains { $0.center != point && $0.center.distance(to: point) < 1.5 * $0.radius }
        }
        return (cards, unreadable, plusOrTimes)
    }

    private func resolve(_ readings: [ModifierReading], shapes: [Operator] = []) -> (Card, Double)? {
        func tally<Key: Hashable>(_ key: (ModifierReading) -> Key?) -> (winner: Key, share: Double)? {
            var votes: [Key: Double] = [:]
            for reading in readings { if let k = key(reading) { votes[k, default: 0] += reading.weight } }
            guard let best = votes.max(by: { $0.value < $1.value }) else { return nil }
            return (best.key, best.value / votes.values.reduce(0, +))
        }
        guard let value = tally(\.value) else { return nil }
        let text = tally { $0.value == value.winner ? $0.op : nil }
        var op = text?.winner
        var opShare = text?.share ?? 0.4
        // Text recognition often reads the × of "x2" as "+", so a clear shape outvotes it. Where the two
        // disagree the player is asked to check, until real photos show the shape can be trusted alone.
        if value.winner == 2, let shape = Self.majority(shapes), shape.share >= 0.75 {
            opShare = shape.share * (shape.winner == op ? 1 : 0.65)
            op = shape.winner
        }
        let confidence = value.share * opShare
        switch op ?? (deck == .original ? .add : .subtract) {
        case .add: return (.plus(value.winner), confidence)
        case .subtract: return (.minus(value.winner), confidence)
        case .multiply: return (.times2, confidence)
        case .divide: return (.half, confidence)
        }
    }

    private static func majority(_ ops: [Operator]) -> (winner: Operator, share: Double)? {
        let counts = Dictionary(grouping: ops, by: { $0 }).mapValues(\.count)
        guard let best = counts.max(by: { $0.value < $1.value }) else { return nil }
        return (best.key, Double(best.value) / Double(ops.count))
    }
}
