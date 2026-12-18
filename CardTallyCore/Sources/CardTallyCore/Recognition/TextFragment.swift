import CoreGraphics
import Foundation

/// A piece of text found in a photo, in pixels with the origin at the top left.
struct TextFragment: Sendable {
    var text: String
    var center: CGPoint
    var width: CGFloat
    var height: CGFloat
    /// Reading direction in radians, 0 being left to right.
    var angle: CGFloat = 0

    /// Where a point lies relative to this text as it is read: x along the line, y below it.
    func offset(to point: CGPoint) -> CGPoint {
        let dx = point.x - center.x, dy = point.y - center.y
        return CGPoint(x: dx * cos(angle) + dy * sin(angle), y: -dx * sin(angle) + dy * cos(angle))
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}

extension String {
    /// The number of single-letter edits between two strings.
    func editDistance(to other: String) -> Int {
        let a = Array(self), b = Array(other)
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let substitution = diagonal + (a[i] == b[j] ? 0 : 1)
                diagonal = row[j + 1]
                row[j + 1] = Swift.min(substitution, row[j] + 1, row[j + 1] + 1)
            }
        }
        return row[b.count]
    }
}
