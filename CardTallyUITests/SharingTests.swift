import CardTallyCore
import XCTest

/// The app shares a game, and this test runner plays a guest's phone with the real browser and client.
final class SharingTests: XCTestCase {
    @MainActor private var app: XCUIApplication!
    @MainActor private var client: ShareClient?
    @MainActor private var browser: ShareBrowser?

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["CARDTALLY_TEST_STORE"] = "UITests-\(UUID().uuidString)"
        app.launch()
    }

    @MainActor override func tearDown() async throws {
        client?.disconnect()
        browser?.stop()
    }

    // MARK: Helpers

    @MainActor private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Names unlikely to clash with a real game nearby.
    private let owner = "Owner\(Int.random(in: 1000...9999))"

    @MainActor private func startGame(_ names: [String]) {
        app.buttons["New Game"].firstMatch.tap()
        for (index, name) in names.enumerated() {
            let field = app.textFields.element(boundBy: index)
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(name)
        }
        app.buttons["Start"].tap()
        XCTAssertTrue(app.navigationBars["Round 1"].waitForExistence(timeout: 5))
    }

    /// Shares the open game as `owner` and returns the code shown.
    @MainActor private func share() throws -> SharePIN {
        app.buttons["More"].tap()
        app.buttons["Share Game"].tap()
        let me = app.buttons[owner]
        _ = me.waitForExistence(timeout: 2)
        for _ in 0..<4 where !me.exists || !me.isHittable { app.swipeUp() } // Below the fold with large text.
        me.tap()
        snapshot("share-start")
        app.buttons["Start Sharing"].tap()
        return try readCode()
    }

    @MainActor private func readCode() throws -> SharePIN {
        let code = app.staticTexts["share-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        let typed = code.label.replacingOccurrences(of: "Code: ", with: "").replacingOccurrences(of: ", ", with: "")
        return try XCTUnwrap(SharePIN(typed), "Unreadable code: \(code.label)")
    }

    /// Finds the game nearby and joins it, as a guest's phone would.
    @MainActor private func join(_ pin: SharePIN) async throws -> ShareClient {
        let browser = ShareBrowser()
        self.browser = browser
        browser.start()
        let name = ShareService.advertisedName(owner: owner)
        try await until("the game to appear nearby") { browser.games.contains { $0.name == name } }
        let found = try XCTUnwrap(browser.games.first { $0.name == name })
        let client = ShareClient(endpoint: found.endpoint, pin: pin, deviceID: UUID())
        self.client = client
        client.connect()
        try await until("the guest to connect") { client.state != .connecting }
        XCTAssertEqual(client.state, .connected)
        return client
    }

    @MainActor private func until(_ what: String, timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline { throw TimedOut(what: what) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private struct TimedOut: Error, CustomStringConvertible {
        let what: String
        var description: String { "Timed out waiting for \(what)" }
    }

    @MainActor private func element(containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    // MARK: Tests

    @MainActor func testAGuestJoinsClaimsScoresAndIsReleased() async throws {
        startGame([owner, "Bo"])
        let pin = try share()
        XCTAssertTrue(app.staticTexts["No phones yet."].exists)

        let guest = try await join(pin)
        XCTAssertTrue(element(containing: "Choosing a name").waitForExistence(timeout: 5))

        let shared = try XCTUnwrap(guest.shared)
        let bo = try XCTUnwrap(shared.game.players.first { $0.name == "Bo" })
        XCTAssertEqual(shared.ownerName, owner)
        try await guest.send(.claim(playerID: bo.id))
        XCTAssertTrue(element(containing: "Bo, Connected").waitForExistence(timeout: 5))
        snapshot("share-phones")

        // The guest scores themselves, and the owner's grid shows it.
        app.buttons["Done"].tap()
        XCTAssertEqual(app.buttons["sharing-status"].label, "Sharing, 1 phone connected")
        let entry = ScoreEntry(playerID: bo.id, manualPoints: 42)
        try await guest.send(.setEntry(roundID: shared.game.rounds[0].id, entry: entry))
        XCTAssertTrue(app.buttons["Bo, round 1, 42 points, total 42"].waitForExistence(timeout: 5))
        snapshot("scoreboard-sharing")

        // The owner scores themselves, and the guest sees it.
        app.buttons["\(owner), round 1, no score yet"].tap()
        app.buttons["Type a Score"].tap()
        app.alerts.textFields.firstMatch.typeText("13")
        app.alerts.buttons["OK"].tap()
        app.buttons["Save"].tap()
        let ownerID = shared.ownerPlayerID
        try await until("the owner's score to reach the guest") { guest.shared?.game.points(for: ownerID, round: 0) == 13 }

        // Releasing Bo tells the guest's phone.
        app.buttons["sharing-status"].tap()
        app.buttons["Release Bo"].tap()
        try await until("the guest to be released") { guest.wasReleased && guest.shared?.yourPlayerID == nil }
        XCTAssertTrue(element(containing: "Choosing a name").waitForExistence(timeout: 5))

        // Stopping says goodbye.
        app.buttons["Stop Sharing"].tap()
        app.alerts.buttons["Stop Sharing"].tap()
        try await until("the goodbye") { guest.state == .closed(.ended(.stoppedSharing)) }
        XCTAssertTrue(app.buttons["Start Sharing"].waitForExistence(timeout: 5))
    }

    @MainActor func testSharingSurvivesARelaunchWithTheSameCode() async throws {
        startGame([owner, "Bo"])
        let pin = try share()
        app.buttons["Done"].tap()

        app.terminate()
        app.launch()
        app.staticTexts["\(owner) and Bo"].tap()
        let status = app.buttons["sharing-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        status.tap()
        XCTAssertEqual(try readCode(), pin)

        let guest = try await join(pin)
        XCTAssertEqual(guest.shared?.ownerName, owner)
    }

    @MainActor func testANewGameWithTheSamePlayersMovesSharing() async throws {
        startGame([owner, "Bo"])
        let pin = try share()
        app.buttons["Done"].tap()
        let guest = try await join(pin)
        let firstGame = try XCTUnwrap(guest.shared?.game.id)

        app.buttons["More"].tap()
        app.buttons["New Game, Same Players"].tap()
        try await until("the guest to hear about the new game") { guest.state == .closed(.ended(.startedNewGame)) }

        // The new game is shared with the same code.
        let status = app.buttons["sharing-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        status.tap()
        XCTAssertEqual(try readCode(), pin)
        try await until("the old game to disappear") {
            self.browser?.games.contains { $0.gameID == firstGame } == false
        }
        browser?.stop()
        let again = try await join(pin)
        XCTAssertNotEqual(again.shared?.game.id, firstGame)
    }

    @MainActor func testLargestText() async throws {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        startGame([owner, "Bo"])
        let pin = try share()
        snapshot("xxxl-code")
        let guest = try await join(pin)
        let bo = try XCTUnwrap(guest.shared?.game.players.last)
        try await guest.send(.claim(playerID: bo.id))
        app.swipeUp()
        XCTAssertTrue(app.buttons["Release Bo"].waitForExistence(timeout: 5))
        snapshot("xxxl-phones")
    }
}
