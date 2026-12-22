import XCTest

/// Plays through the app the way a family would.
final class GameFlowTests: XCTestCase {
    @MainActor private var app: XCUIApplication!

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["CARDTALLY_TEST_STORE"] = "UITests-\(UUID().uuidString)"
        if let photo = ProcessInfo.processInfo.environment["CARDTALLY_TEST_PHOTO"] {
            app.launchEnvironment["CARDTALLY_TEST_PHOTO"] = photo
        }
        app.launch()
    }

    @MainActor private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func startGame(_ names: [String]) {
        app.buttons["New Game"].firstMatch.tap()
        for (index, name) in names.enumerated() {
            let field = app.textFields.element(boundBy: index)
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(name)
        }
        snapshot("new-game")
        app.buttons["Start"].tap()
        XCTAssertTrue(app.navigationBars["Round 1"].waitForExistence(timeout: 5))
    }

    @MainActor private func cell(_ label: String) -> XCUIElement { app.buttons[label] }

    @MainActor private func typeScore(_ name: String, round: Int, _ score: String) {
        cell("\(name), round \(round), no score yet").tap()
        let type = app.buttons["Type a Score"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(score)
        app.alerts.buttons["OK"].tap()
        app.buttons["Save"].tap()
    }

    @MainActor func testPickCardsEditFinishAndRelaunch() {
        startGame(["Ann", "Bo"])

        cell("Ann, round 1, no score yet").tap()
        app.buttons["Add Cards by Hand"].tap()
        for card in ["2", "4", "11", "12", "x2"] {
            let button = app.buttons["pick-\(card)"]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            if !button.isHittable { app.swipeUp() }
            button.tap()
        }
        snapshot("card-picker")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["29 × 2 = 58"].waitForExistence(timeout: 5))
        snapshot("score-entry")
        app.buttons["Save"].tap()
        XCTAssertTrue(cell("Ann, round 1, 58 points, total 58").waitForExistence(timeout: 5))

        app.buttons["Finish Round"].tap()
        XCTAssertTrue(app.alerts["Still waiting for Bo"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()

        cell("Bo, round 1, no score yet").tap()
        app.buttons["Busted"].tap()
        app.buttons["Save"].tap()
        app.buttons["Finish Round"].tap()
        XCTAssertTrue(app.navigationBars["Round 2"].waitForExistence(timeout: 5))

        typeScore("Ann", round: 2, "13")
        XCTAssertTrue(cell("Ann, round 2, 13 points, total 71").waitForExistence(timeout: 5))

        // Correcting round 1 must carry through to round 2.
        cell("Ann, round 1, 58 points, total 58").tap()
        app.buttons["Busted"].tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(cell("Ann, round 2, 13 points, total 13").waitForExistence(timeout: 5))
        snapshot("scoreboard")

        app.terminate()
        app.launch()
        app.staticTexts["Ann and Bo"].tap()
        XCTAssertTrue(cell("Ann, round 2, 13 points, total 13").waitForExistence(timeout: 5))
    }

    /// Scoring from a cell in the grid moves on to the next player's score, not to the camera.
    @MainActor func testNextPlayerAfterScoringByHand() {
        startGame(["Ann", "Bo"])
        cell("Ann, round 1, no score yet").tap()
        enterScoreAndTapNext("Bo")
        XCTAssertTrue(app.navigationBars["Bo, Round 1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Choose a photo"].waitForExistence(timeout: 2))
        for action in ["Scan Cards", "Add Cards by Hand", "Busted", "Type a Score"] {
            XCTAssertTrue(app.buttons[action].isHittable, action)
        }
        snapshot("next-by-hand")
    }

    /// Scoring from the camera button opens the camera for the next player too.
    @MainActor func testNextPlayerAfterTheCameraButton() {
        startGame(["Ann", "Bo"])
        app.buttons["Score Ann"].tap()
        XCTAssertTrue(app.buttons["Choose a photo"].waitForExistence(timeout: 5))
        app.buttons["Close"].tap()
        enterScoreAndTapNext("Bo")
        XCTAssertTrue(app.buttons["Choose a photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Bo, Round 1"].exists)
    }

    @MainActor private func enterScoreAndTapNext(_ next: String) {
        let type = app.buttons["Type a Score"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        type.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("12")
        app.alerts.buttons["OK"].tap()
        app.buttons["Save, Next: \(next)"].tap()
    }

    @MainActor func testTieThenWinThenDelete() {
        startGame(["Ann", "Bo"])
        typeScore("Ann", round: 1, "205")
        typeScore("Bo", round: 1, "205")
        app.buttons["Finish Round"].tap()
        XCTAssertTrue(app.alerts["It's a tie!"].waitForExistence(timeout: 5))
        app.alerts.buttons["Play Another Round"].tap()

        typeScore("Ann", round: 2, "5")
        typeScore("Bo", round: 2, "9")
        app.buttons["See Results"].tap()
        XCTAssertTrue(app.staticTexts["Bo wins!"].waitForExistence(timeout: 5))
        snapshot("results")
        app.buttons["Done"].tap()

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Bo won with 214"].waitForExistence(timeout: 5))
        snapshot("home")
        app.buttons["Clean Up"].tap()
        app.buttons["Delete all 1 past games"].tap()
        XCTAssertTrue(app.staticTexts["No games yet"].waitForExistence(timeout: 5))
    }

    @MainActor func testManyPlayersWithLargeTextAndCardToggle() {
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        app.buttons["New Game"].firstMatch.tap()
        for (index, name) in ["Ann", "Bartholomew", "Cy", "Dee", "Eli", "Fay"].enumerated() {
            let field = app.textFields.element(boundBy: index)
            if !field.waitForExistence(timeout: 2) { app.swipeUp() }
            if index < 2 { field.tap() }
            // Return moves to the next player, adding one when needed.
            app.typeText(name + (index < 5 ? "\n" : ""))
        }
        app.buttons["Start"].tap()

        let ann = cell("Ann, round 1, no score yet")
        XCTAssertTrue(ann.waitForExistence(timeout: 5))
        ann.tap()
        tapScrolling("Add Cards by Hand")
        // Cards toggle: a second tap takes the card out again.
        let seven = app.buttons["pick-7"]
        seven.tap()
        XCTAssertEqual(seven.value as? String, "In hand")
        seven.tap()
        XCTAssertNotEqual(seven.value as? String, "In hand")
        seven.tap()
        snapshot("picker-large-text")
        app.buttons["Done"].tap()
        XCTAssertEqual(app.staticTexts["round-score"].label, "7 points")
        tapScrolling("Busted")
        app.buttons["Save"].tap()
        XCTAssertTrue(cell("Ann, round 1, busted, total 0").waitForExistence(timeout: 5))
        snapshot("grid-large-text")
        app.swipeLeft()
        snapshot("grid-scrolled")
        XCTAssertTrue(cell("Fay, round 1, no score yet").isHittable)
    }

    @MainActor private func tapScrolling(_ label: String) {
        let button = app.buttons[label]
        for _ in 0..<4 where !button.isHittable { app.swipeUp() }
        button.tap()
    }

    /// Needs CARDTALLY_TEST_PHOTO: a photo of 1, 5, 8, 4, 10 and x2 from the original deck, which scores 56.
    @MainActor func testScanPhoto() throws {
        try XCTSkipIf(app.launchEnvironment["CARDTALLY_TEST_PHOTO"] == nil, "No test photo supplied")
        startGame(["Maya", "Bo"])
        app.buttons["Score Maya"].tap()
        XCTAssertTrue(app.staticTexts["Maya, Round 1"].waitForExistence(timeout: 5))
        snapshot("camera")
        app.buttons["Test photo"].tap()
        XCTAssertTrue(app.staticTexts["28 × 2 = 56"].waitForExistence(timeout: 60))
        snapshot("scanned")
        app.buttons["Save, Next: Bo"].tap()
        XCTAssertTrue(app.staticTexts["Bo, Round 1"].waitForExistence(timeout: 5))
    }
}
