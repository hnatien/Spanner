import Accessibility
import SpannerCore
import SwiftUI

// The page's charts, drawn with Canvas. One canvas is one view to diff and
// one layer to composite; the Swift Charts version built a few hundred marks
// on every sample.

extension MetricHistory {
    /// The value `age` samples before the newest; nil for a gap or before
    /// the history starts.
    func value(age: Int) -> Double? {
        let values = values
        guard age >= 0, age < values.count else { return nil }
        let value = values[values.count - 1 - age]
        return value.isNaN ? nil : value
    }
}

/// Turns a history into smooth curves. The newest sample sits at the right
/// edge, whatever the history's length.
private struct TrendShape {
    /// Unbroken runs of points, left to right.
    let runs: [[CGPoint]]

    /// `values` may be longer than `capacity`: the rest runs off the left
    /// edge, where the canvas clips it.

    init(values: [Double], capacity: Int, in rect: CGRect, y: (Double) -> CGFloat) {
        let step = rect.width / CGFloat(max(1, capacity - 1))
        var runs: [[CGPoint]] = []
        var run: [CGPoint] = []
        for (index, value) in values.enumerated() {
            if value.isNaN {
                if !run.isEmpty { runs.append(run) }
                run = []
            } else {
                run.append(CGPoint(x: rect.maxX - CGFloat(values.count - 1 - index) * step, y: y(value)))
            }
        }
        if !run.isEmpty { runs.append(run) }
        self.runs = runs
    }

    var line: Path {
        Path { path in
            for run in runs { path.addSmoothCurve(through: run) }
        }
    }

    func area(to baseline: CGFloat) -> Path {
        Path { path in
            for run in runs where run.count > 1 {
                path.addSmoothCurve(through: run)
                path.addLine(to: CGPoint(x: run[run.count - 1].x, y: baseline))
                path.addLine(to: CGPoint(x: run[0].x, y: baseline))
                path.closeSubpath()
            }
        }
    }
}

/// The small trend at the bottom of a tile. No axis: the tile's number says
/// how much, and choosing the tile opens the full chart.
struct Sparkline: View, Equatable {
    let history: MetricHistory
    let scale: Double
    let tint: Color

    /// The last minute: enough to see a trend at this size, and the tile
    /// fills in twice as fast when the page opens.
    private static let length = 30

    var body: some View {
        Canvas { context, size in
            // Raised a little, so a line at zero clears the tile's border.
            let rect = CGRect(x: 0, y: 1, width: size.width, height: size.height - 4)
            let shape = TrendShape(values: history.values, capacity: Self.length, in: rect) {
                rect.maxY - rect.height * min(1, max(0, $0 / scale))
            }
            context.fill(shape.area(to: size.height),
                         with: .linearGradient(Gradient(colors: [tint.opacity(0.34), tint.opacity(0.06)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(shape.line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// What a `TrendChart` draws.
struct TrendModel: Equatable {
    struct Series: Equatable {
        let title: String
        let history: MetricHistory
    }

    enum Form: Equatable {
        /// Each series is part of the one before it, and drawn over it.
        case nested
        /// Two directions sharing a scale, the first above the middle line
        /// and the second below it.
        case mirrored
    }

    let form: Form
    let series: [Series]
    /// Value at the top of the chart (and at the bottom when mirrored).
    let scale: Double
    /// Labels for the top, the middle and the bottom.
    let axis: [String]
    let tint: Color
    /// Room for the axis labels at the trailing edge.
    let gutter: CGFloat

    /// Half a line of text, so the top label sits centred on its line.
    static let header: CGFloat = 7
    static let footer: CGFloat = 20
    /// Keeps the "now" dot inside the plot.
    static let trailingInset: CGFloat = 5

    func plot(in size: CGSize) -> CGRect { Self.plot(in: size, gutter: gutter) }

    static func plot(in size: CGSize, gutter: CGFloat) -> CGRect {
        CGRect(x: 0, y: header, width: max(1, size.width - gutter - trailingInset),
               height: max(1, size.height - footer - header))
    }

    func y(_ value: Double, series index: Int, in plot: CGRect) -> CGFloat {
        let fraction = min(1, max(0, value / scale))
        switch form {
        case .nested: return plot.maxY - plot.height * fraction
        case .mirrored: return plot.midY + plot.height / 2 * fraction * (index == 0 ? -1 : 1)
        }
    }
}

/// The scale and time axis behind the curves. Its own view, so a new sample
/// doesn't draw them again.
private struct TrendGrid: View, Equatable {
    let axis: [String]
    let gutter: CGFloat
    let isLive: Bool

    var body: some View {
        Canvas { context, size in
            drawGrid(context, plot: TrendModel.plot(in: size, gutter: gutter), size: size)
        }
    }

    private func drawGrid(_ context: GraphicsContext, plot: CGRect, size: CGSize) {
        let hairline = GraphicsContext.Shading.style(.separator)
        for (index, label) in axis.enumerated() {
            let y = plot.minY + plot.height * CGFloat(index) / CGFloat(max(1, axis.count - 1))
            context.stroke(Path { $0.addLines([CGPoint(x: 0, y: y), CGPoint(x: plot.maxX + TrendModel.trailingInset, y: y)]) },
                           with: hairline, lineWidth: 1)
            let text = context.resolve(Text(label).font(.caption).monospacedDigit().foregroundStyle(.secondary))
            context.draw(text, at: CGPoint(x: plot.maxX + TrendModel.trailingInset + 8, y: y), anchor: .leading)
        }
        for (fraction, label, anchor) in [(0.0, "2 min ago", UnitPoint.topLeading), (0.5, "1 min ago", .top),
                                          (1.0, isLive ? "Now" : "Paused", .topTrailing)] {
            let x = plot.minX + plot.width * fraction
            if fraction == 0.5 {
                context.stroke(Path { $0.addLines([CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY)]) },
                               with: hairline, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            context.draw(Text(label).font(.caption).foregroundStyle(.secondary),
                         at: CGPoint(x: fraction == 1 ? x + TrendModel.trailingInset : x, y: plot.maxY + 5), anchor: anchor)
        }
    }
}

/// The last two minutes of one metric, large, with its scale and time axis.
struct TrendChart: View, Equatable {
    let model: TrendModel
    let isLive: Bool

    var body: some View {
        Canvas { context, size in
            let plot = model.plot(in: size)
            let capacity = model.series.first?.history.capacity ?? 1
            for (index, series) in model.series.enumerated() {
                let shape = TrendShape(values: series.history.values, capacity: capacity, in: plot) {
                    model.y($0, series: index, in: plot)
                }
                draw(shape, index: index, in: context, plot: plot)
            }
        }
        // The curves draw themselves in over a grid that is already there.
        .drawsIn(from: .leading)
        .background { TrendGrid(axis: model.axis, gutter: model.gutter, isLive: isLive).equatable() }
    }

    private func draw(_ shape: TrendShape, index: Int, in context: GraphicsContext, plot: CGRect) {
        let tint = model.tint
        // Nested parts are drawn over the whole, so each one down is denser.
        let isLeading = index == 0
        let baseline = model.form == .mirrored ? plot.midY : plot.maxY
        let edge = model.form == .mirrored && !isLeading ? plot.maxY : plot.minY
        let strength = model.form == .mirrored ? (isLeading ? 1 : 0.6) : (isLeading ? 1 : 0.8)
        context.fill(shape.area(to: baseline),
                     with: .linearGradient(Gradient(colors: [tint.opacity(0.42 * strength), tint.opacity(0.14 * strength)]),
                                           startPoint: CGPoint(x: 0, y: edge), endPoint: CGPoint(x: 0, y: baseline)))
        context.stroke(shape.line, with: .color(tint.opacity(isLeading ? 1 : 0.65)),
                       style: StrokeStyle(lineWidth: isLeading ? 2 : 1.25, lineCap: .round, lineJoin: .round))
        if isLeading, isLive, let last = shape.runs.last?.last, last.x >= plot.maxX - 0.5 {
            let dot = CGRect(x: last.x - 3.5, y: last.y - 3.5, width: 7, height: 7)
            context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .style(.background))
            context.fill(Path(ellipseIn: dot), with: .color(tint))
        }
    }
}

/// Lets the pointer pick a moment anywhere over the chart, as in Stocks. A
/// separate layer, so moving it doesn't redraw the chart.
struct TrendScrubber: View {
    let model: TrendModel
    /// Samples before the newest, under the pointer; nil when it's elsewhere.
    @Binding var age: Int?

    var body: some View {
        Canvas { context, size in
            guard let age, let capacity = model.series.first?.history.capacity else { return }
            let plot = model.plot(in: size)
            let x = plot.maxX - plot.width * CGFloat(age) / CGFloat(max(1, capacity - 1))
            context.stroke(Path { $0.addLines([CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY)]) },
                           with: .style(.secondary), lineWidth: 1)
            for (index, series) in model.series.enumerated() {
                guard let value = series.history.value(age: age) else { continue }
                let y = model.y(value, series: index, in: plot)
                let dot = CGRect(x: x - 4, y: y - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .style(.background))
                context.fill(Path(ellipseIn: dot), with: .color(model.tint))
            }
        }
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onContinuousHover { phase in
            guard case .active(let location) = phase, let history = model.series.first?.history else {
                age = nil
                return
            }
            let plot = model.plot(in: size)
            let fraction = min(1, max(0, (plot.maxX - location.x) / plot.width))
            let picked = Int((fraction * CGFloat(history.capacity - 1)).rounded())
            age = history.value(age: picked) == nil ? nil : picked
        }
    }

    @State private var size = CGSize.zero
}

/// Describes the chart to VoiceOver and gives it an audio graph.
struct TrendDescriptor: AXChartDescriptorRepresentable {
    let title: String
    let summary: String
    let model: TrendModel
    let format: @Sendable (Double) -> String

    func makeChartDescriptor() -> AXChartDescriptor {
        let interval = 2.0
        let length = Double((model.series.first?.history.capacity ?? 1) - 1) * interval
        let time = AXNumericDataAxisDescriptor(title: "Time", range: -length...0, gridlinePositions: []) {
            $0 > -1 ? "Now" : "\(Int(-$0)) seconds ago"
        }
        let format = format
        let value = AXNumericDataAxisDescriptor(title: title, range: 0...max(model.scale, 0.0001), gridlinePositions: []) { format($0) }
        let series = model.series.map { series in
            let samples = series.history.samples
            let newest = samples.last?.id ?? 0
            return AXDataSeriesDescriptor(name: series.title, isContinuous: true, dataPoints: samples.filter { !$0.isGap }.map {
                AXDataPoint(x: Double($0.id - newest) * interval, y: $0.value)
            })
        }
        return AXChartDescriptor(title: "\(title), last two minutes", summary: summary, xAxis: time, yAxis: value, series: series)
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let updated = makeChartDescriptor()
        descriptor.summary = updated.summary
        descriptor.series = updated.series
        descriptor.yAxis = updated.yAxis
    }
}

/// One bar per core of a cluster, on one canvas.
struct CoreBars: View, Equatable {
    let loads: [Double]
    let tint: Color

    var body: some View {
        Canvas { context, size in
            for (index, load) in loads.enumerated() {
                let track = track(index, in: size), bounds = track.boundingRect
                var clipped = context
                clipped.clip(to: track)
                let height = max(load > 0 ? 2 : 0, size.height * min(1, load))
                clipped.fill(Path(CGRect(x: bounds.minX, y: size.height - height, width: bounds.width, height: height)),
                             with: .color(tint))
            }
        }
        .drawsIn(from: .bottom)
        .background {
            Canvas { context, size in
                for index in loads.indices { context.fill(track(index, in: size), with: .style(.quaternary)) }
            }
        }
    }

    private func track(_ index: Int, in size: CGSize) -> Path {
        let gap: CGFloat = 4
        let width = (size.width - gap * CGFloat(loads.count - 1)) / CGFloat(max(1, loads.count))
        return Path(roundedRect: CGRect(x: CGFloat(index) * (width + gap), y: 0, width: width, height: size.height),
                    cornerRadius: 5, style: .continuous)
    }
}
