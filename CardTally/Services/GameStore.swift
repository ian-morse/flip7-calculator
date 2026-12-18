import CardTallyCore
import Foundation
import Observation

/// Every game, saved on this phone as one JSON file each.
///
/// Screens read games by ID and change them through `update`, so a shared game can later
/// send the same changes to other phones.
@Observable
final class GameStore {
    private(set) var games: [Game] = []
    /// Set when saving or deleting fails, so the player isn't left thinking a score was kept.
    var errorMessage: String?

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
    }

    // MARK: Reading

    func game(_ id: UUID) -> Game? { games.first { $0.id == id } }

    var gamesInProgress: [Game] { games.filter { !$0.isOver } }
    var pastGames: [Game] { games.filter(\.isOver) }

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
        games.sort { $0.updatedAt > $1.updatedAt }
    }

    func delete(_ ids: some Sequence<UUID>) {
        for id in ids {
            do {
                try FileManager.default.removeItem(at: file(for: id))
                games.removeAll { $0.id == id }
            } catch {
                errorMessage = "That game couldn't be deleted. \(error.localizedDescription)"
            }
        }
    }

    func pastGames(olderThanDays days: Int) -> [Game] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 24 * 60 * 60)
        return pastGames.filter { $0.updatedAt < cutoff }
    }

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
