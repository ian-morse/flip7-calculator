import Foundation

/// What the owner's phone knows about a shared game, and the rules for what guests may change.
///
/// Plain values with no networking, so the rules can be tested directly. The owner's own edits never come through
/// here: the owner can change anything, as on a phone that isn't sharing.
public struct ShareSession: Codable, Equatable, Sendable {
    public static let nameLimit = 30
    /// More than any real hand, to refuse nonsense without refusing a strange but honest one.
    public static let cardLimit = 30

    /// Random, and new each time sharing starts. It is advertised, so a returning guest can tell that its code is out
    /// of date without trying it. It says nothing about the code.
    public let id: UUID
    public let pin: SharePIN
    /// The owner's own player, whose name is the game's name. Never claimable by a guest.
    public var ownerPlayerID: UUID
    /// Which player each guest phone has claimed, by device ID. Kept while a phone is away, so it gets the same
    /// player back. The owner frees a claim with `release`.
    public private(set) var claims: [UUID: UUID] = [:]
    /// The player each phone added with "I'm not on the list", so it can add only one.
    private var addedPlayers: [UUID: UUID] = [:]

    public init(pin: SharePIN = .random(), ownerPlayerID: UUID) {
        id = UUID()
        self.pin = pin
        self.ownerPlayerID = ownerPlayerID
    }

    public enum Outcome: Equatable, Sendable {
        /// Send this guest the game.
        case welcome
        /// The game or the claims changed: send every guest the game.
        case changed
        /// Tell this guest why, and change nothing.
        case rejected(ShareRejection)
        /// Tell this guest why, then close the connection.
        case goodbye(ShareGoodbye)
        /// Close this guest's connection, and send everyone else the game.
        case left
    }

    // MARK: Guest requests

    /// Checks one request and applies it if it is allowed. `game` changes only when the outcome is `changed`.
    public mutating func handle(_ message: GuestMessage, from device: UUID, game: inout Game) -> Outcome {
        switch message {
        case .hello(let version, _):
            if version < ShareProtocol.version { return .goodbye(.updateGuestApp) }
            if version > ShareProtocol.version { return .goodbye(.updateOwnerApp) }
            return .welcome

        case .claim(let playerID):
            guard game.players.contains(where: { $0.id == playerID }) else { return .rejected(.unknownPlayer) }
            if playerID == ownerPlayerID || claims.contains(where: { $0.key != device && $0.value == playerID }) {
                return .rejected(.playerTaken)
            }
            claims[device] = playerID
            return .changed

        case .addSelf(let name):
            if !canAddSelf(device, in: game) { return .rejected(.alreadyAddedSelf) }
            switch Self.checkName(name, in: game) {
            case .failure(let reason):
                return .rejected(reason)
            case .success(let name):
                let player = Player(name: name)
                game.players.append(player)
                claims[device] = player.id
                addedPlayers[device] = player.id
                return .changed
            }

        case .setEntry(let roundID, let entry):
            if let reason = checkScoring(roundID: roundID, from: device, in: game) { return .rejected(reason) }
            if entry.playerID != claims[device] { return .rejected(.notYourPlayer) }
            if !Self.isPlausible(entry, deck: game.deck) { return .rejected(.invalidScore) }
            game.setEntry(entry, round: game.rounds.count - 1)
            return .changed

        case .clearEntry(let roundID):
            if let reason = checkScoring(roundID: roundID, from: device, in: game) { return .rejected(reason) }
            game.clearEntry(for: claims[device]!, round: game.rounds.count - 1)
            return .changed

        case .leave:
            claims[device] = nil
            return .left
        }
    }

    /// The reason a guest may not score right now, or nil if they may.
    private func checkScoring(roundID: UUID, from device: UUID, in game: Game) -> ShareRejection? {
        guard let playerID = claims[device], game.players.contains(where: { $0.id == playerID }) else {
            return .notClaimed
        }
        if game.isOver { return .gameOver }
        if roundID != game.rounds.last?.id { return .roundClosed }
        return nil
    }

    private func canAddSelf(_ device: UUID, in game: Game) -> Bool {
        guard let added = addedPlayers[device] else { return true }
        // If the owner removed that player, the phone may add itself again.
        return !game.players.contains { $0.id == added }
    }

    /// A tidied name, or why it can't be used.
    public static func checkName(_ name: String, in game: Game) -> Result<String, ShareRejection> {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .failure(.nameMissing) }
        if name.count > nameLimit { return .failure(.nameTooLong) }
        if game.players.contains(where: { $0.name.lowercased() == name.lowercased() }) { return .failure(.nameTaken) }
        return .success(name)
    }

    /// Only cards from the game's deck, and a typed score the score screen itself would accept.
    static func isPlausible(_ entry: ScoreEntry, deck: Deck) -> Bool {
        let cards = Set(deck.cards)
        guard entry.cards.count <= cardLimit, entry.cards.allSatisfy(cards.contains) else { return false }
        if let points = entry.manualPoints, abs(points) > ScoreEntry.typedPointsLimit { return false }
        return true
    }

    // MARK: Owner actions

    public func device(claiming playerID: UUID) -> UUID? {
        claims.first { $0.value == playerID }?.key
    }

    /// Frees a player for someone else to pick. Returns the phone that held it, to be sent `released`.
    @discardableResult
    public mutating func release(playerID: UUID) -> UUID? {
        guard let device = device(claiming: playerID) else { return nil }
        claims[device] = nil
        return device
    }

    /// Call after the owner edits the players. Frees claims on players who were removed, and returns those phones.
    public mutating func dropClaims(missingFrom game: Game) -> [UUID] {
        let players = Set(game.players.map(\.id))
        let dropped = claims.filter { !players.contains($0.value) }.map(\.key)
        for device in dropped { claims[device] = nil }
        return dropped
    }

    // MARK: What guests see

    public func snapshot(of game: Game, for device: UUID) -> SharedGame {
        SharedGame(
            game: game,
            shareID: id,
            ownerPlayerID: ownerPlayerID,
            takenPlayerIDs: Set(claims.values).union([ownerPlayerID]),
            yourPlayerID: claims[device],
            canAddSelf: canAddSelf(device, in: game)
        )
    }
}
