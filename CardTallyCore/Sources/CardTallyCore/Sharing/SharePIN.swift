import CryptoKit
import Foundation

/// The code the owner reads out so friends can join a game. It is also the key that encrypts the connection,
/// so a phone with the wrong code can't connect at all.
public struct SharePIN: Hashable, Sendable, CustomStringConvertible {
    /// No characters that are easily mixed up: neither of 0/O, 1/I/L or 5/S, and no B or Z beside 8 and 2.
    public static let alphabet: [Character] = Array("ACDEFGHJKMNPQRTUVWXY2346789")
    public static let length = 6

    public enum Problem: Error, Equatable, Sendable {
        case tooShort
        case tooLong
        case unusedCharacter(Character)

        public var explanation: String {
            switch self {
            case .tooShort: "The code has \(SharePIN.length) letters and numbers."
            case .tooLong: "That's too long. The code has \(SharePIN.length) letters and numbers."
            case .unusedCharacter(let character): "“\(character)” isn't used in codes. Check the code again."
            }
        }
    }

    public let code: String

    private init(unchecked code: String) {
        self.code = code
    }

    public static func random() -> SharePIN {
        var generator = SystemRandomNumberGenerator()
        return random(using: &generator)
    }

    public static func random(using generator: inout some RandomNumberGenerator) -> SharePIN {
        SharePIN(unchecked: String((0..<length).map { _ in alphabet.randomElement(using: &generator)! }))
    }

    /// Reads a code as typed: any case, with spaces or dashes anywhere.
    public static func parse(_ typed: String) -> Result<SharePIN, Problem> {
        let characters = typed.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        if let unused = characters.first(where: { !alphabet.contains($0) }) { return .failure(.unusedCharacter(unused)) }
        if characters.count < length { return .failure(.tooShort) }
        if characters.count > length { return .failure(.tooLong) }
        return .success(SharePIN(unchecked: String(characters)))
    }

    public init?(_ typed: String) {
        guard case .success(let pin) = Self.parse(typed) else { return nil }
        self = pin
    }

    public var description: String { code }

    /// Spaced out for reading across a table: "C 7 K 4 R 9".
    public var spaced: String { code.map(String.init).joined(separator: " ") }

    /// For VoiceOver, which would otherwise try to read the code as a word.
    public var spoken: String { code.map(String.init).joined(separator: ", ") }

    /// The TLS pre-shared key, worked out the same way on every phone from the code alone.
    public var preSharedKey: Data {
        let code = HMAC<SHA256>.authenticationCode(
            for: Data("CardTally share v1".utf8), using: SymmetricKey(data: Data(self.code.utf8))
        )
        return Data(code)
    }
}

extension SharePIN: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let pin = SharePIN(text), pin.code == text else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a share code: \(text)")
        }
        self = pin
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}
