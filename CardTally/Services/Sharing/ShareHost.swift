import CardTallyCore
import Foundation
import Observation

/// Shares one game at a time from this phone. Guests' changes are saved through `GameStore.apply`, and the owner's
/// own changes reach guests by observing the store.
@Observable
final class ShareHost {
    /// A phone that has joined or claimed a player, for the owner's list.
    struct Phone: Identifiable, Equatable {
        let deviceID: UUID
        let playerID: UUID?
        let isConnected: Bool
        var id: UUID { deviceID }
    }

    private(set) var gameID: UUID?
    private(set) var server: ShareServer?

    @ObservationIgnored private let store: GameStore

    init(store: GameStore) {
        self.store = store
        store.observe { [weak self] change in self?.storeChanged(change) }
        // Pick up sharing where it was when the app closed. It starts listening when the app becomes active.
        if let (id, session) = store.ownerShare {
            if let game = store.game(id) {
                prepare(game, session)
            } else {
                store.saveOwnerShare(nil, for: id)
            }
        }
    }

    func isSharing(_ id: UUID) -> Bool { gameID == id }

    /// Starts sharing a game, stopping any other first.
    func share(_ id: UUID, ownerPlayerID: UUID, pin: SharePIN = .random()) {
        guard let game = store.game(id) else { return }
        stop()
        let session = ShareSession(pin: pin, ownerPlayerID: ownerPlayerID)
        store.saveOwnerShare(session, for: id)
        prepare(game, session)
        server?.start()
    }

    func stop(saying reason: ShareGoodbye = .stoppedSharing) {
        server?.stop(saying: reason)
        if let gameID { store.saveOwnerShare(nil, for: gameID) }
        server = nil
        gameID = nil
    }

    func release(playerID: UUID) {
        server?.release(playerID: playerID)
    }

    /// "New Game, Same Players" while sharing: the new game is shared with the same code, and guests are told to join it.
    func moveSharing(from oldID: UUID, to newID: UUID) {
        guard isSharing(oldID), let server, let old = store.game(oldID), let new = store.game(newID) else { return }
        let ownerName = old.players.first { $0.id == server.session.ownerPlayerID }?.name
        guard let owner = new.players.first(where: { $0.name == ownerName }) ?? new.players.first else { return }
        let pin = server.session.pin
        stop(saying: .startedNewGame)
        share(newID, ownerPlayerID: owner.id, pin: pin)
    }

    /// The app left the screen. iOS will soon suspend it, so close connections now and let guests wait.
    func pause() { server?.pause() }

    /// The app is back on screen.
    func resume() { server?.start() }

    /// Phones that have claimed a player, connected or not, then connected phones still choosing a name.
    var phones: [Phone] {
        guard let server, let game = gameID.flatMap(store.game) else { return [] }
        let connected = Set(server.guests.map(\.deviceID))
        let order = Dictionary(uniqueKeysWithValues: game.players.enumerated().map { ($1.id, $0) })
        let claimed = server.session.claims
            .map { Phone(deviceID: $0.key, playerID: $0.value, isConnected: connected.contains($0.key)) }
            .sorted { (order[$0.playerID!] ?? .max) < (order[$1.playerID!] ?? .max) }
        let choosing = server.guests.filter { $0.playerID == nil }
            .map { Phone(deviceID: $0.deviceID, playerID: nil, isConnected: true) }
        return claimed + choosing
    }

    // MARK: Private

    private func prepare(_ game: Game, _ session: ShareSession) {
        let owner = game.players.first { $0.id == session.ownerPlayerID }?.name ?? ""
        let server = ShareServer(game: game, session: session, advertisedName: ShareService.advertisedName(owner: owner))
        server.onGameChange = { [weak self] game in self?.store.apply(game) }
        server.onSessionChange = { [weak self] session in self?.store.saveOwnerShare(session, for: game.id) }
        self.server = server
        gameID = game.id
    }

    private func storeChanged(_ change: GameStore.Change) {
        switch change {
        case .updated(let game) where game.id == gameID:
            server?.ownerChanged(game)
        case .deleted(let id) where id == gameID:
            stop()
        default:
            break
        }
    }
}
