import Foundation
import Network
import Observation

/// Finds shared games on the local network and over peer-to-peer Wi-Fi.
@Observable @MainActor
public final class ShareBrowser {
    public struct NearbyGame: Identifiable, Hashable, Sendable {
        /// What the owner's phone advertises, such as "Ian's game".
        public let name: String
        public let gameID: UUID?
        /// Changes each time the owner starts sharing with a new code.
        public let shareID: UUID?
        public let protocolVersion: Int?
        public let endpoint: NWEndpoint
        public var id: NWEndpoint { endpoint }
    }

    public private(set) var games: [NearbyGame] = []
    /// The player said no to Local Network access. Browsing finds nothing until they allow it in Settings.
    public private(set) var isLocalNetworkDenied = false

    @ObservationIgnored private var browser: NWBrowser?

    public init() {}

    public func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: ShareService.type, domain: nil), using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(state) }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(results) }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    public func stop() {
        browser?.cancel()
        browser = nil
        games = []
    }

    private func handle(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            isLocalNetworkDenied = false
        case .waiting(let error), .failed(let error):
            if error.isLocalNetworkDenied { isLocalNetworkDenied = true }
        default:
            break
        }
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        games = results.compactMap { result in
            guard case .service(let name, _, _, _) = result.endpoint else { return nil }
            var txt: [String: String] = [:]
            if case .bonjour(let record) = result.metadata { txt = record.dictionary }
            return NearbyGame(
                name: name,
                gameID: txt["game"].flatMap(UUID.init(uuidString:)),
                shareID: txt["share"].flatMap(UUID.init(uuidString:)),
                protocolVersion: txt["v"].flatMap { Int($0) },
                endpoint: result.endpoint
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
