import CardTallyCore
import SwiftUI

/// Share a game with phones at the table: pick which player you are, then read out the code.
/// While sharing, shows who has joined, lets the owner free up a player, and stops sharing.
struct ShareGameView: View {
    @Environment(GameStore.self) private var store
    @Environment(ShareHost.self) private var host
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let gameID: UUID

    @State private var ownerID: UUID?
    @State private var isConfirmingStop = false

    var body: some View {
        NavigationStack {
            Group {
                if let game = store.game(gameID) {
                    if host.isSharing(gameID), let server = host.server {
                        sharing(game, server)
                    } else {
                        start(game)
                    }
                }
            }
            .navigationTitle("Share Game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    // MARK: Before sharing

    private func start(_ game: Game) -> some View {
        Form {
            Section {
                Text("Friends at the table can join from their own phones and score themselves. Phones connect directly to each other. Nothing goes on the internet.")
            }
            Section {
                ForEach(game.players) { player in
                    Button { ownerID = player.id } label: {
                        HStack {
                            Text(player.name).foregroundStyle(.primary)
                            Spacer()
                            if ownerID == player.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .accessibilityAddTraits(ownerID == player.id ? .isSelected : [])
                }
            } header: {
                Text("Which player are you?")
            } footer: {
                if let other = otherSharedGameName {
                    Text("This stops sharing \(other).")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                if let ownerID { host.share(gameID, ownerPlayerID: ownerID) }
            } label: {
                Label("Start Sharing", systemImage: "person.2.wave.2").bigButtonLabel()
            }
            .buttonStyle(.borderedProminent)
            .disabled(ownerID == nil)
            .padding()
            .background(.bar)
        }
        .onAppear { if ownerID == nil, game.players.count == 1 { ownerID = game.players[0].id } }
    }

    private var otherSharedGameName: String? {
        guard let id = host.gameID, id != gameID, let game = store.game(id), let server = host.server else { return nil }
        let owner = game.players.first { $0.id == server.session.ownerPlayerID }?.name ?? ""
        return ShareService.advertisedName(owner: owner)
    }

    // MARK: While sharing

    private func sharing(_ game: Game, _ server: ShareServer) -> some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Text(server.session.pin.spaced)
                        .font(.largeTitle.monospaced().bold())
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .textSelection(.enabled)
                        .accessibilityLabel("Code: \(server.session.pin.spoken)")
                        .accessibilityIdentifier("share-code")
                    Text("On each phone, open Card Tally, tap Join Game, then enter this code.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                status(server.state)
            }
            Section("Phones") {
                let phones = host.phones
                if phones.isEmpty {
                    Text("No phones yet.").foregroundStyle(.secondary)
                }
                ForEach(phones) { phone in
                    row(phone, in: game)
                }
            }
            Section {
                Button("Stop Sharing", role: .destructive) { isConfirmingStop = true }
            }
        }
        .alert("Stop sharing?", isPresented: $isConfirmingStop) {
            Button("Stop Sharing", role: .destructive) { host.stop() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The other phones will be disconnected. Their scores stay in this game.")
        }
    }

    @ViewBuilder private func status(_ state: ShareServer.State) -> some View {
        switch state {
        case .idle, .starting:
            Label("Getting ready…", systemImage: "hourglass")
        case .listening, .paused, .stopped:
            EmptyView()
        case .localNetworkDenied:
            VStack(alignment: .leading, spacing: 8) {
                Label("Card Tally needs Local Network to share games.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Open Settings, tap Card Tally, and turn on Local Network.")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.bordered)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label("Sharing isn't working right now.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message).foregroundStyle(.secondary)
                Button("Try Again") {
                    host.pause()
                    host.resume()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func row(_ phone: ShareHost.Phone, in game: Game) -> some View {
        let name = phone.playerID.flatMap { id in game.players.first { $0.id == id }?.name }
        let status = phone.playerID == nil ? "Choosing a name…" : phone.isConnected ? "Connected" : "Away"
        return SplitRow {
            VStack(alignment: .leading) {
                Text(name ?? "New phone")
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } trailing: {
            if let playerID = phone.playerID, let name {
                Button("Release") { host.release(playerID: playerID) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Release \(name)")
                    .accessibilityHint("Lets someone else pick \(name).")
            }
        }
    }
}
