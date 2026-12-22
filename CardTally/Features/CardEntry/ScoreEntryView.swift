import CardTallyCore
import SwiftUI

/// Score one player for one round: scan, pick cards, type a number or mark a bust, then check and save.
struct ScoreEntryView: View {
    @Environment(GameStore.self) private var store
    @Environment(ShareGuest.self) private var guest
    @Environment(\.dismiss) private var dismiss
    let gameID: UUID
    /// Opened with the camera button, so moving on to the next player opens the camera too.
    private let scansEachPlayer: Bool

    @State private var target: ScoreTarget
    @State private var draft = ScoreDraft()
    @State private var isScanning = false
    @State private var isAddingCards = false
    @State private var isTyping = false
    @State private var typedScore = ""
    @State private var cardToFix: ScoreDraft.DraftCard?
    /// On a guest's phone: waiting for the owner's phone to accept the score.
    @State private var isSending = false
    @State private var sendProblem: String?

    @ScaledMetric private var minimumTileWidth: CGFloat = 68

    init(gameID: UUID, target: ScoreTarget) {
        self.gameID = gameID
        scansEachPlayer = target.opensCamera
        _target = State(initialValue: target)
    }

    var body: some View {
        if let game = store.game(gameID), let player = game.players.first(where: { $0.id == target.playerID }) {
            NavigationStack { content(game, player) }
                .onAppear { load(game) }
        }
    }

    private func content(_ game: Game, _ player: Player) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                scoreSummary(game, player)
                warnings(game)
                cardGrid
                actions
            }
            .padding()
        }
        .navigationTitle("\(player.name), Round \(target.round + 1)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            if game.rounds[target.round].entry(for: player.id) != nil {
                ToolbarItem(placement: .destructiveAction) {
                    Button("Clear Score") {
                        if isGuestGame {
                            send { try await guest.clearEntry(round: target.round) }
                        } else {
                            store.update(gameID) { $0.clearEntry(for: player.id, round: target.round) }
                            dismiss()
                        }
                    }
                    .disabled(isSending)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { saveBar(game, player) }
        .fullScreenCover(isPresented: $isScanning) {
            ScanView(title: "\(player.name), Round \(target.round + 1)", deck: game.deck) { draft.apply($0) }
        }
        .sheet(isPresented: $isAddingCards) {
            CardPickerView(
                deck: game.deck, title: "Add Cards",
                counts: Dictionary(grouping: draft.plainCards, by: { $0 }).mapValues(\.count),
                onRemove: { draft.removeOne($0) }
            ) { draft.add($0) }
        }
        .sheet(item: $cardToFix) { fixing in
            CardPickerView(deck: game.deck, title: "Change \(fixing.card.symbol) to", closesAfterPick: true) {
                draft.replace(fixing.id, with: $0)
            }
        }
        .alert("Score not saved", isPresented: Binding(
            get: { sendProblem != nil }, set: { if !$0 { sendProblem = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(sendProblem ?? "")
        }
        .alert("Type the score", isPresented: $isTyping) {
            TextField("Score", text: $typedScore).keyboardType(.numbersAndPunctuation)
            Button("OK") {
                let cleaned = typedScore.trimmingCharacters(in: .whitespaces)
                // Keep totals sane if someone leans on the keyboard.
                if let points = Int(cleaned), abs(points) <= ScoreEntry.typedPointsLimit {
                    draft.manualPoints = points
                    draft.isBusted = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This is used instead of the cards.")
        }
    }

    // MARK: Score

    private func scoreSummary(_ game: Game, _ player: Player) -> some View {
        let points = draft.entry(for: player.id).points(deck: game.deck)
        let steps = draft.manualPoints == nil && !draft.isBusted
            ? ScoreBreakdown.steps(for: draft.plainCards, deck: game.deck) : []
        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text(draft.isEmpty ? "–" : "\(points)")
                    .font(.system(size: 72, weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                    .accessibilityLabel(draft.isEmpty ? "No score yet" : "\(points) points")
                    .accessibilityIdentifier("round-score")
                if !draft.isEmpty {
                    Button("Read aloud", systemImage: "speaker.wave.2.fill") {
                        Speaker.say(draft.isBusted ? "\(player.name) busted. 0 points." : "\(player.name) scored \(points) points.")
                    }
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                }
            }
            if draft.manualPoints != nil {
                Text("Typed in by hand").foregroundStyle(.secondary)
            } else if draft.isBusted {
                Text("Busted").font(.title3.bold())
            }
            ForEach(steps, id: \.self) { Text($0).font(.title3.monospacedDigit()) }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Warnings

    @ViewBuilder private func warnings(_ game: Game) -> some View {
        if !draft.isBusted && draft.manualPoints == nil {
            let issues = ScoreCalculator.score(draft.plainCards, deck: game.deck).issues
            VStack(spacing: 10) {
                if draft.unreadableCount > 0 {
                    warning("I couldn't read \(draft.unreadableCount == 1 ? "a card" : "\(draft.unreadableCount) cards"). Add anything that's missing.")
                }
                if draft.cards.contains(where: \.needsCheck) {
                    warning("I'm not sure about the cards marked with a question mark. Tap one to fix it.")
                }
                ForEach(issues.indices, id: \.self) { index in
                    warning(message(for: issues[index]), offersBust: isDuplicateNumber(issues[index]))
                }
            }
        }
    }

    private func warning(_ text: String, offersBust: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
            if offersBust {
                Button("Yes, Busted") { draft.isBusted = true }.buttonStyle(.bordered)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.orange.opacity(0.2), in: .rect(cornerRadius: 12))
    }

    private func isDuplicateNumber(_ issue: ScoreBreakdown.Issue) -> Bool {
        if case .duplicateNumber = issue { return true }
        return false
    }

    private func message(for issue: ScoreBreakdown.Issue) -> String {
        switch issue {
        case .duplicateNumber(let value): "There's more than one \(value). Is that a bust? If not, remove the extra card."
        case .duplicateModifier(let card): "The deck only has one \(card.symbol) card. Please check."
        case .tooManyNumbers(let count): "That's \(count) number cards, but a round stops at 7. Please check."
        case .wrongDeck(let card): "\(card.symbol) isn't in this deck. Please check."
        }
    }

    // MARK: Cards

    @ViewBuilder private var cardGrid: some View {
        if !draft.cards.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumTileWidth), spacing: 12)], spacing: 12) {
                ForEach(draft.cards) { item in
                    Menu {
                        if item.needsCheck {
                            Button("It's Right", systemImage: "checkmark") { draft.replace(item.id, with: item.card) }
                        }
                        Button("Change Card", systemImage: "pencil") { cardToFix = item }
                        Button("Remove Card", systemImage: "trash", role: .destructive) { draft.remove(item.id) }
                    } label: {
                        CardTile(card: item.card, needsCheck: item.needsCheck)
                    }
                    .buttonStyle(.plain)
                }
            }
            .opacity(draft.isBusted || draft.manualPoints != nil ? 0.4 : 1)
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button { isScanning = true } label: {
                Label(draft.cards.isEmpty ? "Scan Cards" : "Scan Again", systemImage: "camera").bigButtonLabel()
            }
            Button { isAddingCards = true } label: {
                Label("Add Cards by Hand", systemImage: "plus.rectangle.on.rectangle").bigButtonLabel()
            }
            Button {
                draft.isBusted.toggle()
                draft.manualPoints = nil
            } label: {
                Label(draft.isBusted ? "Not Busted" : "Busted", systemImage: draft.isBusted ? "arrow.uturn.backward" : "xmark")
                    .bigButtonLabel()
            }
            if draft.manualPoints == nil {
                Button {
                    typedScore = ""
                    isTyping = true
                } label: {
                    Label("Type a Score", systemImage: "keyboard").bigButtonLabel()
                }
            } else {
                Button { draft.manualPoints = nil } label: {
                    Label("Remove Typed Score", systemImage: "arrow.uturn.backward").bigButtonLabel()
                }
            }
        }
        .buttonStyle(.bordered)
    }

    // MARK: Saving

    @ViewBuilder private func saveBar(_ game: Game, _ player: Player) -> some View {
        // A guest scores only themselves, so there is no next player.
        let next = isGuestGame ? nil : game.unscoredPlayers(round: target.round).first { $0.id != player.id }
        ButtonRow {
            Button { save(then: nil) } label: {
                if isSending {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Sending…")
                    }
                    .bigButtonLabel()
                } else {
                    Text("Save").bigButtonLabel()
                }
            }
            .buttonStyle(.borderedProminent)
            if let next {
                Button { save(then: next) } label: {
                    Text("Save, Next: \(next.name)").font(.headline).lineLimit(1).frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
            }
        }
        .disabled(draft.isEmpty || isSending)
        .padding()
        .background(.bar)
    }

    private func load(_ game: Game) {
        guard draft.isEmpty else { return }
        draft = ScoreDraft(entry: game.rounds[target.round].entry(for: target.playerID))
        if target.opensCamera {
            target.opensCamera = false
            isScanning = true
        }
    }

    /// A copy of a game shared by another phone. Scores go to that phone, which saves them and sends them back.
    private var isGuestGame: Bool { store.guestRecords[gameID] != nil }

    private func send(_ request: @escaping () async throws -> Void) {
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await request()
                dismiss()
            } catch let rejection as ShareRejection {
                sendProblem = rejection.explanation(owner: store.guestRecords[gameID]?.ownerName ?? "the owner")
            } catch {
                sendProblem = "Lost touch with the phone sharing the game. Your cards are still here: try again in a moment."
            }
        }
    }

    private func save(then next: Player?) {
        if isGuestGame {
            let entry = draft.entry(for: target.playerID)
            let round = target.round
            send { try await guest.setEntry(entry, round: round) }
            return
        }
        store.update(gameID) { $0.setEntry(draft.entry(for: target.playerID), round: target.round) }
        if let next {
            target = ScoreTarget(playerID: next.id, round: target.round)
            draft = ScoreDraft()
            isScanning = scansEachPlayer
        } else {
            dismiss()
        }
    }
}
