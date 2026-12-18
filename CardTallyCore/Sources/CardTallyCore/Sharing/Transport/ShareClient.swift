import Foundation
import Network
import Observation

/// Why a guest's connection ended or a request got no answer.
public enum ShareConnectionProblem: Error, Equatable, Sendable {
    /// The handshake failed: almost always a different code.
    case wrongCode
    /// No connection in time. Found through Bonjour, a wrong code ends up here too: the owner's phone refuses the
    /// handshake, but Network keeps trying other paths and never reports it.
    case timedOut
    /// The owner's phone went away: locked, out of range, or the app closed.
    case lost
    /// The owner's phone said goodbye.
    case ended(ShareGoodbye)
    /// The owner's phone didn't answer in time.
    case noAnswer
}

/// A guest's connection to the owner's phone. It says hello as soon as it connects, keeps the latest view of the
/// game, and lets the app send requests and wait for the answer to each.
///
/// It doesn't reconnect by itself: the app decides when to try again, and calls `connect` once more.
@Observable @MainActor
public final class ShareClient {
    public enum State: Equatable, Sendable {
        case idle
        case connecting
        case connected
        case closed(ShareConnectionProblem?)
    }

    public let endpoint: NWEndpoint
    public let pin: SharePIN
    public let deviceID: UUID

    public private(set) var state: State = .idle
    /// The latest game from the owner's phone. Kept after the connection closes.
    public private(set) var shared: SharedGame?
    /// Set when the owner freed this guest's player. The app clears it after telling the guest.
    public var wasReleased = false

    /// Called with every game the owner's phone sends.
    @ObservationIgnored public var onShared: ((SharedGame) -> Void)?
    /// Called whenever `state` changes.
    @ObservationIgnored public var onStateChange: ((State) -> Void)?
    /// Called when the owner frees this guest's player.
    @ObservationIgnored public var onReleased: (() -> Void)?

    @ObservationIgnored public var connectTimeout: Duration = .seconds(8)
    @ObservationIgnored public var answerTimeout: Duration = .seconds(10)
    @ObservationIgnored private var link: ShareLink?
    @ObservationIgnored private var pending: [UUID: CheckedContinuation<SharedGame, any Error>] = [:]
    @ObservationIgnored private var connectWaiters: [CheckedContinuation<State, Never>] = []

    public init(endpoint: NWEndpoint, pin: SharePIN, deviceID: UUID) {
        self.endpoint = endpoint
        self.pin = pin
        self.deviceID = deviceID
    }

    public func connect() {
        guard link == nil else { return }
        set(.connecting)
        let link = ShareLink(NWConnection(to: endpoint, using: .cardTally(pin: pin)))
        link.onReady = { [weak self] in self?.sayHello() }
        link.onData = { [weak self] data in self?.receive(data) }
        link.onClose = { [weak self] error in
            self?.finish(error.map { $0.isTLS ? .wrongCode : .lost } ?? .lost)
        }
        self.link = link
        link.start()
        let timeout = connectTimeout
        Task { [weak self, weak link] in
            try? await Task.sleep(for: timeout)
            guard let self, let link, self.link === link, !link.isReady else { return }
            self.finish(.timedOut)
        }
    }

    /// Connects and waits until the owner's phone has answered hello, or the attempt has failed.
    /// Returns `.connected` or `.closed` with the reason.
    @discardableResult
    public func connectAndWait() async -> State {
        connect()
        if state != .connecting { return state }
        return await withCheckedContinuation { connectWaiters.append($0) }
    }

    private func set(_ state: State) {
        guard state != self.state else { return }
        self.state = state
        onStateChange?(state)
        if state != .connecting {
            let waiters = connectWaiters
            connectWaiters = []
            for waiter in waiters { waiter.resume(returning: state) }
        }
    }

    /// Closes the connection but keeps this guest's player, so connecting again picks up where it left off.
    public func disconnect() {
        finish(nil)
    }

    /// Leaves on purpose, freeing this guest's player for someone else. Keeps itself alive until the message is sent,
    /// so the app can let go of it straight away.
    public func leave() {
        guard let link else { return }
        link.send(GuestRequest(.leave)) { self.finish(nil) }
    }

    /// Sends a request and waits for the owner's answer. Throws a `ShareRejection` if the owner's phone refused it,
    /// or a `ShareConnectionProblem` if no answer came.
    @discardableResult
    public func send(_ message: GuestMessage) async throws -> SharedGame {
        guard let link, link.isReady else { throw ShareConnectionProblem.lost }
        let request = GuestRequest(message)
        let timeout = answerTimeout
        return try await withCheckedThrowingContinuation { continuation in
            pending[request.id] = continuation
            link.send(request)
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.answer(request.id, with: .failure(ShareConnectionProblem.noAnswer))
            }
        }
    }

    private func sayHello() {
        Task {
            do {
                try await send(.hello(protocolVersion: ShareProtocol.version, deviceID: deviceID))
                if link != nil { set(.connected) }
            } catch {
                finish(error as? ShareConnectionProblem ?? .lost)
            }
        }
    }

    private func receive(_ data: Data) {
        // A message this version doesn't know is skipped. Different versions are turned away at hello anyway.
        guard let message = try? JSONDecoder().decode(HostMessage.self, from: data) else { return }
        switch message {
        case .game(let shared, let answering):
            self.shared = shared
            onShared?(shared)
            if let answering { answer(answering, with: .success(shared)) }
        case .rejected(let reason, let answering):
            answer(answering, with: .failure(reason))
        case .released:
            wasReleased = true
            onReleased?()
        case .goodbye(let reason):
            finish(.ended(reason))
        }
    }

    private func answer(_ request: UUID, with result: Result<SharedGame, any Error>) {
        pending.removeValue(forKey: request)?.resume(with: result)
    }

    private func finish(_ problem: ShareConnectionProblem?) {
        guard let link else { return }
        self.link = nil
        link.close()
        set(.closed(problem))
        let waiting = pending.values
        pending = [:]
        for continuation in waiting { continuation.resume(throwing: problem ?? .lost) }
    }
}
