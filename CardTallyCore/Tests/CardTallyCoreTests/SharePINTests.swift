import Foundation
import Testing
@testable import CardTallyCore

@Suite struct SharePINTests {
    /// Repeatable "random" numbers, so a test can check many codes.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    @Test func randomCodesUseOnlyClearCharacters() {
        var generator = SeededGenerator(state: 7)
        for _ in 0..<500 {
            let pin = SharePIN.random(using: &generator)
            #expect(pin.code.count == SharePIN.length)
            #expect(pin.code.allSatisfy(SharePIN.alphabet.contains))
        }
    }

    @Test func alphabetLeavesOutLookAlikes() {
        for character in "0O1IL5SBZ" {
            #expect(!SharePIN.alphabet.contains(character), "\(character)")
        }
        #expect(Set(SharePIN.alphabet).count == SharePIN.alphabet.count)
    }

    @Test func typingIgnoresCaseSpacesAndDashes() {
        #expect(SharePIN("c7k4r9")?.code == "C7K4R9")
        #expect(SharePIN(" C7K 4R9 ")?.code == "C7K4R9")
        #expect(SharePIN("c7k-4r9")?.code == "C7K4R9")
    }

    @Test func typingMistakesSayWhatsWrong() {
        #expect(SharePIN.parse("C7K4R") == .failure(.tooShort))
        #expect(SharePIN.parse("") == .failure(.tooShort))
        #expect(SharePIN.parse("C7K4R9A") == .failure(.tooLong))
        #expect(SharePIN.parse("C7K0R9") == .failure(.unusedCharacter("0")))
        // Lower case is reported as the capital the player sees on the owner's screen.
        #expect(SharePIN.parse("c7ko") == .failure(.unusedCharacter("O")))
    }

    @Test func readsOutOneCharacterAtATime() throws {
        let pin = try #require(SharePIN("C7K4R9"))
        #expect(pin.spaced == "C 7 K 4 R 9")
        #expect(pin.spoken == "C, 7, K, 4, R, 9")
    }

    @Test func keyIsTheSameOnEveryPhoneAndDiffersByCode() throws {
        let pin = try #require(SharePIN("C7K4R9"))
        #expect(pin.preSharedKey == SharePIN("c7k 4r9")?.preSharedKey)
        #expect(pin.preSharedKey != SharePIN("C7K4R6")?.preSharedKey)
        #expect(pin.preSharedKey.count == 32)
    }

    @Test func savesAsPlainTextAndRefusesBadSavedCodes() throws {
        let pin = try #require(SharePIN("C7K4R9"))
        let data = try JSONEncoder().encode([pin])
        #expect(String(decoding: data, as: UTF8.self) == #"["C7K4R9"]"#)
        #expect(try JSONDecoder().decode([SharePIN].self, from: data) == [pin])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([SharePIN].self, from: Data(#"["c7k4r9"]"#.utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([SharePIN].self, from: Data(#"["C7K0R9"]"#.utf8)) }
    }
}
