import Foundation
import Testing
@testable import CardTallyCore

@Suite struct ShareSessionTests {
    private let ian = Player(name: "Ian")
    private let ann = Player(name: "Ann")
    private let bo = Player(name: "Bo")
    private let annsPhone = UUID()
    private let bosPhone = UUID()

    private var game: Game
    private var session: ShareSession

    init() {
        game = Game(deck: .original, players: [ian, ann, bo])
        session = ShareSession(pin: SharePIN("C7K4R9")!, ownerPlayerID: ian.id)
    }

    private var currentRound: UUID { game.rounds.last!.id }

    private mutating func handle(_ message: GuestMessage, from device: UUID) -> ShareSession.Outcome {
        session.handle(message, from: device, game: &game)
    }

    private mutating func finishRound() {
        for player in game.players where game.rounds.last!.entry(for: player.id) == nil {
            game.setEntry(ScoreEntry(playerID: player.id, manualPoints: 5), round: game.rounds.count - 1)
        }
        let opened = game.startNextRound()
        #expect(opened)
    }

    // MARK: Joining

    @Test mutating func matchingVersionIsWelcomed() {
        #expect(handle(.hello(protocolVersion: ShareProtocol.version, deviceID: annsPhone), from: annsPhone) == .welcome)
        #expect(handle(.hello(protocolVersion: ShareProtocol.version - 1, deviceID: annsPhone), from: annsPhone)
            == .goodbye(.updateGuestApp))
        #expect(handle(.hello(protocolVersion: ShareProtocol.version + 1, deviceID: annsPhone), from: annsPhone)
            == .goodbye(.updateOwnerApp))
    }

    // MARK: Claiming

    @Test mutating func eachPlayerHasOnePhone() {
        #expect(handle(.claim(playerID: ann.id), from: annsPhone) == .changed)
        #expect(handle(.claim(playerID: ann.id), from: bosPhone) == .rejected(.playerTaken))
        #expect(handle(.claim(playerID: ian.id), from: bosPhone) == .rejected(.playerTaken))
        #expect(handle(.claim(playerID: UUID()), from: bosPhone) == .rejected(.unknownPlayer))
        #expect(handle(.claim(playerID: bo.id), from: bosPhone) == .changed)
        #expect(session.claims == [annsPhone: ann.id, bosPhone: bo.id])
    }

    @Test mutating func claimingAgainSwitchesPlayers() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        #expect(handle(.claim(playerID: ann.id), from: annsPhone) == .changed)
        #expect(handle(.claim(playerID: bo.id), from: annsPhone) == .changed)
        #expect(handle(.claim(playerID: ann.id), from: bosPhone) == .changed)
    }

    @Test mutating func aGuestCanAddThemselvesOnce() {
        #expect(handle(.addSelf(name: "  Cy "), from: annsPhone) == .changed)
        let cy = game.players.last!
        #expect(cy.name == "Cy")
        #expect(session.claims[annsPhone] == cy.id)
        #expect(handle(.addSelf(name: "Dee"), from: annsPhone) == .rejected(.alreadyAddedSelf))
        #expect(game.players.count == 4)
    }

    @Test mutating func aRemovedGuestCanAddThemselvesAgain() {
        _ = handle(.addSelf(name: "Cy"), from: annsPhone)
        game.players.removeLast()
        #expect(session.dropClaims(missingFrom: game) == [annsPhone])
        #expect(session.snapshot(of: game, for: annsPhone).canAddSelf)
        #expect(handle(.addSelf(name: "Cy"), from: annsPhone) == .changed)
    }

    @Test mutating func newNamesMustBeUsable() {
        #expect(handle(.addSelf(name: "   "), from: annsPhone) == .rejected(.nameMissing))
        #expect(handle(.addSelf(name: "ann"), from: annsPhone) == .rejected(.nameTaken))
        #expect(handle(.addSelf(name: String(repeating: "x", count: 31)), from: annsPhone) == .rejected(.nameTooLong))
        #expect(handle(.addSelf(name: String(repeating: "x", count: 30)), from: annsPhone) == .changed)
        #expect(game.players.count == 4)
    }

    @Test mutating func leavingFreesThePlayer() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        #expect(handle(.leave, from: annsPhone) == .left)
        #expect(handle(.claim(playerID: ann.id), from: bosPhone) == .changed)
    }

    // MARK: Scoring

    @Test mutating func aGuestScoresThemselvesInTheCurrentRound() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        let entry = ScoreEntry(playerID: ann.id, cards: [.number(12), .times2])
        #expect(handle(.setEntry(roundID: currentRound, entry: entry), from: annsPhone) == .changed)
        #expect(game.points(for: ann.id, round: 0) == 24)
        #expect(handle(.clearEntry(roundID: currentRound), from: annsPhone) == .changed)
        #expect(game.points(for: ann.id, round: 0) == nil)
    }

    @Test mutating func aGuestMustChooseWhoTheyAreFirst() {
        let entry = ScoreEntry(playerID: ann.id, manualPoints: 10)
        #expect(handle(.setEntry(roundID: currentRound, entry: entry), from: annsPhone) == .rejected(.notClaimed))
        #expect(handle(.clearEntry(roundID: currentRound), from: annsPhone) == .rejected(.notClaimed))
    }

    @Test mutating func aGuestCantScoreSomeoneElse() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        for player in [bo, ian] {
            let entry = ScoreEntry(playerID: player.id, manualPoints: 50)
            #expect(handle(.setEntry(roundID: currentRound, entry: entry), from: annsPhone) == .rejected(.notYourPlayer))
        }
        #expect(game.rounds[0].entries.isEmpty)
    }

    @Test mutating func earlierRoundsAreClosedToGuests() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        let firstRound = currentRound
        finishRound()
        let entry = ScoreEntry(playerID: ann.id, manualPoints: 50)
        #expect(handle(.setEntry(roundID: firstRound, entry: entry), from: annsPhone) == .rejected(.roundClosed))
        #expect(handle(.clearEntry(roundID: firstRound), from: annsPhone) == .rejected(.roundClosed))
        #expect(handle(.setEntry(roundID: UUID(), entry: entry), from: annsPhone) == .rejected(.roundClosed))
        #expect(game.points(for: ann.id, round: 0) == 5)
        #expect(handle(.setEntry(roundID: currentRound, entry: entry), from: annsPhone) == .changed)
    }

    @Test mutating func finishedGamesAreClosed() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        game.isEndedEarly = true
        let entry = ScoreEntry(playerID: ann.id, manualPoints: 50)
        #expect(handle(.setEntry(roundID: currentRound, entry: entry), from: annsPhone) == .rejected(.gameOver))
        #expect(handle(.clearEntry(roundID: currentRound), from: annsPhone) == .rejected(.gameOver))
    }

    @Test mutating func impossibleScoresAreRefused() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        let refused = [
            ScoreEntry(playerID: ann.id, cards: [.minus(4)]),  // A Vengeance card in an original game.
            ScoreEntry(playerID: ann.id, cards: [.number(40)]),
            ScoreEntry(playerID: ann.id, cards: Array(repeating: .number(1), count: 31)),
            ScoreEntry(playerID: ann.id, manualPoints: 1000),
            ScoreEntry(playerID: ann.id, manualPoints: -1000),
        ]
        for entry in refused {
            #expect(handle(.setEntry(roundID: currentRound, entry: entry), from: annsPhone) == .rejected(.invalidScore))
        }
        #expect(game.rounds[0].entries.isEmpty)
        let typed = ScoreEntry(playerID: ann.id, manualPoints: -999)
        #expect(handle(.setEntry(roundID: currentRound, entry: typed), from: annsPhone) == .changed)
    }

    @Test mutating func aRemovedPlayerCantBeScored() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        let removed = ann.id
        game.players.removeAll { $0.id == removed }
        let entry = ScoreEntry(playerID: ann.id, manualPoints: 10)
        #expect(handle(.setEntry(roundID: currentRound, entry: entry), from: annsPhone) == .rejected(.notClaimed))
    }

    // MARK: Owner actions

    @Test mutating func releasingFreesAPlayerForSomeoneElse() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        #expect(session.device(claiming: ann.id) == annsPhone)
        #expect(session.release(playerID: ann.id) == annsPhone)
        #expect(session.release(playerID: ann.id) == nil)
        #expect(handle(.claim(playerID: ann.id), from: bosPhone) == .changed)
    }

    @Test mutating func removingPlayersDropsOnlyTheirClaims() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        _ = handle(.claim(playerID: bo.id), from: bosPhone)
        let removed = bo.id
        game.players.removeAll { $0.id == removed }
        #expect(session.dropClaims(missingFrom: game) == [bosPhone])
        #expect(session.claims == [annsPhone: ann.id])
    }

    // MARK: What guests see

    @Test mutating func eachGuestSeesTheirOwnPlayerAndWhoIsTaken() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        let annSees = session.snapshot(of: game, for: annsPhone)
        #expect(annSees.yourPlayerID == ann.id)
        #expect(annSees.takenPlayerIDs == [ian.id, ann.id])
        #expect(annSees.ownerName == "Ian")
        let newcomerSees = session.snapshot(of: game, for: bosPhone)
        #expect(newcomerSees.yourPlayerID == nil)
        #expect(newcomerSees.canAddSelf)
    }

    @Test mutating func guestsMayEditOnlyTheirCurrentCell() {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        finishRound()
        var seen = session.snapshot(of: game, for: annsPhone)
        #expect(seen.guestMayEdit(playerID: ann.id, round: 1))
        #expect(!seen.guestMayEdit(playerID: ann.id, round: 0))
        #expect(!seen.guestMayEdit(playerID: bo.id, round: 1))
        seen.game.isEndedEarly = true
        #expect(!seen.guestMayEdit(playerID: ann.id, round: 1))
    }

    // MARK: Saving and sending

    @Test mutating func sessionsAndMessagesSurviveJSON() throws {
        _ = handle(.claim(playerID: ann.id), from: annsPhone)
        _ = handle(.addSelf(name: "Cy"), from: bosPhone)
        let decodedSession = try JSONDecoder().decode(ShareSession.self, from: JSONEncoder().encode(session))
        #expect(decodedSession == session)
        #expect(decodedSession.snapshot(of: game, for: bosPhone).canAddSelf == false)

        let requests: [GuestRequest] = [
            GuestRequest(.hello(protocolVersion: 1, deviceID: annsPhone)),
            GuestRequest(.setEntry(roundID: currentRound, entry: ScoreEntry(playerID: ann.id, cards: [.number(0), .plus(4)]))),
            GuestRequest(.leave),
        ]
        for request in requests {
            #expect(try JSONDecoder().decode(GuestRequest.self, from: JSONEncoder().encode(request)) == request)
        }
        let replies: [HostMessage] = [
            .game(session.snapshot(of: game, for: annsPhone), answering: requests[0].id),
            .rejected(.roundClosed, answering: requests[1].id),
            .released,
            .goodbye(.stoppedSharing),
        ]
        for reply in replies {
            #expect(try JSONDecoder().decode(HostMessage.self, from: JSONEncoder().encode(reply)) == reply)
        }
    }

    @Test func everyReasonHasWordsForTheGuest() {
        let rejections: [ShareRejection] = [
            .notClaimed, .notYourPlayer, .roundClosed, .gameOver, .unknownPlayer, .playerTaken,
            .alreadyAddedSelf, .nameMissing, .nameTooLong, .nameTaken, .invalidScore,
        ]
        for reason in rejections { #expect(!reason.explanation(owner: "Ian").isEmpty) }
        #expect(ShareGoodbye.updateOwnerApp.explanation(owner: "Ian").contains("Ian"))
    }
}
