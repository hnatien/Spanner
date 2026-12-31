import Accessibility
import SpannerCore
import SwiftUI

/// The last 1, 6 or 24 hours: how full the battery was, and under it, on the
/// same time axis, how much power the Mac was using, so a steep drop and its
/// cause line up. History is recorded while Spanner runs and kept for a day.
struct BatteryHistoryCard: View {
    @Environment(BatteryService.self) private var battery
    let chartHeight: CGFloat
    @AppStorage("battery.historyRange") private var range = HistoryRange.sixHours

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack {
                    CardTitle(title: "History")
                    Spacer()
                    Picker("Range", selection: $range) {
                        ForEach(HistoryRange.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                }
                // A new sample redraws this once a minute. The timeline does
                // it when there is none, so the axis keeps up with the clock.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    let model = ChargeChartModel(history: battery.history, range: range, now: context.date)
                    if model.segments.contains(where: { $0.kind != .noData && $0.samples.count > 1 }) {
                        ChargeHistoryView(history: battery.history, model: model, chartHeight: chartHeight)
                            .id(range)
                            .transition(.contentSwap)
                    } else {
                        EmptyStateView(symbol: "chart.xyaxis.line", title: "Collecting data",
                                       message: "History builds up minute by minute while Spanner is running.")
                            .frame(minHeight: chartHeight, maxHeight: .infinity)
                    }
                }
            }
        }
        .animation(Motion.select, value: range)
    }
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case hour = "1 h", sixHours = "6 h", day = "24 h"

    var id: Self { self }

    var seconds: TimeInterval {
        switch self {
        case .hour: 3600
        case .sixHours: 6 * 3600
        case .day: 24 * 3600
        }
    }

    /// Time between labels on the axis.
    var tick: TimeInterval {
        switch self {
        case .hour: 15 * 60
        case .sixHours: 3600
        case .day: 4 * 3600
        }
    }

    /// Time one power bar stands for: about thirty bars at any range.
    var bucket: TimeInterval {
        switch self {
        case .hour: 2 * 60
        case .sixHours: 10 * 60
        case .day: 30 * 60
        }
    }

    var spoken: String {
        switch self {
        case .hour: "last hour"
        case .sixHours: "last 6 hours"
        case .day: "last 24 hours"
        }
    }
}

/// What the chart draws, worked out once per sample rather than for every
/// move of the pointer.
private struct ChargeChartModel: Equatable {
    let range: HistoryRange
    let now: Date
    let segments: [ChargeSegment]
    let power: [PowerUse]
    let powerScale: Double

    static let axisWidth: CGFloat = 44
    /// A line of text naming each plot, above its top rule.
    private static let header: CGFloat = 20
    private static let footer: CGFloat = 20
    private static let powerHeight: CGFloat = 48
    private static let gap: CGFloat = 34
    /// Keeps the dot at the newest sample inside the plot.
    static let trailingInset: CGFloat = 5

    init(history: ChargeHistory, range: HistoryRange, now: Date) {
        self.range = range
        self.now = now
        segments = ChargeHistory.chartSegments(for: history.samples(within: range.seconds, now: now))
        power = history.powerUse(within: range.seconds, now: now, bucket: range.bucket)
        powerScale = PowerUse.scale(peak: power.map(\.watts).max() ?? 0)
    }

    private func width(_ size: CGSize) -> CGFloat { max(1, size.width - Self.axisWidth - Self.trailingInset) }

    func levelPlot(in size: CGSize) -> CGRect {
        CGRect(x: 0, y: Self.header, width: width(size),
               height: max(1, size.height - Self.header - Self.gap - Self.powerHeight - Self.footer))
    }

    func powerPlot(in size: CGSize) -> CGRect {
        CGRect(x: 0, y: size.height - Self.footer - Self.powerHeight, width: width(size), height: Self.powerHeight)
    }

    func x(_ date: Date, in plot: CGRect) -> CGFloat {
        plot.maxX + plot.width * date.timeIntervalSince(now) / range.seconds
    }

    func date(at x: CGFloat, in plot: CGRect) -> Date {
        now.addingTimeInterval(range.seconds * Double(min(1, max(0, x / plot.width)) - 1))
    }

    func y(_ percent: Int, in plot: CGRect) -> CGFloat { plot.maxY - plot.height * CGFloat(percent) / 100 }

    /// Round clock times in the window, in the person's own time zone.
    var ticks: [Date] {
        let offset = Double(TimeZone.current.secondsFromGMT(for: now))
        let start = now.timeIntervalSinceReferenceDate - range.seconds + offset
        let first = (start / range.tick).rounded(.up) * range.tick
        return stride(from: first, through: start + range.seconds, by: range.tick)
            .map { Date(timeIntervalSinceReferenceDate: $0 - offset) }
    }
}

private struct ChargeHistoryView: View {
    let history: ChargeHistory
    let model: ChargeChartModel
    let chartHeight: CGFloat
    /// The sample under the pointer.
    @State private var picked: ChargeSample?

    private struct Figure: Identifiable {
        let id: Int
        let value: String
        let caption: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .lastTextBaseline, spacing: Spacing.xl) {
                ForEach(figures) { figure in
                    VStack(alignment: .leading, spacing: 0) {
                        Reading(text: figure.value, size: 22)
                        Text(figure.caption)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .minimumScaleFactor(0.8)
                    }
                    .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            ChargeChart(model: model)
                .equatable()
                .frame(minHeight: chartHeight, idealHeight: chartHeight, maxHeight: .infinity)
                .overlay { ChargeScrubber(history: history, model: model, picked: $picked) }
                .accessibilityElement()
                .accessibilityLabel("Battery level, \(model.range.spoken)")
                .accessibilityChartDescriptor(ChargeDescriptor(model: model))
        }
    }

    /// The moment under the pointer, or what the stretch adds up to.
    private var figures: [Figure] {
        if let picked {
            let time = picked.date.formatted(date: .omitted, time: .shortened)
            var figures = [Figure(id: 0, value: "\(picked.percent)%", caption: picked.isCharging ? "\(time), charging" : "At \(time)")]
            if let watts = picked.systemWatts, watts > 0 {
                figures.append(Figure(id: 1, value: BatteryFormat.watts(watts), caption: "Used by the Mac"))
            }
            return figures
        }
        var figures = rate.map { [$0] } ?? []
        if let average = history.averagePower(within: model.range.seconds, now: model.now) {
            figures.append(Figure(id: 1, value: BatteryFormat.watts(average), caption: "Average use"))
        }
        if let session = history.lastChargeSession {
            let start = session.start.formatted(date: .omitted, time: .shortened)
            // Thin spaces: `Reading` sets what follows a plain one as a unit.
            figures.append(Figure(id: 2, value: "\(session.fromPercent)\u{2009}→\u{2009}\(session.toPercent)%",
                                  caption: session.isOngoing ? "Charging since \(start)" : "Last charge, \(start)"))
        }
        return figures.isEmpty ? [Figure(id: 0, value: "–", caption: "Measuring")] : figures
    }

    /// Nil until the current stretch is long enough to tell.
    private var rate: Figure? {
        guard let trend = history.currentTrend() else { return nil }
        let rate = abs(trend.percentPerHour)
        guard rate >= 0.5 else { return Figure(id: 0, value: "Steady", caption: "Last \(SpannerFormat.duration(trend.span))") }
        return Figure(id: 0, value: "\(rate.formatted(.number.precision(.fractionLength(rate < 10 ? 1 : 0))))% an\u{00A0}hour",
                      caption: trend.isCharging ? "Charging rate" : "Drain rate")
    }
}

// MARK: - Chart

private struct ChargeChart: View, Equatable {
    let model: ChargeChartModel

    var body: some View {
        Canvas { context, size in
            drawLevel(context, plot: model.levelPlot(in: size))
            drawPower(context, plot: model.powerPlot(in: size))
        }
        // The curves draw themselves in over a grid that is already there.
        .drawsIn(from: .leading)
        .background { Canvas(renderer: drawGrid) }
    }

    /// Orange and red where the charge was low, green above.
    private func lineShading(in plot: CGRect) -> GraphicsContext.Shading {
        let low = 1 - 0.2, critical = 1 - 0.1
        return .linearGradient(Gradient(stops: [
            .init(color: BatteryStyle.line, location: low), .init(color: .orange, location: low),
            .init(color: .orange, location: critical), .init(color: .red, location: critical),
        ]), startPoint: CGPoint(x: 0, y: plot.minY), endPoint: CGPoint(x: 0, y: plot.maxY))
    }

    private func drawLevel(_ context: GraphicsContext, plot: CGRect) {
        for segment in model.segments {
            let points = segment.samples.map { CGPoint(x: model.x($0.date, in: plot), y: model.y($0.percent, in: plot)) }
            guard let first = points.first, let last = points.last, points.count > 1 else { continue }
            if segment.kind == .charging {
                let band = CGRect(x: first.x, y: plot.minY, width: last.x - first.x, height: plot.height)
                context.fill(Path(band), with: .color(BatteryStyle.line.opacity(0.12)))
                if band.width >= 18 {
                    context.draw(Text(Image(systemName: "bolt.fill")).font(.caption).foregroundStyle(BatteryStyle.line),
                                 at: CGPoint(x: band.midX, y: plot.maxY - 10))
                }
            }
            var line = Path()
            line.addSmoothCurve(through: points)
            var area = line
            area.addLine(to: CGPoint(x: last.x, y: plot.maxY))
            area.addLine(to: CGPoint(x: first.x, y: plot.maxY))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [BatteryStyle.line.opacity(0.3), BatteryStyle.line.opacity(0.06)]),
                                                     startPoint: CGPoint(x: 0, y: plot.minY), endPoint: CGPoint(x: 0, y: plot.maxY)))
            // Nobody measured a `.noData` stretch: the Mac slept, or Spanner
            // wasn't running. Dots join its ends without claiming what
            // happened between them.
            if segment.kind == .noData {
                context.stroke(line, with: .style(.secondary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 4]))
            } else {
                context.stroke(line, with: lineShading(in: plot), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        if let sample = model.segments.last?.samples.last {
            context.drawDot(at: CGPoint(x: model.x(sample.date, in: plot), y: model.y(sample.percent, in: plot)),
                            radius: 3.5, color: BatteryStyle.tint(for: ChargeLevel(percent: sample.percent)))
        }
    }

    private func drawPower(_ context: GraphicsContext, plot: CGRect) {
        let width = plot.width * model.range.bucket / model.range.seconds
        for use in model.power {
            let x = model.x(use.start, in: plot)
            let height = max(1.5, plot.height * min(1, use.watts / model.powerScale))
            // The oldest and newest bars cover only part of their stretch.
            let left = max(plot.minX, x), right = min(plot.maxX, x + width - 1.5)
            guard right > left else { continue }
            let bar = CGRect(x: left, y: plot.maxY - height, width: right - left, height: height)
            context.fill(Path(roundedRect: bar, cornerRadii: .init(topLeading: 2, topTrailing: 2)), with: .color(.gray.opacity(0.65)))
        }
    }

    private func drawGrid(_ context: inout GraphicsContext, size: CGSize) {
        let level = model.levelPlot(in: size), power = model.powerPlot(in: size)
        let end = level.maxX + ChargeChartModel.trailingInset
        func rule(_ y: CGFloat, _ label: String) {
            context.stroke(Path { $0.addLines([CGPoint(x: 0, y: y), CGPoint(x: end, y: y)]) }, with: .style(.separator), lineWidth: 1)
            context.draw(Text(label).font(.caption).monospacedDigit().foregroundStyle(.secondary),
                         at: CGPoint(x: end + 8, y: y), anchor: .leading)
        }
        for (plot, title) in [(level, "Battery level"), (power, "Power used by the Mac")] {
            context.draw(Text(title).font(.caption).foregroundStyle(.secondary), at: CGPoint(x: 0, y: plot.minY - 5), anchor: .bottomLeading)
        }
        for percent in [100, 50, 0] { rule(model.y(percent, in: level), "\(percent)%") }
        rule(power.minY, String(format: "%.0f W", model.powerScale))
        rule(power.maxY, "0")
        for date in model.ticks {
            let x = model.x(date, in: level)
            for plot in [level, power] {
                context.stroke(Path { $0.addLines([CGPoint(x: x, y: plot.minY), CGPoint(x: x, y: plot.maxY)]) },
                               with: .style(.separator), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            let label = context.resolve(Text(date, format: .dateTime.hour().minute()).font(.caption).monospacedDigit().foregroundStyle(.secondary))
            // A label the edge would cut in half is left out.
            let half = label.measure(in: size).width / 2
            guard x >= half, x <= size.width - half else { continue }
            context.draw(label, at: CGPoint(x: x, y: power.maxY + 5), anchor: .top)
        }
    }
}

private extension GraphicsContext {
    /// A dot ringed in the background colour, so it stands clear of its line.
    func drawDot(at point: CGPoint, radius: CGFloat, color: Color) {
        let dot = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        fill(Path(ellipseIn: dot.insetBy(dx: -2, dy: -2)), with: .style(.background))
        fill(Path(ellipseIn: dot), with: .color(color))
    }
}

/// Lets the pointer pick a moment anywhere over both charts. A separate
/// layer, so moving it doesn't redraw them.
private struct ChargeScrubber: View {
    let history: ChargeHistory
    let model: ChargeChartModel
    @Binding var picked: ChargeSample?
    @State private var size = CGSize.zero

    var body: some View {
        Canvas { context, size in
            guard let picked else { return }
            let level = model.levelPlot(in: size), power = model.powerPlot(in: size)
            let x = model.x(picked.date, in: level)
            context.stroke(Path { $0.addLines([CGPoint(x: x, y: level.minY), CGPoint(x: x, y: power.maxY)]) },
                           with: .style(.secondary), lineWidth: 1)
            context.drawDot(at: CGPoint(x: x, y: model.y(picked.percent, in: level)), radius: 4,
                            color: BatteryStyle.tint(for: ChargeLevel(percent: picked.percent)))
        }
        .contentShape(.rect)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onContinuousHover { phase in
            guard case .active(let location) = phase else {
                picked = nil
                return
            }
            let date = model.date(at: location.x, in: model.levelPlot(in: size))
            let sample = history.sample(near: date)
            picked = sample.flatMap { $0.date >= model.now.addingTimeInterval(-model.range.seconds) ? $0 : nil }
        }
        .accessibilityHidden(true)
    }
}

/// Describes the chart to VoiceOver and gives it an audio graph.
private struct ChargeDescriptor: AXChartDescriptorRepresentable {
    let model: ChargeChartModel

    func makeChartDescriptor() -> AXChartDescriptor {
        let now = model.now
        let time = AXNumericDataAxisDescriptor(title: "Time", range: -model.range.seconds...0, gridlinePositions: []) {
            now.addingTimeInterval($0).formatted(date: .omitted, time: .shortened)
        }
        let level = AXNumericDataAxisDescriptor(title: "Battery level", range: 0...100, gridlinePositions: []) { "\(Int($0))%" }
        let series = model.segments.filter { $0.kind != .noData }.map { segment in
            AXDataSeriesDescriptor(name: segment.kind == .charging ? "Charging" : "Not charging", isContinuous: true,
                                   dataPoints: segment.samples.map { AXDataPoint(x: $0.date.timeIntervalSince(now), y: Double($0.percent)) })
        }
        let samples = model.segments.flatMap(\.samples)
        return AXChartDescriptor(title: "Battery level, \(model.range.spoken)",
                                 summary: "From \(samples.first?.percent ?? 0)% to \(samples.last?.percent ?? 0)%",
                                 xAxis: time, yAxis: level, series: series)
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let updated = makeChartDescriptor()
        descriptor.summary = updated.summary
        descriptor.series = updated.series
        descriptor.xAxis = updated.xAxis
    }
}
