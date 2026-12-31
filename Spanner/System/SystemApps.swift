import SpannerCore
import SwiftUI

/// The apps behind the chosen metric, busiest first. macOS doesn't share
/// network use by app without special access, so Network has no list.
struct AppsCard: View {
    let metric: SystemMetric
    let rows: Int

    var body: some View {
        if metric != .network {
            Card {
                // A container that stays, or the card itself would fade with
                // its contents.
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        CardTitle(title: title)
                        AppRows(metric: metric, limit: rows)
                        if metric != .graphics {
                            // Those running as root need an administrator to
                            // read. Without this the rows don't seem to add up.
                            Text("Some macOS background processes aren't included.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    // One metric's list fades into another's; the rows would
                    // otherwise shuffle between unrelated rankings.
                    .id(metric)
                    .transition(.contentSwap)
                }
            }
            .transition(.opacity)
        }
    }

    private var title: String {
        switch metric {
        case .processor: "Using the processor"
        case .memory: "Using memory"
        case .graphics: "Using graphics"
        case .disk: "Using the disk"
        case .network: ""
        }
    }
}

private struct AppRows: View {
    @Environment(SystemMonitor.self) private var system
    let metric: SystemMetric
    let limit: Int

    private struct Row: Identifiable {
        let id: String
        let name: String
        let value: String
        let amount: Double
    }

    var body: some View {
        let rows = rows
        let scale = max(rows?.first?.amount ?? 0, smallestScale)
        VStack(alignment: .leading, spacing: 0) {
            if let rows, !rows.isEmpty {
                ForEach(rows) { row in
                    AppRow(key: row.id, name: row.name, value: row.value, fraction: row.amount / scale, tint: metric.tint)
                        .frame(height: AppRow.height)
                }
            } else {
                Text(rows == nil ? "Measuring…" : "Nothing right now.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(height: AppRow.height)
            }
        }
        // Room for every row even when fewer are busy, so the card below
        // doesn't move with each sample. Rows aren't animated: they re-rank
        // every few seconds and would keep the page rendering.
        .frame(maxWidth: .infinity, minHeight: AppRow.height * CGFloat(limit), alignment: .topLeading)
        // Only the first reading fades in.
        .animation(Motion.select, value: rows == nil)
    }

    /// Full bar length when nothing uses more: keeps an idle app from
    /// looking busy only because it is first.
    private var smallestScale: Double {
        switch metric {
        case .processor, .graphics: 0.2
        case .memory: 1_073_741_824
        case .disk, .network: 1_000_000
        }
    }

    private var rows: [Row]? {
        switch metric {
        case .processor:
            // A share of the whole processor, the unit of the chart, rather
            // than of one core as in Activity Monitor.
            let cores = Double(system.coreCount)
            return system.processes?.byCPU?.prefix(limit).map {
                Row(id: $0.id, name: $0.name, value: SpannerFormat.share($0.cpu / cores), amount: $0.cpu / cores)
            }
        case .memory:
            return system.processes?.byMemory.prefix(limit).map {
                Row(id: $0.id, name: $0.name, value: SpannerFormat.memory($0.memory), amount: Double($0.memory))
            }
        case .graphics:
            return system.graphicsApps?.prefix(limit).map {
                Row(id: $0.id, name: $0.name, value: SpannerFormat.share($0.share), amount: $0.share)
            }
        case .disk:
            return system.processes?.byDisk?.prefix(limit).map {
                Row(id: $0.id, name: $0.name, value: SpannerFormat.rate($0.disk), amount: $0.disk)
            }
        case .network:
            return nil
        }
    }
}

// MARK: - This Mac

/// What the numbers above are out of, and how long it has been running.
/// Named the way About This Mac does: the model, then the details that tell
/// it from others.
struct ThisMacCard: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        let hardware = system.hardware
        let model = MacModelName(hardware.modelName)
        FactCard(title: model.name, subtitle: model.details) {
            row("Chip", hardware.cpuName)
            row("Memory", SpannerFormat.wholeMemory(hardware.physicalMemory))
            row("macOS", hardware.systemVersion)
            row("Temperature", system.thermalState.map(SystemStyle.label))
            row("Running for", system.uptime.map(SpannerFormat.uptime))
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value {
            LabeledContent(title) {
                Text(value).textSelection(.enabled).layoutPriority(1)
            }
        }
    }
}
