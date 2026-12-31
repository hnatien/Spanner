import SpannerCore
import SwiftUI

/// The five things the System page follows, in the order it shows them.
enum SystemMetric: String, CaseIterable, Identifiable {
    case processor, memory, graphics, network, disk

    var id: Self { self }

    var title: String {
        switch self {
        case .processor: "Processor"
        case .memory: "Memory"
        case .graphics: "Graphics"
        case .network: "Network"
        case .disk: "Disk"
        }
    }

    var symbol: String {
        switch self {
        case .processor: "cpu"
        case .memory: "memorychip"
        case .graphics: "display"
        case .network: "network"
        case .disk: "internaldrive"
        }
    }

    /// One hue per metric, used for everything about it. The order keeps
    /// neighbours apart for colour-blind readers (blue next to purple isn't),
    /// and every tile also has a name and a symbol.
    /// Teal and green lean towards the text colour, because the system's own
    /// are too pale for a thin line on white.
    var tint: Color {
        switch self {
        case .processor: .blue
        case .memory: .teal.mix(with: .primary, by: 0.15)
        case .graphics: .purple
        case .network: .green.mix(with: .primary, by: 0.15)
        case .disk: .indigo
        }
    }
}

/// Colours and words for system states. Orange and red mean trouble only:
/// a busy processor is doing its job, so load never changes colour.
enum SystemStyle {
    static func tint(for pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: SystemMetric.memory.tint
        case .warning: .orange
        case .critical: .red
        }
    }

    static func label(for pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: "Normal"
        case .warning: "High"
        case .critical: "Critical"
        }
    }

    static func label(for state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "Normal"
        case .fair: "Slightly warm"
        case .serious: "Hot, slowed to cool down"
        case .critical: "Very hot, slowed to cool down"
        @unknown default: "Unknown"
        }
    }

    static func tint(for severity: SystemVerdict.Severity) -> Color {
        switch severity {
        case .good: .green
        case .working: .blue
        case .warning: .orange
        case .critical: .red
        }
    }

    static func symbol(for verdict: SystemVerdict) -> String {
        switch verdict {
        case .idle, .smooth: "checkmark.circle.fill"
        case .busy, .graphicsBusy: "bolt.circle.fill"
        case .hot, .veryHot: "thermometer.high"
        case .storageLow, .memoryTight: "exclamationmark.triangle.fill"
        case .memoryCritical: "exclamationmark.octagon.fill"
        }
    }
}

/// Circular load gauge with the percentage in the middle, for the menu bar
/// panel. Plain shapes, no Canvas or timeline: it redraws only when its
/// value changes.
struct LoadRing: View {
    /// 0...1, or nil while the first reading is pending.
    let fraction: Double?
    let tint: Color
    var size: CGFloat = 46

    var body: some View {
        let lineWidth = size * 0.11
        ZStack {
            Circle().stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: fraction ?? 0)
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(fraction.map(SpannerFormat.percent) ?? "–")
                .font(.system(size: size * 0.26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: fraction ?? 0))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, lineWidth)
        }
        .frame(width: size, height: size)
        .animation(.spanner, value: fraction)
    }
}
