import Foundation
import Network

/// Splits the byte stream into messages: a 4-byte big-endian length, then that many bytes of JSON.
final class ShareFramer: NWProtocolFramerImplementation {
    static let label = "CardTally"
    static let definition = NWProtocolFramer.Definition(implementation: ShareFramer.self)

    /// Far more than any game needs. A longer message means something is wrong, so the connection is closed.
    static let maximumLength = 1 << 20
    private static let headerLength = 4

    init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .ready }
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}

    func handleOutput(
        framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool
    ) {
        framer.writeOutput(data: Self.header(length: messageLength))
        do {
            try framer.writeOutputNoCopy(length: messageLength)
        } catch {
            framer.markFailed(error: error as? NWError ?? .posix(.EIO))
        }
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while true {
            var length: Int?
            let parsed = framer.parseInput(
                minimumIncompleteLength: Self.headerLength, maximumLength: Self.headerLength
            ) { buffer, _ in
                guard let buffer, buffer.count >= Self.headerLength else { return 0 }
                length = buffer.prefix(Self.headerLength).reduce(0) { $0 << 8 | Int($1) }
                return Self.headerLength
            }
            guard parsed, let length else { return Self.headerLength }
            if length > Self.maximumLength {
                framer.markFailed(error: .posix(.EMSGSIZE))
                return 0
            }
            let message = NWProtocolFramer.Message(definition: Self.definition)
            if !framer.deliverInputNoCopy(length: length, message: message, isComplete: true) { return 0 }
        }
    }

    static func header(length: Int) -> Data {
        withUnsafeBytes(of: UInt32(length).bigEndian) { Data($0) }
    }
}

extension NWConnection.ContentContext {
    /// Marks data sent on a connection as one whole message for `ShareFramer`.
    static var shareMessage: NWConnection.ContentContext {
        NWConnection.ContentContext(
            identifier: "message", metadata: [NWProtocolFramer.Message(definition: ShareFramer.definition)]
        )
    }
}
