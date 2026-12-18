import CardTallyCore
import SwiftUI

/// The scoreboard on a guest's phone: the owner's game, updating live, where only this player's score in the current
/// round can be changed. After sharing ends it stays as a read-only copy.
struct GuestScoreboardView: View {
    @Environment(GameStore.self) private var store
    @Environment(ShareGuest.self) private var guest
    let gameID: UUID
    /// Opens another game, such as the owner's next one.
    let onOpen: (UUID) -> Void

    @State private var target: ScoreTarget?
    /// What to show once the score screen has closed. Two sheets can't be open at once.
    @State private var next: Next?
    @State private var isShowingResults = false
    @State private var isClaiming = false
    @State private var isConfirmingLeave = false
    @State private var isJoiningAgain = false
    @State private var isRejoining = false
    @State private var rejoinProblem: String?

    private enum Next { case results, claim }

    private func show(_ what: Next) {
        switch what {
        case .results: isShowingResults = true
        case .claim: isClaiming = true
        }
    }

    var body: some View {
        if let game = store.game(gameID), let record = store.guestRecords[gameID] {
            content(game, record)
        } else {
            ContentUnavailableView("Game not found", systemImage: "questionmark.folder")
        }
    }

    private var isJoined: Bool { guest.isJoined(gameID) }
    private var mine: SharedGame? { isJoined ? guest.shared : nil }
    private var isConnected: Bool { isJoined && guest.connection == .connected }

    private func content(_ game: Game, _ record: GuestRecord) -> some View {
        ScoreGrid(game: game, canSelect: { player, round in
            isConnected && mine?.guestMayEdit(playerID: player, round: round) == true
        }, lockedHint: { player, round in
            lockedHint(game, record, player: player, round: round)
        }) { target = ScoreTarget(playerID: $0, round: $1) }
            .navigationTitle(game.isOver ? "Final Scores" : "Round \(game.rounds.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isJoined {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("More", systemImage: "ellipsis.circle") {
                            Button("Leave Game", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                                isConfirmingLeave = true
                            }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { banner(game, record) }
            .safeAreaInset(edge: .bottom) { bottomBar(game) }
            .sheet(item: $target, onDismiss: {
                if let next { show(next) }
                next = nil
            }) { ScoreEntryView(gameID: gameID, target: $0) }
            .sheet(isPresented: $isShowingResults) { ResultsView(game: game, onPlayAgain: nil) }
            .sheet(isPresented: $isClaiming) {
                NavigationStack {
                    ClaimPlayerView { isClaiming = false }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isClaiming = false } }
                        }
                }
            }
            .sheet(isPresented: $isJoiningAgain) { JoinGameView(onJoined: onOpen) }
            .alert("Leave \(record.gameName)?", isPresented: $isConfirmingLeave) {
                Button("Leave", role: .destructive) { guest.leave() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your scores so far stay in the game, and someone else can pick your name.")
            }
            .onChange(of: guest.wasReleased, initial: true) {
                if guest.wasReleased, isJoined {
                    guest.wasReleased = false
                    if target == nil {
                        show(.claim)
                    } else {
                        next = .claim
                        target = nil
                    }
                }
            }
            .onChange(of: game.isOver) {
                // This player's own score may have ended the game, with the score screen still closing.
                guard game.isOver else { return }
                if target == nil { show(.results) } else { next = .results }
            }
    }

    private func lockedHint(_ game: Game, _ record: GuestRecord, player: UUID, round: Int) -> String {
        if !isJoined { return "This is a copy, so scores can't change." }
        if !isConnected { return "Waiting for \(record.ownerName)'s phone." }
        if game.isOver { return "This game is over." }
        if player != mine?.yourPlayerID { return "You can only score yourself." }
        return "That round is finished. Ask \(record.ownerName) to change it."
    }

    // MARK: Banner

    @ViewBuilder private func banner(_ game: Game, _ record: GuestRecord) -> some View {
        let owner = record.ownerName
        if isJoined {
            if guest.connection != .connected {
                note {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Waiting for \(owner)'s phone…")
                    }
                }
            }
        } else {
            switch record.status {
            case .active:
                EmptyView()
            case .ended(.startedNewGame):
                note {
                    Text(ShareGoodbye.startedNewGame.explanation(owner: owner))
                    if let rejoinProblem { Text(rejoinProblem).font(.subheadline) }
                    Button { joinNewGame(record) } label: {
                        if isRejoining { ProgressView() } else { Text("Join New Game").bold() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRejoining)
                }
            case .ended(let reason):
                note { Text(reason.explanation(owner: owner)) }
            case .codeChanged:
                note {
                    Text("\(owner)'s phone is sharing with a new code.")
                    Button("Join Game") { isJoiningAgain = true }.buttonStyle(.borderedProminent)
                }
            case .left:
                note { Text("You left this game. This is your copy of the scores.") }
            }
        }
    }

    private func note(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.bar)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guest-banner")
    }

    private func joinNewGame(_ record: GuestRecord) {
        isRejoining = true
        rejoinProblem = nil
        Task {
            defer { isRejoining = false }
            do {
                let id = try await guest.join(pin: record.pin, excluding: gameID)
                onOpen(id)
            } catch {
                rejoinProblem = "Couldn't find it yet. Make sure you're close to \(record.ownerName)'s phone, then try again."
            }
        }
    }

    // MARK: Bottom bar

    @ViewBuilder private func bottomBar(_ game: Game) -> some View {
        if game.isOver {
            bar {
                Button { isShowingResults = true } label: {
                    Label("See Results", systemImage: "trophy").bigButtonLabel()
                }
                .buttonStyle(.borderedProminent)
            }
        } else if isConnected, let mine {
            bar {
                if let me = game.players.first(where: { $0.id == mine.yourPlayerID }) {
                    let round = game.rounds.count - 1
                    let isScored = game.rounds[round].entry(for: me.id) != nil
                    Button {
                        target = ScoreTarget(playerID: me.id, round: round, opensCamera: !isScored)
                    } label: {
                        Label(isScored ? "Change My Score" : "Score Me", systemImage: "camera").bigButtonLabel()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button { isClaiming = true } label: {
                        Label("Choose Who You Are", systemImage: "person.crop.circle.badge.questionmark").bigButtonLabel()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        content().padding().background(.bar)
    }
}
