import CardTallyCore
import SwiftUI

/// One cell of the scoreboard: whose score, and for which round.
struct ScoreTarget: Identifiable, Hashable {
    let playerID: UUID
    let round: Int
    /// Go straight to the camera instead of showing the score first.
    var opensCamera = false

    var id: String { "\(playerID)-\(round)" }
}

struct ScoreboardView: View {
    @Environment(GameStore.self) private var store
    @Environment(ShareHost.self) private var host
    @Environment(\.dismiss) private var dismiss
    let gameID: UUID
    let onPlayAgain: (UUID) -> Void

    @State private var target: ScoreTarget?
    @State private var isShowingResults = false
    @State private var isEditingPlayers = false
    @State private var isConfirmingEnd = false
    @State private var isWarningUnscored = false
    @State private var isShowingTie = false
    @State private var isSharing = false

    var body: some View {
        if let game = store.game(gameID) {
            content(game)
        } else {
            ContentUnavailableView("Game not found", systemImage: "questionmark.folder")
        }
    }

    private func content(_ game: Game) -> some View {
        ScoreGrid(game: game) { target = ScoreTarget(playerID: $0, round: $1) }
            .navigationTitle(game.isOver ? "Final Scores" : "Round \(game.rounds.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if host.isSharing(gameID) {
                    ToolbarItem(placement: .topBarTrailing) { sharingButton }
                }
                ToolbarItem(placement: .topBarTrailing) { menu(game) }
            }
            .safeAreaInset(edge: .bottom) { bottomBar(game) }
            .sheet(item: $target) { ScoreEntryView(gameID: gameID, target: $0) }
            .sheet(isPresented: $isShowingResults) {
                ResultsView(game: game) {
                    isShowingResults = false
                    playAgain(game)
                }
            }
            .sheet(isPresented: $isEditingPlayers) { EditPlayersView(game: game) }
            .sheet(isPresented: $isSharing) { ShareGameView(gameID: gameID) }
            .keepsScreenAwake(host.isSharing(gameID))
            .alert("Still waiting for \(unscoredNames(game))", isPresented: $isWarningUnscored) {
                Button("Add Scores") { scoreNext(game) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Everyone needs a score before the round can finish. A busted player scores 0.")
            }
            .alert("It's a tie!", isPresented: $isShowingTie) {
                Button("Play Another Round") { store.update(gameID) { $0.startNextRound() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The leaders have the same score, so play another round to find the winner.")
            }
            .alert("End this game?", isPresented: $isConfirmingEnd) {
                Button("End Game", role: .destructive) {
                    store.update(gameID) { $0.isEndedEarly = true }
                    isShowingResults = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It moves to your past games. You can resume it later.")
            }
    }

    private func menu(_ game: Game) -> some View {
        Menu("More", systemImage: "ellipsis.circle") {
            Button("Edit Players", systemImage: "person.2") { isEditingPlayers = true }
            Button(host.isSharing(gameID) ? "Sharing" : "Share Game", systemImage: "person.2.wave.2") { isSharing = true }
            Button("New Game, Same Players", systemImage: "arrow.counterclockwise") { playAgain(game) }
            if game.isEndedEarly {
                Button("Resume Game", systemImage: "play") { store.update(gameID) { $0.isEndedEarly = false } }
            } else if !game.isOver {
                Button("End Game", systemImage: "flag.checkered") { isConfirmingEnd = true }
            }
        }
    }

    /// Shows how many phones are connected, and opens the code and the list of phones.
    private var sharingButton: some View {
        let count = host.server?.guests.count ?? 0
        // A custom view, because the navigation bar reads a plain Label's text and ignores its accessibility label.
        return Button { isSharing = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "person.2.wave.2")
                Text("\(count)")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sharing, \(count) \(count == 1 ? "phone" : "phones") connected")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("sharing-status")
        }
    }

    @ViewBuilder private func bottomBar(_ game: Game) -> some View {
        Group {
            if game.isOver {
                Button { isShowingResults = true } label: {
                    Label("See Results", systemImage: "trophy").bigButtonLabel()
                }
                .buttonStyle(.borderedProminent)
            } else if let next = game.unscoredPlayers(round: game.rounds.count - 1).first {
                ButtonRow {
                    Button { scoreNext(game) } label: {
                        Label("Score \(next.name)", systemImage: "camera").lineLimit(1).bigButtonLabel()
                    }
                    .buttonStyle(.borderedProminent)
                    Button { isWarningUnscored = true } label: {
                        Text("Finish Round").font(.headline).lineLimit(1).frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Button { finishRound(game) } label: {
                    Label("Finish Round", systemImage: "checkmark").bigButtonLabel()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.bar)
    }

    private func unscoredNames(_ game: Game) -> String {
        game.unscoredPlayers(round: game.rounds.count - 1).map(\.name).formatted(.list(type: .and))
    }

    private func scoreNext(_ game: Game) {
        let round = game.rounds.count - 1
        guard let player = game.unscoredPlayers(round: round).first else { return }
        target = ScoreTarget(playerID: player.id, round: round, opensCamera: true)
    }

    private func finishRound(_ game: Game) {
        if case .tied = game.outcome {
            isShowingTie = true
        } else {
            store.update(gameID) { $0.startNextRound() }
        }
    }

    private func playAgain(_ game: Game) {
        let players = game.players.map { Player(name: $0.name) }
        let new = Game(deck: game.deck, players: players)
        store.add(new)
        host.moveSharing(from: game.id, to: new.id)
        onPlayAgain(new.id)
    }
}
