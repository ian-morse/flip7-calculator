import CardTallyCore
import SwiftUI

struct NewGameView: View {
    @Environment(GameStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let onStart: (Game) -> Void

    @State private var deck = Deck.original
    @State private var players = [Player(name: ""), Player(name: "")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Deck", selection: $deck) {
                        ForEach(Deck.allCases, id: \.self) { Text($0.title) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Which deck?")
                } footer: {
                    Text(deck.summary)
                }
                PlayerListEditor(players: $players, suggestions: store.recentNames)
            }
            .navigationTitle("New Game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        onStart(Game(deck: deck, players: PlayerListEditor.named(players)))
                        dismiss()
                    }
                    .disabled(PlayerListEditor.problem(with: players) != nil)
                }
            }
            .onAppear { if let last = store.games.first { deck = last.deck } }
        }
    }
}

struct EditPlayersView: View {
    @Environment(GameStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let game: Game
    @State private var players: [Player]
    @State private var isConfirmingRemoval = false

    init(game: Game) {
        self.game = game
        _players = State(initialValue: game.players)
    }

    private var removed: [Player] {
        let kept = Set(PlayerListEditor.named(players).map(\.id))
        return game.players.filter { !kept.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Form { PlayerListEditor(players: $players, suggestions: store.recentNames) }
                .navigationTitle("Edit Players")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { if removed.isEmpty { save() } else { isConfirmingRemoval = true } }
                            .disabled(PlayerListEditor.problem(with: players) != nil)
                    }
                }
                .alert("Remove \(removed.map(\.name).formatted(.list(type: .and)))?", isPresented: $isConfirmingRemoval) {
                    Button("Remove", role: .destructive, action: save)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Their scores will be deleted from this game.")
                }
        }
    }

    private func save() {
        store.update(game.id) { game in
            for player in removed {
                for round in game.rounds.indices { game.clearEntry(for: player.id, round: round) }
            }
            game.players = PlayerListEditor.named(players)
        }
        dismiss()
    }
}
