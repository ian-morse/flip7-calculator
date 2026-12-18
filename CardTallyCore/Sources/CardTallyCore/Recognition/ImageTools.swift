import CoreGraphics
import Foundation
import ImageIO

public enum ImageTools {
    /// Loads a photo the right way up, at a size that keeps small print readable without wasting memory.
    public static func uprightImage(from data: Data, maxDimension: Int = 4032) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    enum Channel: Int { case red, green, blue }

    /// Redraws an image at a new size, optionally as one colour channel stretched to full contrast.
    static func draw(_ image: CGImage, width: Int, height: Int, channel: Channel? = nil) -> CGImage? {
        guard width > 0, height > 0, let context = bitmap(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if let channel { isolate(channel, in: context) }
        return context.makeImage()
    }

    private static func isolate(_ channel: Channel, in context: CGContext) {
        guard let data = context.data else { return }
        let count = context.width * context.height
        let bytes = data.bindMemory(to: UInt8.self, capacity: count * 4)
        var histogram = [Int](repeating: 0, count: 256)
        for i in 0..<count { histogram[Int(bytes[i * 4 + channel.rawValue])] += 1 }

        // Ignore the darkest and lightest 2% so glare doesn't flatten the contrast.
        func level(_ order: some Sequence<Int>) -> Int {
            var seen = 0
            for value in order {
                seen += histogram[value]
                if seen > count / 50 { return value }
            }
            return 0
        }
        let low = level(0...255), high = max(low + 1, level((0...255).reversed()))
        for i in 0..<count {
            let value = (Int(bytes[i * 4 + channel.rawValue]) - low) * 255 / (high - low)
            let clamped = UInt8(max(0, min(255, value)))
            for offset in 0..<3 { bytes[i * 4 + offset] = clamped }
        }
    }
}

/// Marks the parts of a photo that are the orange or red of a modifier card.
struct ModifierColorMap {
    private let width: Int
    private let height: Int
    private let scale: CGFloat
    private let mask: [Bool]

    init?(_ image: CGImage) {
        let columns = 320
        scale = CGFloat(image.width) / CGFloat(columns)
        width = columns
        height = max(1, Int(CGFloat(image.height) / scale))
        guard let context = ImageTools.bitmap(width: width, height: height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        mask = (0..<(width * height)).map { i in
            Self.isModifierColor(red: bytes[i * 4], green: bytes[i * 4 + 1], blue: bytes[i * 4 + 2])
        }
    }

    static func isModifierColor(red: UInt8, green: UInt8, blue: UInt8) -> Bool {
        let r = Double(red), g = Double(green), b = Double(blue)
        let high = max(r, g, b), low = min(r, g, b)
        guard high > 45, high == r, (high - low) / high > 0.5 else { return false }
        let hue = 60 * (g - b) / (high - low)
        return hue >= 2 && hue <= 48
    }

    /// Bounding boxes of card-sized coloured patches. Cards that touch share one box.
    func regions() -> [CGRect] {
        var visited = mask.map { !$0 }
        var boxes: [(rect: CGRect, area: Int)] = []
        for start in visited.indices where !visited[start] {
            visited[start] = true
            var stack = [start], area = 0
            var minX = width, maxX = 0, minY = height, maxY = 0
            while let i = stack.popLast() {
                let x = i % width, y = i / width
                area += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                where nx >= 0 && nx < width && ny >= 0 && ny < height && !visited[ny * width + nx] {
                    visited[ny * width + nx] = true
                    stack.append(ny * width + nx)
                }
            }
            let w = maxX - minX + 1, h = maxY - minY + 1
            // Solid patches only: the fans and numerals on number cards are small or thin.
            guard area * 400 > width * height, Double(area) / Double(w * h) > 0.3 else { continue }
            let rect = CGRect(
                x: CGFloat(minX) * scale, y: CGFloat(minY) * scale,
                width: CGFloat(w) * scale, height: CGFloat(h) * scale
            )
            boxes.append((rect, area))
        }
        return boxes.sorted { $0.area > $1.area }.prefix(6).map(\.rect)
    }
}
