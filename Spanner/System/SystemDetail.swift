import SpannerCore
import SwiftUI

/// The chosen metric up close: its reading, two minutes of history to scrub,
/// and what the total is made of.
struct MetricDetailCard: View {
    let metric: SystemMetric
    let chartHeight: CGFloat

    var body: some View {
        Card {
            // A container that stays, or the card itself would fade with
            // its contents.
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    MetricChart(metric: metric, height: chartHeight)
                    Divider()
                    switch metric {
                    case .processor: ProcessorBreakdown()
                    case .memory: MemoryBreakdown()
                    case .graphics: GraphicsBreakdown()
                    case .network: NetworkBreakdown()
                    case .disk: DiskBreakdown()
                    }
                }
                // A new identity per metric, so one metric's curve fades into
                // another's instead of morphing between unrelated shapes.
                .id(metric)
                .transition(.contentSwap)
            }
        }
    }
}

// MARK: - Chart

private struct MetricChart: View {
    @Environment(SystemMonitor.self) private var system
    @Environment(\.appearsActive) private var appearsActive
    let metric: SystemMetric
    let height: CGFloat
    /// The moment under the pointer, in samples before the newest.
    @State private var age: Int?

    /// A figure in the chart's heading.
    private struct Figure: Identifiable {
        let id: String
        var symbol: String?
        let value: String
        let caption: String
        /// Part of the first figure, so set smaller than it.
        var isPart = false
    }

    var body: some View {
        let model = model
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline) {
                    CardTitle(title: metric.title)
                    Spacer(minLength: Spacing.s)
                    Text(age.map { $0 == 0 ? "Now" : "\($0 * 2) seconds ago" } ?? "Last 2 minutes")
                        .font(.callout)
                        .foregroundStyle(age == nil ? .secondary : .primary)
                        .monospacedDigit()
                }
                HStack(alignment: .lastTextBaseline, spacing: Spacing.xl) {
                    ForEach(figures) { figure in
                        VStack(alignment: .leading, spacing: 0) {
                            Reading(text: figure.value, symbol: figure.symbol, tint: model.tint, size: figure.isPart ? 20 : 34)
                            Text(figure.caption)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }
                }
            }
            .accessibilityHidden(true)
            TrendChart(model: model, isLive: appearsActive)
                .equatable()
                .frame(minHeight: height, idealHeight: height, maxHeight: .infinity)
                .overlay { TrendScrubber(model: model, age: $age) }
                .accessibilityElement()
                .accessibilityLabel("\(metric.title), last two minutes")
                .accessibilityValue(figures.map { "\($0.value) \($0.caption)" }.joined(separator: ", "))
                .accessibilityChartDescriptor(TrendDescriptor(title: metric.title,
                                                              summary: figures.map { "\($0.value) \($0.caption)" }.joined(separator: ", "),
                                                              model: model, format: isRate ? SpannerFormat.rate : SpannerFormat.percent))
        }
    }

    private var isRate: Bool { metric == .network || metric == .disk }

    /// The value at the scrubbed moment, or the newest one.
    private func value(_ history: MetricHistory) -> Double? { history.value(age: age ?? 0) }

    private func percent(_ history: MetricHistory) -> String { value(history).map(SpannerFormat.percent) ?? "–" }
    private func rate(_ history: MetricHistory) -> String { value(history).map(SpannerFormat.rate) ?? "–" }

    private var figures: [Figure] {
        switch metric {
        case .processor:
            let user = value(system.cpuHistory).flatMap { total in value(system.kernelHistory).map { total - $0 } }
            return [Figure(id: "total", value: percent(system.cpuHistory), caption: "of \(system.coreCount) cores"),
                    Figure(id: "user", value: user.map(SpannerFormat.percent) ?? "–", caption: "User", isPart: true),
                    Figure(id: "system", value: percent(system.kernelHistory), caption: "System", isPart: true)]
        case .memory:
            let total = Double(system.hardware.physicalMemory)
            let used = value(system.memoryHistory).map { SpannerFormat.memory(UInt64($0 * total)) }
            return [Figure(id: "used", value: used ?? "–",
                           caption: "of \(SpannerFormat.wholeMemory(system.hardware.physicalMemory)) used")]
        case .graphics:
            return [Figure(id: "total", value: percent(system.gpuHistory), caption: "of the graphics processor")]
        case .network:
            return [Figure(id: "in", symbol: "arrow.down", value: rate(system.downloadHistory), caption: "Download"),
                    Figure(id: "out", symbol: "arrow.up", value: rate(system.uploadHistory), caption: "Upload")]
        case .disk:
            return [Figure(id: "in", value: rate(system.diskReadHistory), caption: "Read"),
                    Figure(id: "out", value: rate(system.diskWriteHistory), caption: "Write")]
        }
    }

    private var model: TrendModel {
        let percents = ["100%", "50%", "0%"]
        switch metric {
        case .processor:
            return TrendModel(form: .nested, series: [.init(title: "Total", history: system.cpuHistory),
                                                      .init(title: "System", history: system.kernelHistory)],
                              scale: 1, axis: percents, tint: metric.tint, gutter: 40)
        case .memory:
            let total = system.hardware.physicalMemory
            return TrendModel(form: .nested, series: [.init(title: "Used", history: system.memoryHistory),
                                                      .init(title: "Apps and wired", history: system.appWiredHistory),
                                                      .init(title: "Apps", history: system.appHistory)],
                              scale: 1, axis: [SpannerFormat.wholeMemory(total), SpannerFormat.wholeMemory(total / 2), "0"],
                              tint: SystemStyle.tint(for: system.memory?.pressure ?? .normal), gutter: 48)
        case .graphics:
            return TrendModel(form: .nested, series: [.init(title: "Graphics", history: system.gpuHistory)],
                              scale: 1, axis: percents, tint: metric.tint, gutter: 40)
        case .network:
            return mirrored(("Download", system.downloadHistory), ("Upload", system.uploadHistory))
        case .disk:
            return mirrored(("Read", system.diskReadHistory), ("Write", system.diskWriteHistory))
        }
    }

    private func mirrored(_ above: (String, MetricHistory), _ below: (String, MetricHistory)) -> TrendModel {
        let peak = (above.1.values + below.1.values).filter { !$0.isNaN }.max() ?? 0
        let scale = SpannerFormat.rateScale(peak: peak)
        let label = SpannerFormat.rate(scale)
        return TrendModel(form: .mirrored, series: [.init(title: above.0, history: above.1), .init(title: below.0, history: below.1)],
                          scale: scale, axis: [label, "0", label], tint: metric.tint, gutter: 62)
    }
}

// MARK: - Breakdowns

private struct ProcessorBreakdown: View {
    @Environment(SystemMonitor.self) private var system

    private struct Group: Identifiable {
        let id: Int
        let title: String
        let loads: [Double]
        let average: Double
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            // Clusters as wide as their share of the cores, so every core's
            // bar is the same width.
            let groups = groups
            let cores = max(1, groups.reduce(0) { $0 + $1.loads.count })
            ProportionalStack(spacing: Spacing.xl) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(group.title).font(.callout)
                            Spacer(minLength: Spacing.s)
                            Text(SpannerFormat.percent(group.average))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .lineLimit(1)
                        CoreBars(loads: group.loads, tint: SystemMetric.processor.tint)
                            .equatable()
                            .frame(height: 44)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(group.title)
                    .accessibilityValue("\(SpannerFormat.percent(group.average)). Each core: "
                        + group.loads.map(SpannerFormat.percent).joined(separator: ", "))
                    .layoutValue(key: ProportionalStack.Fraction.self, value: Double(group.loads.count) / Double(cores))
                }
            }
            .frame(height: 68)
            .padding(.trailing, -Spacing.xl)
            LoadAverageRow()
        }
    }

    /// One group per kind of core, performance first; a single group when
    /// the Mac doesn't say which core is which.
    private var groups: [Group] {
        let kinds = CoreKind.clusters(system.hardware.coreKinds)
        guard let cores = system.cpu?.cores else {
            return kinds.map { Group(id: $0.id, title: title($0), loads: $0.range.map { _ in 0 }, average: 0) }
        }
        guard !kinds.isEmpty, kinds.last?.range.upperBound == cores.count else {
            return [Group(id: 0, title: "\(cores.count) cores", loads: cores, average: system.cpu?.total ?? 0)]
        }
        return kinds.sorted { ($0.kind == .performance ? 0 : 1, $0.id) < ($1.kind == .performance ? 0 : 1, $1.id) }
            .map { Group(id: $0.id, title: title($0), loads: Array(cores[$0.range]), average: $0.load(in: cores) ?? 0) }
    }

    private func title(_ cluster: CoreCluster) -> String {
        switch cluster.kind {
        case .performance: "\(cluster.range.count) performance cores"
        case .efficiency: "\(cluster.range.count) efficiency cores"
        case .other(let letter): "\(cluster.range.count) \(letter) cores"
        }
    }
}

private struct LoadAverageRow: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        FactGrid {
            Fact(title: "Load, 1 min", value: text(\.one))
            Fact(title: "5 min", value: text(\.five))
            Fact(title: "15 min", value: text(\.fifteen))
        }
        .help("How many tasks were running or waiting to run, on average. Above \(system.coreCount), tasks have to wait for a core.")
    }

    private func text(_ value: KeyPath<LoadAverage, Double>) -> String {
        system.loadAverage.map { String(format: "%.2f", $0[keyPath: value]) } ?? "–"
    }
}

private struct MemoryBreakdown: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        let memory = system.memory
        let tint = SystemStyle.tint(for: memory?.pressure ?? .normal)
        let parts: [(title: String, bytes: UInt64?, color: Color)] = [
            ("Apps", memory?.app, tint),
            ("Wired", memory?.wired, tint.opacity(0.7)),
            ("Compressed", memory?.compressed, tint.opacity(0.45)),
            ("Cached files", memory?.cached, .gray.opacity(0.5)),
        ]
        VStack(alignment: .leading, spacing: Spacing.m) {
            StackedBar(segments: parts.map { .init(id: $0.title, value: Double($0.bytes ?? 0), color: $0.color) },
                       total: Double(memory?.total ?? 1), height: 20, cornerRadius: CornerRadius.s, drawsIn: true)
            // One row at every width: a wrapped legend no longer reads in
            // the bar's order.
            FactGrid(columns: parts.count + 1) {
                ForEach(parts, id: \.title) { part in
                    Fact(title: part.title, value: part.bytes.map(SpannerFormat.memory) ?? "–", color: part.color)
                }
                Fact(title: "Free", value: memory.map { SpannerFormat.memory($0.total - min($0.total, $0.used + $0.cached)) } ?? "–",
                     color: .gray.opacity(0.2))
            }
            FactGrid {
                Fact(title: "Memory pressure", value: memory.map { SystemStyle.label(for: $0.pressure) } ?? "–")
                Fact(title: "Swap on disk", value: memory.map { SpannerFormat.memory($0.swapUsed) } ?? "–")
            }
        }
    }
}

private struct GraphicsBreakdown: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        FactGrid {
            Fact(title: "Graphics processor", value: system.hardware.gpuName ?? "–")
            Fact(title: "Memory in use", value: system.gpu?.memoryInUse.map(SpannerFormat.memory) ?? "–")
        }
    }
}

private struct NetworkBreakdown: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        let totals = system.network?.totals
        FactGrid {
            switch system.networkLink {
            case .connected(let interface):
                Fact(title: "Connected by", value: interface.displayName ?? interface.name)
                if let address = interface.ipv4 {
                    Fact(title: "IP address", value: address, isSelectable: true)
                }
            case .disconnected: Fact(title: "Connection", value: "Offline")
            case .unknown: Fact(title: "Connection", value: "–")
            }
            Fact(title: "Received since startup", value: totals.map { SpannerFormat.bytes($0.inbound) } ?? "–")
            Fact(title: "Sent since startup", value: totals.map { SpannerFormat.bytes($0.outbound) } ?? "–")
        }
    }
}

private struct DiskBreakdown: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            ForEach(system.volumes ?? []) { VolumeRow(volume: $0) }
            DiskTotals()
        }
        // Only a volume mounting or ejecting animates, not new figures.
        .animation(.spanner, value: system.volumes?.map(\.id))
    }
}

private struct DiskTotals: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        let totals = system.disk?.totals
        FactGrid {
            Fact(title: "Read since startup", value: totals.map { SpannerFormat.bytes($0.inbound) } ?? "–")
            Fact(title: "Written since startup", value: totals.map { SpannerFormat.bytes($0.outbound) } ?? "–")
        }
    }
}

private struct VolumeRow: View {
    let volume: VolumeUsage

    var body: some View {
        let isFull = SystemVerdict.isAlmostFull(volume)
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(volume.name)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Spacing.s)
                // The numbers matter more than a long name: the name
                // truncates first.
                if isFull {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Text("\(SpannerFormat.bytes(volume.available)) free of \(SpannerFormat.bytes(volume.total))")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(isFull ? .primary : .secondary)
                    .monospacedDigit()
                    .fixedSize()
            }
            StackedBar(segments: [.init(id: "used", value: Double(volume.used),
                                        color: isFull ? .orange : SystemMetric.disk.tint)],
                       total: Double(volume.total), height: 20, cornerRadius: CornerRadius.s, drawsIn: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(volume.name)
        .accessibilityValue("\(SpannerFormat.percent(volume.fraction)) used, \(SpannerFormat.bytes(volume.available)) free of \(SpannerFormat.bytes(volume.total))")
    }
}
