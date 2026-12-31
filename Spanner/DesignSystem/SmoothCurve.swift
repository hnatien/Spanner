import SwiftUI

extension Path {
    /// Monotone cubic interpolation: smooth, but never above or below the
    /// samples it joins, so a curve can't show a load that wasn't measured.
    mutating func addSmoothCurve(through points: [CGPoint]) {
        guard let first = points.first else { return }
        move(to: first)
        guard points.count > 2 else {
            points.dropFirst().forEach { addLine(to: $0) }
            return
        }
        let slopes = zip(points, points.dropFirst()).map { ($1.y - $0.y) / max(0.001, $1.x - $0.x) }
        var tangents = [slopes[0]]
        for (before, after) in zip(slopes, slopes.dropFirst()) {
            tangents.append(before * after <= 0 ? 0 : 2 * before * after / (before + after))
        }
        tangents.append(slopes[slopes.count - 1])
        for index in 1..<points.count {
            let (a, b) = (points[index - 1], points[index])
            let third = (b.x - a.x) / 3
            addCurve(to: b, control1: CGPoint(x: a.x + third, y: a.y + tangents[index - 1] * third),
                          control2: CGPoint(x: b.x - third, y: b.y - tangents[index] * third))
        }
    }
}
