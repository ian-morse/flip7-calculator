import CardTallyCore
import SwiftUI

struct ResultsView: View {
    @Environment(\.dismiss) private var dismiss
    let game: Game
    /// Nil on a guest's phone, where only the owner can start a new game.
    let onPlayAgain: (() -> Void)?

    private var standings: [(player: Player, total: Int)] {
        game.players.map { (player: $0, total: game.total(for: $0.id)) }.sorted { $0.total > $1.total }
    }

    private var headline: String {
        guard let best = standings.first else { return "Game over" }
        let leaders = standings.filter { $0.total == best.total }.map(\.player.name)
        return leaders.count == 1
            ? "\(leaders[0]) wins!" : "\(leaders.formatted(.list(type: .and))) tied"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "trophy.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(.yellow)
                            .accessibilityHidden(true)
                        Text(headline)
                            .font(.largeTitle.bold())
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section("Final scores") {
                    ForEach(standings, id: \.player.id) { standing in
                        HStack {
                            // Tied players share a place.
                            let place = standings.filter { $0.total > standing.total }.count + 1
                            Text("\(place).").foregroundStyle(.secondary)
                            Text(standing.player.name)
                            Spacer()
                            Text("\(standing.total)").bold().monospacedDigit()
                        }
                        .font(.title3)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                if let onPlayAgain {
                    Button(action: onPlayAgain) {
                        Label("Play Again", systemImage: "arrow.counterclockwise").bigButtonLabel()
                    }
                    .buttonStyle(.borderedProminent)
                    .padding()
                }
            }
        }
    }
}
