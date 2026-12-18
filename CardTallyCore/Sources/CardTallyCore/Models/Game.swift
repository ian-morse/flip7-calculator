import Foundation

public struct Player: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

/// How one player did in one round.
public struct ScoreEntry: Codable, Hashable, Sendable {
    public var playerID: UUID
    public var cards: [Card]
    public var isBusted: Bool
    /// A typed-in score. When present it wins over the cards.
    public var manualPoints: Int?

    /// The largest typed score either way, to keep totals sane if someone leans on the keyboard.
    public static let typedPointsLimit = 999

    public init(playerID: UUID, cards: [Card] = [], isBusted: Bool = false, manualPoints: Int? = nil) {
        self.playerID = playerID
        self.cards = cards
        self.isBusted = isBusted
        self.manualPoints = manualPoints
    }

    public func points(deck: Deck) -> Int {
        if let manualPoints { return manualPoints }
        return isBusted ? 0 : ScoreCalculator.score(cards, deck: deck).total
    }
}

public struct Round: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var entries: [ScoreEntry]

    public init(id: UUID = UUID(), entries: [ScoreEntry] = []) {
        self.id = id
        self.entries = entries
    }

    public func entry(for playerID: UUID) -> ScoreEntry? {
        entries.first { $0.playerID == playerID }
    }
}

/// A whole game. Totals are always worked out from the rounds, so editing an old score can't leave them stale.
public struct Game: Codable, Identifiable, Hashable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case inProgress
        /// Someone reached the target, but the lead is shared, so another round is needed.
        case tied([UUID])
        case won(UUID)
    }

    public static let targetScore = 200

    public let id: UUID
    public let createdAt: Date
    public var updatedAt: Date
    public let deck: Deck
    public var players: [Player]
    public private(set) var rounds: [Round]
    /// Set when players stop before anyone has won.
    public var isEndedEarly: Bool

    public init(id: UUID = UUID(), deck: Deck, players: [Player], createdAt: Date = Date()) {
        self.id = id
        self.deck = deck
        self.players = players
        self.createdAt = createdAt
        updatedAt = createdAt
        rounds = [Round()]
        isEndedEarly = false
    }

    // MARK: Scores

    public func points(for playerID: UUID, round index: Int) -> Int? {
        guard rounds.indices.contains(index) else { return nil }
        return rounds[index].entry(for: playerID)?.points(deck: deck)
    }

    /// The running total up to and including a round, or the whole game if no round is given.
    public func total(for playerID: UUID, through index: Int? = nil) -> Int {
        let last = min(index ?? rounds.count - 1, rounds.count - 1)
        guard last >= 0 else { return 0 }
        return (0...last).reduce(0) { $0 + (points(for: playerID, round: $1) ?? 0) }
    }

    public mutating func setEntry(_ entry: ScoreEntry, round index: Int) {
        guard rounds.indices.contains(index) else { return }
        clearEntry(for: entry.playerID, round: index)
        rounds[index].entries.append(entry)
    }

    public mutating func clearEntry(for playerID: UUID, round index: Int) {
        guard rounds.indices.contains(index) else { return }
        rounds[index].entries.removeAll { $0.playerID == playerID }
    }

    // MARK: Rounds

    public func unscoredPlayers(round index: Int) -> [Player] {
        guard rounds.indices.contains(index) else { return [] }
        return players.filter { rounds[index].entry(for: $0.id) == nil }
    }

    public var isCurrentRoundComplete: Bool {
        !players.isEmpty && unscoredPlayers(round: rounds.count - 1).isEmpty
    }

    /// Only decided between rounds: everyone gets to finish the round in which 200 is reached.
    public var outcome: Outcome {
        guard isCurrentRoundComplete else { return .inProgress }
        let totals = players.map { (id: $0.id, total: total(for: $0.id)) }
        guard let best = totals.map(\.total).max(), best >= Self.targetScore else { return .inProgress }
        let leaders = totals.filter { $0.total == best }.map(\.id)
        return leaders.count == 1 ? .won(leaders[0]) : .tied(leaders)
    }

    public var isOver: Bool {
        if case .won = outcome { return true }
        return isEndedEarly
    }

    /// Opens the next round. Does nothing while scores are missing or once the game is over.
    @discardableResult
    public mutating func startNextRound() -> Bool {
        guard isCurrentRoundComplete, !isOver else { return false }
        rounds.append(Round())
        return true
    }
}
