import CoreGraphics
import Foundation

/// Tells a + from an × by the direction of its strokes, because text recognition often reads the × of "x2" as "+".
///
/// A + has its arms along and across the line of text, an × has them on the diagonals. Measuring the angle of the
/// ink around the symbol's centre tells them apart without caring about the font.
enum SymbolShape {
    /// How sure the measurement must be before it counts. 1 is a perfect +, -1 a perfect ×.
    static let decisiveScore = 0.25

    /// The symbol in front of a modifier's 2, judged from the pixels. Nil when the shape is unclear.
    static func plusOrTimes(in image: CGImage, numeral: TextFragment) -> CardInterpreter.Operator? {
        guard let score = score(in: image, numeral: numeral), abs(score) >= decisiveScore else { return nil }
        return score > 0 ? .add : .multiply
    }

    /// Between -1 (strokes on the diagonals) and 1 (strokes along and across the text).
    static func score(in image: CGImage, numeral: TextFragment) -> Double? {
        guard let samples = sampleSymbol(in: image, numeral: numeral, rows: 48),
              let ink = inkMask(samples.channels),
              let symbol = largestComponent(ink, columns: samples.columns, rows: 48) else { return nil }
        return strokeDirection(symbol)
    }

    // MARK: Sampling

    /// Grey levels from the part of the numeral before its last digit, in the text's own direction.
    /// One list per colour channel, as the best channel to separate ink from card varies.
    private static func sampleSymbol(
        in image: CGImage, numeral: TextFragment, rows: Int
    ) -> (channels: [[Double]], columns: Int)? {
        let text = numeral.text.filter { !$0.isWhitespace }
        guard !text.isEmpty, numeral.width > 0, numeral.height > 0 else { return nil }
        let charWidth = numeral.width / CGFloat(text.count)
        // With a symbol it is the start of the text, without one it sits just before the text.
        let left = text.count > 1 ? -numeral.width / 2 - 0.1 * charWidth : -numeral.width / 2 - 1.2 * charWidth
        let right = text.count > 1 ? numeral.width / 2 - 0.85 * charWidth : -numeral.width / 2
        let top = -0.6 * numeral.height, bottom = 0.6 * numeral.height
        // Equal steps both ways, so an × isn't stretched into some other angle.
        let step = (bottom - top) / CGFloat(rows)
        let columns = Int(((right - left) / step).rounded())
        guard (6...4 * rows).contains(columns) else { return nil }

        let cosA = cos(numeral.angle), sinA = sin(numeral.angle)
        func pixel(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            CGPoint(x: numeral.center.x + u * cosA - v * sinA, y: numeral.center.y + u * sinA + v * cosA)
        }
        let corners = [pixel(left, top), pixel(right, top), pixel(left, bottom), pixel(right, bottom)]
        let bounds = CGRect(
            x: corners.map(\.x).min()!, y: corners.map(\.y).min()!,
            width: corners.map(\.x).max()! - corners.map(\.x).min()!,
            height: corners.map(\.y).max()! - corners.map(\.y).min()!
        ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard bounds.width >= 6, bounds.height >= 6, let crop = image.cropping(to: bounds) else { return nil }

        // Draw the crop at a modest size, then read it point by point along the text's direction.
        let scale = min(4, CGFloat(3 * rows) / max(bounds.width, bounds.height))
        let width = max(1, Int(bounds.width * scale)), height = max(1, Int(bounds.height * scale))
        guard let context = ImageTools.bitmap(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)

        var channels = [[Double]](repeating: [], count: 3)
        for row in 0..<rows {
            for column in 0..<columns {
                let u = left + (CGFloat(column) + 0.5) * step
                let v = top + (CGFloat(row) + 0.5) * step
                let point = pixel(u, v)
                let x = Int((point.x - bounds.minX) * scale), y = Int((point.y - bounds.minY) * scale)
                let inside = x >= 0 && x < width && y >= 0 && y < height
                for channel in 0..<3 {
                    channels[channel].append(inside ? Double(bytes[(y * width + x) * 4 + channel]) : .nan)
                }
            }
        }
        return (channels, columns)
    }

    // MARK: Ink

    /// Splits the samples into ink and card, using whichever colour channel separates them most cleanly.
    /// The ink is the smaller part, as a symbol covers well under half of its box.
    static func inkMask(_ channels: [[Double]]) -> [Bool]? {
        var best: (separation: Double, threshold: Double, values: [Double])?
        for values in channels {
            let known = values.filter { !$0.isNaN }
            guard known.count > values.count / 2, let split = otsu(known) else { continue }
            if split.separation > best?.separation ?? 0 { best = (split.separation, split.threshold, values) }
        }
        // A plain patch with no symbol in it has nothing to separate.
        guard let best, best.separation > 0.4 else { return nil }
        let above = best.values.map { !$0.isNaN && $0 > best.threshold }
        let aboveCount = above.filter { $0 }.count
        let known = best.values.filter { !$0.isNaN }.count
        if aboveCount * 2 <= known { return above }
        return best.values.map { !$0.isNaN && $0 <= best.threshold }
    }

    /// The threshold that best splits values in two, and how cleanly (0 to 1) it does so.
    private static func otsu(_ values: [Double]) -> (threshold: Double, separation: Double)? {
        guard let low = values.min(), let high = values.max(), high - low > 20 else { return nil }
        var histogram = [Double](repeating: 0, count: 256)
        for value in values { histogram[Int(max(0, min(255, value)))] += 1 }
        let total = Double(values.count)
        let mean = values.reduce(0, +) / total
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / total
        guard variance > 0 else { return nil }

        var best = (threshold: 0.0, between: 0.0)
        var countBelow = 0.0, sumBelow = 0.0
        let sumAll = values.reduce(0, +)
        for level in 0..<255 {
            countBelow += histogram[level]
            sumBelow += Double(level) * histogram[level]
            let countAbove = total - countBelow
            guard countBelow > 0, countAbove > 0 else { continue }
            let meanBelow = sumBelow / countBelow, meanAbove = (sumAll - sumBelow) / countAbove
            let between = countBelow * countAbove * (meanBelow - meanAbove) * (meanBelow - meanAbove) / (total * total)
            if between > best.between { best = (Double(level), between) }
        }
        return (best.threshold, best.between / variance)
    }

    /// The biggest connected blob of ink, which should be the symbol itself rather than a scrap of the digit.
    private static func largestComponent(_ ink: [Bool], columns: Int, rows: Int) -> [(x: Int, y: Int)]? {
        var seen = ink.map { !$0 }
        var best: [(x: Int, y: Int)] = []
        for start in ink.indices where !seen[start] {
            seen[start] = true
            var stack = [start], blob: [(x: Int, y: Int)] = []
            while let i = stack.popLast() {
                let x = i % columns, y = i / columns
                blob.append((x, y))
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                where nx >= 0 && nx < columns && ny >= 0 && ny < rows && !seen[ny * columns + nx] {
                    seen[ny * columns + nx] = true
                    stack.append(ny * columns + nx)
                }
            }
            if blob.count > best.count { best = blob }
        }
        return best.count * 40 >= rows * rows ? best : nil
    }

    // MARK: Direction

    /// cos(4θ) averaged over the outer part of the symbol: 1 where arms point along or across the text, -1 on the diagonals.
    static func strokeDirection(_ points: [(x: Int, y: Int)]) -> Double? {
        guard !points.isEmpty else { return nil }
        let cx = Double(points.map(\.x).reduce(0, +)) / Double(points.count)
        let cy = Double(points.map(\.y).reduce(0, +)) / Double(points.count)
        let distances = points.map { hypot(Double($0.x) - cx, Double($0.y) - cy) }
        let reach = distances.sorted()[distances.count * 9 / 10]
        guard reach >= 4 else { return nil }

        var total = 0.0, count = 0
        for (point, distance) in zip(points, distances) where distance > 0.4 * reach {
            total += cos(4 * atan2(Double(point.y) - cy, Double(point.x) - cx))
            count += 1
        }
        return count >= 8 ? total / Double(count) : nil
    }
}
