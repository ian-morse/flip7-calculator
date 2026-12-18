import CardTallyCore
import Foundation

// Measures recognition on real photos.
//
//   swift run -c release recognize-cards <folder>
//
// The folder holds photos plus answers.txt, one line per photo:
//   IMG_0001.jpg | original | 2 4 11 12 x2
// Write number cards as 0-13, Vengeance specials as Zero, U7 and L13, and modifiers as +4, -4, x2 and /2.
// Leave action cards out: they don't score, so the recognizer should ignore them.

func card(_ token: String) -> Card? {
    switch token {
    case "U7": .unlucky7
    case "L13": .lucky13
    case "/2": .half
    default: Card(label: token)
    }
}

guard CommandLine.arguments.count == 2 else {
    print("usage: recognize-cards <folder containing photos and answers.txt>")
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let answers = try String(contentsOf: folder.appendingPathComponent("answers.txt"), encoding: .utf8)

struct Tally { var expected = 0, correct = 0, extra = 0, flaggedErrors = 0, photos = 0, perfect = 0, wrong = 0 }
var tallies: [Deck: Tally] = [:]

for line in answers.split(separator: "\n") where !line.hasPrefix("#") {
    let parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    guard parts.count == 3, let deck = Deck(rawValue: parts[1]) else { print("Skipping bad line: \(line)"); continue }
    let tokens = parts[2].split(separator: " ").map(String.init)
    let expected = tokens.compactMap(card)
    guard expected.count == tokens.count else { print("Skipping unknown card in: \(line)"); continue }
    guard let data = try? Data(contentsOf: folder.appendingPathComponent(parts[0])),
          let image = ImageTools.uprightImage(from: data) else { print("Can't open \(parts[0])"); continue }

    let start = Date()
    let result = try CardRecognizer(deck: deck).recognize(image)
    let seconds = Date().timeIntervalSince(start)

    var missing = expected
    var extra: [RecognizedCard] = []
    for found in result.cards {
        if let i = missing.firstIndex(of: found.card) { missing.remove(at: i) } else { extra.append(found) }
    }
    var tally = tallies[deck, default: Tally()]
    tally.photos += 1
    tally.expected += expected.count
    tally.correct += expected.count - missing.count
    tally.extra += extra.count
    let isPerfect = missing.isEmpty && extra.isEmpty
    if isPerfect { tally.perfect += 1 } else { tally.wrong += 1; if result.needsReview { tally.flaggedErrors += 1 } }
    tallies[deck] = tally

    let status = isPerfect ? "ok  " : "MISS"
    let shown = result.cards.map { $0.confidence < CardRecognizer.reviewThreshold ? "\($0.card.label)?" : $0.card.label }
    print("\(status) \(parts[0]) [\(String(format: "%.1f", seconds))s] \(shown.joined(separator: " "))"
        + (result.unreadableCount > 0 ? " (+\(result.unreadableCount) unreadable)" : "")
        + (isPerfect ? "" : "  missing: \(missing.map(\.label))  extra: \(extra.map(\.card.label))"))
}

for (deck, t) in tallies.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
    let percent = t.expected == 0 ? 0 : 100 * Double(t.correct) / Double(t.expected)
    print("\n\(deck.rawValue): \(t.correct)/\(t.expected) cards (\(String(format: "%.1f", percent))%), \(t.extra) extra, "
        + "\(t.perfect)/\(t.photos) photos perfect, \(t.flaggedErrors)/\(t.wrong) imperfect photos flagged for review")
}
