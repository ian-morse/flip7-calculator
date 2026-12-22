import CoreGraphics
import Testing
@testable import CardTallyCore

@Suite struct CardInterpreterTests {
    private let original = CardInterpreter(deck: .original)
    private let vengeance = CardInterpreter(deck: .vengeance)

    private func text(_ string: String, x: CGFloat, y: CGFloat, height: CGFloat = 20, width: CGFloat = 80) -> TextFragment {
        TextFragment(text: string, center: CGPoint(x: x, y: y), width: width, height: height)
    }

    private func cards(_ interpreter: CardInterpreter, _ fragments: [TextFragment]) -> [Card] {
        interpreter.interpret(fragments).cards.map(\.card)
    }

    @Test(arguments: [("PIVE", 5), ("HIRTEEN", 13), ("TWELV", 12), ("EVEN", 7), ("THIEE", 3), ("0NE", 1)])
    func smallMisreadsOfWordsStillMatch(text: String, value: Int) {
        #expect(vengeance.numberCard(for: text)?.card == .number(value))
    }

    @Test(arguments: ["YOUR", "LUCK", "THE", "NUMBER", "PRESS YOUR LUCK", "SCORE ZERO, UNLESS YOU FLIP 7", "JUST ONE"])
    func otherPrintIsNotANumber(text: String) {
        #expect(vengeance.numberCard(for: text) == nil)
    }

    @Test func specialCardsDependOnTheDeck() {
        #expect(original.numberCard(for: "ZERO")?.card == .number(0))
        #expect(vengeance.numberCard(for: "THE ZERO")?.card == .theZero)
        #expect(vengeance.numberCard(for: "LUCKY")?.card == .lucky13)
        #expect(vengeance.numberCard(for: "UNLUCKY")?.card == .unlucky7)
        #expect(original.numberCard(for: "THIRTEEN") == nil)
    }

    @Test func repeatedReadingsCountOnceButRealDuplicatesCountTwice() {
        let readings = [text("ELEVEN", x: 100, y: 200), text("ELEVEN", x: 104, y: 203), text("ELEVEN", x: 400, y: 200)]
        #expect(cards(original, readings) == [.number(11), .number(11)])
    }

    @Test func flipThreeIsAnActionCard() {
        #expect(cards(original, [text("FLIP", x: 100, y: 100), text("THREE", x: 100, y: 140)]).isEmpty)
    }

    @Test func wordBeatsMisreadNumeral() {
        let fragments = [text("12", x: 100, y: 100, height: 140), text("ELEVEN", x: 100, y: 205)]
        #expect(cards(original, fragments) == [.number(11)])
    }

    @Test func numeralWithoutAWordIsKeptButUncertain() throws {
        let found = original.interpret([text("9", x: 100, y: 100, height: 140)])
        #expect(found.unconfirmedNumerals.count == 1)
        let card = try #require(found.cards.first)
        #expect(card.card == .number(9) && card.confidence < CardRecognizer.reviewThreshold)
    }

    @Test func modifierSymbols() {
        #expect(original.numeralReading("*8")?.op == .add)
        #expect(original.numeralReading("82")?.op == .multiply)
        #expect(original.numeralReading("+2")?.op == .add)
        #expect(vengeance.numeralReading("82")?.op == .divide)
        #expect(vengeance.numeralReading("=2")?.op == .subtract)
        #expect(vengeance.numeralReading("9-")?.value == 6)
        #expect(original.numeralReading("12") == nil)
    }

    @Test func smallPrintAloneIdentifiesAModifier() {
        #expect(cards(original, [text("x2 THE SUM OF YOUR NUMBER CARDS", x: 100, y: 100)]) == [.times2])
        let unreadable = original.interpret([text("THE SUM OF YOUR NUMBER CARDS", x: 100, y: 100)])
        #expect(unreadable.cards.isEmpty && unreadable.unreadable.count == 1)
    }

    @Test func redTenOnANumberCardIsNotAModifier() {
        var interpreter = vengeance
        interpreter.modifierAreas = [CGRect(x: 0, y: 0, width: 400, height: 400)]
        let fragments = [text("10", x: 200, y: 150, height: 140), text("TEN", x: 200, y: 255)]
        #expect(cards(interpreter, fragments) == [.number(10)])
    }

    @Test func symbolShapeOverridesAPlusThatIsReallyATimes() throws {
        var interpreter = original
        interpreter.modifierAreas = [CGRect(x: 0, y: 0, width: 400, height: 400)]
        let fragments = [text("+2", x: 200, y: 200, height: 100), text("+2", x: 203, y: 198, height: 100)]
        #expect(interpreter.interpret(fragments).plusOrTimesNumerals.count == 2)
        #expect(cards(interpreter, fragments) == [.plus(2)])

        interpreter.symbolShapes = [(CGPoint(x: 200, y: 200), .multiply), (CGPoint(x: 203, y: 198), .multiply)]
        let card = try #require(interpreter.interpret(fragments).cards.first)
        // Text and shape disagree, so the player is asked to check.
        #expect(card.card == .times2 && card.confidence < CardRecognizer.reviewThreshold)

        interpreter.symbolShapes = [(CGPoint(x: 200, y: 200), .add)]
        let agreed = try #require(interpreter.interpret(fragments).cards.first)
        #expect(agreed.card == .plus(2) && agreed.confidence >= CardRecognizer.reviewThreshold)
    }

    @Test func unclearShapesAreIgnored() {
        var interpreter = original
        interpreter.modifierAreas = [CGRect(x: 0, y: 0, width: 400, height: 400)]
        interpreter.symbolShapes = [(CGPoint(x: 200, y: 200), .multiply), (CGPoint(x: 202, y: 200), .add)]
        #expect(cards(interpreter, [text("+2", x: 200, y: 200, height: 100)]) == [.plus(2)])
    }

    @Test func aModifierIsSettledOnlyWhenEveryReadingAgrees() {
        let area = CGRect(x: 0, y: 0, width: 200, height: 300)
        func readings(_ numerals: [String], _ smallPrint: [String]) -> [TextFragment] {
            numerals.map { text($0, x: 100, y: 100, height: 80) }
                + smallPrint.map { text("\($0) THE SUM OF YOUR NUMBER CARDS", x: 100, y: 250) }
        }
        #expect(original.isSettled(area, by: readings(["+4", "+4"], ["+4", "+4"])))
        #expect(vengeance.isSettled(area, by: readings(["-10", "-10"], ["-10", "-10"])))
        // Not enough readings, or one that disagrees.
        #expect(!original.isSettled(area, by: readings(["+4"], ["+4", "+4"])))
        #expect(!original.isSettled(area, by: readings(["+4", "+4"], ["+4"])))
        #expect(!original.isSettled(area, by: readings(["+4", "+4", "+8"], ["+4", "+4"])))
        #expect(!original.isSettled(area, by: readings(["+4", "+4"], ["+4", "+6"])))
        // The symbol before a 2 is easily misread, even when every reading agrees.
        #expect(!original.isSettled(area, by: readings(["+2", "+2", "+2"], ["+2", "+2"])))
        // Another card's readings don't count.
        #expect(!original.isSettled(area.offsetBy(dx: 500, dy: 0), by: readings(["+4", "+4"], ["+4", "+4"])))
    }
}
