import CoreGraphics
import ImageIO
import Vision

/// Runs Apple's on-device text recognition and reports results in the full photo's pixel coordinates.
enum TextReader {
    /// How a crop is prepared. One colour channel alone often separates a numeral from its coloured card.
    struct Treatment {
        var channel: ImageTools.Channel?
        var size: CGFloat = 1400

        static let plain = Treatment()
        /// Several views of the same card, whose readings are then put to a vote.
        static let modifierViews: [Treatment] = [nil, .green, .blue].flatMap { channel in
            [500, 900].map { Treatment(channel: channel, size: $0) }
        }
    }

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
