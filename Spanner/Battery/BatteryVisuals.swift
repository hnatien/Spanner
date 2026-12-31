import SpannerCore
import SwiftUI

/// Colour rules for battery surfaces: green while charging or healthy,
/// orange when low, red when critical.
enum BatteryStyle {
    /// Green for thin lines and small bars: the system's own is too pale for
    /// them on white.
    static let line = Color.green.mix(with: .primary, by: 0.15)

    static func tint(for snapshot: BatterySnapshot) -> Color {
        if snapshot.isCharging || snapshot.state == .full { return .green }
        return tint(for: snapshot.level)
    }

    static func tint(for level: ChargeLevel) -> Color {
        switch level {
        case .critical: .red
        case .low: .orange
        case .normal: .green
        }
    }

    /// Health colour: worn batteries turn orange, then red.
    static func healthTint(_ health: Double) -> Color {
        health >= 0.8 ? .green : health >= 0.6 ? .orange : .red
    }

    static func symbol(for snapshot: BatterySnapshot) -> String {
        if snapshot.isCharging { return "battery.100percent.bolt" }
        switch snapshot.percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

/// A drawn battery whose fill tracks the charge, with a bolt while charging.
/// Drawn rather than an SF Symbol so the fill is continuous and animates.
struct BatteryGlyph: View {
    let percent: Int
    let tint: Color
    var isCharging = false
    var width: CGFloat = 120

    var body: some View {
        let height = width * 0.48
        let lineWidth = max(1.5, width * 0.03)
        let inset = lineWidth * 2
        HStack(spacing: width * 0.02) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height * 0.26, style: .continuous)
                    .strokeBorder(.secondary.opacity(0.55), lineWidth: lineWidth)
                RoundedRectangle(cornerRadius: height * 0.26 - inset, style: .continuous)
                    .fill(tint.gradient)
                    .frame(width: max(height * 0.18, (width - inset * 2) * CGFloat(percent) / 100))
                    .padding(inset)
                if isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: height * 0.5, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 1.5)
                        .frame(maxWidth: .infinity)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: width, height: height)
            Capsule()
                .fill(.secondary.opacity(0.55))
                .frame(width: width * 0.04, height: height * 0.34)
        }
        .animation(.spanner, value: percent)
        .animation(.spanner, value: isCharging)
        .accessibilityElement()
        .accessibilityLabel("Battery")
        .accessibilityValue("\(percent) percent\(isCharging ? ", charging" : "")")
    }
}

/// Circular charge gauge for compact places (menu bar panel).
struct BatteryRing: View {
    let percent: Int
    let tint: Color
    var isCharging = false
    var size: CGFloat = 52

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: size * 0.11)
            Circle()
                .trim(from: 0, to: CGFloat(percent) / 100)
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: isCharging ? "bolt.fill" : "battery.100percent")
                .font(.system(size: size * 0.3, weight: .semibold))
                .foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .animation(.spanner, value: percent)
        .accessibilityElement()
        .accessibilityLabel("Battery")
        .accessibilityValue("\(percent) percent\(isCharging ? ", charging" : "")")
    }
}
