import SpannerCore
import SwiftUI

/// Where the power comes from and where it goes, as bands whose thickness is
/// their share of it.
///
/// Green is the battery's part, charging or draining, and grey is the rest.
/// Still on purpose: the dots that used to travel along the wires kept the
/// window rendering, and made Spanner the app using the most energy on the
/// page that is there to save it.
struct PowerFlowCard: View {
    @Environment(BatteryService.self) private var battery

    var body: some View {
        if let snapshot = battery.snapshot {
            let flow = PowerFlow(snapshot: snapshot)
            let streams = flow.streams(isPluggedIn: snapshot.isPluggedIn)
            Card {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    CardTitle(title: "Power")
                    if streams.isEmpty {
                        Text("Measuring…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        PowerBands(streams: streams, charger: snapshot.charger?.displayName)
                            // Plugging in changes the shape of the diagram,
                            // so it is drawn afresh.
                            .id(streams.map { [$0.from, $0.to] })
                            .transition(.contentSwap)
                    }
                }
            }
            .animation(Motion.select, value: streams.map { [$0.from, $0.to] })
        }
    }
}

private struct PowerBands: View {
    let streams: [PowerFlow.Stream]
    let charger: String?

    /// Room for one end's name, watts and caption.
    private static let slot: CGFloat = 70
    private static let labelWidth: CGFloat = 92

    private struct EndPoint: Identifiable {
        let id: PowerFlow.End
        let watts: Double
    }

    var body: some View {
        let sources = ends(\.from), targets = ends(\.to)
        HStack(spacing: Spacing.m) {
            column(sources, isSource: true)
            Bands(streams: streams, sources: sources.map(\.id), targets: targets.map(\.id))
                .drawsIn(from: .leading)
            column(targets, isSource: false)
        }
        .frame(height: Self.slot * CGFloat(max(sources.count, targets.count)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Power")
        .accessibilityValue(streams.map {
            "\(BatteryFormat.watts($0.watts)) from the \(name($0.from).lowercased()) to the \($0.to == .mac ? "Mac" : "battery")"
        }.joined(separator: ", "))
    }

    /// The distinct places on one side, with everything passing through each.
    private func ends(_ side: KeyPath<PowerFlow.Stream, PowerFlow.End>) -> [EndPoint] {
        var ends: [EndPoint] = []
        for stream in streams where !ends.contains(where: { $0.id == stream[keyPath: side] }) {
            let end = stream[keyPath: side]
            ends.append(EndPoint(id: end, watts: streams.filter { $0[keyPath: side] == end }.reduce(0) { $0 + $1.watts }))
        }
        return ends
    }

    private func column(_ ends: [EndPoint], isSource: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(ends) { end in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: symbol(end.id))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(end.id == .battery ? BatteryStyle.line : .secondary)
                        Text(name(end.id)).font(.callout.weight(.medium))
                    }
                    Reading(text: BatteryFormat.watts(end.watts), size: 20)
                    if let caption = caption(end.id, isSource: isSource) {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .minimumScaleFactor(0.8)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .frame(width: Self.labelWidth)
    }

    private func name(_ end: PowerFlow.End) -> String {
        switch end {
        case .charger: "Charger"
        case .mac: "Mac"
        case .battery: "Battery"
        }
    }

    private func symbol(_ end: PowerFlow.End) -> String {
        switch end {
        case .charger: "powerplug.portrait.fill"
        case .mac: "laptopcomputer"
        case .battery: "battery.100percent"
        }
    }

    private func caption(_ end: PowerFlow.End, isSource: Bool) -> String? {
        switch end {
        case .charger: charger
        case .mac: "In use"
        case .battery: isSource ? "Draining" : "Charging"
        }
    }
}

/// The bands between the two columns. Each leaves its source in proportion
/// to its share and arrives level with its label.
private struct Bands: View {
    let streams: [PowerFlow.Stream]
    let sources: [PowerFlow.End]
    let targets: [PowerFlow.End]

    /// All the power together. With nothing to compare, one stream needs
    /// less. A trickle still gets a visible thread.
    private var thickness: CGFloat { streams.count > 1 ? 48 : 24 }
    private static let thinnest: CGFloat = 3
    private static let capWidth: CGFloat = 4

    var body: some View {
        Canvas { context, size in
            let total = max(0.001, streams.reduce(0) { $0 + $1.watts })
            let widths = streams.map { max(Self.thinnest, thickness * CGFloat($0.watts / total)) }
            let starts = offsets(of: widths, side: \.from, ends: sources, height: size.height)
            let stops = offsets(of: widths, side: \.to, ends: targets, height: size.height)
            for (index, stream) in streams.enumerated() {
                let color = stream.from == .battery || stream.to == .battery ? BatteryStyle.line : Color.gray
                let (y0, y1, width) = (starts[index], stops[index], widths[index])
                let left = Self.capWidth, right = size.width - Self.capWidth, middle = size.width / 2
                let band = Path { path in
                    path.move(to: CGPoint(x: left, y: y0))
                    path.addCurve(to: CGPoint(x: right, y: y1), control1: CGPoint(x: middle, y: y0),
                                  control2: CGPoint(x: middle, y: y1))
                    path.addLine(to: CGPoint(x: right, y: y1 + width))
                    path.addCurve(to: CGPoint(x: left, y: y0 + width), control1: CGPoint(x: middle, y: y1 + width),
                                  control2: CGPoint(x: middle, y: y0 + width))
                    path.closeSubpath()
                }
                // Stronger towards where the power is going.
                context.fill(band, with: .linearGradient(Gradient(colors: [color.opacity(0.16), color.opacity(0.5)]),
                                                         startPoint: CGPoint(x: left, y: 0), endPoint: CGPoint(x: right, y: 0)))
                for (x, y) in [(0, y0), (right, y1)] {
                    let cap = CGRect(x: x, y: y, width: Self.capWidth, height: width)
                    context.fill(Path(roundedRect: cap, cornerRadius: min(2, width / 2)), with: .color(color))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// The top of each band on one side. Bands sharing an end sit against
    /// each other, centred on that end's label.
    private func offsets(of widths: [CGFloat], side: KeyPath<PowerFlow.Stream, PowerFlow.End>,
                         ends: [PowerFlow.End], height: CGFloat) -> [CGFloat] {
        let gap: CGFloat = 2
        var offsets = [CGFloat](repeating: 0, count: widths.count)
        for (slot, end) in ends.enumerated() {
            let members = streams.indices.filter { streams[$0][keyPath: side] == end }
            let sum = members.reduce(0) { $0 + widths[$1] } + gap * CGFloat(members.count - 1)
            var y = height * (CGFloat(slot) + 0.5) / CGFloat(ends.count) - sum / 2
            for member in members {
                offsets[member] = y
                y += widths[member] + gap
            }
        }
        return offsets
    }
}
