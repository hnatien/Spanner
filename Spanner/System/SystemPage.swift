import SpannerCore
import SwiftUI

/// How the Mac is doing and what is using it.
///
/// The page answers in three steps, each a closer look than the last: a
/// sentence, five live tiles, and the chosen tile's chart with the apps
/// behind it. A wide window puts the apps beside the chart, so the whole
/// answer fits on one screen.
///
/// This body reads nothing that changes with a sample. Each part reads only
/// the monitor properties it shows, so a new network rate redraws the
/// Network tile and nothing else.
struct SystemPage: View {
    @Environment(SystemMonitor.self) private var system
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tiles
    @AppStorage("system.metric") private var storedMetric = SystemMetric.processor
    @State private var layout = PageLayout.regular

    private static let sideColumn: CGFloat = 300

    private nonisolated enum PageLayout {
        /// Too narrow for a symbol beside each tile's name.
        case compact
        case regular
        /// Room for the apps beside the chart.
        case wide

        init(width: CGFloat) {
            self = width < 560 ? .compact : width < 860 ? .regular : .wide
        }
    }

    private var metrics: [SystemMetric] {
        SystemMetric.allCases.filter { $0 != .graphics || system.hardware.gpuName != nil }
    }

    /// A stored choice this Mac doesn't have falls back to the processor.
    private var metric: SystemMetric {
        metrics.contains(storedMetric) ? storedMetric : .processor
    }

    var body: some View {
        Page(maxWidth: 1240) {
            VStack(alignment: .leading, spacing: Spacing.l) {
                VerdictHeader()
                    .padding(.bottom, Spacing.xs)
                HStack(spacing: Spacing.s) {
                    ForEach(metrics) { item in
                        MetricTile(metric: item, isSelected: item == metric, showsSymbol: layout != .compact) { storedMetric = item }
                            .matchedGeometryEffect(id: item, in: tiles)
                    }
                }
                // One outline that slides to the chosen tile, rather than
                // one per tile switching on and off.
                .overlay {
                    SelectionOutline(metric: metric)
                        .matchedGeometryEffect(id: metric, in: tiles, isSource: false)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Metrics")
                if layout == .wide {
                    HStack(alignment: .top, spacing: Spacing.l) {
                        // The chart takes up the slack, so both columns end
                        // on the same line.
                        MetricDetailCard(metric: metric, chartHeight: 280)
                            .frame(maxHeight: .infinity)
                        VStack(spacing: Spacing.l) {
                            AppsCard(metric: metric, rows: 8)
                            ThisMacCard()
                        }
                        .frame(width: Self.sideColumn)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    MetricDetailCard(metric: metric, chartHeight: 180)
                    AppsCard(metric: metric, rows: 5)
                    ThisMacCard()
                }
            }
            .animation(reduceMotion ? nil : Motion.select, value: metric)
            .onGeometryChange(for: PageLayout.self) { PageLayout(width: $0.size.width) } action: { layout = $0 }
        }
        // Sample only while the window is in the active app, like the battery
        // dashboard: a page left open behind other windows costs nothing.
        .onAppear {
            system.showsGraphicsApps = metric == .graphics
            system.isPageVisible = appearsActive
        }
        .onChange(of: appearsActive) { _, active in system.isPageVisible = active }
        .onChange(of: metric) { _, metric in system.showsGraphicsApps = metric == .graphics }
        .onDisappear { system.isPageVisible = false }
    }
}

// MARK: - Verdict

/// The answer in a sentence, before any numbers.
private struct VerdictHeader: View {
    @Environment(SystemMonitor.self) private var system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let verdict = system.verdict
        let hasAdvice = verdict?.severity == .warning || verdict?.severity == .critical
        HStack(alignment: .center, spacing: Spacing.m) {
            Image(systemName: verdict.map(SystemStyle.symbol) ?? "circle.dotted")
                .font(.system(size: 34, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(verdict.map { SystemStyle.tint(for: $0.severity) } ?? .secondary)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verdict?.title ?? "Checking your Mac…")
                    .font(.largeTitle.weight(.semibold))
                    .contentTransition(.opacity)
                VerdictDetail()
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    // While all is well this names a new app every few
                    // seconds; on one line it can't push the page down.
                    .lineLimit(hasAdvice ? 2 : 1)
                    .minimumScaleFactor(hasAdvice ? 1 : 0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    // A line's height even when its text has shrunk.
                    .frame(minHeight: 20)
            }
        }
        // The headline changes rarely, so this runs only when there is news.
        .animation(.spanner, value: verdict)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Its own view, because the busiest app changes far more often than the
/// verdict above it.
private struct VerdictDetail: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        Text(system.verdict?.detail(processes: system.processes, graphics: system.graphicsApps,
                                    startupVolume: system.volumes?.first(where: \.isStartup),
                                    cores: system.coreCount) ?? "Taking the first readings.")
            .monospacedDigit()
    }
}

// MARK: - Tiles

private extension SystemMonitor {
    /// The colour of trouble with a metric; nil when it is fine.
    func alertTint(for metric: SystemMetric) -> Color? {
        switch metric {
        case .memory:
            let pressure = memory?.pressure ?? .normal
            return pressure == .normal ? nil : SystemStyle.tint(for: pressure)
        case .disk:
            return volumes?.first(where: \.isStartup).map(SystemVerdict.isAlmostFull) == true ? .orange : nil
        case .processor, .graphics, .network:
            return nil
        }
    }
}

private struct SelectionOutline: View {
    @Environment(SystemMonitor.self) private var system
    let metric: SystemMetric

    var body: some View {
        RoundedRectangle(cornerRadius: CornerRadius.l, style: .continuous)
            .strokeBorder(system.alertTint(for: metric) ?? metric.tint, lineWidth: 1.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One metric at a glance: its reading, a word of context and its trend.
/// Choosing it shows the full chart below.
private struct MetricTile: View {
    @Environment(SystemMonitor.self) private var system
    let metric: SystemMetric
    let isSelected: Bool
    let showsSymbol: Bool
    let select: () -> Void
    @State private var isHovered = false

    private struct Content {
        var value: String
        var symbol: String?
        var context: String
        /// Set when the context line reports trouble. The symbol changes too,
        /// so colour isn't the only sign.
        var alert: Color?
        var history: MetricHistory
        var scale: Double
        var spoken: String
    }

    var body: some View {
        let content = content
        let tint = content.alert ?? metric.tint
        let shape = RoundedRectangle(cornerRadius: CornerRadius.l, style: .continuous)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(spacing: Spacing.xs) {
                        if showsSymbol || content.alert != nil {
                            // Symbols differ in width; a fixed column keeps
                            // the names aligned.
                            Image(systemName: content.alert == nil ? metric.symbol : "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(tint)
                                .frame(width: 14)
                        }
                        Text(metric.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(height: 16)
                    // Fixed heights: text that shrinks to fit would make one
                    // tile shorter than the next.
                    Reading(text: content.value, symbol: content.symbol, tint: tint, size: 22)
                        .frame(height: 27, alignment: .bottomLeading)
                    Text(content.context)
                        .font(.caption)
                        .foregroundStyle(content.alert == nil ? .secondary : .primary)
                        .monospacedDigit()
                        .minimumScaleFactor(0.8)
                        .frame(height: 13)
                }
                .lineLimit(1)
                .padding(.horizontal, Spacing.m)
                .padding(.top, Spacing.m)
                Sparkline(history: content.history, scale: content.scale, tint: tint)
                    .equatable()
                    .frame(height: 32)
                    .padding(.top, Spacing.s)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(.background.secondary)
                shape.fill(tint.opacity(isSelected ? 0.1 : isHovered ? 0.05 : 0))
                    .animation(Motion.hover, value: isHovered)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.separator.opacity(0.6), lineWidth: 0.5) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.title)
        .accessibilityValue(content.spoken)
        .accessibilityHint("Shows the chart and the apps behind it")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
    }

    private var content: Content {
        switch metric {
        case .processor:
            let value = system.cpu.map { SpannerFormat.percent($0.total) }
            return Content(value: value ?? "–", context: system.hardware.cpuName ?? "\(system.coreCount) cores",
                           history: system.cpuHistory, scale: 1, spoken: value ?? "Measuring")
        case .memory:
            let memory = system.memory
            let value = memory.map { SpannerFormat.percent($0.fraction) }
            let isTight = (memory?.pressure ?? .normal) != .normal
            let used = memory.map { SpannerFormat.memory($0.used, of: $0.total) }
            return Content(value: value ?? "–",
                           context: isTight ? "Pressure \(SystemStyle.label(for: memory?.pressure ?? .normal).lowercased())" : used ?? " ",
                           alert: system.alertTint(for: .memory),
                           history: system.memoryHistory, scale: 1,
                           spoken: [value, used, memory.map { "pressure \(SystemStyle.label(for: $0.pressure))" }]
                               .compactMap { $0 }.joined(separator: ", "))
        case .graphics:
            let value = system.gpu.map { SpannerFormat.percent($0.utilization) }
            let memory = system.gpu?.memoryInUse.map { "\(SpannerFormat.memory($0)) in use" }
            return Content(value: value ?? "–", context: memory ?? " ", history: system.gpuHistory, scale: 1,
                           spoken: [value, memory].compactMap { $0 }.joined(separator: ", "))
        case .network:
            if system.networkLink == .disconnected {
                return Content(value: "Offline", context: "No connection", history: system.downloadHistory,
                               scale: SpannerFormat.rateScale(peak: 0), spoken: "Offline")
            }
            let rates = system.network?.rates
            let down = rates.map { SpannerFormat.rate($0.inbound) }, up = rates.map { SpannerFormat.rate($0.outbound) }
            return Content(value: down ?? "–", symbol: "arrow.down", context: up.map { "↑ \($0)" } ?? " ",
                           history: system.downloadHistory, scale: Self.scale(system.downloadHistory),
                           spoken: down.map { "Download \($0), upload \(up ?? "")" } ?? "Measuring")
        case .disk:
            let rates = system.disk?.rates
            let volume = system.volumes?.first(where: \.isStartup)
            let free = volume.map { "\(SpannerFormat.bytes($0.available)) free" }
            let value = rates.map { SpannerFormat.rate($0.inbound + $0.outbound) }
            return Content(value: value ?? "–", context: free ?? " ", alert: system.alertTint(for: .disk),
                           history: system.diskHistory, scale: Self.scale(system.diskHistory),
                           spoken: [value.map { "Reading and writing \($0)" }, free].compactMap { $0 }.joined(separator: ", "))
        }
    }

    private static func scale(_ history: MetricHistory) -> Double {
        SpannerFormat.rateScale(peak: history.values.filter { !$0.isNaN }.max() ?? 0)
    }
}
