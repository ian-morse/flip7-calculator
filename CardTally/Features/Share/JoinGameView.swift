import CardTallyCore
import SwiftUI

/// Join a game shared by a phone at the table: type its code, optionally after picking the game from the list.
struct JoinGameView: View {
    @Environment(ShareGuest.self) private var guest
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    /// Called with the joined game once this phone knows who it is.
    let onJoined: (UUID) -> Void

    @State private var code = ""
    @State private var target: ShareBrowser.NearbyGame?
    @State private var isJoining = false
    @State private var problem: String?
    @State private var claimingGameID: UUID?
    @FocusState private var isCodeFocused: Bool

    private var parsed: Result<SharePIN, SharePIN.Problem> { SharePIN.parse(code) }

    var body: some View {
        NavigationStack {
            Form {
                codeSection
                nearbySection
            }
            .navigationTitle("Join Game")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { joinBar }
            .navigationDestination(item: $claimingGameID) { id in
                ClaimPlayerView { finish(id) }
            }
        }
        .onAppear {
            guest.browse(true)
            isCodeFocused = true
        }
        .onDisappear { guest.browse(false) }
    }

    // MARK: Code

    private var codeSection: some View {
        Section {
            TextField("6 letters and numbers", text: $code)
                .font(.title.monospaced().bold())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.join)
                .focused($isCodeFocused)
                .onSubmit(join)
                .onChange(of: code) { problem = nil } // Don't rewrite the text here: fast typing loses letters.
                .accessibilityLabel("Code")
                .accessibilityIdentifier("join-code")
        } header: {
            Text(target.map { "Code for \($0.name)" } ?? "Enter the code")
        } footer: {
            if let message = problem ?? typingProblem {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("join-problem")
            } else {
                Text("The code is on the phone sharing the game.")
            }
        }
    }

    /// Shown while typing only for mistakes that can't be fixed by typing more.
    private var typingProblem: String? {
        guard case .failure(let problem) = parsed, problem != .tooShort else { return nil }
        return problem.explanation
    }

    // MARK: Nearby games

    private var nearbySection: some View {
        Section {
            if guest.browser.isLocalNetworkDenied {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Card Tally needs Local Network to find games. Open Settings, tap Card Tally, and turn on Local Network.")
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .buttonStyle(.bordered)
                }
            } else if guest.browser.games.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for games nearby…").foregroundStyle(.secondary)
                }
            }
            ForEach(guest.browser.games) { game in
                Button {
                    target = target == game ? nil : game
                    problem = nil
                    isCodeFocused = true
                } label: {
                    HStack {
                        Text(game.name).foregroundStyle(.primary)
                        Spacer()
                        if target == game { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .accessibilityAddTraits(target == game ? .isSelected : [])
            }
        } header: {
            Text("Nearby games")
        } footer: {
            if !guest.browser.games.isEmpty {
                Text("Picking a game is optional. The code finds it.")
            }
        }
    }

    // MARK: Joining

    private var joinBar: some View {
        Button(action: join) {
            if isJoining {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Joining…")
                }
                .bigButtonLabel()
            } else {
                Text("Join").bigButtonLabel()
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(isJoining || (try? parsed.get()) == nil)
        .padding()
        .background(.bar)
    }

    private func join() {
        guard !isJoining, case .success(let pin) = parsed else { return }
        isJoining = true
        problem = nil
        Task {
            defer { isJoining = false }
            do throws(ShareGuest.JoinError) {
                let id: UUID
                if let target {
                    id = try await guest.join(target, pin: pin)
                } else {
                    id = try await guest.join(pin: pin)
                }
                if guest.shared?.yourPlayerID == nil {
                    claimingGameID = id
                } else {
                    finish(id)
                }
            } catch {
                problem = message(for: error)
            }
        }
    }

    private func finish(_ id: UUID) {
        dismiss()
        onJoined(id)
    }

    private func message(for error: ShareGuest.JoinError) -> String {
        switch error {
        case .noGamesNearby:
            "No games found nearby. Make sure the other phone is sharing, and stay close to it."
        case .notAccepted:
            "Couldn't join \(target?.name ?? "a game") with that code. Check the code, and stay close to the phone sharing the game."
        case .ended(let reason, let owner):
            reason.explanation(owner: owner)
        }
    }
}

/// "Who are you?": pick one of the owner's players, or add yourself.
struct ClaimPlayerView: View {
    @Environment(ShareGuest.self) private var guest
    let onDone: () -> Void

    @State private var newName = ""
    @State private var isBusy = false
    @State private var problem: String?

    var body: some View {
        Group {
            if let shared = guest.shared {
                form(shared)
            } else {
                ContentUnavailableView("Not connected", systemImage: "wifi.exclamationmark",
                                       description: Text("Waiting for the phone sharing the game."))
            }
        }
        .navigationTitle("Who Are You?")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isBusy)
    }

    private func form(_ shared: SharedGame) -> some View {
        Form {
            Section {
                ForEach(shared.game.players) { player in
                    let isTaken = shared.takenPlayerIDs.contains(player.id) && player.id != shared.yourPlayerID
                    Button { pick { try await guest.claim(player.id) } } label: {
                        SplitRow {
                            Text(player.name).foregroundStyle(isTaken ? .secondary : .primary)
                        } trailing: {
                            if player.id == shared.ownerPlayerID {
                                Text("Sharing").foregroundStyle(.secondary)
                            } else if isTaken {
                                Text("Taken").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(isTaken || isBusy)
                }
            } header: {
                Text("Tap your name")
            } footer: {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            if shared.canAddSelf {
                Section("Not on the list?") {
                    TextField("Your name", text: $newName)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit(addSelf)
                    Button("Add Me", action: addSelf)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
                }
            }
        }
    }

    private func addSelf() {
        let name = newName
        pick { try await guest.addSelf(name) }
    }

    private func pick(_ request: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        problem = nil
        Task {
            defer { isBusy = false }
            do {
                try await request()
                onDone()
            } catch let rejection as ShareRejection {
                problem = rejection.explanation(owner: guest.shared?.ownerName ?? "the owner")
            } catch {
                problem = "Lost touch with the phone sharing the game. Try again in a moment."
            }
        }
    }
}
