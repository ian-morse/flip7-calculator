import CoreGraphics
import Testing
@testable import CardTallyCore

@Suite struct ImageToolsTests {
    /// One colour channel becomes a grey image, stretched so all but the darkest and lightest 2% fill the range.
    @Test(arguments: [ImageTools.Channel.red, .green, .blue])
    func isolatingAChannelStretchesItsContrast(channel: ImageTools.Channel) throws {
        let width = 64, height = 48, count = width * height
        func pixels(_ context: CGContext) -> UnsafeMutablePointer<UInt8> {
            context.data!.bindMemory(to: UInt8.self, capacity: count * 4)
        }
        let source = try #require(ImageTools.bitmap(width: width, height: height))
        for i in 0..<count {
            pixels(source)[i * 4] = UInt8(40 + i % 150)
            pixels(source)[i * 4 + 1] = UInt8(60 + i * 7 % 90)
            pixels(source)[i * 4 + 2] = UInt8(20 + i * 13 % 200)
            pixels(source)[i * 4 + 3] = 255
        }
        let values = (0..<count).map { Int(pixels(source)[$0 * 4 + channel.rawValue]) }
        let sorted = values.sorted()
        let low = sorted[count / 50], high = sorted[count - 1 - count / 50]

        let image = try #require(source.makeImage())
        let drawn = try #require(ImageTools.draw(image, width: width, height: height, channel: channel))
        let result = try #require(ImageTools.bitmap(width: width, height: height))
        result.draw(drawn, in: CGRect(x: 0, y: 0, width: width, height: height))
        let mismatches = (0..<count).filter { i in
            let expected = UInt8(max(0, min(255, (values[i] - low) * 255 / (high - low))))
            return (0..<3).contains { pixels(result)[i * 4 + $0] != expected } || pixels(result)[i * 4 + 3] != 255
        }
        #expect(mismatches.isEmpty)
    }
}
