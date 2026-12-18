import Foundation
import Network

/// How shared games appear on the local network.
public enum ShareService {
    public static let type = "_cardtally._tcp"

    /// What nearby phones see, such as "Ian's game". Bonjour names are at most 63 bytes, so long names are shortened.
    public static func advertisedName(owner: String) -> String {
        var owner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        if owner.isEmpty { return "Card Tally game" }
        while "\(owner)'s game".utf8.count > 63 { owner.removeLast() }
        return "\(owner)'s game"
    }

    static func txtRecord(gameID: UUID, shareID: UUID) -> NWTXTRecord {
        NWTXTRecord(["v": "\(ShareProtocol.version)", "game": gameID.uuidString, "share": shareID.uuidString])
    }
}

extension NWParameters {
    /// TCP with TLS keyed by the code, then `ShareFramer`. Both phones build the same key from the code, so a phone
    /// with the wrong code fails the handshake, and the traffic is encrypted. Peer-to-peer Wi-Fi is on,
    /// so phones connect even without a shared Wi-Fi network.
    static func cardTally(pin: SharePIN) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 10
        // Notice a phone that vanished (locked, out of range) within seconds, not minutes.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3

        let parameters = NWParameters(tls: tlsOptions(pin: pin), tcp: tcp)
        parameters.includePeerToPeer = true
        parameters.defaultProtocolStack.applicationProtocols.insert(
            NWProtocolFramer.Options(definition: ShareFramer.definition), at: 0
        )
        return parameters
    }

    /// TLS with a pre-shared key, as in Apple's "Building a custom peer-to-peer protocol" sample.
    private static func tlsOptions(pin: SharePIN) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        let key = pin.preSharedKey.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("CardTally".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(security, key as __DispatchData, identity as __DispatchData)
        // TLS_PSK_WITH_AES_128_GCM_SHA256, a TLS 1.2 suite.
        sec_protocol_options_append_tls_ciphersuite(security, tls_ciphersuite_t(rawValue: 0x00A8)!)
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        return options
    }
}
