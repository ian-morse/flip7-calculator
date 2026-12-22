import CoreGraphics
import Foundation
import ImageIO

/// Finds the scoring cards in a photo, entirely on the device.
public struct CardRecognizer: Sendable {
    public struct Result: Sendable {
        /// Number cards first, then modifiers, each in reading order.
        public var cards: [RecognizedCard]
        /// How many modifier cards were seen but couldn't be read.
        public var unreadableCount: Int

        public var needsReview: Bool {
            unreadableCount > 0 || cards.contains { $0.confidence < CardRecognizer.reviewThreshold }
        }
    }

    public static let reviewThreshold = 0.7

    public let deck: Deck

    public init(deck: Deck) { self.deck = deck }

    /// `image` must already be the right way up; see `ImageTools.uprightImage(from:)`.
    public func recognize(_ image: CGImage) throws -> Result {
        let modifierAreas = ModifierColorMap(image)?.regions() ?? []
        var interpreter = CardInterpreter(deck: deck, modifierAreas: modifierAreas)

        // Cards can face any way on the table, so read the photo in all four directions
        // and remember which one most of them face for the closer looks below.
        let orientations = [CGImagePropertyOrientation.up, .right, .down, .left]
        let views = try TextReader.readAll(image, orientations.map { .init(orientation: $0) })
        var fragments = views.flatMap { $0 }
        var facing = (orientation: CGImagePropertyOrientation.up, legibility: 0)
        for (orientation, read) in zip(orientations, views) {
            let legibility = interpreter.legibility(of: read)
            if legibility > facing.legibility { facing = (orientation, legibility) }
        }

        // Read again in overlapping quarters, which picks up words that were too small in the full photo.
        var firstLooks: [TextReader.Pass] = []
        let size = CGSize(width: CGFloat(image.width) * 0.6, height: CGFloat(image.height) * 0.6)
        for x in [0, CGFloat(image.width) - size.width] {
            for y in [0, CGFloat(image.height) - size.height] {
                let tile = CGRect(origin: CGPoint(x: x, y: y), size: size)
                firstLooks.append(.init(
                    region: tile, treatment: .init(size: max(size.width, size.height)), orientation: facing.orientation
                ))
            }
        }

        // Modifier cards have small print and tricky symbols: zoom in on anything their colour.
        // This is the slowest part, so a card's first looks decide whether it needs the rest.
        var otherLooks: [(region: CGRect, isSingleCard: Bool, passes: [TextReader.Pass])] = []
        for region in modifierAreas {
            let isSingleCard = (0.5...1.35).contains(region.width / region.height)
            var areas = [region.insetBy(dx: -0.05 * region.width, dy: -0.05 * region.height)]
            // A single card: also look at just the middle, where the numeral is.
            if isSingleCard { areas.append(region.insetBy(dx: 0.15 * region.width, dy: 0.2 * region.height)) }
            var others: [TextReader.Pass] = []
            for area in areas {
                for (i, treatment) in TextReader.Treatment.modifierViews.enumerated() {
                    let pass = TextReader.Pass(region: area, treatment: treatment, orientation: facing.orientation)
                    if i == 0 { firstLooks.append(pass) } else { others.append(pass) }
                }
            }
            otherLooks.append((region, isSingleCard, others))
        }
        fragments += try TextReader.readAll(image, firstLooks).flatMap { $0 }
        let undecided = otherLooks.filter { !$0.isSingleCard || !interpreter.isSettled($0.region, by: fragments) }
        fragments += try TextReader.readAll(image, undecided.flatMap(\.passes)).flatMap { $0 }

        // Zoom in on numerals whose word was missed.
        let numerals = interpreter.interpret(fragments).unconfirmedNumerals
        fragments += try TextReader.readAll(image, numerals.map { numeral in
            let side = 3 * numeral.height
            let area = CGRect(x: numeral.center.x - side / 2, y: numeral.center.y - side / 2, width: side, height: side)
            return .init(region: area, orientation: facing.orientation)
        }).flatMap { $0 }

        var found = interpreter.interpret(fragments)

        // "x2" is often read as "+2": look at the shape of the symbol itself.
        interpreter.symbolShapes = found.plusOrTimesNumerals.compactMap { numeral in
            SymbolShape.plusOrTimes(in: image, numeral: numeral).map { (numeral.center, $0) }
        }
        if !interpreter.symbolShapes.isEmpty { found = interpreter.interpret(fragments) }
        return Result(cards: inReadingOrder(found.cards, height: image.height), unreadableCount: found.unreadable.count)
    }

    private func inReadingOrder(_ cards: [RecognizedCard], height: Int) -> [RecognizedCard] {
        let rowHeight = CGFloat(max(height, 1)) / 6
        return cards.sorted { a, b in
            if a.card.isNumber != b.card.isNumber { return a.card.isNumber }
            let rowA = Int(a.position.y / rowHeight), rowB = Int(b.position.y / rowHeight)
            return rowA == rowB ? a.position.x < b.position.x : rowA < rowB
        }
    }
}
