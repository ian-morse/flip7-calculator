import CardTallyCore
import Foundation
import Observation

/// What this phone knows about a game it joined. Kept with the copy of the game, which stays after sharing ends.
struct GuestRecord: Codable, Equatable {
    enum Status: Codable, Equatable {
        /// Joined: reconnect whenever the connection drops.
        case active
        /// The owner's phone said goodbye.
        case ended(ShareGoodbye)
        /// The owner's phone no longer accepts the code, so it is sharing with a new one.
        case codeChanged
        /// This phone left, or joined another game.
        case left
    }

    let gameID: UUID
    let pin: SharePIN
    /// Which sharing session the code belongs to.
    let shareID: UUID
    var ownerName: String
    var status: Status

    var gameName: String { ShareService.advertisedName(owner: ownerName) }
}

/// Joins games shared by other phones, keeps this phone's copy up to date, and sends this player's scores.
/// One game at a time. When the connection drops, it keeps looking for the owner's phone and reconnects.
@Observable
final class ShareGuest {
    enum Connection: Equatable {
        case connecting
        case connected
        /// The owner's phone can't be reached. Looking for it again.
        case waiting
    }

    enum JoinError: Error, Equatable {
        case noGamesNearby
        /// Wrong code, or the phone is out of reach: from here they look the same.
        case notAccepted
        case ended(ShareGoodbye, owner: String)
    }

    let browser = ShareBrowser()
    /// The game joined now, if any.
    private(set) var gameID: UUID?
    private(set) var connection: Connection?
    /// The owner's latest view of the joined game: which player is this phone's, and which are taken.
    private(set) var shared: SharedGame?
    /// Set when the owner freed this phone's player. The scoreboard clears it after asking who they are.
    var wasReleased = false

    @ObservationIgnored private let store: GameStore
    @ObservationIgnored private let deviceID: UUID
    @ObservationIgnored private var client: ShareClient?
    @ObservationIgnored private var reconnecting: Task<Void, Never>?
    @ObservationIgnored private var isBrowsingToJoin = false

    init(store: GameStore) {
        self.store = store
        deviceID = store.deviceID
        store.observe { [weak self] change in
            if case .deleted(let id) = change, id == self?.gameID { self?.leave() }
        }
        // Rejoin the game this phone was in when the app closed. It reconnects when the app becomes active.
        if let record = store.guestRecords.values.first(where: { $0.status == .active }) {
            gameID = record.gameID
            connection = .waiting
        }
    }

    private var record: GuestRecord? { gameID.flatMap { store.guestRecords[$0] } }

    func isJoined(_ id: UUID) -> Bool { gameID == id }

    // MARK: Joining

    /// Looks for nearby games while the Join screen is open.
    func browse(_ isOn: Bool) {
        isBrowsingToJoin = isOn
        if isOn { browser.start() } else if reconnecting == nil { browser.stop() }
    }

    /// Joins a game found nearby.
    @discardableResult
    func join(_ game: ShareBrowser.NearbyGame, pin: SharePIN) async throws(JoinError) -> UUID {
        try await join(anyOf: [game], pin: pin)
    }

    /// Joins whichever nearby game accepts this code, other than `excluded`.
    @discardableResult
    func join(pin: SharePIN, excluding excluded: UUID? = nil) async throws(JoinError) -> UUID {
        browser.start()
        var candidates: [ShareBrowser.NearbyGame] = []
        // Games take a moment to appear after browsing starts.
        for _ in 0..<30 {
            candidates = browser.games.filter { $0.gameID == nil || $0.gameID != excluded }
            if !candidates.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        if candidates.isEmpty { throw .noGamesNearby }
        return try await join(anyOf: candidates, pin: pin)
    }

    /// Tries every game at once, since a wrong code is usually noticed only when the attempt times out.
    private func join(anyOf games: [ShareBrowser.NearbyGame], pin: SharePIN) async throws(JoinError) -> UUID {
        let attempts = games.map { (game: $0, client: ShareClient(endpoint: $0.endpoint, pin: pin, deviceID: deviceID)) }
        for attempt in attempts { attempt.client.connect() }
        while !attempts.contains(where: { $0.client.state == .connected }),
              attempts.contains(where: { $0.client.state == .connecting }) {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if let joined = attempts.first(where: { $0.client.state == .connected }) {
            for attempt in attempts where attempt.client !== joined.client { attempt.client.disconnect() }
            return adopt(joined.client, pin: pin)
        }
        for attempt in attempts {
            if case .closed(.ended(let reason)) = attempt.client.state { throw .ended(reason, owner: attempt.game.name) }
        }
        throw .notAccepted
    }

    private func adopt(_ client: ShareClient, pin: SharePIN) -> UUID {
        let shared = client.shared!
        let id = shared.game.id
        if let old = gameID, old != id { drop(status: .left) }
        store.receive(shared.game)
        store.saveGuestRecord(GuestRecord(
            gameID: id, pin: pin, shareID: shared.shareID, ownerName: shared.ownerName, status: .active
        ), for: id)
        gameID = id
        attach(client)
        return id
    }

    private func attach(_ client: ShareClient) {
        self.client = client
        client.onShared = { [weak self] shared in self?.received(shared) }
        client.onReleased = { [weak self] in self?.wasReleased = true }
        client.onStateChange = { [weak self] state in self?.changed(state) }
        if let shared = client.shared { received(shared) }
        changed(client.state)
    }

    private func received(_ shared: SharedGame) {
        guard shared.game.id == gameID else { return }
        self.shared = shared
        store.receive(shared.game)
        if var record, record.ownerName != shared.ownerName {
            record.ownerName = shared.ownerName
            store.saveGuestRecord(record, for: record.gameID)
        }
    }

    private func changed(_ state: ShareClient.State) {
        switch state {
        case .idle, .connecting:
            connection = .connecting
        case .connected:
            connection = .connected
        case .closed(nil):
            break // This phone closed it on purpose.
        case .closed(.lost), .closed(.noAnswer), .closed(.timedOut):
            client = nil
            connection = .waiting
            reconnect()
        case .closed(.wrongCode):
            drop(status: .codeChanged)
        case .closed(.ended(let reason)):
            drop(status: .ended(reason))
        }
    }

    // MARK: Requests

    func claim(_ playerID: UUID) async throws {
        try await send(.claim(playerID: playerID))
    }

    func addSelf(_ name: String) async throws {
        try await send(.addSelf(name: name))
    }

    /// `round` is the one the player was looking at. If the owner has moved on since, the owner's phone refuses it,
    /// so the score can't land in the wrong round.
    func setEntry(_ entry: ScoreEntry, round: Int) async throws {
        try await send(.setEntry(roundID: try roundID(round), entry: entry))
    }

    func clearEntry(round: Int) async throws {
        try await send(.clearEntry(roundID: try roundID(round)))
    }

    private func roundID(_ index: Int) throws -> UUID {
        guard let rounds = shared?.game.rounds else { throw ShareConnectionProblem.lost }
        guard rounds.indices.contains(index) else { throw ShareRejection.roundClosed }
        return rounds[index].id
    }

    private func send(_ message: GuestMessage) async throws {
        guard let client, connection == .connected else { throw ShareConnectionProblem.lost }
        try await client.send(message)
    }

    // MARK: Leaving and coming back

    /// Leaves on purpose, so someone else can pick this player. The copy of the game stays.
    func leave() {
        if let client {
            client.onStateChange = nil
            client.leave()
        }
        client = nil
        drop(status: .left)
    }

    /// The app left the screen: close the connection, keeping this phone's player.
    func pause() {
        guard client != nil || reconnecting != nil else { return }
        reconnecting?.cancel()
        reconnecting = nil
        client?.disconnect()
        client = nil
        if gameID != nil { connection = .waiting }
        if !isBrowsingToJoin { browser.stop() }
    }

    /// The app is back on screen.
    func resume() {
        if record?.status == .active, client == nil { reconnect() }
    }

    /// Looks for the owner's phone by game ID, since its address changes when it restarts, and connects again.
    private func reconnect() {
        guard reconnecting == nil, let record, record.status == .active else { return }
        browser.start()
        reconnecting = Task { [weak self] in
            while !Task.isCancelled, let self, self.client == nil, self.record?.status == .active {
                if let found = self.browser.games.first(where: { $0.gameID == record.gameID }) {
                    // Shared again with a new code. Trying the old one would only count as wrong guesses.
                    if let shareID = found.shareID, shareID != record.shareID {
                        self.drop(status: .codeChanged)
                        break
                    }
                    let client = ShareClient(endpoint: found.endpoint, pin: record.pin, deviceID: self.deviceID)
                    let state = await client.connectAndWait()
                    if Task.isCancelled {
                        client.disconnect()
                        break
                    }
                    if state == .connected || state == .closed(.wrongCode) || state.isEnded {
                        self.reconnecting = nil
                        self.attach(client)
                        break
                    }
                }
                try? await Task.sleep(for: .seconds(2))
            }
            // Whoever cancelled the search has already tidied up, and may have started a new one.
            if !Task.isCancelled, let self {
                self.reconnecting = nil
                if !self.isBrowsingToJoin, self.client == nil { self.browser.stop() }
            }
        }
    }

    /// Stops following the joined game. The copy stays, marked with why.
    private func drop(status: GuestRecord.Status) {
        reconnecting?.cancel()
        reconnecting = nil
        if let client {
            client.onStateChange = nil
            client.disconnect()
        }
        client = nil
        if var record {
            record.status = status
            store.saveGuestRecord(record, for: record.gameID)
        }
        gameID = nil
        connection = nil
        shared = nil
        wasReleased = false
        if !isBrowsingToJoin { browser.stop() }
    }
}

private extension ShareClient.State {
    var isEnded: Bool {
        if case .closed(.ended) = self { true } else { false }
    }
}
