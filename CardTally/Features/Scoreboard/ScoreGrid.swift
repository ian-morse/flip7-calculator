import CardTallyCore
import SwiftUI

/// Players across the top, rounds down the side. Names and round numbers stay put while the scores scroll.
struct ScoreGrid: View {
    let game: Game
    /// Which cells can be opened. On a guest's phone, only their own cell in the current round.
    var canSelect: (_ playerID: UUID, _ round: Int) -> Bool = { _, _ in true }
    /// Tells VoiceOver users why a cell can't be opened.
    var lockedHint: (_ playerID: UUID, _ round: Int) -> String = { _, _ in "" }
    let onSelect: (_ playerID: UUID, _ round: Int) -> Void

    @State private var horizontalOffset: CGFloat = 0
    @ScaledMetric private var minimumColumnWidth: CGFloat = 96
    @ScaledMetric private var roundColumnWidth: CGFloat = 56
    @ScaledMetric private var rowHeight: CGFloat = 68

    var body: some View {
        GeometryReader { geometry in
            let available = geometry.size.width - roundColumnWidth
            let columnWidth = max(minimumColumnWidth, available / CGFloat(max(1, game.players.count)))
            VStack(spacing: 0) {
                header(columnWidth: columnWidth, available: available)
                Divider()
                GeometryReader { viewport in
                    ScrollView {
                        HStack(alignment: .top, spacing: 0) {
                            roundNumbers
                            ScrollView(.horizontal) {
                                rows(columnWidth: columnWidth)
                                    // Fill the screen so a swipe below the last round still scrolls sideways.
                                    .frame(minHeight: viewport.size.height, alignment: .top)
                            }
                            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, offset in
                                horizontalOffset = offset
                            }
                        }
                    }
                    .defaultScrollAnchor(.bottom, for: .sizeChanges)
                }
            }
        }
    }

    private func header(columnWidth: CGFloat, available: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text("Round")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .frame(width: roundColumnWidth)
            HStack(spacing: 0) {
                ForEach(game.players) { player in
                    Text(player.name)
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 4)
                        .frame(width: columnWidth)
                }
            }
            .offset(x: -horizontalOffset)
            .frame(width: max(0, available), alignment: .leading)
            .clipped()
        }
        .padding(.vertical, 10)
        .background(.bar)
        .accessibilityHidden(true) // Each cell already says the name.
    }

    private var roundNumbers: some View {
        VStack(spacing: 0) {
            ForEach(game.rounds.indices, id: \.self) { round in
                Text("\(round + 1)")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .frame(width: roundColumnWidth, height: rowHeight)
                    .background(rowColor(round))
            }
        }
        .accessibilityHidden(true)
    }

    private func rows(columnWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(game.rounds.indices, id: \.self) { round in
                HStack(spacing: 0) {
                    ForEach(game.players) { player in
                        if canSelect(player.id, round) {
                            Button { onSelect(player.id, round) } label: {
                                ScoreCell(game: game, player: player, round: round, isSelectable: true, hint: "Opens the score")
                                    .frame(width: columnWidth, height: rowHeight)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        } else {
                            ScoreCell(game: game, player: player, round: round, isSelectable: false, hint: lockedHint(player.id, round))
                                .frame(width: columnWidth, height: rowHeight)
                        }
                    }
                }
                .background(rowColor(round))
            }
        }
    }

    private func rowColor(_ round: Int) -> Color {
        round.isMultiple(of: 2) ? .clear : Color(.secondarySystemBackground)
    }
}

private struct ScoreCell: View {
    let game: Game
    let player: Player
    let round: Int
    let isSelectable: Bool
    let hint: String

    var body: some View {
        let entry = game.rounds[round].entry(for: player.id)
        let total = game.total(for: player.id, through: round)
        VStack(spacing: 2) {
            if let entry {
                let points = entry.points(deck: game.deck)
                Text("\(total)")
                    .font(.title2.bold())
                    .monospacedDigit()
                Text(isBust(entry) ? "Bust" : points.formatted(.number.sign(strategy: .always())))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if isSelectable {
                Image(systemName: "plus.circle")
                    .font(.title2)
                    .foregroundStyle(.tint)
            } else {
                Text("–")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(entry, total: total))
        .accessibilityHint(hint)
    }

    private func isBust(_ entry: ScoreEntry) -> Bool { entry.isBusted && entry.manualPoints == nil }

    private func spoken(_ entry: ScoreEntry?, total: Int) -> String {
        let place = "\(player.name), round \(round + 1)"
        guard let entry else { return "\(place), no score yet" }
        let result = isBust(entry) ? "busted" : "\(entry.points(deck: game.deck)) points"
        return "\(place), \(result), total \(total)"
    }
}
