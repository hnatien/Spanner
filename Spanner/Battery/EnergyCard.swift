import SpannerCore
import SwiftUI

/// Apps by the energy they use: right now, or since Spanner started.
/// Processes no app accounts for share one row at the end.
struct EnergyCard: View {
    @Environment(EnergyMonitor.self) private var energy
    @Environment(\.appearsActive) private var appearsActive
    let rows: Int
    @AppStorage("battery.energyPeriod") private var period = Period.now
    @State private var showsAll = false

    enum Period: String, CaseIterable, Identifiable {
        case now = "Now", total = "Total"
        var id: Self { self }
    }

    private static let mostRows = 25

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack {
                    CardTitle(title: "Using energy")
                    Spacer(minLength: Spacing.s)
                    Picker("Period", selection: $period) {
                        ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                    .help("Power each app is drawing now, or the energy it has used since Spanner started")
                }
                ZStack(alignment: .topLeading) {
                    list
                        .id(period)
                        .transition(.contentSwap)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("The display and some macOS processes aren't included.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help("Each app includes the helpers working for it. Processes that belong to macOS itself, like WindowServer, can't be measured.")
                    Spacer(minLength: Spacing.s)
                    if energy.apps.count > rows {
                        Button(showsAll ? "Show Less" : "Show All") { showsAll.toggle() }
                            .buttonStyle(.link)
                            .font(.caption)
                            .fixedSize()
                    }
                }
            }
        }
        .animation(Motion.select, value: period)
        // Like the rest of the page, sample fast only while the window is in
        // the active app.
        .onAppear { energy.isVisible = appearsActive }
        .onChange(of: appearsActive) { _, active in energy.isVisible = active }
        .onDisappear { energy.isVisible = false }
    }

    private var list: some View {
        let apps = ranked.prefix(showsAll ? Self.mostRows : rows)
        let scale = max(apps.first.map(amount) ?? 0, energy.background.map { period == .now ? $0.watts : $0.joules } ?? 0,
                        smallestScale)
        return VStack(alignment: .leading, spacing: 0) {
            if energy.lastSample == nil {
                Text("Measuring…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(height: AppRow.height)
            }
            ForEach(apps) { app in
                AppRow(key: app.groupKey, name: app.name, value: text(watts: app.watts, joules: app.joules),
                       fraction: amount(app) / scale, tint: BatteryStyle.line)
                    .frame(height: AppRow.height)
            }
            if let background = energy.background {
                AppRow(key: "", name: "Background processes", value: text(watts: background.watts, joules: background.joules),
                       fraction: (period == .now ? background.watts : background.joules) / scale, tint: .gray)
                    .frame(height: AppRow.height)
                    .help(background.names.joined(separator: ", "))
            }
        }
        // Room for every row even before the first reading, so the cards
        // below stay put. Rows aren't animated: they re-rank every few
        // seconds and would keep the page rendering.
        .frame(maxWidth: .infinity, minHeight: AppRow.height * CGFloat(rows + 1), alignment: .topLeading)
        .animation(Motion.select, value: energy.lastSample == nil)
    }

    private var ranked: [AppPower] {
        period == .now ? energy.apps : energy.apps.sorted { ($0.joules, $1.name) > ($1.joules, $0.name) }
    }

    private func amount(_ app: AppPower) -> Double { period == .now ? app.watts : app.joules }

    /// A full bar when nothing uses more: 0.5 W, or 20 mWh. Keeps a resting
    /// app from looking hungry only because it is first.
    private var smallestScale: Double { period == .now ? 0.5 : 72 }

    private func text(watts: Double, joules: Double) -> String {
        period == .now ? BatteryFormat.appPower(watts) : BatteryFormat.energy(joules: joules)
    }
}
