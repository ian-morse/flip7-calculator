import Foundation
import Network
import Testing
@testable import CardTallyCore

/// Owners and guests talking over loopback, with the real TLS and framing but no Bonjour.
@Suite(.serialized) @MainActor final class ShareTransportTests {
    private let ian = Player(name: "Ian")
    private let ann = Player(name: "Ann")
    private let bo = Player(name: "Bo")
    private let pin = SharePIN("C7K4R9")!
    private let annsPhone = UUID()
    private let bosPhone = UUID()

    private var server: ShareServer!
    private var clients: [ShareClient] = []
    private var savedGames: [Game] = []

    deinit {
        MainActor.assumeIsolated {
            for client in clients { client.disconnect() }
            server?.stop()
        }
    }

    // MARK: Helpers

    private func startServer(throttle: ShareThrottle = ShareThrottle()) async throws -> NWEndpoint {
        let game = Game(deck: .original, players: [ian, ann, bo])
        server = ShareServer(game: game, session: ShareSession(pin: pin, ownerPlayerID: ian.id), advertisedName: nil,
                             throttle: throttle)
        server.onGameChange = { [unowned self] in savedGames.append($0) }
        server.start()
        try await until { if case .listening = self.server.state { true } else { false } }
        guard case .listening(let port) = server.state else { throw Timeout() }
        return .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
    }

    private func connect(_ device: UUID, to endpoint: NWEndpoint, pin: SharePIN? = nil) async throws -> ShareClient {
        let client = ShareClient(endpoint: endpoint, pin: pin ?? self.pin, deviceID: device)
        clients.append(client)
        client.connect()
        try await until { client.state != .connecting }
        return client
    }

    private struct Timeout: Error {}

    private func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now > deadline { throw Timeout() }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private var currentRound: UUID { server.game.rounds.last!.id }

    // MARK: Joining

    @Test func theRightCodeConnectsAndGetsTheGame() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        #expect(client.state == .connected)
        #expect(client.shared?.game.players.map(\.name) == ["Ian", "Ann", "Bo"])
        #expect(client.shared?.ownerName == "Ian")
        #expect(client.shared?.yourPlayerID == nil)
        try await until { self.server.guests.count == 1 }
        #expect(server.guests == [ShareServer.Guest(deviceID: annsPhone, playerID: nil)])
    }

    @Test func aWrongCodeCantConnect() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint, pin: SharePIN("C7K4R6"))
        #expect(client.state == .closed(.wrongCode))
        #expect(client.shared == nil)
        #expect(server.guests.isEmpty)
    }

    @Test func anOlderAppIsToldToUpdate() async throws {
        let endpoint = try await startServer()
        let link = ShareLink(NWConnection(to: endpoint, using: .cardTally(pin: pin)))
        var replies: [HostMessage] = []
        link.onData = { replies += [try! JSONDecoder().decode(HostMessage.self, from: $0)] }
        link.onReady = { link.send(GuestRequest(.hello(protocolVersion: 0, deviceID: self.annsPhone))) }
        link.start()
        try await until { !replies.isEmpty }
        #expect(replies == [.goodbye(.updateGuestApp)])
        link.close()
    }

    // MARK: Scoring

    @Test func aGuestScoresAndEveryoneSeesIt() async throws {
        let endpoint = try await startServer()
        let annsClient = try await connect(annsPhone, to: endpoint)
        let bosClient = try await connect(bosPhone, to: endpoint)

        let afterClaim = try await annsClient.send(.claim(playerID: ann.id))
        #expect(afterClaim.yourPlayerID == ann.id)
        let entry = ScoreEntry(playerID: ann.id, cards: [.number(12), .times2])
        let afterScore = try await annsClient.send(.setEntry(roundID: currentRound, entry: entry))

        #expect(afterScore.game.points(for: ann.id, round: 0) == 24)
        #expect(server.game.points(for: ann.id, round: 0) == 24)
        #expect(savedGames.last?.points(for: ann.id, round: 0) == 24)
        try await until { bosClient.shared?.game.points(for: self.ann.id, round: 0) == 24 }
        #expect(bosClient.shared?.takenPlayerIDs == [ian.id, ann.id])
        #expect(server.guests.first { $0.deviceID == annsPhone }?.playerID == ann.id)
    }

    @Test func aRefusalComesBackAsAnError() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        try await client.send(.claim(playerID: ann.id))
        let entry = ScoreEntry(playerID: bo.id, manualPoints: 99)
        await #expect(throws: ShareRejection.notYourPlayer) {
            try await client.send(.setEntry(roundID: self.currentRound, entry: entry))
        }
        #expect(server.game.rounds[0].entries.isEmpty)
        #expect(client.state == .connected)
    }

    @Test func theOwnersEditsReachGuests() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        var game = server.game
        game.setEntry(ScoreEntry(playerID: ian.id, manualPoints: 40), round: 0)
        server.ownerChanged(game)
        try await until { client.shared?.game.points(for: self.ian.id, round: 0) == 40 }
        #expect(savedGames.isEmpty)
    }

    // MARK: Coming and going

    @Test func aReturningPhoneGetsItsPlayerBack() async throws {
        let endpoint = try await startServer()
        let first = try await connect(annsPhone, to: endpoint)
        try await first.send(.claim(playerID: ann.id))
        first.disconnect()
        try await until { self.server.guests.isEmpty }

        let again = try await connect(annsPhone, to: endpoint)
        #expect(again.shared?.yourPlayerID == ann.id)
    }

    @Test func aPhoneThatReconnectsReplacesItsOldConnection() async throws {
        let endpoint = try await startServer()
        let first = try await connect(annsPhone, to: endpoint)
        _ = try await connect(annsPhone, to: endpoint)
        try await until { first.state == .closed(.lost) }
        #expect(server.guests.count == 1)
    }

    @Test func leavingFreesThePlayer() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        try await client.send(.claim(playerID: ann.id))
        client.leave()
        try await until { self.server.session.claims.isEmpty && self.server.guests.isEmpty }
        #expect(client.state == .closed(nil))
        await #expect(throws: ShareConnectionProblem.lost) { try await client.send(.claim(playerID: self.bo.id)) }
    }

    @Test func releasingTellsTheGuest() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        try await client.send(.claim(playerID: ann.id))
        server.release(playerID: ann.id)
        try await until { client.wasReleased && client.shared?.yourPlayerID == nil }
        #expect(client.state == .connected)
    }

    @Test func removingAClaimedPlayerReleasesTheirPhone() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        try await client.send(.claim(playerID: ann.id))
        var game = server.game
        game.players.removeAll { $0.name == "Ann" }
        server.ownerChanged(game)
        try await until { client.wasReleased && client.shared?.game.players.count == 2 }
        #expect(server.session.claims.isEmpty)
    }

    @Test func stoppingSaysGoodbye() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        server.stop()
        try await until { client.state == .closed(.ended(.stoppedSharing)) }
        #expect(client.shared != nil)
    }

    // MARK: Broken or hostile phones

    /// A real hello, padded with spaces (still valid JSON) to a given size.
    private func paddedHello(to length: Int) throws -> Data {
        let hello = try JSONEncoder().encode(GuestRequest(.hello(protocolVersion: ShareProtocol.version, deviceID: annsPhone)))
        return hello + Data(repeating: 0x20, count: length - hello.count)
    }

    @Test func aMessageAtTheLimitIsAccepted() async throws {
        let endpoint = try await startServer()
        let link = ShareLink(NWConnection(to: endpoint, using: .cardTally(pin: pin)))
        let data = try paddedHello(to: ShareFramer.maximumLength)
        var replies = 0
        link.onData = { _ in replies += 1 }
        link.onReady = { link.send(raw: data) }
        link.start()
        try await until { replies == 1 }
        #expect(server.guests.count == 1)
        link.close()
    }

    @Test func anOversizedMessageClosesTheConnection() async throws {
        let endpoint = try await startServer()
        try await expectClosed(sending: paddedHello(to: ShareFramer.maximumLength + 1), to: endpoint)
    }

    @Test func garbageClosesTheConnection() async throws {
        let endpoint = try await startServer()
        try await expectClosed(sending: Data("not json".utf8), to: endpoint)
    }

    private func expectClosed(sending data: Data, to endpoint: NWEndpoint) async throws {
        let link = ShareLink(NWConnection(to: endpoint, using: .cardTally(pin: pin)))
        var isClosed = false
        link.onClose = { _ in isClosed = true }
        link.onReady = { link.send(raw: data) }
        link.start()
        try await until { isClosed }
        #expect(server.guests.isEmpty)
    }

    @Test func aFewWrongCodesDontStopTheRightOne() async throws {
        let endpoint = try await startServer(throttle: ShareThrottle(limit: 3, window: 60, pause: 60))
        for _ in 0..<2 {
            let wrong = try await connect(UUID(), to: endpoint, pin: SharePIN("AAAAAA"))
            #expect(wrong.state == .closed(.wrongCode))
        }
        let right = try await connect(annsPhone, to: endpoint)
        #expect(right.state == .connected)
    }

    @Test func repeatedWrongCodesPauseJoining() async throws {
        let endpoint = try await startServer(throttle: ShareThrottle(limit: 2, window: 60, pause: 60))
        for _ in 0..<2 {
            let wrong = try await connect(UUID(), to: endpoint, pin: SharePIN("AAAAAA"))
            #expect(wrong.state == .closed(.wrongCode))
        }
        let right = try await connect(annsPhone, to: endpoint)
        #expect(right.state != .connected)
        #expect(server.guests.isEmpty)
    }
}

@Suite struct ShareThrottleTests {
    @Test func pausesAfterTooManyFailuresInTheWindow() {
        var throttle = ShareThrottle(limit: 3, window: 60, pause: 30)
        let start = Date(timeIntervalSince1970: 0)
        throttle.recordFailure(at: start)
        throttle.recordFailure(at: start.addingTimeInterval(10))
        #expect(!throttle.isPaused(at: start.addingTimeInterval(11)))
        throttle.recordFailure(at: start.addingTimeInterval(20))
        #expect(throttle.isPaused(at: start.addingTimeInterval(21)))
        #expect(!throttle.isPaused(at: start.addingTimeInterval(51)))
    }

    @Test func oldFailuresAreForgotten() {
        var throttle = ShareThrottle(limit: 3, window: 60, pause: 30)
        let start = Date(timeIntervalSince1970: 0)
        throttle.recordFailure(at: start)
        throttle.recordFailure(at: start.addingTimeInterval(1))
        throttle.recordFailure(at: start.addingTimeInterval(100))
        #expect(!throttle.isPaused(at: start.addingTimeInterval(101)))
    }
}

/// Bonjour on this Mac. Skipped unless CARDTALLY_TEST_BONJOUR is set, since it depends on the Mac's network settings.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CARDTALLY_TEST_BONJOUR"] != nil))
@MainActor struct ShareBrowserTests {
    @Test func findsAnAdvertisedGameAndJoinsIt() async throws {
        let ian = Player(name: "Ian")
        let game = Game(deck: .original, players: [ian])
        let pin = SharePIN.random()
        let name = "Test game \(UUID().uuidString.prefix(6))"
        let server = ShareServer(game: game, session: ShareSession(pin: pin, ownerPlayerID: ian.id), advertisedName: name)
        let browser = ShareBrowser()
        defer {
            server.stop()
            browser.stop()
        }
        server.start()
        browser.start()

        let deadline = ContinuousClock.now + .seconds(10)
        while !browser.games.contains(where: { $0.name == name }) {
            #expect(!browser.isLocalNetworkDenied)
            try #require(ContinuousClock.now < deadline, "Game never appeared")
            try await Task.sleep(for: .milliseconds(50))
        }
        let found = try #require(browser.games.first { $0.name == name })
        #expect(found.gameID == game.id)
        #expect(found.protocolVersion == ShareProtocol.version)
        #expect(found.shareID == server.session.id)

        // Network never reports a wrong code for a Bonjour address, so the client must give up by itself.
        let wrong = ShareClient(endpoint: found.endpoint, pin: SharePIN("AAAAAA")!, deviceID: UUID())
        wrong.connectTimeout = .seconds(2)
        let refused = await wrong.connectAndWait()
        #expect(refused == .closed(.timedOut) || refused == .closed(.wrongCode))

        let client = ShareClient(endpoint: found.endpoint, pin: pin, deviceID: UUID())
        client.connect()
        while client.state == .connecting {
            try #require(ContinuousClock.now < deadline, "Never connected")
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(client.state == .connected)
        #expect(client.shared?.game.id == game.id)
        client.disconnect()
    }
}

extension ShareTransportTests {
    @Test func pausingDropsGuestsQuietlyAndResumingKeepsTheirPlayers() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        try await client.send(.claim(playerID: ann.id))

        server.pause()
        try await until { client.state == .closed(.lost) }
        #expect(server.state == .paused)
        #expect(server.guests.isEmpty)

        server.start()
        try await until { if case .listening = self.server.state { true } else { false } }
        guard case .listening(let port) = server.state else { return }
        let again = try await connect(annsPhone, to: .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!))
        #expect(again.shared?.yourPlayerID == ann.id)
        #expect(server.session.pin == pin)
    }

    @Test func stoppingForANewGameSaysSo() async throws {
        let endpoint = try await startServer()
        let client = try await connect(annsPhone, to: endpoint)
        server.stop(saying: .startedNewGame)
        try await until { client.state == .closed(.ended(.startedNewGame)) }
    }
}

@Suite struct ShareServiceTests {
    @Test func namesTheGameAfterItsOwner() {
        #expect(ShareService.advertisedName(owner: " Ian ") == "Ian's game")
        #expect(ShareService.advertisedName(owner: "") == "Card Tally game")
    }

    @Test func longNamesFitBonjour() {
        let name = ShareService.advertisedName(owner: String(repeating: "🃏", count: 30))
        #expect(name.utf8.count <= 63)
        #expect(name.hasSuffix("'s game"))
        #expect(name.hasPrefix("🃏"))
    }
}

extension ShareTransportTests {
    @Test func connectingCanBeAwaitedAndReportsEachChange() async throws {
        let endpoint = try await startServer()
        let client = ShareClient(endpoint: endpoint, pin: pin, deviceID: annsPhone)
        clients.append(client)
        var states: [ShareClient.State] = []
        var games = 0
        client.onStateChange = { states.append($0) }
        client.onShared = { _ in games += 1 }
        #expect(await client.connectAndWait() == .connected)
        #expect(states == [.connecting, .connected])
        #expect(games == 1)
        #expect(await client.connectAndWait() == .connected)

        let wrong = ShareClient(endpoint: endpoint, pin: SharePIN("AAAAAA")!, deviceID: bosPhone)
        clients.append(wrong)
        #expect(await wrong.connectAndWait() == .closed(.wrongCode))
    }
}

extension ShareTransportTests {
    @Test func aPhoneThatNeverAnswersTimesOut() async throws {
        // Accepts connections but never replies to the handshake.
        let silent = try NWListener(using: .tcp)
        silent.newConnectionHandler = { $0.start(queue: .main) }
        silent.start(queue: .main)
        defer { silent.cancel() }
        try await until { (silent.port?.rawValue ?? 0) != 0 }
        let client = ShareClient(
            endpoint: .hostPort(host: "127.0.0.1", port: silent.port!), pin: pin, deviceID: annsPhone
        )
        client.connectTimeout = .milliseconds(300)
        #expect(await client.connectAndWait() == .closed(.timedOut))
    }
}
