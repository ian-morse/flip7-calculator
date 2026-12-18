import Foundation
import Testing
@testable import CardTallyCore

@Suite struct GameTests {
    private let ann = Player(name: "Ann")
    private let bo = Player(name: "Bo")

    private func game(_ rounds: [(Int, Int)]) -> Game {
        var game = Game(deck: .original, players: [ann, bo])
        for (index, scores) in rounds.enumerated() {
            if index > 0 { game.startNextRound() }
            game.setEntry(ScoreEntry(playerID: ann.id, manualPoints: scores.0), round: index)
            game.setEntry(ScoreEntry(playerID: bo.id, manualPoints: scores.1), round: index)
        }
        return game
    }

    @Test func runningTotalsFollowEditsToEarlierRounds() {
        var game = game([(45, 0), (13, 7)])
        #expect(game.total(for: ann.id, through: 0) == 45)
        #expect(game.total(for: ann.id) == 58)
        game.setEntry(ScoreEntry(playerID: ann.id, manualPoints: 50), round: 0)
        #expect(game.total(for: ann.id) == 63)
        #expect(game.rounds[0].entries.count == 2)
    }

    @Test func entriesScoreFromCardsBustsAndOverrides() {
        let cards: [Card] = [.number(12), .times2]
        #expect(ScoreEntry(playerID: ann.id, cards: cards).points(deck: .original) == 24)
        #expect(ScoreEntry(playerID: ann.id, cards: cards, isBusted: true).points(deck: .original) == 0)
        #expect(ScoreEntry(playerID: ann.id, cards: cards, manualPoints: -15).points(deck: .original) == -15)
    }

    @Test func nextRoundWaitsForEveryScore() {
        var game = Game(deck: .original, players: [ann, bo])
        game.setEntry(ScoreEntry(playerID: ann.id, manualPoints: 10), round: 0)
        #expect(game.unscoredPlayers(round: 0) == [bo])
        let early = game.startNextRound()
        #expect(!early)
        game.setEntry(ScoreEntry(playerID: bo.id, isBusted: true), round: 0)
        let opened = game.startNextRound()
        #expect(opened)
        #expect(game.rounds.count == 2)
    }

    @Test func highestTotalWinsWhenBothCrossTheTarget() {
        var game = game([(150, 160), (55, 41)])
        #expect(game.outcome == .won(ann.id))
        let opened = game.startNextRound()
        #expect(!opened)
    }

    @Test func nobodyWinsBeforeTheRoundIsComplete() {
        var game = Game(deck: .original, players: [ann, bo])
        game.setEntry(ScoreEntry(playerID: ann.id, manualPoints: 220), round: 0)
        #expect(game.outcome == .inProgress)
    }

    @Test func tieAtTheTopPlaysOn() {
        var game = game([(205, 205)])
        #expect(game.outcome == .tied([ann.id, bo.id]))
        let opened = game.startNextRound()
        #expect(opened)
        #expect(game.outcome == .inProgress)
    }

    @Test func survivesSavingAndLoading() throws {
        var game = game([(45, 0)])
        game.setEntry(ScoreEntry(playerID: ann.id, cards: Deck.allCases.flatMap(\.cards)), round: 0)
        let copy = try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(game))
        #expect(copy == game)
    }
}
