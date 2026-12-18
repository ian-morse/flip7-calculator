import Foundation
import Network

/// One connection between two phones, carrying whole JSON messages. Runs on the main queue.
@MainActor
final class ShareLink {
    let connection: NWConnection
    /// The guest's phone, once its `hello` was accepted. Used only by the owner's side.
    var deviceID: UUID?

    var onReady: (() -> Void)?
    var onData: ((Data) -> Void)?
    /// Called once, with the error if the connection failed rather than being closed.
    var onClose: ((NWError?) -> Void)?

    private(set) var isReady = false
    private var isClosed = false

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.handle(state) }
        }
        connection.start(queue: .main)
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isReady = true
            onReady?()
            receive()
        case .waiting(let error), .failed(let error):
            // Waiting means the other phone can't be reached now. Callers reconnect on their own terms.
            close(error)
        case .cancelled:
            close()
        default:
            break
        }
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, !self.isClosed else { return }
                if let data, !data.isEmpty { self.onData?(data) }
                if let error {
                    self.close(error)
                } else if data == nil {
                    // Every message has content, so no data means the other side closed.
                    self.close()
                } else {
                    self.receive()
                }
            }
        }
    }

    func send(_ value: some Encodable, then completion: (@MainActor @Sendable () -> Void)? = nil) {
        guard !isClosed, let data = try? JSONEncoder().encode(value), data.count <= ShareFramer.maximumLength else {
            completion?()
            return
        }
        send(raw: data, then: completion)
    }

    /// Sends bytes as one message without checking them. Tests use it to send what a broken phone might.
    func send(raw data: Data, then completion: (@MainActor @Sendable () -> Void)? = nil) {
        connection.send(content: data, contentContext: .shareMessage, completion: .contentProcessed { _ in
            MainActor.assumeIsolated { completion?() }
        })
    }

    func close(_ error: NWError? = nil) {
        guard !isClosed else { return }
        isClosed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        onClose?(error)
        onReady = nil
        onData = nil
        onClose = nil
    }
}

extension NWError {
    /// The handshake failed, which with a pre-shared key almost always means the codes don't match.
    var isTLS: Bool {
        if case .tls = self { true } else { false }
    }

    /// DNS-SD's kDNSServiceErr_PolicyDenied: the player said no to Local Network access.
    var isLocalNetworkDenied: Bool {
        if case .dns(let code) = self { code == -65570 } else { false }
    }
}
