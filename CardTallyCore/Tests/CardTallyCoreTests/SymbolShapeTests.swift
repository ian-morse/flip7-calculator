import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import CardTallyCore

@Suite struct SymbolShapeTests {
    /// Draws text centred on a modifier-coloured square, turned by `degrees`, and returns the fragment
    /// text recognition would report for it.
    private func render(
        _ text: String, degrees: CGFloat = 0, font: String = "Helvetica-Bold", ink: CGColor, card: CGColor
    ) throws -> (CGImage, TextFragment) {
        let side = 400
        let context = try #require(ImageTools.bitmap(width: side, height: side))
        context.setFillColor(card)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))

        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, 120, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let bounds = CTLineGetImageBounds(line, context)
        let radians = degrees * .pi / 180
        context.translateBy(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
        context.rotate(by: radians)
        context.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, context)

        // The drawing is y-up and turned anticlockwise; the photo is y-down, so the text runs at -radians.
        let fragment = TextFragment(
            text: text, center: CGPoint(x: side / 2, y: side / 2),
            width: bounds.width, height: bounds.height, angle: -radians
        )
        return (try #require(context.makeImage()), fragment)
    }

    private let orange = CGColor(red: 0.95, green: 0.55, blue: 0.15, alpha: 1)
    private let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    private let navy = CGColor(red: 0.05, green: 0.17, blue: 0.25, alpha: 1)

    @Test(arguments: [0, 12, -18, 90])
    func plusIsAPlus(degrees: CGFloat) throws {
        let (image, numeral) = try render("+2", degrees: degrees, ink: white, card: orange)
        #expect(SymbolShape.plusOrTimes(in: image, numeral: numeral) == .add)
    }

    @Test(arguments: [0, 12, -18, 90])
    func timesIsATimes(degrees: CGFloat) throws {
        let (image, numeral) = try render("×2", degrees: degrees, ink: white, card: orange)
        #expect(SymbolShape.plusOrTimes(in: image, numeral: numeral) == .multiply)
    }

    @Test func letterXAndDarkInkWork() throws {
        let (x, xNumeral) = try render("X2", ink: navy, card: orange)
        #expect(SymbolShape.plusOrTimes(in: x, numeral: xNumeral) == .multiply)
        let (plus, plusNumeral) = try render("+2", font: "Georgia-Bold", ink: navy, card: orange)
        #expect(SymbolShape.plusOrTimes(in: plus, numeral: plusNumeral) == .add)
    }

    /// The common failure: the card says ×2 but the text reads "+2". The fragment text only sets where to look.
    @Test func judgesThePixelsNotTheText() throws {
        let (image, numeral) = try render("×2", ink: white, card: orange)
        var misread = numeral
        misread.text = "+2"
        #expect(SymbolShape.plusOrTimes(in: image, numeral: misread) == .multiply)
    }

    @Test func blankCardHasNoAnswer() throws {
        let (image, numeral) = try render("  ", ink: white, card: orange)
        var blank = numeral
        blank.text = "+2"
        blank.width = 140
        blank.height = 90
        #expect(SymbolShape.plusOrTimes(in: image, numeral: blank) == nil)
    }
}
