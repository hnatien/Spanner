import SpannerCore
import SwiftUI

/// How full the battery is, where the power is going and what is using it.
///
/// Built like the System page: a sentence first, then the live picture and
/// the history, with the apps and the battery's own facts beside them when
/// the window is wide enough.
///
/// This body reads only whether there is a battery. Each card reads what it
/// shows, so a new reading every two seconds redraws a few numbers and not
/// the page.
struct BatteryDashboardPage: View {
    @Environment(BatteryService.self) private var battery
    @Environment(\.appearsActive) private var appearsActive
    @State private var isWide = false

    private static let sideColumn: CGFloat = 300

    var body: some View {
        Page(maxWidth: 1240) {
            VStack(alignment: .leading, spacing: Spacing.l) {
                switch battery.hasBattery {
                case true?:
                    BatteryHeader()
                        .padding(.bottom, Spacing.xs)
                    if isWide {
                        HStack(alignment: .top, spacing: Spacing.l) {
                            VStack(spacing: Spacing.l) {
                                PowerFlowCard()
                                // Takes up the slack, so both columns end on
                                // the same line.
                                BatteryHistoryCard(chartHeight: 260)
                                    .frame(maxHeight: .infinity)
                            }
                            VStack(spacing: Spacing.l) {
                                EnergyCard(rows: 6)
                                HealthCard()
                            }
                            .frame(width: Self.sideColumn)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        PowerFlowCard()
                        BatteryHistoryCard(chartHeight: 220)
                        EnergyCard(rows: 5)
                        HealthCard()
                    }
                    ChargerCard()
                case false?:
                    Card {
                        EmptyStateView(symbol: "powerplug.portrait", title: "No battery",
                                       message: "This Mac runs on mains power only, so there's no battery to show.")
                    }
                    EnergyCard(rows: 6)
                case nil:
                    ProgressView().frame(maxWidth: .infinity)
                }
                if !battery.accessories.isEmpty {
                    AccessoriesCard()
                }
                HeadphonesGroup()
                    .padding(.top, Spacing.s)
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 860 } action: { isWide = $0 }
        }
        // Fast polling only while the window is in the active app: a page
        // left open behind other windows costs nothing.
        .onAppear { battery.isDashboardVisible = appearsActive }
        .onChange(of: appearsActive) { _, active in battery.isDashboardVisible = active }
        .onDisappear { battery.isDashboardVisible = false }
    }
}

// MARK: - Header

/// The answer in a sentence, before any numbers.
private struct BatteryHeader: View {
    @Environment(BatteryService.self) private var battery

    var body: some View {
        if let snapshot = battery.snapshot {
            let headline = BatteryHeadline(snapshot: snapshot, now: .now) { $0.formatted(date: .omitted, time: .shortened) }
            HStack(alignment: .center, spacing: Spacing.l) {
                BatteryGlyph(percent: snapshot.percent, tint: BatteryStyle.tint(for: snapshot),
                             isCharging: snapshot.isCharging, width: 72)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    HStack(spacing: Spacing.s) {
                        Text(headline.title)
                            .font(.largeTitle.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        // The glyph's colour alone shouldn't carry a warning.
                        if headline.severity != .normal {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.title2)
                                .foregroundStyle(headline.severity == .critical ? .red : .orange)
                                .accessibilityLabel("Warning")
                        }
                    }
                    Text(headline.detail)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

// MARK: - Health

/// The battery's slow-moving facts, then the electrical readings.
private struct HealthCard: View {
    @Environment(BatteryService.self) private var battery

    var body: some View {
        if let snapshot = battery.snapshot {
            FactCard(title: "Battery") {
                if let health = snapshot.health {
                    LabeledContent {
                        HStack(spacing: Spacing.xs) {
                            // A colour only once the wear matters.
                            if health < 0.8 {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(BatteryStyle.healthTint(health))
                            }
                            Text(health, format: .percent.precision(.fractionLength(0)))
                        }
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            Text("Health")
                            InfoButton(text: "Measured from the battery's raw capacity against its capacity when new. System Settings' “Maximum Capacity” is calculated differently and can read higher.")
                        }
                    }
                }
                if let max = snapshot.maxCapacity, let design = snapshot.designCapacity {
                    LabeledContent("Capacity", value: "\(BatteryFormat.grouped(max)) of \(BatteryFormat.milliampHours(design))")
                }
                if let current = snapshot.currentCapacity {
                    LabeledContent("Stored now", value: BatteryFormat.milliampHours(current))
                }
                if let cycles = snapshot.cycleCount {
                    LabeledContent("Cycle count", value: snapshot.designCycleCount.map {
                        "\(BatteryFormat.grouped(cycles)) of \(BatteryFormat.grouped($0))"
                    } ?? BatteryFormat.grouped(cycles))
                }
                if let temperature = snapshot.temperature {
                    LabeledContent("Temperature") { temperatureText(temperature) }
                }
                if let voltage = snapshot.voltage {
                    LabeledContent("Voltage", value: BatteryFormat.volts(voltage))
                }
                if let amperage = snapshot.amperage {
                    LabeledContent("Current", value: BatteryFormat.amps(amperage, signed: true))
                        .help("Positive while the battery is charging, negative while it powers the Mac.")
                }
            }
        }
    }

    /// The band in words, coloured only when it is too warm.
    private func temperatureText(_ celsius: Double) -> Text {
        let band = switch TemperatureBand(celsius: celsius) {
        case .cool: Text("Cool")
        case .normal: Text("Normal")
        case .warm: Text("Warm").foregroundStyle(.orange)
        case .hot: Text("Hot").foregroundStyle(.red)
        }
        return Text("\(band), \(BatteryFormat.celsius(celsius))")
    }
}

/// An ⓘ button that explains a figure on demand, so the explanation doesn't
/// sit on the page as small print.
private struct InfoButton: View {
    let text: String
    @State private var isPresented = false

    var body: some View {
        Button("About this figure", systemImage: "info.circle") { isPresented = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 260, alignment: .leading)
                    .padding(Spacing.l)
            }
    }
}

// MARK: - Charger

/// The charger, and the voltages it offers with the one in use marked.
private struct ChargerCard: View {
    @Environment(BatteryService.self) private var battery

    /// Losses under this round to "0.0 W", which reads as a mistake.
    private static let smallestLossShown = 0.05

    var body: some View {
        if let charger = battery.snapshot?.charger {
            Card {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    HStack(alignment: .firstTextBaseline) {
                        CardTitle(title: "Charger")
                        Spacer(minLength: Spacing.s)
                        Text(charger.displayName)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    if !charger.profiles.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: Spacing.s)], spacing: Spacing.s) {
                            ForEach(charger.profiles) {
                                ProfileTile(profile: $0, isActive: $0.index == charger.activeProfileIndex)
                            }
                        }
                    }
                    if let note = note(charger) {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func note(_ charger: ChargerInfo) -> String? {
        var parts: [String] = []
        // With profiles listed, the marked one already says this.
        if charger.activeProfile == nil, let negotiated = charger.negotiatedText {
            parts.append("Running at \(negotiated).")
        }
        if let loss = battery.flow?.adapterLossWatts, loss >= Self.smallestLossShown {
            parts.append("About \(BatteryFormat.watts(loss)) is lost as heat converting its voltage.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

private struct ProfileTile: View {
    let profile: PDProfile
    let isActive: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CornerRadius.m, style: .continuous)
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.xs) {
                Text(BatteryFormat.volts(profile.voltage, digits: 0))
                    .font(.body.weight(.medium))
                Spacer(minLength: 0)
                if isActive {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BatteryStyle.line)
                }
            }
            Text("\(BatteryFormat.watts(profile.watts)), \(BatteryFormat.amps(profile.current))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.8)
        }
        .monospacedDigit()
        .lineLimit(1)
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .background(isActive ? AnyShapeStyle(BatteryStyle.line.opacity(0.12)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: shape)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

// MARK: - Accessories

private struct AccessoriesCard: View {
    @Environment(BatteryService.self) private var battery

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.m) {
                CardTitle(title: "Accessories")
                ForEach(battery.accessories) { accessory in
                    HStack(spacing: Spacing.m) {
                        SymbolTile(symbol: symbol(for: accessory.kind), tint: .gray, size: 28)
                        Text(accessory.name)
                        Spacer(minLength: Spacing.l)
                        MeterBar(fraction: Double(accessory.percent) / 100,
                                 tint: BatteryStyle.tint(for: accessory.level))
                            .frame(maxWidth: 120)
                        Text("\(accessory.percent)%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func symbol(for kind: AccessoryBattery.Kind) -> String {
        switch kind {
        case .keyboard: "keyboard"
        case .mouse: "magicmouse.fill"
        case .trackpad: "rectangle.and.hand.point.up.left.fill"
        case .other: "dot.radiowaves.left.and.right"
        }
    }
}

// MARK: - Headphones

private struct HeadphonesGroup: View {
    @Environment(HeadphoneMonitor.self) private var headphones
    @Environment(PermissionsManager.self) private var permissions

    var body: some View {
        @Bindable var headphones = headphones
        let granted = permissions.isGranted(.bluetooth)
        SettingsGroup(title: "Headphones",
                      footer: granted
                          ? "To show or hide headphones in the menu bar panel, use the Menu Bar page. Nothing leaves your Mac."
                          : "Grant Bluetooth to read your AirPods' and headphones' battery. Nothing leaves your Mac.") {
            if !granted {
                PermissionRow(permission: .bluetooth)
            }
            SettingsRow(title: "Show battery when you put them on",
                        subtitle: "Pops up on screen when you put your AirPods in, or when other headphones connect.",
                        symbol: "airpods.pro", tint: FeatureTint.switcher) {
                Toggle("Show battery when you put them on", isOn: $headphones.showsHUD)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(!granted)
            }
        }
        .animation(.spanner, value: granted)
    }
}
