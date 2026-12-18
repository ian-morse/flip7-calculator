import Foundation
import Network
import Observation

/// The owner's side of a shared game: advertises it, accepts guests, applies their requests through
/// `ShareSession`, and sends every guest their view of the game after each change.
///
/// It keeps its own copy of the game. The owner's edits come in through `ownerChanged`, and guests' changes go out
/// through `onGameChange`, so the app can save them.
@Observable @MainActor
public final class ShareServer {
    public struct Guest: Identifiable, Equatable, Sendable {
        public let deviceID: UUID
        public var playerID: UUID?
        public var id: UUID { deviceID }
    }

    public enum State: Equatable, Sendable {
        case idle
        case starting
        case listening(port: UInt16)
        /// The player said no to Local Network access, so nobody nearby can see the game.
        case localNetworkDenied
        case failed(String)
        /// Not listening for now, because the app left the screen. `start` picks up with the same code.
        case paused
        case stopped
    }

    public private(set) var game: Game
    public private(set) var session: ShareSession
    public private(set) var state: State = .idle
    /// Phones connected now, and who they have claimed.
    public private(set) var guests: [Guest] = []

    /// A guest changed the game: save it.
    @ObservationIgnored public var onGameChange: ((Game) -> Void)?
    /// The claims changed: save the session so a restarted app keeps them.
    @ObservationIgnored public var onSessionChange: ((ShareSession) -> Void)?

    @ObservationIgnored private let advertisedName: String?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var links: [ShareLink] = []
    @ObservationIgnored private var throttle: ShareThrottle

    /// - Parameter advertisedName: The name nearby phones see, such as "Ian's game". Nil means not advertised,
    ///   which tests use to connect straight to the port.
    public init(game: Game, session: ShareSession, advertisedName: String?, throttle: ShareThrottle = ShareThrottle()) {
        self.game = game
        self.session = session
        self.advertisedName = advertisedName
        self.throttle = throttle
    }

    // MARK: Listening

    public func start() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: .cardTally(pin: session.pin))
            if let advertisedName {
                listener.service = NWListener.Service(
                    name: advertisedName, type: ShareService.type, txtRecord: ShareService.txtRecord(gameID: game.id, shareID: session.id)
                )
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.handle(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            self.listener = listener
            state = .starting
            listener.start(queue: .main)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Tells every guest why sharing has stopped, then disconnects them.
    public func stop(saying reason: ShareGoodbye = .stoppedSharing) {
        listener?.cancel()
        listener = nil
        for link in links {
            if link.deviceID != nil {
                link.send(HostMessage.goodbye(reason)) { link.close() }
            } else {
                link.close()
            }
        }
        state = .stopped
    }

    /// Stops listening and drops every connection without a goodbye, for when the app leaves the screen and iOS is
    /// about to suspend it. Guests see the owner's phone go away and reconnect once `start` runs again.
    public func pause() {
        guard listener != nil else { return }
        listener?.cancel()
        listener = nil
        for link in links { link.close() }
        state = .paused
    }

    private func handle(_ listenerState: NWListener.State) {
        switch listenerState {
        case .ready:
            state = .listening(port: listener?.port?.rawValue ?? 0)
        case .failed(let error), .waiting(let error):
            state = error.isLocalNetworkDenied ? .localNetworkDenied : .failed(error.localizedDescription)
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        if throttle.isPaused(at: .now) {
            connection.cancel()
            return
        }
        let link = ShareLink(connection)
        links.append(link)
        link.onData = { [weak self, unowned link] data in self?.receive(data, from: link) }
        link.onClose = { [weak self, unowned link] error in self?.closed(link, error: error) }
        link.start()
    }

    private func closed(_ link: ShareLink, error: NWError?) {
        if let error, error.isTLS, !link.isReady {
            throttle.recordFailure(at: .now)
        }
        links.removeAll { $0 === link }
        refreshGuests()
    }

    // MARK: Guest requests

    private func receive(_ data: Data, from link: ShareLink) {
        guard let request = try? JSONDecoder().decode(GuestRequest.self, from: data) else {
            link.close()
            return
        }
        guard let device = link.deviceID else {
            welcome(request, on: link)
            return
        }
        switch session.handle(request.message, from: device, game: &game) {
        case .welcome:
            link.send(HostMessage.game(session.snapshot(of: game, for: device), answering: request.id))
        case .changed:
            onGameChange?(game)
            onSessionChange?(session)
            broadcast(answering: request.id, on: link)
        case .rejected(let reason):
            link.send(HostMessage.rejected(reason, answering: request.id))
        case .goodbye(let reason):
            link.send(HostMessage.goodbye(reason)) { link.close() }
        case .left:
            onSessionChange?(session)
            link.deviceID = nil
            link.close()
            broadcast()
        }
    }

    /// Only `hello` is accepted before a phone has said who it is.
    private func welcome(_ request: GuestRequest, on link: ShareLink) {
        guard case .hello(_, let device) = request.message else {
            link.close()
            return
        }
        switch session.handle(request.message, from: device, game: &game) {
        case .welcome:
            // The same phone again: its old connection is dead, even if this phone hasn't noticed yet.
            for stale in links where stale !== link && stale.deviceID == device { stale.close() }
            link.deviceID = device
            link.send(HostMessage.game(session.snapshot(of: game, for: device), answering: request.id))
            refreshGuests()
        case .goodbye(let reason):
            link.send(HostMessage.goodbye(reason)) { link.close() }
        default:
            link.close()
        }
    }

    // MARK: Owner actions

    /// The owner changed the game on this phone. Frees claims on removed players and tells everyone.
    public func ownerChanged(_ game: Game) {
        self.game = game
        let dropped = session.dropClaims(missingFrom: game)
        if !dropped.isEmpty {
            tell(dropped, HostMessage.released)
            onSessionChange?(session)
        }
        broadcast()
    }

    /// Frees a player so someone else can pick them.
    public func release(playerID: UUID) {
        guard let device = session.release(playerID: playerID) else { return }
        tell([device], HostMessage.released)
        onSessionChange?(session)
        broadcast()
    }

    // MARK: Sending

    private func tell(_ devices: [UUID], _ message: HostMessage) {
        for link in links where link.deviceID.map(devices.contains) == true { link.send(message) }
    }

    /// Sends every guest their own view of the game. The sender of the request that caused it gets its answer.
    private func broadcast(answering request: UUID? = nil, on sender: ShareLink? = nil) {
        for link in links {
            guard let device = link.deviceID else { continue }
            let answering = link === sender ? request : nil
            link.send(HostMessage.game(session.snapshot(of: game, for: device), answering: answering))
        }
        refreshGuests()
    }

    private func refreshGuests() {
        var seen = Set<UUID>()
        guests = links.compactMap(\.deviceID).filter { seen.insert($0).inserted }.map {
            Guest(deviceID: $0, playerID: session.claims[$0])
        }
    }
}

/// Pauses new connections after many wrong codes in a short time, so codes can't be guessed by trying them all.
/// One mistyped code can count several times, because iOS tries each network path, so the limit leaves room for typos.
public struct ShareThrottle: Sendable {
    public var limit: Int
    public var window: TimeInterval
    public var pause: TimeInterval
    private var failures: [Date] = []
    private var pausedUntil: Date?

    public init(limit: Int = 20, window: TimeInterval = 60, pause: TimeInterval = 30) {
        self.limit = limit
        self.window = window
        self.pause = pause
    }

    public mutating func recordFailure(at now: Date) {
        failures = failures.filter { now.timeIntervalSince($0) < window } + [now]
        if failures.count >= limit {
            pausedUntil = now.addingTimeInterval(pause)
            failures = []
        }
    }

    public func isPaused(at now: Date) -> Bool {
        pausedUntil.map { now < $0 } ?? false
    }
}
