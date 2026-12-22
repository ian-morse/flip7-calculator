import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Vision

/// Runs Apple's on-device text recognition and reports results in the full photo's pixel coordinates.
enum TextReader {
    /// How a crop is prepared. One colour channel alone often separates a numeral from its coloured card.
    struct Treatment {
        var channel: ImageTools.Channel?
        var size: CGFloat = 1400

        static let plain = Treatment()
        /// Several views of the same card, whose readings are then put to a vote.
        /// The clearest comes first, as it may be the only one needed.
        static let modifierViews: [Treatment] = [nil, .green, .blue].flatMap { channel in
            [900, 500].map { Treatment(channel: channel, size: $0) }
        }
    }

    /// One look at the photo, or at part of it.
    struct Pass {
        var region: CGRect?
        var treatment: Treatment = .plain
        var orientation: CGImagePropertyOrientation = .up
    }

    /// Runs independent passes side by side, which is much faster than one after another.
    /// Results are in the order of `passes`, whichever finishes first, as the interpreter depends on it.
    /// Blocks until all are done, so call it off the main thread.
    static func readAll(_ image: CGImage, _ passes: [Pass]) throws -> [[TextFragment]] {
        // A few at a time: each pass holds its own copy of the pixels, and more gain little.
        let workers = min(maxConcurrentPasses, passes.count)
        let next = Mutex(0)
        let results = Mutex([Result<[TextFragment], any Error>?](repeating: nil, count: passes.count))
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while true {
                let i = next.withLock { value in
                    defer { value += 1 }
                    return value
                }
                guard i < passes.count else { return }
                let pass = passes[i]
                let result = autoreleasepool {
                    Result { try read(image, region: pass.region, treatment: pass.treatment, orientation: pass.orientation) }
                }
                results.withLock { $0[i] = result }
            }
        }
        return try results.withLock { $0 }.map { try $0!.get() }
    }

    private static let maxConcurrentPasses = 4

    static func read(
        _ image: CGImage,
        region: CGRect? = nil,
        treatment: Treatment = .plain,
        orientation: CGImagePropertyOrientation = .up
    ) throws -> [TextFragment] {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = (region ?? full).intersection(full).integral
        guard area.width >= 16, area.height >= 16 else { return [] }
        guard let source = area == full ? image : enlarge(image, area: area, treatment: treatment) else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = 0.006
        try VNImageRequestHandler(cgImage: source, orientation: orientation).perform([request])

        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            func pixel(_ p: CGPoint) -> CGPoint {
                let unit = unrotate(CGPoint(x: p.x, y: 1 - p.y), orientation)
                return CGPoint(x: area.minX + unit.x * area.width, y: area.minY + unit.y * area.height)
            }
            let topLeft = pixel(observation.topLeft), topRight = pixel(observation.topRight)
            let bottomLeft = pixel(observation.bottomLeft), bottomRight = pixel(observation.bottomRight)
            return TextFragment(
                text: text,
                center: CGPoint(x: (topLeft.x + bottomRight.x) / 2, y: (topLeft.y + bottomRight.y) / 2),
                width: topLeft.distance(to: topRight),
                height: topLeft.distance(to: bottomLeft),
                angle: atan2(bottomRight.y - bottomLeft.y, bottomRight.x - bottomLeft.x)
            )
        }
    }

    /// Small crops read much better when scaled up first.
    private static func enlarge(_ image: CGImage, area: CGRect, treatment: Treatment) -> CGImage? {
        guard let crop = image.cropping(to: area) else { return nil }
        let scale = min(5, treatment.size / max(area.width, area.height))
        let width = Int(area.width * scale), height = Int(area.height * scale)
        return ImageTools.draw(crop, width: width, height: height, channel: treatment.channel)
    }

    /// Maps a top-left-origin unit point in the rotated view back to the stored image.
    private static func unrotate(_ p: CGPoint, _ orientation: CGImagePropertyOrientation) -> CGPoint {
        switch orientation {
        case .right: CGPoint(x: p.y, y: 1 - p.x)
        case .down: CGPoint(x: 1 - p.x, y: 1 - p.y)
        case .left: CGPoint(x: 1 - p.y, y: p.x)
        default: p
        }
    }
}
