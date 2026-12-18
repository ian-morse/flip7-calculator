import CardTallyCore
import Foundation
import Observation

/// Every game, saved on this phone as one JSON file each.
///
/// Screens read games by ID and change them through `update`, which reports each change to `observe`rs, so a
/// shared game can send it to the other phones. Copies of games shared by other phones carry a `GuestRecord`.
@Observable
final class GameStore {
    enum Change {
        case updated(Game)
        case deleted(UUID)
    }

    private(set) var games: [Game] = []
    /// Set when saving or deleting fails, so the player isn't left thinking a score was kept.
    var errorMessage: String?
    /// Games this phone joined from another phone, by game ID.
    private(set) var guestRecords: [UUID: GuestRecord] = [:]

    /// Told about each change made on this phone. Changes from other phones come in through `apply` and `receive`
    /// and aren't reported, so they aren't sent straight back.
    @ObservationIgnored private var observers: [(Change) -> Void] = []

    private let directory: URL

    static var defaultDirectory: URL {
        #if DEBUG
        // UI tests start from an empty folder instead of the real games.
        if let name = ProcessInfo.processInfo.environment["CARDTALLY_TEST_STORE"] {
            return URL.temporaryDirectory.appending(path: name)
        }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Games")
    }

    init(directory: URL) {
        self.directory = directory
        load()
        loadGuestRecords()
    }

    func observe(_ observer: @escaping (Change) -> Void) {
        observers.append(observer)
    }

    private func report(_ change: Change) {
        for observer in observers { observer(change) }
    }

    // MARK: Reading

    func game(_ id: UUID) -> Game? { games.first { $0.id == id } }

    var gamesInProgress: [Game] { games.filter { !isPast($0) } }
    var pastGames: [Game] { games.filter(isPast) }

    /// Finished, or a copy of another phone's game that is no longer being followed.
    private func isPast(_ game: Game) -> Bool {
        if let record = guestRecords[game.id], record.status != .active { return true }
        return game.isOver
    }

    /// Names from earlier games, most recent first, to save retyping.
    var recentNames: [String] {
        var seen = Set<String>()
        return games.flatMap(\.players).map(\.name).filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: Changing

    func add(_ game: Game) {
        games.insert(game, at: 0)
        save(game)
    }

    func update(_ id: UUID, _ change: (inout Game) -> Void) {
        guard let index = games.firstIndex(where: { $0.id == id }) else { return }
        change(&games[index])
        games[index].updatedAt = Date()
        save(games[index])
        let game = games[index]
        games.sort { $0.updatedAt > $1.updatedAt }
        report(.updated(game))
    }

    /// Saves a game as a guest's phone changed it. Not reported to observers, so it isn't sent straight back.
    func apply(_ game: Game) {
        guard games.contains(where: { $0.id == game.id }) else { return }
        receive(game)
    }

    /// Saves a game exactly as another phone sent it, adding it if it is new. For guests' copies.
    func receive(_ game: Game) {
        var game = game
        if let index = games.firstIndex(where: { $0.id == game.id }) {
            // The same game sent again, after a reconnect say, changes nothing.
            game.updatedAt = games[index].updatedAt
            guard games[index] != game else { return }
            game.updatedAt = Date()
            games[index] = game
        } else {
            game.updatedAt = Date()
            games.insert(game, at: 0)
        }
        save(game)
        games.sort { $0.updatedAt > $1.updatedAt }
    }

    func delete(_ ids: some Sequence<UUID>) {
        for id in ids {
            do {
                try FileManager.default.removeItem(at: file(for: id))
                games.removeAll { $0.id == id }
                report(.deleted(id))
                saveGuestRecord(nil, for: id)
            } catch {
                errorMessage = "That game couldn't be deleted. \(error.localizedDescription)"
            }
        }
    }

    func pastGames(olderThanDays days: Int) -> [Game] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 60 * 60)
        return pastGames.filter { $0.updatedAt < cutoff }
    }

    // MARK: Sharing

    /// The game this phone is sharing, with its code and claims, so sharing survives the app being closed.
    /// Kept in a folder of its own, beside the games, which `load` skips.
    var ownerShare: (gameID: UUID, session: ShareSession)? {
        let files = (try? FileManager.default.contentsOfDirectory(at: sharingDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasSuffix(".owner.json") {
            guard let id = UUID(uuidString: String(file.lastPathComponent.dropLast(".owner.json".count))),
                  let session = try? JSONDecoder().decode(ShareSession.self, from: Data(contentsOf: file))
            else { continue }
            return (id, session)
        }
        return nil
    }

    /// Saves the sharing state for a game, or removes it when `session` is nil.
    func saveOwnerShare(_ session: ShareSession?, for gameID: UUID) {
        let file = sharingDirectory.appending(path: "\(gameID.uuidString).owner.json")
        do {
            if let session {
                try FileManager.default.createDirectory(at: sharingDirectory, withIntermediateDirectories: true)
                try JSONEncoder().encode(session).write(to: file, options: .atomic)
            } else if FileManager.default.fileExists(atPath: file.path()) {
                try FileManager.default.removeItem(at: file)
            }
        } catch {
            errorMessage = "Sharing couldn't be saved. \(error.localizedDescription)"
        }
    }

    /// Saves what this phone knows about a game it joined, or forgets it when `record` is nil.
    func saveGuestRecord(_ record: GuestRecord?, for gameID: UUID) {
        let file = sharingDirectory.appending(path: "\(gameID.uuidString).guest.json")
        guestRecords[gameID] = record
        do {
            if let record {
                try FileManager.default.createDirectory(at: sharingDirectory, withIntermediateDirectories: true)
                try JSONEncoder().encode(record).write(to: file, options: .atomic)
            } else if FileManager.default.fileExists(atPath: file.path()) {
                try FileManager.default.removeItem(at: file)
            }
        } catch {
            errorMessage = "The joined game couldn't be saved. \(error.localizedDescription)"
        }
    }

    /// Identifies this phone to games it joins, so it gets the same player back after reconnecting. Made once.
    var deviceID: UUID {
        let file = sharingDirectory.appending(path: "device-id")
        if let text = try? String(contentsOf: file, encoding: .utf8), let id = UUID(uuidString: text) { return id }
        let id = UUID()
        try? FileManager.default.createDirectory(at: sharingDirectory, withIntermediateDirectories: true)
        try? id.uuidString.write(to: file, atomically: true, encoding: .utf8)
        return id
    }

    private func loadGuestRecords() {
        let files = (try? FileManager.default.contentsOfDirectory(at: sharingDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasSuffix(".guest.json") {
            guard let record = try? JSONDecoder().decode(GuestRecord.self, from: Data(contentsOf: file)),
                  game(record.gameID) != nil
            else { continue }
            guestRecords[record.gameID] = record
        }
    }

    private var sharingDirectory: URL { directory.appending(path: "Sharing") }

    // MARK: Files

    private func file(for id: UUID) -> URL { directory.appending(path: "\(id.uuidString).json") }

    private func save(_ game: Game) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(game).write(to: file(for: game.id), options: .atomic)
        } catch {
            errorMessage = "Your last change couldn't be saved. \(error.localizedDescription)"
        }
    }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var unreadable = 0
        for file in files where file.pathExtension == "json" {
            do {
                games.append(try JSONDecoder().decode(Game.self, from: Data(contentsOf: file)))
            } catch {
                unreadable += 1
            }
        }
        games.sort { $0.updatedAt > $1.updatedAt }
        if unreadable > 0 {
            errorMessage = "\(unreadable) saved game\(unreadable == 1 ? "" : "s") couldn't be opened."
        }
    }
}
