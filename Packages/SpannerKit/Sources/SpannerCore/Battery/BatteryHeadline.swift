import Foundation

/// What the Battery page says before it shows any numbers: how full the
/// battery is, what it is doing, and when that ends.
public struct BatteryHeadline: Equatable, Sendable {
    public enum Severity: Equatable, Sendable { case normal, warning, critical }

    public let title: String
    public let detail: String
    public let severity: Severity

    /// `clock` turns a moment into the person's own time format.
    public init(snapshot: BatterySnapshot, now: Date, clock: (Date) -> String) {
        let flow = PowerFlow(snapshot: snapshot)
        var severity = Severity.normal
        var state: String
        var detail: String
        switch snapshot.state {
        case .charging:
            state = "charging"
            detail = snapshot.minutesToFull.map {
                "Full in about \(BatteryFormat.roughDuration(minutes: $0)), around \(clock(Self.moment(in: $0, from: now)))."
            } ?? "Working out when it will be full."
            if snapshot.optimizedChargingEngaged { detail += " Optimized Charging is on." }
        case .discharging:
            switch snapshot.level {
            case .normal: state = "on battery"
            case .low: (state, severity) = ("running low", .warning)
            case .critical: (state, severity) = ("plug in soon", .critical)
            }
            detail = snapshot.minutesToEmpty.map {
                "About \(BatteryFormat.roughDuration(minutes: $0)) left, until around \(clock(Self.moment(in: $0, from: now)))."
            } ?? "Working out how long it will last."
        case .full:
            state = "fully charged"
            detail = "Your Mac is running on the charger."
        case .pluggedNotCharging:
            state = "charging paused"
            detail = snapshot.notChargingExplanation ?? "Your Mac is running on the charger."
        }
        // A small or shared charger: plugged in, and still going down.
        if flow.isBatteryHelpingCharger {
            if snapshot.state == .pluggedNotCharging { state = "not charging" }
            detail = "Your Mac is using more than the charger gives, so the battery is helping."
        }
        title = "\(snapshot.percent)%, \(state)"
        self.detail = detail
        self.severity = severity
    }

    /// To the nearest five minutes: the estimate is no better than that, and
    /// a clock time that moves every minute reads as if it were.
    private static func moment(in minutes: Int, from now: Date) -> Date {
        let step: TimeInterval = 5 * 60
        let end = now.addingTimeInterval(Double(minutes) * 60).timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (end / step).rounded() * step)
    }
}
