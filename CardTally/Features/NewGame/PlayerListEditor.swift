import CardTallyCore
import SwiftUI

/// Add, rename, reorder and remove players. Shared by New Game and Edit Players.
struct PlayerListEditor: View {
    @Binding var players: [Player]
    var suggestions: [String]
    @FocusState private var focused: UUID?

    var body: some View {
        Section {
            ForEach($players) { $player in
                TextField("Player name", text: $player.name)
                    .font(.title3)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focused, equals: player.id)
                    .onSubmit { focusNext(after: player.id) }
            }
            .onDelete { players.remove(atOffsets: $0) }
            .onMove { players.move(fromOffsets: $0, toOffset: $1) }

            Button("Add Player", systemImage: "person.badge.plus", action: addPlayer)
        } header: {
            Text("Players")
        } footer: {
            if let problem = Self.problem(with: players) {
                Text(problem)
            } else {
                Text("Swipe to remove a player. Touch and hold to change the order.")
            }
        }

        if !unusedSuggestions.isEmpty {
            Section("Played before") {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(unusedSuggestions, id: \.self) { name in
                            Button(name) { add(name) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .accessibilityLabel("Add \(name)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    /// Why these players can't be used yet, or nil when they're fine. Empty rows are ignored.
    static func problem(with players: [Player]) -> String? {
        let names = named(players).map { $0.name.lowercased() }
        if names.isEmpty { return "Add at least one player." }
        if Set(names).count < names.count { return "Two players have the same name. Please change one." }
        return nil
    }

    /// Players with a name, tidied up.
    static func named(_ players: [Player]) -> [Player] {
        players.compactMap { player in
            let name = player.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : Player(id: player.id, name: name)
        }
    }

    private var unusedSuggestions: [String] {
        let used = Set(Self.named(players).map { $0.name.lowercased() })
        return Array(suggestions.filter { !used.contains($0.lowercased()) }.prefix(12))
    }

    private func focusNext(after id: UUID) {
        guard let index = players.firstIndex(where: { $0.id == id }) else { return }
        if index + 1 < players.count {
            focused = players[index + 1].id
        } else if !players[index].name.isEmpty {
            addPlayer()
        }
    }

    private func addPlayer() {
        let player = Player(name: "")
        players.append(player)
        focused = player.id
    }

    private func add(_ name: String) {
        if let empty = players.firstIndex(where: { $0.name.isEmpty }) {
            players[empty].name = name
        } else {
            players.append(Player(name: name))
        }
    }
}
