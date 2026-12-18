import CardTallyCore
import SwiftUI

struct HomeView: View {
    @Environment(GameStore.self) private var store
    @State private var path: [UUID] = []
    @State private var isStartingGame = false
    @State private var isJoiningGame = false
    @State private var isCleaningUp = false

    private static let oldGameDays = 30

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            List {
                section("In progress", games: store.gamesInProgress)
                section("Past games", games: store.pastGames)
            }
            .overlay {
                if store.games.isEmpty {
                    ContentUnavailableView(
                        "No games yet", systemImage: "rectangle.stack",
                        description: Text("Tap New Game, add your players, and start scoring. Or tap Join Game to score in a friend's game.")
                    )
                }
            }
            .navigationTitle("Card Tally")
            .navigationDestination(for: UUID.self) { id in
                if store.guestRecords[id] != nil {
                    GuestScoreboardView(gameID: id, onOpen: { path = [$0] })
                } else {
                    ScoreboardView(gameID: id, onPlayAgain: { path = [$0] })
                }
            }
            .toolbar {
                if !store.pastGames.isEmpty {
                    Button("Clean Up", systemImage: "trash") { isCleaningUp = true }
                        .confirmationDialog("Clean up past games?", isPresented: $isCleaningUp, titleVisibility: .visible) {
                            cleanUpButtons
                        } message: {
                            Text("Games in progress are kept. This can't be undone.")
                        }
                }
            }
            .safeAreaInset(edge: .bottom) {
                ButtonRow {
                    Button { isStartingGame = true } label: {
                        Label("New Game", systemImage: "plus").bigButtonLabel()
                    }
                    .buttonStyle(.borderedProminent)
                    Button { isJoiningGame = true } label: {
                        Label("Join Game", systemImage: "person.2.wave.2").bigButtonLabel()
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
                .background(.bar)
            }
        }
        .sheet(isPresented: $isJoiningGame) {
            JoinGameView { path = [$0] }
        }
        .sheet(isPresented: $isStartingGame) {
            NewGameView { game in
                store.add(game)
                path = [game.id]
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    @ViewBuilder private func section(_ title: String, games: [Game]) -> some View {
        if !games.isEmpty {
            Section(title) {
                ForEach(games) { game in
                    NavigationLink(value: game.id) { GameRow(game: game, record: store.guestRecords[game.id]) }
                }
                .onDelete { offsets in store.delete(offsets.map { games[$0].id }) }
            }
        }
    }

    @ViewBuilder private var cleanUpButtons: some View {
        let old = store.pastGames(olderThanDays: Self.oldGameDays)
        if !old.isEmpty {
            Button("Delete \(old.count) older than \(Self.oldGameDays) days", role: .destructive) {
                store.delete(old.map(\.id))
            }
        }
        Button("Delete all \(store.pastGames.count) past games", role: .destructive) {
            store.delete(store.pastGames.map(\.id))
        }
        Button("Cancel", role: .cancel) {}
    }
}

private struct GameRow: View {
    let game: Game
    /// Set for a game joined from another phone.
    let record: GuestRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(game.players.map(\.name).formatted(.list(type: .and)))
                .font(.headline)
            if let record {
                Label(record.gameName, systemImage: "person.2.wave.2")
                    .font(.subheadline)
                    .foregroundStyle(.tint)
            }
            Text(status)
                .font(.subheadline)
            Text("\(game.deck.title) · \(game.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private var status: String {
        if case .won(let id) = game.outcome, let winner = game.players.first(where: { $0.id == id }) {
            return "\(winner.name) won with \(game.total(for: id))"
        }
        if let record, record.status != .active, !game.isOver { return "Your copy, up to round \(game.rounds.count)" }
        return game.isEndedEarly ? "Ended early, round \(game.rounds.count)" : "Round \(game.rounds.count)"
    }
}
