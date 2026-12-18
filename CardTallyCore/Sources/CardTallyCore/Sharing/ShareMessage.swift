import Foundation

/// The messages phones send each other when a game is shared. Bump `version` whenever one changes shape, so an
/// older app is told to update instead of misreading a newer one.
public enum ShareProtocol {
    public static let version = 1
}

/// A request from a guest's phone to the owner's.
public struct GuestRequest: Codable, Equatable, Sendable {
    /// Lets the guest match the owner's answer to this request, since news of other players' changes can arrive first.
    public let id: UUID
    public let message: GuestMessage

    public init(id: UUID = UUID(), _ message: GuestMessage) {
        self.id = id
        self.message = message
    }
}

public enum GuestMessage: Codable, Equatable, Sendable {
    /// Always the first message. `deviceID` is made once per phone and kept, so a guest who reconnects gets the same
    /// player back. It is never sent to other guests: knowing it is what lets a phone act as that guest.
    case hello(protocolVersion: Int, deviceID: UUID)
    /// "I'm this player."
    case claim(playerID: UUID)
    /// "I'm not on the list." Adds one new player and claims it.
    case addSelf(name: String)
    /// Save my score for the current round.
    case setEntry(roundID: UUID, entry: ScoreEntry)
    /// Clear my score for the current round.
    case clearEntry(roundID: UUID)
    /// Leaving on purpose, so the player can be picked by someone else.
    case leave
}

/// A message from the owner's phone to one guest.
public enum HostMessage: Codable, Equatable, Sendable {
    /// The game as this guest should see it. Sent after `hello` and after every change. `answering` names this
    /// guest's request that led to it, if there was one.
    case game(SharedGame, answering: UUID?)
    case rejected(ShareRejection, answering: UUID)
    /// The owner freed this guest's player, or removed it. The guest picks a name again.
    case released
    /// The connection is ending.
    case goodbye(ShareGoodbye)
}

/// The game as one guest sees it. It names only that guest's own player, never which phone holds the others.
public struct SharedGame: Codable, Equatable, Sendable {
    public var game: Game
    /// `ShareSession.id`, to recognise this sharing session among nearby games after a reconnect.
    public var shareID: UUID
    /// The owner's own player, whose name is the game's name ("Ian's game").
    public var ownerPlayerID: UUID
    /// Players that can't be picked: the owner's, and any another phone has claimed.
    public var takenPlayerIDs: Set<UUID>
    public var yourPlayerID: UUID?
    /// False once this guest has added a player who is still in the game.
    public var canAddSelf: Bool

    public init(
        game: Game, shareID: UUID, ownerPlayerID: UUID, takenPlayerIDs: Set<UUID>, yourPlayerID: UUID?, canAddSelf: Bool
    ) {
        self.game = game
        self.shareID = shareID
        self.ownerPlayerID = ownerPlayerID
        self.takenPlayerIDs = takenPlayerIDs
        self.yourPlayerID = yourPlayerID
        self.canAddSelf = canAddSelf
    }

    public var ownerName: String {
        game.players.first { $0.id == ownerPlayerID }?.name ?? "The owner"
    }

    /// Whether this guest may score a cell: only their own, only in the current round, only while the game is on.
    public func guestMayEdit(playerID: UUID, round index: Int) -> Bool {
        playerID == yourPlayerID && index == game.rounds.count - 1 && !game.isOver
    }
}

/// Why the owner's phone turned a request down. Each has words a guest can understand.
public enum ShareRejection: String, Error, Codable, Equatable, Sendable {
    case notClaimed
    case notYourPlayer
    case roundClosed
    case gameOver
    case unknownPlayer
    case playerTaken
    case alreadyAddedSelf
    case nameMissing
    case nameTooLong
    case nameTaken
    case invalidScore

    public func explanation(owner: String) -> String {
        switch self {
        case .notClaimed: "Choose who you are first."
        case .notYourPlayer: "You can only score yourself. Ask \(owner) to change other scores."
        case .roundClosed: "That round is finished, so your score wasn't saved. Ask \(owner) to change it."
        case .gameOver: "This game is over, so scores can't change."
        case .unknownPlayer: "That player isn't in the game any more."
        case .playerTaken: "Someone else already picked that name. If that's wrong, ask \(owner) to free it up."
        case .alreadyAddedSelf: "You've already added yourself to this game."
        case .nameMissing: "Type your name first."
        case .nameTooLong: "That name is too long. Try a shorter one."
        case .nameTaken: "Someone in this game already has that name. Try adding your initial."
        case .invalidScore: "That score can't be saved. Check the cards and try again."
        }
    }
}

/// Why the connection is ending.
public enum ShareGoodbye: String, Codable, Equatable, Sendable {
    case stoppedSharing
    /// The owner moved on to a new game with the same players, shared with the same code.
    case startedNewGame
    /// The guest's app is older than the owner's.
    case updateGuestApp
    /// The owner's app is older than the guest's.
    case updateOwnerApp

    public func explanation(owner: String) -> String {
        switch self {
        case .stoppedSharing: "\(owner) stopped sharing this game. Your copy is kept."
        case .startedNewGame: "\(owner) started a new game. Join it with the same code."
        case .updateGuestApp: "Update Card Tally to join this game."
        case .updateOwnerApp: "Ask \(owner) to update Card Tally, then join again."
        }
    }
}
