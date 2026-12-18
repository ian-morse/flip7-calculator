import CardTallyCore
import XCTest

/// The app joins a game, and this test runner plays the owner's phone with a real `ShareServer`.
final class GuestTests: XCTestCase {
    @MainActor private var app: XCUIApplication!
    @MainActor private var server: ShareServer!

    private let ownerName = "Host\(Int.random(in: 1000...9999))"
    private let pin = SharePIN.random()
    private let bo = Player(name: "Bo")

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["CARDTALLY_TEST_STORE"] = "UITests-\(UUID().uuidString)"
        app.launch()
        server = startServer(Game(deck: .original, players: [Player(name: ownerName), bo]))
    }

    @MainActor override func tearDown() async throws {
        server?.stop()
    }

    // MARK: Helpers

    private var gameName: String { ShareService.advertisedName(owner: ownerName) }

    @MainActor private func startServer(_ game: Game, pin: SharePIN? = nil) -> ShareServer {
        let pin = pin ?? self.pin
        let session = ShareSession(pin: pin, ownerPlayerID: game.players[0].id)
        let server = ShareServer(game: game, session: session, advertisedName: gameName)
        server.start()
        return server
    }

    @MainActor private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private struct TimedOut: Error, CustomStringConvertible {
        let what: String
        var description: String { "Timed out waiting for \(what)" }
    }

    @MainActor private func until(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            if ContinuousClock.now > deadline { throw TimedOut(what: what) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Like `waitForExistence`, but lets the main queue run meanwhile. The server answers the app there, so a blocking
    /// wait would keep the app waiting too.
    @MainActor private func appears(_ element: XCUIElement, within seconds: Int = 10) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !element.exists {
            if ContinuousClock.now > deadline {
                snapshot("timed-out")
                throw TimedOut(what: "\(element)")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    @MainActor private func typeCode(_ code: String) async throws {
        let field = app.textFields["join-code"]
        try await appears(field, within: 5)
        field.tap()
        field.typeText(code)
    }

    /// Joins by picking the game from the nearby list, then claims Bo.
    @MainActor private func joinAsBo() async throws {
        app.buttons["Join Game"].firstMatch.tap()
        let game = app.buttons[gameName]
        try await appears(game, within: 10)
        game.tap()
        try await typeCode(pin.code.lowercased())
        snapshot("join")
        app.buttons["Join"].tap()
        let me = app.buttons["Bo"]
        try await appears(me, within: 10)
        snapshot("who-are-you")
        me.tap()
        try await appears(app.buttons["Score Me"], within: 5)
    }

    @MainActor private func typeScore(_ cell: String, _ score: String) async throws {
        app.buttons[cell].tap()
        let type = app.buttons["Type a Score"]
        try await appears(type, within: 5)
        type.tap()
        app.alerts.textFields.firstMatch.typeText(score)
        app.alerts.buttons["OK"].tap()
        app.buttons["Save"].tap()
    }

    // MARK: Tests

    @MainActor func testJoinScoreOnlyMyCurrentCellThenGetReleasedAndStopped() async throws {
        try await joinAsBo()

        // Only Bo's cell can be opened.
        XCTAssertTrue(app.buttons["Bo, round 1, no score yet"].exists)
        XCTAssertFalse(app.buttons["\(ownerName), round 1, no score yet"].exists)
        XCTAssertTrue(element(containing: "\(ownerName), round 1, no score yet").exists)

        try await typeScore("Bo, round 1, no score yet", "42")
        try await until("Bo's score to reach the owner") { self.server.game.points(for: self.bo.id, round: 0) == 42 }
        try await appears(app.buttons["Bo, round 1, 42 points, total 42"], within: 5)
        snapshot("guest-scored")

        // The owner scores and starts round 2: round 1 closes for Bo.
        var game = server.game
        game.setEntry(ScoreEntry(playerID: game.players[0].id, manualPoints: 7), round: 0)
        XCTAssertTrue(game.startNextRound())
        server.ownerChanged(game)
        try await appears(app.navigationBars["Round 2"], within: 5)
        XCTAssertTrue(app.buttons["Bo, round 2, no score yet"].exists)
        XCTAssertFalse(app.buttons["Bo, round 1, 42 points, total 42"].exists)
        XCTAssertTrue(element(containing: "Bo, round 1, 42 points, total 42").exists)
        snapshot("guest-round-2")

        // Released: the app asks who they are.
        server.release(playerID: bo.id)
        try await appears(app.navigationBars["Who Are You?"], within: 5)
        app.buttons["Cancel"].tap()
        try await appears(app.buttons["Choose Who You Are"], within: 5)

        // Stopped: the copy stays, and says so.
        server.stop()
        try await appears(element(containing: "stopped sharing"), within: 5)
        XCTAssertFalse(app.buttons["Choose Who You Are"].exists)
        snapshot("guest-stopped")
        app.navigationBars.buttons.firstMatch.tap()
        try await appears(app.staticTexts[gameName], within: 5)
    }

    @MainActor func testJoinWithOnlyTheCodeAndAddMyself() async throws {
        app.buttons["Join Game"].firstMatch.tap()
        let code = pin.code
        let wrongEnd = code.last == "9" ? "6" : "9"
        try await typeCode(code.prefix(3).lowercased() + "0")
        try await appears(element(containing: "“0” isn't used in codes"), within: 5)
        app.textFields["join-code"].typeText(XCUIKeyboardKey.delete.rawValue + code.dropFirst(3).prefix(2) + wrongEnd)
        app.buttons["Join"].tap()
        try await appears(element(containing: "Couldn't join a game with that code"), within: 15)

        app.textFields["join-code"].typeText(XCUIKeyboardKey.delete.rawValue + code.suffix(1))
        app.buttons["Join"].tap()
        let name = app.textFields["Your name"]
        try await appears(name, within: 10)
        XCTAssertFalse(app.buttons["\(ownerName), Sharing"].isEnabled)
        name.tap()
        name.typeText("Cy")
        app.buttons["Add Me"].tap()
        try await appears(app.buttons["Score Me"], within: 5)
        XCTAssertEqual(server.game.players.map(\.name), [ownerName, "Bo", "Cy"])
    }

    @MainActor func testWaitsForTheOwnersPhoneAndReconnects() async throws {
        try await joinAsBo()
        server.pause()
        try await appears(element(containing: "Waiting for \(ownerName)'s phone"), within: 15)
        XCTAssertFalse(app.buttons["Score Me"].exists)
        XCTAssertFalse(app.buttons["Bo, round 1, no score yet"].exists)
        snapshot("guest-waiting")

        server.start()
        try await appears(app.buttons["Score Me"], within: 15)
        XCTAssertEqual(server.guests.first?.playerID, bo.id)
    }

    @MainActor func testFollowsTheOwnerToANewGame() async throws {
        try await joinAsBo()
        server.stop(saying: .startedNewGame)
        let join = app.buttons["Join New Game"]
        try await appears(join, within: 5)

        let next = Game(deck: .original, players: [Player(name: ownerName), Player(name: "Bo")])
        server = startServer(next)
        join.tap()
        try await appears(app.buttons["Choose Who You Are"], within: 15)
        app.buttons["Choose Who You Are"].tap()
        app.buttons["Bo"].tap()
        try await appears(app.buttons["Score Me"], within: 5)
        XCTAssertEqual(server.session.claims.values.first, next.players[1].id)
    }

    @MainActor func testLeavingFreesMyName() async throws {
        try await joinAsBo()
        app.buttons["More"].tap()
        app.buttons["Leave Game"].tap()
        app.alerts.buttons["Leave"].tap()
        try await appears(element(containing: "You left this game"), within: 5)
        try await until("the owner to free Bo") { self.server.session.claims.isEmpty }
    }

    /// The usual ending: this player is the last to score, and their score finishes the game.
    @MainActor func testMyLastScoreShowsTheResultsAndTheCopyIsKept() async throws {
        try await joinAsBo()
        var game = server.game
        game.setEntry(ScoreEntry(playerID: game.players[0].id, manualPoints: 205), round: 0)
        server.ownerChanged(game)
        try await typeScore("Bo, round 1, no score yet", "10")
        try await appears(app.staticTexts["\(ownerName) wins!"])
        XCTAssertFalse(app.buttons["Play Again"].exists)
        snapshot("guest-results")
        app.buttons["Done"].tap()
        server.stop()
        try await appears(element(containing: "stopped sharing"))
        app.navigationBars.buttons.firstMatch.tap()
        try await appears(app.staticTexts["Past games"])
        XCTAssertFalse(app.staticTexts["In progress"].exists)
    }

    @MainActor func testAScoreForAFinishedRoundIsRefused() async throws {
        try await joinAsBo()
        try await typeScore("Bo, round 1, no score yet", "42")
        try await appears(app.buttons["Bo, round 1, 42 points, total 42"])
        try await until("the score screen to close") { !self.app.buttons["Busted"].exists }
        app.buttons["Bo, round 1, 42 points, total 42"].tap()
        try await appears(app.buttons["Busted"])

        // The owner moves on while Bo has round 1 open.
        var game = server.game
        game.setEntry(ScoreEntry(playerID: game.players[0].id, manualPoints: 7), round: 0)
        XCTAssertTrue(game.startNextRound())
        server.ownerChanged(game)
        app.buttons["Busted"].tap()
        app.buttons["Save"].tap()
        try await appears(app.alerts["Score not saved"])
        XCTAssertEqual(server.game.points(for: bo.id, round: 0), 42)
        XCTAssertNil(server.game.points(for: bo.id, round: 1))
    }

    @MainActor func testANewCodeAsksForItAndUnfinishedCopiesArePastGames() async throws {
        try await joinAsBo()
        let game = server.game
        server.pause()
        try await appears(element(containing: "Waiting for"), within: 15)
        var newPin = SharePIN.random()
        while newPin == pin { newPin = .random() }
        server = startServer(game, pin: newPin)
        try await appears(element(containing: "sharing with a new code"), within: 20)
        app.buttons["Join Game"].firstMatch.tap()
        try await typeCode(newPin.code)
        app.buttons["Join"].tap()
        try await appears(app.buttons["Bo"], within: 15)
        app.buttons["Bo"].tap()
        try await appears(app.buttons["Score Me"])

        server.stop()
        try await appears(element(containing: "stopped sharing"))
        app.navigationBars.buttons.firstMatch.tap()
        try await appears(app.staticTexts["Your copy, up to round 1"])
        XCTAssertFalse(app.staticTexts["In progress"].exists)
    }

    @MainActor func testLargestText() async throws {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        snapshot("xxxl-home")
        app.buttons["Join Game"].firstMatch.tap()
        try await typeCode(pin.code)
        snapshot("xxxl-join")
        app.buttons["Join"].tap()
        try await appears(app.buttons["Bo"], within: 15)
        snapshot("xxxl-who")
        app.buttons["Bo"].tap()
        try await appears(app.buttons["Score Me"])
        try await until("Score Me to be on screen") { self.app.buttons["Score Me"].isHittable }
        snapshot("xxxl-scoreboard")
        server.pause()
        try await appears(element(containing: "Waiting for"), within: 15)
        snapshot("xxxl-waiting")
    }
}
