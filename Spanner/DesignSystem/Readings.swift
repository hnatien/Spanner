import AppKit
import SwiftUI

// How the dashboard pages show numbers.

/// Horizontal bar split into proportional segments, with the remainder of
/// `total` left empty, like the one in Storage settings. New values don't
/// animate: they come every few seconds, and each animation frame costs a
/// page layout.
struct StackedBar: View {
    struct Segment: Identifiable, Equatable {
        let id: String
        let value: Double
        let color: Color
    }

    let segments: [Segment]
    let total: Double
    var height: CGFloat = 10
    /// Nil draws capsule ends.
    var cornerRadius: CGFloat?
    /// Fills from the leading edge when it first appears. Not for rows that
    /// come and go with the readings.
    var drawsIn = false

    var body: some View {
        Group {
            if drawsIn { fill.drawsIn(from: .leading) } else { fill }
        }
        .frame(height: height)
        .background(.quaternary)
        .clipShape(.rect(cornerRadius: cornerRadius ?? height / 2, style: .continuous))
        .accessibilityHidden(true)
    }

    private var fill: some View {
        ProportionalStack(spacing: segments.count > 1 ? 1.5 : 0) {
            ForEach(segments) { segment in
                Rectangle()
                    .fill(segment.color)
                    .layoutValue(key: ProportionalStack.Fraction.self,
                                 value: total > 0 ? min(1, max(0, segment.value / total)) : 0)
            }
        }
    }
}

/// Places children left to right, each as wide as its `Fraction` of the
/// container minus the spacing that follows it.
struct ProportionalStack: Layout {
    struct Fraction: LayoutValueKey {
        static let defaultValue: Double = 0
    }

    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 0, height: 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for subview in subviews {
            let fraction = subview[Fraction.self]
            let width = max(0, bounds.width * fraction - spacing)
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            if fraction > 0 { x += width + spacing }
        }
    }
}

/// A number with its unit set smaller beside it ("1.2 MB/s"), so readings in
/// different units line up by their digits. One text rather than several, so
/// in a tight space all of it shrinks together instead of the number being
/// cut short.
struct Reading: View {
    let text: String
    var symbol: String?
    var tint: Color = .secondary
    let size: CGFloat

    var body: some View {
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        let number = Text(parts[0])
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .monospacedDigit()
        let unit = Text(parts.count > 1 ? "\u{2009}\(parts[1])" : "")
            .font(.system(size: max(11, size * 0.5), weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
        Group {
            if let symbol {
                let arrow = Text(Image(systemName: symbol))
                    .font(.system(size: size * 0.6, weight: .bold))
                    .foregroundStyle(tint)
                Text("\(arrow) \(number)\(unit)")
            } else {
                Text("\(number)\(unit)")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// A small labelled value. Several sit in equal columns under a chart.
struct Fact: View {
    let title: String
    let value: String
    var color: Color?
    var isSelectable = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                if let color {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(color)
                        .frame(width: 9, height: 9)
                }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Group {
                if isSelectable { Text(value).textSelection(.enabled) } else { Text(value) }
            }
            .font(.body.weight(.medium))
            .monospacedDigit()
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct FactGrid<Content: View>: View {
    /// Nil fits as many as there is room for.
    var columns: Int?
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: columns.map { Array(repeating: GridItem(.flexible(), spacing: Spacing.m, alignment: .topLeading), count: $0) }
                      ?? [GridItem(.adaptive(minimum: 120), spacing: Spacing.m, alignment: .topLeading)],
                  alignment: .leading, spacing: Spacing.m) { content }
    }
}

/// An app, what it uses, and a bar to compare it with the others.
struct AppRow: View {
    static let height: CGFloat = 32

    let key: String
    let name: String
    let value: String
    let fraction: Double
    let tint: Color

    var body: some View {
        HStack(spacing: Spacing.s) {
            Group {
                if key.hasSuffix(".app") {
                    Image(nsImage: AppIcons.icon(forBundle: key)).resizable()
                } else {
                    Image(systemName: key == "WindowServer" ? "macwindow" : "gearshape")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    Text(name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Spacing.s)
                    Text(value)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
                .font(.callout)
                StackedBar(segments: [.init(id: "value", value: fraction, color: tint)], total: 1, height: 3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
    }
}

/// App icons by bundle path. `NSWorkspace` looks each one up through
/// IconServices, so rows that re-render every few seconds reuse the image.
private enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    /// Enough for the apps a session sees; cleared rather than evicted
    /// one by one, since a miss only costs a lookup.
    private static let limit = 64

    static func icon(forBundle path: String) -> NSImage {
        if let icon = cache[path] { return icon }
        if cache.count >= limit { cache.removeAll() }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }
}
